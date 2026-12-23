import type { SupabaseClient } from '@supabase/supabase-js';
import type { AppEnv } from '../config/env.js';
import {
  extractLogSignalsFromRedacted,
  buildTroubleshootingQueryFromSignals,
  type ExtractedLogSignals,
} from '../logs/extractor.js';
import { redactLogContent, type RedactionBreakdown } from '../logs/redactor.js';
import { assertValidLogText, validateAndDecodeLogUpload } from '../logs/validation.js';
import { verifyCitationsAndAnswer, type VerifiedCitation } from '../rag/citationVerifier.js';
import type { EmbeddingProvider } from '../rag/embeddings.js';
import { AnswerGenerationError, type AnswerProvider } from '../rag/llm.js';
import {
  bindSources,
  buildGroundedUserPrompt,
  buildInsufficientEvidenceResponse,
  detectPromptInjection,
  GROUNDED_SYSTEM_PROMPT,
  type SourceBinding,
} from '../rag/prompts.js';
import { analyzeQuery } from '../rag/queryAnalyzer.js';
import { Retriever } from '../rag/retriever.js';
import { AppError, featureNotEnabled } from '../utils/errors.js';
import type { RetrieverLike } from './groundedChat.js';

export interface LogAnalyzeInput {
  userId: string;
  filename: string;
  content?: string;
  rawBuffer?: Buffer;
  productFilter?: string;
  versionFilter?: string;
}

export interface LogAnalyzeResult {
  filename: string;
  redactedText: string;
  extractedSignals: ExtractedLogSignals;
  redactionCount: number;
  redactionBreakdown: RedactionBreakdown;
  suggestedQuery: string;
  rawDeleted: true;
  externalCallMade: false;
}

export interface LogTroubleshootInput {
  userId: string;
  userClient: SupabaseClient;
  filename: string;
  approvedRedactedText: string;
  userQuestion?: string;
  productFilter?: string;
  versionFilter?: string;
}

export interface LogTroubleshootResult {
  model?: string;
  filename: string;
  sanitizedLogUsed: string;
  status: 'answered' | 'needs_more_info' | 'insufficient_evidence';
  answer: string;
  citations: VerifiedCitation[];
  citationsVerified: boolean;
  extractedSignals: ExtractedLogSignals;
  additionalRedactionCount: number;
  rawDeleted: true;
  externalCallMade: boolean;
}

export interface LogAnalyzerService {
  readonly isConfigured: boolean;
  analyze(input: LogAnalyzeInput): Promise<LogAnalyzeResult>;
  troubleshootApproved(input: LogTroubleshootInput): Promise<LogTroubleshootResult>;
}

export class UnconfiguredLogAnalyzerService implements LogAnalyzerService {
  public readonly isConfigured = false;

  public async analyze(): Promise<LogAnalyzeResult> {
    throw featureNotEnabled('Log redaction and analysis will be enabled in Phase 10.');
  }

  public async troubleshootApproved(): Promise<LogTroubleshootResult> {
    throw featureNotEnabled('Log troubleshooting requires Phase 10 configuration.');
  }
}

export class SanitizingLogAnalyzerService implements LogAnalyzerService {
  public readonly isConfigured = true;
  private readonly env: Pick<AppEnv, 'RETRIEVAL_TOP_K' | 'MIN_EVIDENCE_SCORE'>;
  private readonly embedder: EmbeddingProvider | undefined;
  private readonly answerProvider: AnswerProvider | undefined;
  private readonly injectedRetriever: RetrieverLike | undefined;

  constructor(deps: {
    env: Pick<AppEnv, 'RETRIEVAL_TOP_K' | 'MIN_EVIDENCE_SCORE'>;
    embedder?: EmbeddingProvider;
    answerProvider?: AnswerProvider;
    retriever?: RetrieverLike;
  }) {
    this.env = deps.env;
    this.embedder = deps.embedder;
    this.answerProvider = deps.answerProvider;
    this.injectedRetriever = deps.retriever;
  }

  /**
   * Step 1: Strictly local redaction and signal extraction — makes zero external API calls
   * and discards/zeroes uploaded bytes by default before returning redacted text for approval.
   */
  public async analyze(input: LogAnalyzeInput): Promise<LogAnalyzeResult> {
    let safeFilename = input.filename;
    let rawText: string;

    if (input.rawBuffer) {
      const decoded = validateAndDecodeLogUpload({
        filename: input.filename,
        buffer: input.rawBuffer,
      });
      safeFilename = decoded.filename;
      rawText = decoded.text;
    } else {
      rawText = assertValidLogText(input.content ?? '');
    }

    const redaction = redactLogContent(rawText);
    const extractedSignals = extractLogSignalsFromRedacted(redaction.redactedText);
    const suggestedQuery = buildTroubleshootingQueryFromSignals({
      signals: extractedSignals,
      ...(input.productFilter !== undefined ? { productFilter: input.productFilter } : {}),
      ...(input.versionFilter !== undefined ? { versionFilter: input.versionFilter } : {}),
    });

    return {
      filename: safeFilename,
      redactedText: redaction.redactedText,
      extractedSignals,
      redactionCount: redaction.redactionCount,
      redactionBreakdown: redaction.breakdown,
      suggestedQuery,
      rawDeleted: true,
      externalCallMade: false,
    };
  }

