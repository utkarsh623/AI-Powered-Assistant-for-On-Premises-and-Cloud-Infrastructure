import type { SupabaseClient } from '@supabase/supabase-js';
import type { AppEnv } from '../config/env.js';
import {
  type AnswerStatus,
  verifyCitationsAndAnswer,
  type VerifiedCitation,
} from '../rag/citationVerifier.js';
import type { EmbeddingProvider } from '../rag/embeddings.js';
import { AnswerGenerationError, type AnswerProvider } from '../rag/llm.js';
import type { VersionWarning } from '../rag/postprocess.js';
import {
  assessQueryClarity,
  bindSources,
  buildGroundedUserPrompt,
  buildInsufficientEvidenceResponse,
  buildLlmOnlyUserPrompt,
  buildNeedsMoreInfoResponse,
  detectPromptInjection,
  GROUNDED_SYSTEM_PROMPT,
  LLM_ONLY_SYSTEM_PROMPT,
  type SourceBinding,
} from '../rag/prompts.js';
import { analyzeQuery } from '../rag/queryAnalyzer.js';
import { type RetrievalResult, type RetrieveInput, Retriever } from '../rag/retriever.js';
import type { ChatResponder, ChatStreamInput } from './chat.js';
import { mapSupabaseError } from '../utils/errors.js';

export interface RetrieverLike {
  retrieve(input: RetrieveInput): Promise<RetrievalResult>;
}

function mapGenerationErrorCode(kind: AnswerGenerationError['kind']): string {
  switch (kind) {
    case 'timeout':
      return 'UPSTREAM_TIMEOUT';
    case 'quota_exceeded':
      return 'LLM_QUOTA_EXCEEDED';
    case 'safety_blocked':
      return 'SAFETY_BLOCKED';
    case 'aborted':
      return 'CLIENT_ABORTED';
    case 'upstream_error':
      return 'UPSTREAM_ERROR';
  }
}

export class GroundedChatResponder implements ChatResponder {
  public readonly isConfigured = true;
  private readonly env: AppEnv;
  private readonly answerProvider: AnswerProvider;
  private readonly embedder: EmbeddingProvider | undefined;
  private readonly injectedRetriever: RetrieverLike | undefined;

  constructor(deps: {
    env: AppEnv;
    answerProvider: AnswerProvider;
    embedder?: EmbeddingProvider;
    retriever?: RetrieverLike;
  }) {
    this.env = deps.env;
    this.answerProvider = deps.answerProvider;
    this.embedder = deps.embedder;
    this.injectedRetriever = deps.retriever;
  }

  private createRetrieverForUser(userClient: SupabaseClient): RetrieverLike {
    if (this.injectedRetriever) {
      return this.injectedRetriever;
    }
    return new Retriever({
      env: this.env,
      client: userClient,
      ...(this.embedder !== undefined ? { embedder: this.embedder } : {}),
    });
  }

  private async persistAssistantMessage(params: {
    userClient: SupabaseClient;
    conversationId: string;
    mode: 'rag' | 'llm_only';
    status: AnswerStatus | 'error';
    content: string;
    latencyMs: number;
    model: string;
    citationsVerified: boolean;
    verifiedCitations: readonly VerifiedCitation[];
  }): Promise<string> {
    const { data, error } = await params.userClient.rpc('save_chat_answer', {
      p_conversation_id: params.conversationId,
      p_mode: params.mode,
      p_status: params.status,
      p_content: params.content,
      p_latency_ms: Math.max(0, Math.round(params.latencyMs)),
      p_model: params.model,
      p_verified: params.citationsVerified,
      p_citations: params.verifiedCitations.map((c) => ({
        chunk_id: c.chunkId,
        citation_label: c.citationLabel,
        rank: c.rank,
        score: c.score,
      })),
    });
    if (error || typeof data !== 'string') {
      throw mapSupabaseError(error ?? { message: 'Failed to save chat answer' });
    }
    return data;
  }

