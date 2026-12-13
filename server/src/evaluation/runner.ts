import { performance } from 'node:perf_hooks';
import type { SupabaseClient } from '@supabase/supabase-js';
import type { AppEnv } from '../config/env.js';
import { type AnswerStatus, verifyCitationsAndAnswer } from '../rag/citationVerifier.js';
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
import type { RetrieverLike } from '../services/groundedChat.js';
import { mapSupabaseError } from '../utils/errors.js';
import {
  type EvalFailureLabel,
  type EvalMode,
  type EvalResultRecord,
  type EvalRunSummary,
  evaluateClaimCitationSupport,
  evaluateRefusalCorrectness,
  evaluateRetrievalAgainstExpected,
  inferFailureLabel,
  summarizeEvalRun,
} from './metrics.js';

export interface EvalQuestionRow {
  id: string;
  category: 'setup' | 'troubleshooting' | 'error_message' | 'unsupported';
  product: string;
  version: string;
  symptom: string;
  question_text: string;
  expected_checks: string;
  expected_source: string | null;
  is_unsupported: boolean;
  split: 'test' | 'tuning';
}

export interface EvalRunRow {
  id: string;
  name: string;
  mode: EvalMode;
  chat_model: string;
  embed_model: string | null;
  settings_json: Record<string, unknown>;
  status: 'running' | 'completed' | 'failed';
  created_at: string;
  completed_at: string | null;
}

export interface EvaluatedQuestionOutcome {
  questionId: string;
  category: string;
  product: string;
  version: string;
  questionText: string;
  isUnsupported: boolean;
  split: string;
  answer: string;
  status: AnswerStatus | 'error';
  retrievedChunkIds: string[];
  latencyMs: number;
  hitAtK: boolean | null;
  mrr: number | null;
  citationSupportRate: number | null;
  refusalCorrect: boolean;
  failureLabel: EvalFailureLabel | null;
  verifiedCitationCount: number;
  totalClaims: number;
  supportedClaims: number;
}

export interface ExecutedEvalRunOutput {
  mode: EvalMode;
  chatModel: string;
  embedModel: string | null;
  results: EvaluatedQuestionOutcome[];
  summary: EvalRunSummary;
}

export interface EvalRunExecutionResult {
  run: EvalRunRow;
  results: Array<
    EvalResultRecord & {
      id: string;
      run_id: string;
      question_id: string;
      answer: string;
      retrieved_chunk_ids: string[];
      created_at?: string;
      eval_questions: {
        category: string;
        product: string;
        version: string;
        question_text: string;
        is_unsupported: boolean;
        split: string;
      };
    }
  >;
  summary: EvalRunSummary;
}

/**
 * Runs a set of evaluation questions end-to-end across retrieval (`keyword`, `semantic`, `hybrid`)
 * or LLM-only (`llm_only`), computes objective metrics, and always preserves failed cases.
 */
