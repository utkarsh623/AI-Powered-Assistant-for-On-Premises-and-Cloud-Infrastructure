import type { AnswerStatus } from '../rag/citationVerifier.js';
import type { RetrievedChunk } from '../rag/postprocess.js';
import type { SourceBinding } from '../rag/prompts.js';

export type EvalMode = 'keyword' | 'semantic' | 'hybrid' | 'llm_only';

export type EvalFailureLabel =
  | 'missing_source'
  | 'irrelevant_retrieval'
  | 'ambiguous_query'
  | 'outdated_document'
  | 'unsupported_inference'
  | 'unclear_instructions';

export const EVAL_FAILURE_LABELS: readonly EvalFailureLabel[] = [
  'missing_source',
  'irrelevant_retrieval',
  'ambiguous_query',
  'outdated_document',
  'unsupported_inference',
  'unclear_instructions',
];

export interface ClaimSupportReport {
  totalClaims: number;
  supportedClaims: number;
  citationSupportRate: number | null;
  unsupportedClaims: string[];
}

export interface EvalScoreRecord {
  reviewer_id?: string | null;
  correctness: number;
  clarity: number;
  is_ai_judge: boolean;
}

export interface EvalResultRecord {
  status: AnswerStatus | 'error';
  latency_ms: number;
  hit_at_k: boolean | null;
  mrr: number | null;
  citation_support_rate: number | null;
  refusal_correct: boolean | null;
  failure_label: EvalFailureLabel | null;
  eval_questions?:
    | {
        is_unsupported?: boolean;
      }
    | Array<{ is_unsupported?: boolean }>
    | null;
  eval_scores?: EvalScoreRecord[] | null;
}

export interface EvalRunSummary {
  totalQuestions: number;
  supportableQuestions: number;
  unsupportedQuestions: number;
  errorCount: number;
  hitAtKCount: number;
  hitRateAtK: number | null;
  mrr: number | null;
  meanCitationSupportRate: number | null;
  refusalTotal: number;
  refusalCorrectCount: number;
  correctRefusalRate: number | null;
  medianLatencyMs: number | null;
  p95LatencyMs: number | null;
  humanScores: {
    reviewCount: number;
    scoredResultsCount: number;
    avgCorrectness: number | null;
    avgClarity: number | null;
  };
  aiJudgeScores: {
    scoreCount: number;
    scoredResultsCount: number;
    avgCorrectness: number | null;
    avgClarity: number | null;
  };
  failureBreakdown: Record<EvalFailureLabel, number>;
}

const STOPWORDS = new Set([
  'the',
  'and',
  'for',
  'with',
  'that',
  'this',
  'from',
  'into',
  'when',
  'where',
  'what',
  'which',
  'then',
  'than',
  'your',
  'you',
  'are',
  'was',
  'were',
  'have',
  'has',
  'had',
  'not',
  'but',
  'can',
  'could',
  'should',
  'would',
  'will',
  'may',
  'must',
  'before',
  'after',
  'under',
  'over',
  'check',
  'verify',
  'step',
  'steps',
  'run',
  'using',
  'use',
  'review',
  'qualified',
  'engineer',
  'observed',
  'suspected',
  'causes',
  'facts',
]);

const CITATION_REF_RE = /\[(S\d+)\]/gi;

function round3(value: number): number {
  return Math.round(value * 1000) / 1000;
}

function round2(value: number): number {
  return Math.round(value * 100) / 100;
}