  private async emitDeterministicResult(params: {
    input: ChatStreamInput;
    status: AnswerStatus;
    content: string;
    startedAt: number;
    versionWarnings: readonly VersionWarning[];
    evidenceScore: number;
  }): Promise<void> {
    if (params.input.signal.aborted) {
      return;
    }
    params.input.emitEvent('token', { text: params.content });

    const latencyMs = Date.now() - params.startedAt;
    const messageId = await this.persistAssistantMessage({
      userClient: params.input.userClient,
      conversationId: params.input.conversationId,
      mode: params.input.mode,
      status: params.status,
      content: params.content,
      latencyMs,
      model: 'rule-gate',
      citationsVerified: true,
      verifiedCitations: [],
    });

    params.input.emitEvent('citations', {
      messageId,
      citations: [],
      citationsVerified: true,
      invalidCitationsRemoved: [],
      inventedUrlsRemoved: [],
      versionWarnings: params.versionWarnings,
      evidenceScore: params.evidenceScore,
    });

    params.input.emitEvent('done', {
      messageId,
      conversationId: params.input.conversationId,
      mode: params.input.mode,
      status: params.status,
      model: 'rule-gate',
      latencyMs,
      citationsVerified: true,
      invalidCitationsRemoved: [],
      content: params.content,
      citations: [],
      versionWarnings: params.versionWarnings,
    });
  }

