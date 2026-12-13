import { toCsv } from '../utils/csv.js';
import {
  EVAL_FAILURE_LABELS,
  type EvalFailureLabel,
  type EvalResultRecord,
  type EvalRunSummary,
} from './metrics.js';

export interface CsvExportRunRow {
  id: string;
  name: string;
  mode: string;
  chat_model: string;
  embed_model: string | null;
  settings_json?: Record<string, unknown> | null;
  status?: string;
  created_at: string;
  completed_at?: string | null;
}

export interface CsvExportResultRow extends EvalResultRecord {
  id: string;
  run_id?: string;
  question_id: string;
  eval_questions?:
    | {
        category?: string;
        product?: string;
        version?: string;
        question_text?: string;
        is_unsupported?: boolean;
        split?: string;
      }
    | Array<{
        category?: string;
        product?: string;
        version?: string;
        question_text?: string;
        is_unsupported?: boolean;
        split?: string;
      }>
    | null;
  eval_scores?: Array<{
    correctness: number;
    clarity: number;
    is_ai_judge: boolean;
  }> | null;
}

export function buildRunResultsCsv(
  run: CsvExportRunRow,
  results: readonly CsvExportResultRow[]
): string {
  const headers = [
    'run_id',
    'run_name',
    'mode',
    'chat_model',
    'embed_model',
    'result_id',
    'question_id',
    'split',
    'category',
    'product',
    'version',
    'question_text',
    'status',
    'latency_ms',
    'hit_at_k',
    'mrr',
    'citation_support_rate',
    'refusal_correct',
    'failure_label',
    'human_review_count',
    'human_correctness_avg',
    'human_clarity_avg',
    'ai_judge_score_count',
    'ai_judge_correctness_avg',
    'ai_judge_clarity_avg',
  ];

  const rows = results.map((row) => {
    const q = Array.isArray(row.eval_questions) ? row.eval_questions[0] : row.eval_questions;
    const scores = Array.isArray(row.eval_scores) ? row.eval_scores : [];
    const humanScores = scores.filter((s) => !s.is_ai_judge);
    const aiScores = scores.filter((s) => s.is_ai_judge);

    const avgHumanCorrectness =
      humanScores.length > 0
        ? (humanScores.reduce((acc, s) => acc + s.correctness, 0) / humanScores.length).toFixed(2)
        : '';
    const avgHumanClarity =
      humanScores.length > 0
        ? (humanScores.reduce((acc, s) => acc + s.clarity, 0) / humanScores.length).toFixed(2)
        : '';

    const avgAiCorrectness =
      aiScores.length > 0
        ? (aiScores.reduce((acc, s) => acc + s.correctness, 0) / aiScores.length).toFixed(2)
        : '';
    const avgAiClarity =
      aiScores.length > 0
        ? (aiScores.reduce((acc, s) => acc + s.clarity, 0) / aiScores.length).toFixed(2)
        : '';

    return [
      run.id,
      run.name,
      run.mode,
      run.chat_model,
      run.embed_model ?? '',
      row.id,
      row.question_id,
      q?.split ?? '',
      q?.category ?? '',
      q?.product ?? '',
      q?.version ?? '',
      q?.question_text ?? '',
      row.status,
      row.latency_ms,
      row.hit_at_k ?? '',
      row.mrr ?? '',
      row.citation_support_rate ?? '',
      row.refusal_correct ?? '',
      row.failure_label ?? '',
      humanScores.length,
      avgHumanCorrectness,
      avgHumanClarity,
      aiScores.length,
      avgAiCorrectness,
      avgAiClarity,
    ];
  });

  return toCsv(headers, rows);
}

export function buildRunsSummaryCsv(
  entries: ReadonlyArray<{ run: CsvExportRunRow; summary: EvalRunSummary }>
): string {
  const failureHeaders = EVAL_FAILURE_LABELS.map((lbl) => `failures_${lbl}`);
  const headers = [
    'run_id',
    'run_name',
    'mode',
    'split',
    'chat_model',
    'embed_model',
    'settings_json',
    'status',
    'created_at',
    'completed_at',
    'total_questions',
    'supportable_questions',
    'unsupported_questions',
    'error_count',
    'hit_rate_at_k',
    'mrr',
    'mean_citation_support_rate',
    'correct_refusal_rate',
    'median_latency_ms',
    'p95_latency_ms',
    'human_review_count',
    'human_correctness_avg',
    'human_clarity_avg',
    'ai_judge_score_count',
    'ai_judge_correctness_avg',
    'ai_judge_clarity_avg',
    ...failureHeaders,
  ];

  const rows = entries.map(({ run, summary }) => {
    const splitVal =
      typeof run.settings_json?.split === 'string' ? run.settings_json.split : 'test';
    const failureCounts = EVAL_FAILURE_LABELS.map(
      (lbl: EvalFailureLabel) => summary.failureBreakdown[lbl] ?? 0
    );

    return [
      run.id,
      run.name,
      run.mode,
      splitVal,
      run.chat_model,
      run.embed_model ?? '',
      JSON.stringify(run.settings_json ?? {}),
      run.status ?? '',
      run.created_at,
      run.completed_at ?? '',
      summary.totalQuestions,
      summary.supportableQuestions,
      summary.unsupportedQuestions,
      summary.errorCount,
      summary.hitRateAtK ?? '',
      summary.mrr ?? '',
      summary.meanCitationSupportRate ?? '',
      summary.correctRefusalRate ?? '',
      summary.medianLatencyMs ?? '',
      summary.p95LatencyMs ?? '',
      summary.humanScores.reviewCount,
      summary.humanScores.avgCorrectness ?? '',
      summary.humanScores.avgClarity ?? '',
      summary.aiJudgeScores.scoreCount,
      summary.aiJudgeScores.avgCorrectness ?? '',
      summary.aiJudgeScores.avgClarity ?? '',
      ...failureCounts,
    ];
  });

  return toCsv(headers, rows);
}
