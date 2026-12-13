import { mkdirSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import type { SupabaseClient } from '@supabase/supabase-js';
import type { AppEnv } from '../config/env.js';
import { chunkMarkdown } from '../ingestion/chunker.js';
import type { EmbeddingProvider } from '../rag/embeddings.js';
import type { AnswerProvider } from '../rag/llm.js';
import { postprocessRetrievedChunks } from '../rag/postprocess.js';
import { analyzeQuery } from '../rag/queryAnalyzer.js';
import { type LocalIndexedChunk, rankLocalCorpus, type RetrieveInput } from '../rag/retriever.js';
import type { RetrieverLike } from '../services/groundedChat.js';
import { mapSupabaseError } from '../utils/errors.js';
import {
  buildRunResultsCsv,
  buildRunsSummaryCsv,
  type CsvExportResultRow,
  type CsvExportRunRow,
} from './export.js';
import type { EvalMode, EvalResultRecord, EvalRunSummary } from './metrics.js';
import { type EvalQuestionRow, evaluateQuestionSet, type ExecutedEvalRunOutput } from './runner.js';

export interface CorpusSourceDocument {
  id: string;
  title: string;
  sourceUrl: string | null;
  product: string;
  version: string;
  docType: string;
  markdown: string;
  retrievedAt: string;
}

export interface EvalSuiteRunArtifact {
  run: CsvExportRunRow;
  summary: EvalRunSummary;
  results: Array<{
    questionId: string;
    category: string;
    product: string;
    version: string;
    questionText: string;
    isUnsupported: boolean;
    split: string;
    answer: string;
    status: string;
    latencyMs: number;
    hitAtK: boolean | null;
    mrr: number | null;
    citationSupportRate: number | null;
    refusalCorrect: boolean;
    failureLabel: string | null;
    verifiedCitationCount: number;
    totalClaims: number;
    supportedClaims: number;
  }>;
}

export interface ChunkTuningPreset {
  mode: 'semantic' | 'hybrid';
  targetTokens: number;
  overlapTokens: number;
}

export interface SuiteQuestionSeed {
  id?: string;
  category: 'setup' | 'troubleshooting' | 'error_message' | 'unsupported';
  product: string;
  version: string;
  symptom: string;
  questionText: string;
  expectedChecks: string;
  expectedSource: string | null;
  isUnsupported: boolean;
  split: 'test' | 'tuning';
}

export function createIsolatedChunkRetriever(params: {
  docs: readonly CorpusSourceDocument[];
  targetTokens: number;
  overlapTokens: number;
  embedder: EmbeddingProvider;
  env: Pick<AppEnv, 'RETRIEVAL_TOP_K'>;
}): {
  prepare: () => Promise<{ chunkCount: number }>;
  retriever: RetrieverLike;
} {
  let preparedCorpus: LocalIndexedChunk[] | null = null;

  return {
    async prepare() {
      const pending: Array<{
        chunkId: string;
        doc: CorpusSourceDocument;
        position: number;
        headingPath: string;
        content: string;
        tokenCount: number;
        embedInput: string;
      }> = [];

      for (const doc of params.docs) {
        const chunks = chunkMarkdown(doc.markdown, {
          targetTokens: params.targetTokens,
          overlapTokens: params.overlapTokens,
          maxTokens: Math.round(params.targetTokens * 1.45),
        });
        for (const c of chunks) {
          pending.push({
            chunkId: `${doc.id}#${c.position}`,
            doc,
            position: c.position,
            headingPath: c.headingPath,
            content: c.content,
            tokenCount: c.tokenCount,
            embedInput: `${doc.title}\n${c.headingPath}\n${c.content}`,
          });
        }
      }

      const embeddings = await params.embedder.embedBatch(
        pending.map((p) => ({
          text: p.embedInput,
          task: 'document',
          title: p.doc.title,
        })),
        { concurrency: 4 }
      );

      preparedCorpus = pending.map((item, idx) => ({
        chunkId: item.chunkId,
        documentId: item.doc.id,
        documentTitle: item.doc.title,
        sourceUrl: item.doc.sourceUrl,
        product: item.doc.product,
        version: item.doc.version,
        docType: item.doc.docType,
        retrievedAt: item.doc.retrievedAt,
        position: item.position,
        headingPath: item.headingPath,
        content: item.content,
        tokenCount: item.tokenCount,
        embedding: embeddings[idx] ?? [],
      }));

      return { chunkCount: preparedCorpus.length };
    },

    retriever: {
      async retrieve(input: RetrieveInput) {
        if (!preparedCorpus) {
          throw new Error('Isolated chunk retriever must call prepare() before retrieve()');
        }
        const mode = input.mode ?? 'hybrid';
        const topK = input.topK ?? params.env.RETRIEVAL_TOP_K;
        const signals = analyzeQuery(input.query, {
          ...(input.productFilter !== undefined ? { product: input.productFilter } : {}),
          ...(input.versionFilter !== undefined ? { version: input.versionFilter } : {}),
        });

        let queryEmbedding: number[] | null = null;
        if (mode !== 'keyword') {
          queryEmbedding = await params.embedder.embedOne(
            { text: signals.normalizedQuery, task: 'query' },
            input.signal
          );
        }

        const candidates = rankLocalCorpus({
          corpus: preparedCorpus,
          queryText: signals.normalizedQuery,
          queryEmbedding,
          mode,
          ...(input.productFilter !== undefined ? { productFilter: input.productFilter } : {}),
          ...(input.versionFilter !== undefined ? { versionFilter: input.versionFilter } : {}),
          matchCount: Math.max(topK * 3, 24),
        });

        const processed = postprocessRetrievedChunks(candidates, {
          topK,
          requestedProduct: input.productFilter ?? signals.detectedProduct,
          requestedVersion: input.versionFilter ?? signals.detectedVersion,
        });

        return {
          ...processed,
          mode,
          signals,
          candidateCount: candidates.length,
        };
      },
    },
  };
}

export async function syncQuestionsToDatabase(
  adminClient: SupabaseClient,
  seeds: readonly SuiteQuestionSeed[]
): Promise<EvalQuestionRow[]> {
  const { data: existingData, error: existingErr } = await adminClient
    .from('eval_questions')
    .select(
      'id, category, product, version, symptom, question_text, expected_checks, expected_source, is_unsupported, split'
    );

  if (existingErr) {
    throw mapSupabaseError(existingErr);
  }

  const existing = (existingData ?? []) as EvalQuestionRow[];
  const byKey = new Map<string, EvalQuestionRow>();
  for (const row of existing) {
    byKey.set(`${row.split}::${row.question_text.trim().toLowerCase()}`, row);
  }

  const missing = seeds.filter(
    (s) => !byKey.has(`${s.split}::${s.questionText.trim().toLowerCase()}`)
  );

  if (missing.length > 0) {
    const insertRows = missing.map((q) => ({
      category: q.category,
      product: q.product,
      version: q.version,
      symptom: q.symptom,
      question_text: q.questionText,
      expected_checks: q.expectedChecks,
      expected_source: q.expectedSource,
      is_unsupported: q.isUnsupported,
      split: q.split,
    }));

    const { data: insertedData, error: insertErr } = await adminClient
      .from('eval_questions')
      .insert(insertRows)
      .select(
        'id, category, product, version, symptom, question_text, expected_checks, expected_source, is_unsupported, split'
      );

    if (insertErr) {
      throw mapSupabaseError(insertErr);
    }

    for (const row of (insertedData ?? []) as EvalQuestionRow[]) {
      byKey.set(`${row.split}::${row.question_text.trim().toLowerCase()}`, row);
    }
  }

  return seeds
    .map((s) => byKey.get(`${s.split}::${s.questionText.trim().toLowerCase()}`))
    .filter((r): r is EvalQuestionRow => r !== undefined);
}

export async function persistSuiteRun(params: {
  adminClient: SupabaseClient;
  name: string;
  mode: EvalMode;
  chatModel: string;
  embedModel: string | null;
  settingsJson: Record<string, unknown>;
  output: ExecutedEvalRunOutput;
}): Promise<CsvExportRunRow> {
  const nowIso = new Date().toISOString();
  const { data: runRow, error: runErr } = await params.adminClient
    .from('eval_runs')
    .insert({
      name: params.name,
      mode: params.mode,
      chat_model: params.chatModel,
      embed_model: params.embedModel,
      settings_json: params.settingsJson,
      status: params.output.results.length > 0 ? 'completed' : 'failed',
      completed_at: nowIso,
    })
    .select(
      'id, name, mode, chat_model, embed_model, settings_json, status, created_at, completed_at'
    )
    .single();

  if (runErr || !runRow) {
    throw mapSupabaseError(runErr ?? { message: 'Failed to record evaluation run' });
  }

  const createdRun = runRow as CsvExportRunRow;
  if (params.output.results.length > 0) {
    const resultRows = params.output.results.map((r) => ({
      run_id: createdRun.id,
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

    const { error: resErr } = await params.adminClient
      .from('eval_results')
      .upsert(resultRows, { onConflict: 'run_id,question_id' });

    if (resErr) {
      throw mapSupabaseError(resErr);
    }
  }

  return createdRun;
}

export function toSuiteArtifact(params: {
  run: CsvExportRunRow;
  output: ExecutedEvalRunOutput;
}): EvalSuiteRunArtifact {
  return {
    run: params.run,
    summary: params.output.summary,
    results: params.output.results.map((r) => ({
      questionId: r.questionId,
      category: r.category,
      product: r.product,
      version: r.version,
      questionText: r.questionText,
      isUnsupported: r.isUnsupported,
      split: r.split,
      answer: r.answer,
      status: r.status,
      latencyMs: r.latencyMs,
      hitAtK: r.hitAtK,
      mrr: r.mrr,
      citationSupportRate: r.citationSupportRate,
      refusalCorrect: r.refusalCorrect,
      failureLabel: r.failureLabel,
      verifiedCitationCount: r.verifiedCitationCount,
      totalClaims: r.totalClaims,
      supportedClaims: r.supportedClaims,
    })),
  };
}

export function exportEvaluationTables(params: {
  outDir: string;
  tag: string;
  artifacts: readonly EvalSuiteRunArtifact[];
}): {
  summaryCsvPath: string;
  perQuestionCsvPath: string;
  jsonPath: string;
} {
  const exportedResultsDir = resolve(params.outDir, 'exported_results');
  const runsDir = resolve(params.outDir, 'runs');
  mkdirSync(exportedResultsDir, { recursive: true });
  mkdirSync(runsDir, { recursive: true });

  const summaryCsv = buildRunsSummaryCsv(
    params.artifacts.map((a) => ({ run: a.run, summary: a.summary }))
  );

  // Build combined per-question CSV across all runs in the suite
  const perQuestionCsvParts: string[] = [];
  for (let i = 0; i < params.artifacts.length; i += 1) {
    const artifact = params.artifacts[i]!;
    const rows: CsvExportResultRow[] = artifact.results.map((r, idx) => ({
      id: `${artifact.run.id}-r-${idx + 1}`,
      run_id: artifact.run.id,
      question_id: r.questionId,
      status: r.status as EvalResultRecord['status'],
      latency_ms: r.latencyMs,
      hit_at_k: r.hitAtK,
      mrr: r.mrr,
      citation_support_rate: r.citationSupportRate,
      refusal_correct: r.refusalCorrect,
      failure_label: r.failureLabel as EvalResultRecord['failure_label'],
      eval_questions: {
        category: r.category,
        product: r.product,
        version: r.version,
        question_text: r.questionText,
        is_unsupported: r.isUnsupported,
        split: r.split,
      },
      eval_scores: [],
    }));
    const csv = buildRunResultsCsv(artifact.run, rows);
    const lines = csv.split('\r\n');
    if (i === 0) {
      perQuestionCsvParts.push(...lines);
    } else if (lines.length > 1) {
      perQuestionCsvParts.push(...lines.slice(1));
    }
  }

  const safeTag = params.tag.replace(/[^a-zA-Z0-9_-]/g, '-');
  const summaryCsvPath = join(exportedResultsDir, `comparison_summary_${safeTag}.csv`);
  const perQuestionCsvPath = join(exportedResultsDir, `per_question_${safeTag}.csv`);
  const jsonPath = join(runsDir, `eval_suite_${safeTag}.json`);

  writeFileSync(summaryCsvPath, summaryCsv, 'utf8');
  writeFileSync(perQuestionCsvPath, perQuestionCsvParts.join('\r\n'), 'utf8');
  writeFileSync(
    jsonPath,
    JSON.stringify(
      {
        generatedAt: new Date().toISOString(),
        runCount: params.artifacts.length,
        runs: params.artifacts,
      },
      null,
      2
    ),
    'utf8'
  );

  return { summaryCsvPath, perQuestionCsvPath, jsonPath };
}

export async function runTestAndTuningEvaluation(params: {
  env: Pick<
    AppEnv,
    'RETRIEVAL_TOP_K' | 'MIN_EVIDENCE_SCORE' | 'GEMINI_CHAT_MODEL' | 'GEMINI_EMBED_MODEL'
  >;
  testQuestions: readonly EvalQuestionRow[];
  tuningQuestions: readonly EvalQuestionRow[];
  testModes: readonly EvalMode[];
  tuningPresets: readonly ChunkTuningPreset[];
  retriever: RetrieverLike;
  answerProvider: AnswerProvider;
  embedder: EmbeddingProvider;
  corpusDocs: readonly CorpusSourceDocument[];
  adminClient?: SupabaseClient;
  tag?: string;
  outDir?: string;
  delayBetweenMs?: number;
}): Promise<{
  artifacts: EvalSuiteRunArtifact[];
  files?: { summaryCsvPath: string; perQuestionCsvPath: string; jsonPath: string };
}> {
  const artifacts: EvalSuiteRunArtifact[] = [];
  const runDate = new Date().toISOString();
  const tag = params.tag ?? runDate.slice(0, 19).replace(/[:T]/g, '-');

  // 1. Compare modes on the held-out 30-question test split (keyword, llm_only, hybrid RAG)
  for (const mode of params.testModes) {
    const settingsJson = {
      split: 'test',
      topK: params.env.RETRIEVAL_TOP_K,
      minEvidenceScore: params.env.MIN_EVIDENCE_SCORE,
    };
    const embedModel =
      mode === 'keyword' || mode === 'llm_only' ? null : params.env.GEMINI_EMBED_MODEL;
    const output = await evaluateQuestionSet({
      env: params.env,
      mode,
      questions: params.testQuestions,
      answerProvider: params.answerProvider,
      embedModel,
      ...(mode === 'llm_only' ? {} : { retriever: params.retriever }),
      ...(params.delayBetweenMs !== undefined ? { delayBetweenMs: params.delayBetweenMs } : {}),
    });

    const runName = `test-${mode}-${tag}`;
    const runRow: CsvExportRunRow = params.adminClient
      ? await persistSuiteRun({
          adminClient: params.adminClient,
          name: runName,
          mode,
          chatModel: output.chatModel,
          embedModel,
          settingsJson,
          output,
        })
      : {
          id: runName,
          name: runName,
          mode,
          chat_model: output.chatModel,
          embed_model: embedModel,
          settings_json: settingsJson,
          status: output.results.length > 0 ? 'completed' : 'failed',
          created_at: runDate,
          completed_at: new Date().toISOString(),
        };

    artifacts.push(toSuiteArtifact({ run: runRow, output }));
  }

  // 2. Compare semantic vs hybrid and chunk sizes on the separate tuning split
  if (params.tuningQuestions.length > 0 && params.tuningPresets.length > 0) {
    const preparedByChunkKey = new Map<string, ReturnType<typeof createIsolatedChunkRetriever>>();

    for (const preset of params.tuningPresets) {
      const chunkKey = `${preset.targetTokens}x${preset.overlapTokens}`;
      let isolated = preparedByChunkKey.get(chunkKey);
      if (!isolated) {
        isolated = createIsolatedChunkRetriever({
          docs: params.corpusDocs,
          targetTokens: preset.targetTokens,
          overlapTokens: preset.overlapTokens,
          embedder: params.embedder,
          env: params.env,
        });
        await isolated.prepare();
        preparedByChunkKey.set(chunkKey, isolated);
      }

      const settingsJson = {
        split: 'tuning',
        chunkSize: preset.targetTokens,
        overlapTokens: preset.overlapTokens,
        topK: params.env.RETRIEVAL_TOP_K,
        minEvidenceScore: params.env.MIN_EVIDENCE_SCORE,
      };
      const embedModel = params.env.GEMINI_EMBED_MODEL;
      const output = await evaluateQuestionSet({
        env: params.env,
        mode: preset.mode,
        questions: params.tuningQuestions,
        answerProvider: params.answerProvider,
        embedModel,
        retriever: isolated.retriever,
        ...(params.delayBetweenMs !== undefined ? { delayBetweenMs: params.delayBetweenMs } : {}),
      });

      const runName = `tuning-${preset.mode}-c${preset.targetTokens}-${tag}`;
      const runRow: CsvExportRunRow = params.adminClient
        ? await persistSuiteRun({
            adminClient: params.adminClient,
            name: runName,
            mode: preset.mode,
            chatModel: output.chatModel,
            embedModel,
            settingsJson,
            output,
          })
        : {
            id: runName,
            name: runName,
            mode: preset.mode,
            chat_model: output.chatModel,
            embed_model: embedModel,
            settings_json: settingsJson,
            status: output.results.length > 0 ? 'completed' : 'failed',
            created_at: runDate,
            completed_at: new Date().toISOString(),
          };

      artifacts.push(toSuiteArtifact({ run: runRow, output }));
    }
  }

  if (params.outDir) {
    const files = exportEvaluationTables({
      outDir: params.outDir,
      tag,
      artifacts,
    });
    return { artifacts, files };
  }

  return { artifacts };
}