export async function evaluateQuestionSet(params: {
  env: Pick<AppEnv, 'RETRIEVAL_TOP_K' | 'MIN_EVIDENCE_SCORE'>;
  mode: EvalMode;
  questions: readonly EvalQuestionRow[];
  answerProvider: AnswerProvider;
  embedModel: string | null;
  retriever?: RetrieverLike;
  topK?: number;
  delayBetweenMs?: number;
}): Promise<ExecutedEvalRunOutput> {
  const outcomes: EvaluatedQuestionOutcome[] = [];
  const topK = params.topK ?? params.env.RETRIEVAL_TOP_K;

  if (params.mode !== 'llm_only' && !params.retriever) {
    throw new Error(`A RetrieverLike instance is required to evaluate mode "${params.mode}"`);
  }

  for (let idx = 0; idx < params.questions.length; idx += 1) {
    const q = params.questions[idx]!;
    if (idx > 0 && params.delayBetweenMs && params.delayBetweenMs > 0) {
      await new Promise((resolve) => setTimeout(resolve, params.delayBetweenMs));
    }

    const startedAt = performance.now();
    const signals = analyzeQuery(q.question_text, {
      product: q.product,
      version: q.version,
    });
    const injectionCheck = detectPromptInjection(q.question_text);

    let status: AnswerStatus | 'error';
    let answer: string;
    let retrievedChunkIds: string[] = [];
    let sources: SourceBinding[] = [];
    let versionWarnings: VersionWarning[] = [];
    let hitAtK: boolean | null = null;
    let mrr: number | null = null;
    let verifiedCitationCount = 0;

    try {
      if (injectionCheck.isPureInjection) {
        status = 'insufficient_evidence';
        answer = buildInsufficientEvidenceResponse({
          reason: 'prompt_injection',
          evidenceScore: 0,
          minEvidenceScore: params.env.MIN_EVIDENCE_SCORE,
        });
      } else if (params.mode === 'llm_only') {
        const userPrompt = buildLlmOnlyUserPrompt({
          question: q.question_text,
          history: [],
        });

        let rawAnswer = '';
        for await (const evt of params.answerProvider.streamAnswer({
          systemInstruction: LLM_ONLY_SYSTEM_PROMPT,
          userPrompt,
        })) {
          if (evt.type === 'delta' && evt.text) {
            rawAnswer += evt.text;
          }
        }

        const verification = verifyCitationsAndAnswer({
          rawAnswer,
          sources: [],
          mode: 'llm_only',
        });
        status = verification.status;
        answer = verification.sanitizedContent;
      } else {
        const clarity = assessQueryClarity(q.question_text, signals, {
          productFilter: q.product,
          versionFilter: q.version,
        });

        if (clarity.isVague) {
          status = 'needs_more_info';
          answer = buildNeedsMoreInfoResponse({ clarity });
        } else {
          const retrieval = await params.retriever!.retrieve({
            query: q.question_text,
            mode: params.mode,
            topK,
          });

          retrievedChunkIds = retrieval.chunks.map((c) => c.chunkId);
          versionWarnings = retrieval.versionWarnings;

          const retrievalMetrics = evaluateRetrievalAgainstExpected({
            expectedSource: q.expected_source,
            isUnsupported: q.is_unsupported,
            chunks: retrieval.chunks,
          });
          hitAtK = retrievalMetrics.hitAtK;
          mrr = retrievalMetrics.mrr;

          if (
            retrieval.chunks.length === 0 ||
            retrieval.evidenceScore < params.env.MIN_EVIDENCE_SCORE
          ) {
            status = 'insufficient_evidence';
            answer = buildInsufficientEvidenceResponse({
              reason: retrieval.chunks.length === 0 ? 'no_chunks' : 'low_evidence',
              evidenceScore: retrieval.evidenceScore,
              minEvidenceScore: params.env.MIN_EVIDENCE_SCORE,
              productHint: q.product,
            });
          } else {
            sources = bindSources(retrieval.chunks);
            const userPrompt = buildGroundedUserPrompt({
              question: q.question_text,
              sources,
              signals,
              versionWarnings,
              history: [],
              hasInjectionAttempt: injectionCheck.hasInjectionAttempt,
            });

            let rawAnswer = '';
            for await (const evt of params.answerProvider.streamAnswer({
              systemInstruction: GROUNDED_SYSTEM_PROMPT,
              userPrompt,
            })) {
              if (evt.type === 'delta' && evt.text) {
                rawAnswer += evt.text;
              }
            }

            const verification = verifyCitationsAndAnswer({
              rawAnswer,
              sources,
              mode: 'rag',
            });
            status = verification.status;
            answer = verification.sanitizedContent;
            verifiedCitationCount = verification.verifiedCitations.length;
          }
        }
      }
    } catch (err) {
      status = 'error';
      const detail =
        err instanceof AnswerGenerationError || err instanceof Error
          ? err.message
          : 'Unexpected evaluation failure';
      answer = `[Error: ${detail}]`;
    }

    const latencyMs = Math.max(1, Math.round(performance.now() - startedAt));
    const claimSupport = evaluateClaimCitationSupport({
      sanitizedAnswer: answer,
      sources,
      status,
      mode: params.mode,
    });
    const refusalCorrect = evaluateRefusalCorrectness({
      isUnsupported: q.is_unsupported,
      status,
    });
    const failureLabel = inferFailureLabel({
      isUnsupported: q.is_unsupported,
      mode: params.mode,
      status,
      hitAtK,
      citationSupportRate: claimSupport.citationSupportRate,
      refusalCorrect,
      hasOutdatedWarning: versionWarnings.some((w) => w.kind === 'outdated_document'),
    });

    outcomes.push({
      questionId: q.id,
      category: q.category,
      product: q.product,
      version: q.version,
      questionText: q.question_text,
      isUnsupported: q.is_unsupported,
      split: q.split,
      answer,
      status,
      retrievedChunkIds,
      latencyMs,
      hitAtK,
      mrr,
      citationSupportRate: claimSupport.citationSupportRate,
      refusalCorrect,
      failureLabel,
      verifiedCitationCount,
      totalClaims: claimSupport.totalClaims,
      supportedClaims: claimSupport.supportedClaims,
    });
  }

  const recordView: EvalResultRecord[] = outcomes.map((o) => ({
    status: o.status,
    latency_ms: o.latencyMs,
    hit_at_k: o.hitAtK,
    mrr: o.mrr,
    citation_support_rate: o.citationSupportRate,
    refusal_correct: o.refusalCorrect,
    failure_label: o.failureLabel,
    eval_questions: { is_unsupported: o.isUnsupported },
    eval_scores: [],
  }));

  return {
    mode: params.mode,
    chatModel: params.answerProvider.modelName,
    embedModel: params.embedModel,
    results: outcomes,
    summary: summarizeEvalRun(recordView),
  };
}