function normalizeUrl(url: string): string {
  return url.trim().toLowerCase().replace(/#.*$/, '').replace(/\/+$/, '');
}

function tokenizeGroundedTerms(text: string): string[] {
  const withoutCitations = text.replace(CITATION_REF_RE, ' ');
  const tokens = withoutCitations
    .toLowerCase()
    .split(/[^a-z0-9_.-]+/)
    .map((t) => t.replace(/^[.-]+|[.-]+$/g, ''))
    .filter((t) => {
      if (!t) return false;
      if (STOPWORDS.has(t)) return false;
      if (/^0x[0-9a-f]+$/i.test(t) || /^\d{2,}$/.test(t)) return true;
      return t.length >= 3;
    });

  return Array.from(new Set(tokens));
}

/**
 * Splits a Markdown answer (excluding fenced code delimiters and trailing ## Sources)
 * into atomic claims or list items for claim-by-claim citation verification.
 */
export function extractClaimsFromAnswer(sanitizedAnswer: string): string[] {
  const trimmed = sanitizedAnswer.trim();
  if (!trimmed) {
    return [];
  }

  // Drop the trailing ## Sources section since it lists titles/URLs rather than claims
  const sourcesSplit = trimmed.split(/^##\s+Sources\b/im);
  const mainBody = sourcesSplit[0] ?? trimmed;

  // Replace fenced code blocks with empty lines so shell snippets tied to an instruction
  // step are not counted as uncited standalone prose claims.
  const withoutCodeFences = mainBody.replace(/```[\s\S]*?```/g, '\n');

  const rawLines = withoutCodeFences.split(/\r?\n/);
  const claims: string[] = [];

  for (const rawLine of rawLines) {
    const line = rawLine.trim();
    if (!line) continue;
    // Skip markdown headings and horizontal rules
    if (/^#{1,6}\s+/.test(line) || /^---+$/.test(line)) continue;
    // Skip pure markdown table separator rows
    if (/^\|[\s:-]+\|$/.test(line)) continue;

    // Strip leading list bullet or numbered marker
    const stripped = line
      .replace(/^[-*+]\s+/, '')
      .replace(/^\d+[.)]\s+/, '')
      .replace(/^\*\*(Observed facts|Suspected causes)\*\*\s*:\s*/i, '')
      .trim();

    if (!stripped) continue;

    // Split multi-sentence paragraphs while preserving individual list items intact if single sentence
    const parts = stripped
      .split(/(?<=[.!?])\s+(?=[A-Z0-9`*("])/)
      .map((p) => p.trim())
      .filter(Boolean);

    for (const part of parts) {
      const alphaWords = part.replace(CITATION_REF_RE, '').match(/[a-zA-Z0-9]+/g) ?? [];
      if (alphaWords.length >= 4) {
        claims.push(part);
      }
    }
  }

  return claims;
}

/**
 * Checks claim-by-claim whether every substantive statement in a RAG response carries
 * a valid `[S#]` citation whose source chunk content supports the claim terms.
 */
export function evaluateClaimCitationSupport(params: {
  sanitizedAnswer: string;
  sources: readonly SourceBinding[];
  status: AnswerStatus | 'error';
  mode: EvalMode;
}): ClaimSupportReport {
  if (params.mode === 'llm_only') {
    return {
      totalClaims: 0,
      supportedClaims: 0,
      citationSupportRate: null,
      unsupportedClaims: [],
    };
  }

  if (params.status === 'insufficient_evidence' || params.status === 'needs_more_info') {
    return {
      totalClaims: 0,
      supportedClaims: 0,
      citationSupportRate: null,
      unsupportedClaims: [],
    };
  }

  if (params.status === 'error') {
    return {
      totalClaims: 0,
      supportedClaims: 0,
      citationSupportRate: 0,
      unsupportedClaims: ['Generation failed with error'],
    };
  }

  const claims = extractClaimsFromAnswer(params.sanitizedAnswer);
  if (claims.length === 0) {
    return {
      totalClaims: 0,
      supportedClaims: 0,
      citationSupportRate: params.sources.length > 0 ? 0 : null,
      unsupportedClaims: [],
    };
  }

  const sourceMap = new Map<string, string>();
  for (const src of params.sources) {
    sourceMap.set(
      src.label.toUpperCase(),
      `${src.documentTitle}\n${src.headingPath}\n${src.content}`.toLowerCase()
    );
  }

  let supportedClaims = 0;
  const unsupportedClaims: string[] = [];

  for (const claim of claims) {
    const labels: string[] = [];
    for (const match of claim.matchAll(CITATION_REF_RE)) {
      const lbl = (match[1] ?? '').toUpperCase();
      if (lbl && sourceMap.has(lbl)) {
        labels.push(lbl);
      }
    }

    if (labels.length === 0) {
      unsupportedClaims.push(claim);
      continue;
    }

    const combinedCitedText = labels.map((l) => sourceMap.get(l) ?? '').join('\n');
    const claimTerms = tokenizeGroundedTerms(claim);
    if (claimTerms.length === 0) {
      supportedClaims += 1;
      continue;
    }

    let matched = 0;
    for (const term of claimTerms) {
      if (combinedCitedText.includes(term)) {
        matched += 1;
      }
    }

    const overlapRatio = matched / claimTerms.length;
    if (matched >= 1 && (overlapRatio >= 0.18 || matched >= 2)) {
      supportedClaims += 1;
    } else {
      unsupportedClaims.push(claim);
    }
  }

  return {
    totalClaims: claims.length,
    supportedClaims,
    citationSupportRate: round3(supportedClaims / claims.length),
    unsupportedClaims,
  };
}

/**
 * Computes Hit@k and Reciprocal Rank against an expected document URL, ID, or title hint.
 */
export function evaluateRetrievalAgainstExpected(params: {
  expectedSource: string | null | undefined;
  isUnsupported: boolean;
  chunks: readonly RetrievedChunk[];
}): { hitAtK: boolean | null; mrr: number | null } {
  if (params.isUnsupported) {
    return { hitAtK: null, mrr: null };
  }
  const expected = params.expectedSource?.trim();
  if (!expected) {
    const hasChunks = params.chunks.length > 0;
    return { hitAtK: hasChunks, mrr: hasChunks ? 1 : 0 };
  }

  const expectedNormUrl = normalizeUrl(expected);
  const expectedLower = expected.toLowerCase();

  for (let i = 0; i < params.chunks.length; i += 1) {
    const chunk = params.chunks[i]!;
    const chunkUrl = chunk.sourceUrl ? normalizeUrl(chunk.sourceUrl) : '';
    const chunkTitleLower = chunk.documentTitle.toLowerCase();

    const matchesUrl =
      Boolean(chunkUrl) &&
      (chunkUrl === expectedNormUrl ||
        chunkUrl.includes(expectedNormUrl) ||
        expectedNormUrl.includes(chunkUrl));
    const matchesId = chunk.documentId.toLowerCase() === expectedLower;
    const matchesTitle =
      Boolean(chunkTitleLower) &&
      (chunkTitleLower.includes(expectedLower) || expectedLower.includes(chunkTitleLower));

    if (matchesUrl || matchesId || matchesTitle) {
      const rank = i + 1;
      return { hitAtK: true, mrr: round3(1 / rank) };
    }
  }

  return { hitAtK: false, mrr: 0 };
}

export function evaluateRefusalCorrectness(params: {
  isUnsupported: boolean;
  status: AnswerStatus | 'error';
}): boolean {
  if (params.isUnsupported) {
    return params.status === 'insufficient_evidence';
  }
  return params.status === 'answered';
}

export function inferFailureLabel(params: {
  isUnsupported: boolean;
  mode: EvalMode;
  status: AnswerStatus | 'error';
  hitAtK: boolean | null;
  citationSupportRate: number | null;
  refusalCorrect: boolean;
  hasOutdatedWarning?: boolean;
}): EvalFailureLabel | null {
  if (params.status === 'error') {
    // Provider and transport failures already contribute to errorCount.
    // There is no completed answer to classify as a reasoning failure.
    return null;
  }
  if (params.isUnsupported) {
    return params.refusalCorrect ? null : 'unsupported_inference';
  }
  if (params.status === 'needs_more_info') {
    return 'ambiguous_query';
  }
  if (params.status === 'insufficient_evidence') {
    return params.mode !== 'llm_only' && params.hitAtK === false
      ? 'missing_source'
      : 'irrelevant_retrieval';
  }
  if (params.mode !== 'llm_only' && params.hitAtK === false) {
    return params.hasOutdatedWarning ? 'outdated_document' : 'irrelevant_retrieval';
  }
  if (
    params.mode !== 'llm_only' &&
    params.citationSupportRate !== null &&
    params.citationSupportRate < 0.5
  ) {
    return 'unsupported_inference';
  }
  if (params.hasOutdatedWarning) {
    return 'outdated_document';
  }
  return null;
}

/**
 * Computes exact empirical quantile (linear interpolation over sorted numeric array).
 */
export function computePercentile(values: readonly number[], percentile: number): number | null {
  if (values.length === 0) {
    return null;
  }
  const sorted = [...values].sort((a, b) => a - b);
  if (sorted.length === 1) {
    return Math.round(sorted[0]!);
  }
  const idx = Math.max(0, Math.min(1, percentile)) * (sorted.length - 1);
  const lower = Math.floor(idx);
  const upper = Math.ceil(idx);
  if (lower === upper) {
    return Math.round(sorted[lower]!);
  }
  const frac = idx - lower;
  const val = sorted[lower]! * (1 - frac) + sorted[upper]! * frac;
  return Math.round(val);
}

/**
 * Aggregates real per-question results and strictly separates human vs. AI-judge scores.
 */
export function summarizeEvalRun(results: readonly EvalResultRecord[]): EvalRunSummary {
  const failureBreakdown: Record<EvalFailureLabel, number> = {
    missing_source: 0,
    irrelevant_retrieval: 0,
    ambiguous_query: 0,
    outdated_document: 0,
    unsupported_inference: 0,
    unclear_instructions: 0,
  };

  let supportableQuestions = 0;
  let unsupportedQuestions = 0;
  let errorCount = 0;

  let hitEligible = 0;
  let hitAtKCount = 0;
  let mrrSum = 0;
  let mrrCount = 0;

  let citationSum = 0;
  let citationCount = 0;

  let refusalTotal = 0;
  let refusalCorrectCount = 0;

  const latencies: number[] = [];

  let humanReviewCount = 0;
  let humanScoredResults = 0;
  let humanCorrectnessSum = 0;
  let humanClaritySum = 0;

  let aiScoreCount = 0;
  let aiScoredResults = 0;
  let aiCorrectnessSum = 0;
  let aiClaritySum = 0;

  for (const row of results) {
    const qMeta = Array.isArray(row.eval_questions) ? row.eval_questions[0] : row.eval_questions;
    const isUnsupported = Boolean(qMeta?.is_unsupported);

    if (isUnsupported) {
      unsupportedQuestions += 1;
    } else {
      supportableQuestions += 1;
    }

    if (row.status === 'error') {
      errorCount += 1;
    }

    if (typeof row.latency_ms === 'number' && Number.isFinite(row.latency_ms)) {
      latencies.push(row.latency_ms);
    }

    if (row.hit_at_k !== null && row.hit_at_k !== undefined) {
      hitEligible += 1;
      if (row.hit_at_k) {
        hitAtKCount += 1;
      }
    }

    if (typeof row.mrr === 'number' && Number.isFinite(row.mrr)) {
      mrrSum += row.mrr;
      mrrCount += 1;
    }

    if (
      typeof row.citation_support_rate === 'number' &&
      Number.isFinite(row.citation_support_rate)
    ) {
      citationSum += row.citation_support_rate;
      citationCount += 1;
    }

    if (isUnsupported || row.refusal_correct !== null) {
      // Track correct refusal rate strictly on deliberately unsupported prompts when present;
      // fall back to overall refusal_correct items if no unsupported flags are attached.
      if (isUnsupported) {
        refusalTotal += 1;
        if (row.refusal_correct === true) {
          refusalCorrectCount += 1;
        }
      }
    }

    if (row.failure_label && row.failure_label in failureBreakdown) {
      failureBreakdown[row.failure_label] += 1;
    }

    const scores = Array.isArray(row.eval_scores) ? row.eval_scores : [];
    const humans = scores.filter((s) => !s.is_ai_judge);
    const aiJudges = scores.filter((s) => s.is_ai_judge);

    if (humans.length > 0) {
      humanScoredResults += 1;
      humanReviewCount += humans.length;
      for (const s of humans) {
        humanCorrectnessSum += s.correctness;
        humanClaritySum += s.clarity;
      }
    }

    if (aiJudges.length > 0) {
      aiScoredResults += 1;
      aiScoreCount += aiJudges.length;
      for (const s of aiJudges) {
        aiCorrectnessSum += s.correctness;
        aiClaritySum += s.clarity;
      }
    }
  }

  return {
    totalQuestions: results.length,
    supportableQuestions,
    unsupportedQuestions,
    errorCount,
    hitAtKCount,
    hitRateAtK: hitEligible > 0 ? round3(hitAtKCount / hitEligible) : null,
    mrr: mrrCount > 0 ? round3(mrrSum / mrrCount) : null,
    meanCitationSupportRate: citationCount > 0 ? round3(citationSum / citationCount) : null,
    refusalTotal,
    refusalCorrectCount,
    correctRefusalRate: refusalTotal > 0 ? round3(refusalCorrectCount / refusalTotal) : null,
    medianLatencyMs: computePercentile(latencies, 0.5),
    p95LatencyMs: computePercentile(latencies, 0.95),
    humanScores: {
      reviewCount: humanReviewCount,
      scoredResultsCount: humanScoredResults,
      avgCorrectness: humanReviewCount > 0 ? round2(humanCorrectnessSum / humanReviewCount) : null,
      avgClarity: humanReviewCount > 0 ? round2(humanClaritySum / humanReviewCount) : null,
    },
    aiJudgeScores: {
      scoreCount: aiScoreCount,
      scoredResultsCount: aiScoredResults,
      avgCorrectness: aiScoreCount > 0 ? round2(aiCorrectnessSum / aiScoreCount) : null,
      avgClarity: aiScoreCount > 0 ? round2(aiClaritySum / aiScoreCount) : null,
    },
    failureBreakdown,
  };
}
