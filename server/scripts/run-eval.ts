import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { loadEnv } from '../src/config/env.js';
import type { EvalMode } from '../src/evaluation/metrics.js';
import type { EvalQuestionRow } from '../src/evaluation/runner.js';
import {
  type ChunkTuningPreset,
  type CorpusSourceDocument,
  runTestAndTuningEvaluation,
  type SuiteQuestionSeed,
  syncQuestionsToDatabase,
} from '../src/evaluation/suite.js';
import { extractDocumentFromBuffer, fetchOfficialDocFromUrl } from '../src/ingestion/extractors.js';
import { GeminiEmbeddingProvider } from '../src/rag/embeddings.js';
import { GeminiAnswerProvider } from '../src/rag/llm.js';
import { Retriever } from '../src/rag/retriever.js';
import { createSupabaseClientFactory } from '../src/services/supabase.js';

interface ManifestDoc {
  id: string;
  title: string;
  product: string;
  version: string;
  docType: string;
  sourceUrl: string;
}

function getArgValue(args: readonly string[], flag: string): string | undefined {
  const idx = args.indexOf(flag);
  if (idx >= 0 && idx + 1 < args.length) {
    return args[idx + 1];
  }
  const prefixed = args.find((a) => a.startsWith(`${flag}=`));
  return prefixed ? prefixed.slice(flag.length + 1) : undefined;
}

function parseTestModes(raw: string | undefined): EvalMode[] {
  if (!raw) {
    return ['keyword', 'llm_only', 'hybrid'];
  }
  const valid = new Set<EvalMode>(['keyword', 'semantic', 'hybrid', 'llm_only']);
  const parsed = raw
    .split(',')
    .map((s) => s.trim() as EvalMode)
    .filter((m) => valid.has(m));
  return parsed.length > 0 ? parsed : ['keyword', 'llm_only', 'hybrid'];
}

function buildTuningPresets(rawChunkSizes: string | undefined): ChunkTuningPreset[] {
  const sizes = (rawChunkSizes ?? '250,450,750')
    .split(',')
    .map((n) => Number.parseInt(n.trim(), 10))
    .filter((n) => Number.isFinite(n) && n >= 100 && n <= 1500);
  const chunkSizes = sizes.length > 0 ? sizes : [250, 450, 750];

  // Compare semantic vs hybrid at default chunk size (middle value) + hybrid across chunk sizes
  const defaultSize = chunkSizes[Math.floor(chunkSizes.length / 2)] ?? 450;
  const presets: ChunkTuningPreset[] = [
    {
      mode: 'semantic',
      targetTokens: defaultSize,
      overlapTokens: Math.round(defaultSize * 0.15),
    },
  ];
  for (const size of chunkSizes) {
    presets.push({
      mode: 'hybrid',
      targetTokens: size,
      overlapTokens: Math.round(size * 0.15),
    });
  }
  return presets;
}