  /**
   * Step 2: After explicit user approval, defensively re-redacts any user edits/questions,
   * retrieves grounded documents under the user's RLS scope, and generates a cited answer.
   */
  public async troubleshootApproved(input: LogTroubleshootInput): Promise<LogTroubleshootResult> {
    if (!this.answerProvider) {
      throw featureNotEnabled('AI answer provider is not configured for log troubleshooting.');
    }

    const validatedLog = assertValidLogText(input.approvedRedactedText);
    // Belt-and-suspenders pass: ensure zero secrets survive even if user edited approved text
    const reRedactedLog = redactLogContent(validatedLog);
    const reRedactedNote = input.userQuestion
      ? redactLogContent(input.userQuestion)
      : { redactedText: '', redactionCount: 0 };

    const extractedSignals = extractLogSignalsFromRedacted(reRedactedLog.redactedText);
    const sanitizedQuery = buildTroubleshootingQueryFromSignals({
      signals: extractedSignals,
      ...(reRedactedNote.redactedText ? { userNote: reRedactedNote.redactedText } : {}),
      ...(input.productFilter !== undefined ? { productFilter: input.productFilter } : {}),
      ...(input.versionFilter !== undefined ? { versionFilter: input.versionFilter } : {}),
    });

    const injectionCheck = detectPromptInjection(
      `${reRedactedNote.redactedText}\n${reRedactedLog.redactedText}`
    );
    if (injectionCheck.isPureInjection) {
      return {
        filename: input.filename,
        sanitizedLogUsed: reRedactedLog.redactedText,
        status: 'insufficient_evidence',
        answer: buildInsufficientEvidenceResponse({
          reason: 'prompt_injection',
          evidenceScore: 0,
          minEvidenceScore: this.env.MIN_EVIDENCE_SCORE,
        }),
        citations: [],
        citationsVerified: true,
        extractedSignals,
        additionalRedactionCount: reRedactedLog.redactionCount + reRedactedNote.redactionCount,
        rawDeleted: true,
        externalCallMade: false,
      };
    }

    const retriever: RetrieverLike =
      this.injectedRetriever ??
      new Retriever({
        env: this.env,
        client: input.userClient,
        ...(this.embedder !== undefined ? { embedder: this.embedder } : {}),
      });

    const retrieval = await retriever.retrieve({
      query: sanitizedQuery,
      mode: 'hybrid',
      ...(input.productFilter !== undefined ? { productFilter: input.productFilter } : {}),
      ...(input.versionFilter !== undefined ? { versionFilter: input.versionFilter } : {}),
      topK: this.env.RETRIEVAL_TOP_K,
    });

    if (retrieval.chunks.length === 0 || retrieval.evidenceScore < this.env.MIN_EVIDENCE_SCORE) {
      return {
        filename: input.filename,
        sanitizedLogUsed: reRedactedLog.redactedText,
        status: 'insufficient_evidence',
        answer: buildInsufficientEvidenceResponse({
          reason: retrieval.chunks.length === 0 ? 'no_chunks' : 'low_evidence',
          evidenceScore: retrieval.evidenceScore,
          minEvidenceScore: this.env.MIN_EVIDENCE_SCORE,
          productHint: input.productFilter ?? retrieval.signals.detectedProduct,
        }),
        citations: [],
        citationsVerified: true,
        extractedSignals,
        additionalRedactionCount: reRedactedLog.redactionCount + reRedactedNote.redactionCount,
        rawDeleted: true,
        externalCallMade: true,
      };
    }

    const sources: SourceBinding[] = bindSources(retrieval.chunks);
    const boundedRedactedExcerpt = reRedactedLog.redactedText.slice(0, 6000);
    const promptQuestion = [
      reRedactedNote.redactedText || 'Analyze this approved redacted synthetic log snippet:',
      '',
      '<approved_redacted_log>',
      boundedRedactedExcerpt,
      '</approved_redacted_log>',
    ].join('\n');

    const signals = analyzeQuery(sanitizedQuery, {
      ...(input.productFilter !== undefined ? { product: input.productFilter } : {}),
      ...(input.versionFilter !== undefined ? { version: input.versionFilter } : {}),
    });

    const userPrompt = buildGroundedUserPrompt({
      question: promptQuestion,
      sources,
      signals,
      versionWarnings: retrieval.versionWarnings,
      history: [],
      hasInjectionAttempt: injectionCheck.hasInjectionAttempt,
    });

    let model = this.answerProvider.modelName;
    let rawAnswer = '';
    try {
      for await (const evt of this.answerProvider.streamAnswer({
        discardPartial: () => {
          rawAnswer = '';
        },
        onAttempt: (name) => {
          model = name;
        },
        systemInstruction: GROUNDED_SYSTEM_PROMPT,
        userPrompt,
      })) {
        if (evt.type === 'delta' && evt.text) {
          rawAnswer += evt.text;
        }
      }
    } catch (err) {
      if (err instanceof AnswerGenerationError) {
        throw new AppError(502, 'INTERNAL_ERROR', err.message, { expose: true, cause: err });
      }
      throw err;
    }

    const verification = verifyCitationsAndAnswer({
      rawAnswer,
      sources,
      mode: 'rag',
    });

    return {
      filename: input.filename,
      sanitizedLogUsed: reRedactedLog.redactedText,
      status: verification.status,
      answer: verification.sanitizedContent,
      citations: verification.verifiedCitations,
      citationsVerified: verification.citationsVerified,
      extractedSignals,
      additionalRedactionCount: reRedactedLog.redactionCount + reRedactedNote.redactionCount,
      rawDeleted: true,
      externalCallMade: true,
      model,
    };
  }
}