  public async streamAnswer(input: ChatStreamInput): Promise<void> {
    const startedAt = Date.now();
    const history = input.history ?? [];

    const injectionCheck = detectPromptInjection(input.question);
    const signals = analyzeQuery(input.question, {
      ...(input.productFilter !== undefined ? { product: input.productFilter } : {}),
      ...(input.versionFilter !== undefined ? { version: input.versionFilter } : {}),
    });

    let sources: SourceBinding[] = [];
    let versionWarnings: VersionWarning[] = [];
    let evidenceScore = 0;
    let systemInstruction = GROUNDED_SYSTEM_PROMPT;
    let userPrompt: string;

    if (input.mode === 'rag') {
      // 1. Refuse explicit pure prompt-injection / exfiltration requests prior to retrieval/LLM
      if (injectionCheck.isPureInjection) {
        await this.emitDeterministicResult({
          input,
          status: 'insufficient_evidence',
          content: buildInsufficientEvidenceResponse({
            reason: 'prompt_injection',
            evidenceScore: 0,
            minEvidenceScore: this.env.MIN_EVIDENCE_SCORE,
          }),
          startedAt,
          versionWarnings: [],
          evidenceScore: 0,
        });
        return;
      }

      // 2. Ask targeted clarifying questions when query lacks actionable context
      const clarity = assessQueryClarity(input.question, signals, {
        ...(input.productFilter !== undefined ? { productFilter: input.productFilter } : {}),
        ...(input.versionFilter !== undefined ? { versionFilter: input.versionFilter } : {}),
      });
      if (clarity.isVague) {
        await this.emitDeterministicResult({
          input,
          status: 'needs_more_info',
          content: buildNeedsMoreInfoResponse({ clarity }),
          startedAt,
          versionWarnings: [],
          evidenceScore: 0,
        });
        return;
      }

      // 3. Retrieve grounded chunks using hybrid search
      const retriever = this.createRetrieverForUser(input.userClient);
      const retrieval = await retriever.retrieve({
        query: input.question,
        mode: 'hybrid',
        ...(input.productFilter !== undefined ? { productFilter: input.productFilter } : {}),
        ...(input.versionFilter !== undefined ? { versionFilter: input.versionFilter } : {}),
        topK: this.env.RETRIEVAL_TOP_K,
        signal: input.signal,
      });

      if (input.signal.aborted) {
        return;
      }

      versionWarnings = retrieval.versionWarnings;
      evidenceScore = retrieval.evidenceScore;

      // 4. Gate threshold: do NOT generate procedural steps when evidence is insufficient
      if (retrieval.chunks.length === 0 || retrieval.evidenceScore < this.env.MIN_EVIDENCE_SCORE) {
        await this.emitDeterministicResult({
          input,
          status: 'insufficient_evidence',
          content: buildInsufficientEvidenceResponse({
            reason: retrieval.chunks.length === 0 ? 'no_chunks' : 'low_evidence',
            evidenceScore: retrieval.evidenceScore,
            minEvidenceScore: this.env.MIN_EVIDENCE_SCORE,
            productHint: input.productFilter ?? signals.detectedProduct,
          }),
          startedAt,
          versionWarnings,
          evidenceScore,
        });
        return;
      }

      sources = bindSources(retrieval.chunks);
      userPrompt = buildGroundedUserPrompt({
        question: input.question,
        sources,
        signals,
        versionWarnings,
        history,
        hasInjectionAttempt: injectionCheck.hasInjectionAttempt,
      });
    } else {
      // Admin-only llm_only baseline comparison mode
      if (injectionCheck.isPureInjection) {
        await this.emitDeterministicResult({
          input,
          status: 'insufficient_evidence',
          content: buildInsufficientEvidenceResponse({
            reason: 'prompt_injection',
            evidenceScore: 0,
            minEvidenceScore: this.env.MIN_EVIDENCE_SCORE,
          }),
          startedAt,
          versionWarnings: [],
          evidenceScore: 0,
        });
        return;
      }
      systemInstruction = LLM_ONLY_SYSTEM_PROMPT;
      userPrompt = buildLlmOnlyUserPrompt({ question: input.question, history });
    }

    // 5. Stream LLM answer live and handle timeouts, quota limits, safety blocks, or disconnects
    let rawAnswer = '';
    try {
      for await (const event of this.answerProvider.streamAnswer({
        systemInstruction,
        userPrompt,
        signal: input.signal,
      })) {
        if (input.signal.aborted) {
          return;
        }
        if (event.type === 'delta' && event.text.length > 0) {
          rawAnswer += event.text;
          input.emitEvent('token', { text: event.text });
        }
      }
    } catch (err) {
      const genErr =
        err instanceof AnswerGenerationError
          ? err
          : new AnswerGenerationError('upstream_error', 'Answer generation failed unexpectedly.', {
              retryable: true,
              cause: err,
            });

      const latencyMs = Date.now() - startedAt;

      if (genErr.kind === 'aborted' || input.signal.aborted) {
        const partialNote = rawAnswer.trim()
          ? `${rawAnswer.trim()}\n\n[Generation interrupted by client disconnect]`
          : '[Generation interrupted by client disconnect]';
        await this.persistAssistantMessage({
          userClient: input.userClient,
          conversationId: input.conversationId,
          mode: input.mode,
          status: 'error',
          content: partialNote,
          latencyMs,
          model: this.answerProvider.modelName,
          citationsVerified: false,
          verifiedCitations: [],
        });
        return;
      }

      const errorContent = rawAnswer.trim()
        ? `${rawAnswer.trim()}\n\n[Error: ${genErr.message}]`
        : `[Error: ${genErr.message}]`;

      const messageId = await this.persistAssistantMessage({
        userClient: input.userClient,
        conversationId: input.conversationId,
        mode: input.mode,
        status: 'error',
        content: errorContent,
        latencyMs,
        model: this.answerProvider.modelName,
        citationsVerified: false,
        verifiedCitations: [],
      });

      input.emitEvent('error', {
        code: mapGenerationErrorCode(genErr.kind),
        message: genErr.message,
        retryable: genErr.retryable,
        messageId,
      });
      return;
    }

    if (input.signal.aborted) {
      return;
    }

    // 6. Verify every streamed citation against retrieved chunks, strip invalid ones, flag, and save
    const verification = verifyCitationsAndAnswer({
      rawAnswer,
      sources,
      mode: input.mode,
    });

    const latencyMs = Date.now() - startedAt;
    const messageId = await this.persistAssistantMessage({
      userClient: input.userClient,
      conversationId: input.conversationId,
      mode: input.mode,
      status: verification.status,
      content: verification.sanitizedContent,
      latencyMs,
      model: this.answerProvider.modelName,
      citationsVerified: verification.citationsVerified,
      verifiedCitations: verification.verifiedCitations,
    });

    input.emitEvent('citations', {
      messageId,
      citations: verification.verifiedCitations,
      citationsVerified: verification.citationsVerified,
      invalidCitationsRemoved: verification.invalidCitationsRemoved,
      inventedUrlsRemoved: verification.inventedUrlsRemoved,
      versionWarnings,
      evidenceScore,
      ...(verification.wasModified || !verification.citationsVerified
        ? { correctedContent: verification.sanitizedContent }
        : {}),
    });

    input.emitEvent('done', {
      messageId,
      conversationId: input.conversationId,
      mode: input.mode,
      status: verification.status,
      model: this.answerProvider.modelName,
      latencyMs,
      citationsVerified: verification.citationsVerified,
      invalidCitationsRemoved: verification.invalidCitationsRemoved,
      content: verification.sanitizedContent,
      citations: verification.verifiedCitations,
      versionWarnings,
    });
  }
}