async function main(): Promise<void> {
  const args = process.argv.slice(2);
  const suiteArg = getArgValue(args, '--suite') ?? 'all';
  const modesArg = getArgValue(args, '--modes');
  const chunkSizesArg = getArgValue(args, '--chunk-sizes');
  const outDirArg = getArgValue(args, '--out-dir') ?? resolve(import.meta.dirname, '../../eval');
  const delayMs = Number.parseInt(getArgValue(args, '--delay-ms') ?? '150', 10);
  const skipDb = args.includes('--skip-db');

  const localEnvPath = resolve(process.cwd(), '.env');
  if (existsSync(localEnvPath) && typeof process.loadEnvFile === 'function') {
    process.loadEnvFile(localEnvPath);
  }

  const env = loadEnv();
  if (
    env.GEMINI_API_KEY.startsWith('replace-with') ||
    env.SUPABASE_URL.includes('your-project') ||
    env.SUPABASE_SECRET_KEY.startsWith('replace-with')
  ) {
    throw new Error(
      'Cannot execute live thesis evaluation with placeholder credentials in server/.env. Configure real SUPABASE_URL, SUPABASE_SECRET_KEY, and GEMINI_API_KEY first.'
    );
  }

  const benchmarkPath = resolve(import.meta.dirname, '../../eval/questions/benchmark_30.json');
  const tuningPath = resolve(import.meta.dirname, '../../eval/questions/tuning_questions.json');
  const manifestPath = resolve(import.meta.dirname, '../../eval/corpus_manifest.json');

  const testSeeds = (
    JSON.parse(readFileSync(benchmarkPath, 'utf8')) as { questions: SuiteQuestionSeed[] }
  ).questions;
  const tuningSeeds = (
    JSON.parse(readFileSync(tuningPath, 'utf8')) as { questions: SuiteQuestionSeed[] }
  ).questions;

  const factory = createSupabaseClientFactory(env);
  const adminClient = factory.createAdminClient();

  const includeTest = suiteArg === 'test' || suiteArg === 'all';
  const includeTuning = suiteArg === 'tuning' || suiteArg === 'all';

  let testQuestions: EvalQuestionRow[] = [];
  let tuningQuestions: EvalQuestionRow[] = [];

  if (!skipDb) {
    if (includeTest) {
      testQuestions = await syncQuestionsToDatabase(adminClient, testSeeds);
    }
    if (includeTuning) {
      tuningQuestions = await syncQuestionsToDatabase(adminClient, tuningSeeds);
    }
  } else {
    const toRow = (s: SuiteQuestionSeed, idx: number): EvalQuestionRow => ({
      id: s.id ?? `local-${idx + 1}`,
      category: s.category,
      product: s.product,
      version: s.version,
      symptom: s.symptom,
      question_text: s.questionText,
      expected_checks: s.expectedChecks,
      expected_source: s.expectedSource,
      is_unsupported: s.isUnsupported,
      split: s.split,
    });
    if (includeTest) testQuestions = testSeeds.map(toRow);
    if (includeTuning) tuningQuestions = tuningSeeds.map(toRow);
  }

  const embedder = new GeminiEmbeddingProvider(env);
  const answerProvider = new GeminiAnswerProvider(env);
  const retriever = new Retriever({ env, client: adminClient, embedder });

  // Fetch curated official documents when tuning chunk sizes & semantic vs hybrid
  const corpusDocs: CorpusSourceDocument[] = [];
  if (includeTuning) {
    const manifest = JSON.parse(readFileSync(manifestPath, 'utf8')) as {
      documents: ManifestDoc[];
    };
    const nowIso = new Date().toISOString();
    for (const doc of manifest.documents) {
      const fetched = await fetchOfficialDocFromUrl({
        sourceUrl: doc.sourceUrl,
        maxUploadMb: env.MAX_UPLOAD_MB,
      });
      const extracted = await extractDocumentFromBuffer({
        filename: fetched.filename,
        mimeType: fetched.mimeType,
        buffer: fetched.buffer,
        maxUploadMb: env.MAX_UPLOAD_MB,
        titleOverride: doc.title,
      });
      corpusDocs.push({
        id: doc.id,
        title: extracted.title,
        sourceUrl: doc.sourceUrl,
        product: doc.product,
        version: doc.version,
        docType: extracted.docType,
        markdown: extracted.markdown,
        retrievedAt: nowIso,
      });
    }
  }

  const result = await runTestAndTuningEvaluation({
    env,
    testQuestions: includeTest ? testQuestions : [],
    tuningQuestions: includeTuning ? tuningQuestions : [],
    testModes: includeTest ? parseTestModes(modesArg) : [],
    tuningPresets: includeTuning ? buildTuningPresets(chunkSizesArg) : [],
    retriever,
    answerProvider,
    embedder,
    corpusDocs,
    ...(skipDb ? {} : { adminClient }),
    outDir: outDirArg,
    delayBetweenMs: Number.isFinite(delayMs) ? delayMs : 150,
  });

  console.log(
    JSON.stringify(
      {
        suite: suiteArg,
        persistedToSupabase: !skipDb,
        files: result.files,
        runs: result.artifacts.map((a) => ({
          name: a.run.name,
          mode: a.run.mode,
          settings: a.run.settings_json,
          chatModel: a.run.chat_model,
          embedModel: a.run.embed_model,
          summary: a.summary,
        })),
      },
      null,
      2
    )
  );
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  main().catch((err) => {
    console.error(err instanceof Error ? err.message : err);
    process.exitCode = 1;
  });
}