/**
 * Executes a stored `eval_runs` row against its matching `eval_questions` split in Supabase,
 * stores every `eval_results` record cleanly (including failed items), and marks run status.
 */
export async function executeAndPersistEvalRun(params: {
  env: Pick<AppEnv, 'RETRIEVAL_TOP_K' | 'MIN_EVIDENCE_SCORE' | 'GEMINI_EMBED_MODEL'>;
  adminClient: SupabaseClient;
  run: EvalRunRow;
  answerProvider: AnswerProvider;
  retriever?: RetrieverLike;
}): Promise<EvalRunExecutionResult> {
  const splitSetting = params.run.settings_json?.split;
  const split = splitSetting === 'tuning' ? 'tuning' : 'test';
  const topKSetting = params.run.settings_json?.topK;
  const topK =
    typeof topKSetting === 'number' && Number.isInteger(topKSetting) && topKSetting >= 1
      ? topKSetting
      : params.env.RETRIEVAL_TOP_K;

  const { data: qData, error: qError } = await params.adminClient
    .from('eval_questions')
    .select(
      'id, category, product, version, symptom, question_text, expected_checks, expected_source, is_unsupported, split'
    )
    .eq('split', split)
    .order('created_at', { ascending: true });

  if (qError) {
    throw mapSupabaseError(qError);
  }

  const questions = (qData ?? []) as EvalQuestionRow[];

  try {
    const executed = await evaluateQuestionSet({
      env: params.env,
      mode: params.run.mode,
      questions,
      answerProvider: params.answerProvider,
      embedModel: params.run.embed_model,
      ...(params.retriever !== undefined ? { retriever: params.retriever } : {}),
      topK,
    });

    if (executed.results.length > 0) {
      const upsertRows = executed.results.map((r) => ({
        run_id: params.run.id,
        question_id: r.questionId,
        answer: r.answer,
        status: r.status,
        retrieved_chunk_ids: r.retrievedChunkIds,
        latency_ms: r.latencyMs,
        hit_at_k: r.hitAtK,
        mrr: r.mrr,
        citation_support_rate: r.citationSupportRate,
        refusal_correct: r.refusalCorrect,
        failure_label: r.failureLabel,
      }));

      const { error: upsertErr } = await params.adminClient
        .from('eval_results')
        .upsert(upsertRows, { onConflict: 'run_id,question_id' });

      if (upsertErr) {
        throw mapSupabaseError(upsertErr);
      }
    }

    const completedAt = new Date().toISOString();
    const finalStatus = executed.results.length === 0 ? 'failed' : 'completed';

    const { data: updatedRun, error: updateRunErr } = await params.adminClient
      .from('eval_runs')
      .update({
        status: finalStatus,
        completed_at: completedAt,
      })
      .eq('id', params.run.id)
      .select(
        'id, name, mode, chat_model, embed_model, settings_json, status, created_at, completed_at'
      )
      .single();

    if (updateRunErr || !updatedRun) {
      throw mapSupabaseError(updateRunErr ?? { message: 'Failed to finalize eval run' });
    }

    const { data: storedResults, error: storedErr } = await params.adminClient
      .from('eval_results')
      .select(
        'id, run_id, question_id, answer, status, retrieved_chunk_ids, latency_ms, hit_at_k, mrr, citation_support_rate, refusal_correct, failure_label, created_at, eval_questions(category, product, version, question_text, is_unsupported, split), eval_scores(id, reviewer_id, correctness, clarity, notes, is_ai_judge, created_at)'
      )
      .eq('run_id', params.run.id)
      .order('created_at', { ascending: true });

    if (storedErr) {
      throw mapSupabaseError(storedErr);
    }

    const typedResults = (storedResults ?? []) as unknown as EvalRunExecutionResult['results'];
    return {
      run: updatedRun as EvalRunRow,
      results: typedResults,
      summary: summarizeEvalRun(typedResults),
    };
  } catch (err) {
    await params.adminClient
      .from('eval_runs')
      .update({
        status: 'failed',
        completed_at: new Date().toISOString(),
      })
      .eq('id', params.run.id);
    throw err;
  }
}
