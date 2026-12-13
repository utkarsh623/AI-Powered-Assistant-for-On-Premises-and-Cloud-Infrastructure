import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { loadEnv } from '../src/config/env.js';
import { chunkMarkdown } from '../src/ingestion/chunker.js';
import { extractDocumentFromBuffer, fetchOfficialDocFromUrl } from '../src/ingestion/extractors.js';
import { normalizeL2 } from '../src/rag/embeddings.js';
import { postprocessRetrievedChunks, type RetrievedChunk } from '../src/rag/postprocess.js';
import {
  type LocalIndexedChunk,
  rankLocalCorpus,
  type RetrievalMode,
  Retriever,
} from '../src/rag/retriever.js';
import { createSupabaseClientFactory } from '../src/services/supabase.js';

interface ManifestDoc {
  id: string;
  title: string;
  product: string;
  version: string;
  docType: string;
  sourceUrl: string;
}

interface BenchmarkQuery {
  id: string;
  scenario: string;
  product: string;
  version: string;
  query: string;
  expectedDocIds: string[];
  expectedKeywords: string[];
}

export interface ModeMetrics {
  mode: RetrievalMode;
  totalQueries: number;
  hitAt1: number;
  hitAt3: number;
  hitAt5: number;
  hitRateAt5: number;
  mrr: number;
  perQuery: Array<{
    id: string;
    firstRelevantRank: number | null;
    topDocTitle: string | null;
    evidenceScore: number;
  }>;
}

/**
 * Deterministic hashed feature projection used ONLY for offline dry-run benchmarking
 * when Gemini API / Supabase credentials are not configured.
 */
export function deterministicTextEmbedding(text: string, dims = 768): number[] {
  const vec = new Array<number>(dims).fill(0);
  const clean = text
    .toLowerCase()
    .replace(/[^a-z0-9_.-]+/g, ' ')
    .trim();
  const tokens = clean.split(/\s+/).filter(Boolean);

  for (const tok of tokens) {
    let hash = 2166136261;
    for (let i = 0; i < tok.length; i += 1) {
      hash ^= tok.charCodeAt(i);
      hash = Math.imul(hash, 16777619);
    }
    const idx = Math.abs(hash) % dims;
    vec[idx] = (vec[idx] ?? 0) + 1;

    // Character 3-grams preserve subword similarity for paraphrasing
    for (let j = 0; j <= tok.length - 3; j += 1) {
      const gram = tok.slice(j, j + 3);
      let gHash = 2166136261;
      for (let c = 0; c < gram.length; c += 1) {
        gHash ^= gram.charCodeAt(c);
        gHash = Math.imul(gHash, 16777619);
      }
      const gIdx = Math.abs(gHash) % dims;
      vec[gIdx] = (vec[gIdx] ?? 0) + 0.35;
    }
  }

  const norm = Math.sqrt(vec.reduce((sum, v) => sum + v * v, 0));
  if (norm === 0) {
    vec[0] = 1;
    return vec;
  }
  return normalizeL2(vec, dims);
}

export function evaluateModeRankings(
  mode: RetrievalMode,
  queries: readonly BenchmarkQuery[],
  runQuery: (q: BenchmarkQuery) => Promise<{ chunks: RetrievedChunk[]; evidenceScore: number }>,
  docTitleToManifestId: ReadonlyMap<string, string>
): Promise<ModeMetrics> {
  return (async () => {
    let hit1 = 0;
    let hit3 = 0;
    let hit5 = 0;
    let rrSum = 0;
    const perQuery: ModeMetrics['perQuery'] = [];

    for (const q of queries) {
      const result = await runQuery(q);
      const expectedSet = new Set(q.expectedDocIds);

      let firstRelevantRank: number | null = null;
      for (let i = 0; i < result.chunks.length; i += 1) {
        const chunk = result.chunks[i]!;
        const manifestId =
          docTitleToManifestId.get(chunk.documentId) ??
          docTitleToManifestId.get(chunk.documentTitle.toLowerCase()) ??
          chunk.documentId;

        if (expectedSet.has(manifestId)) {
          firstRelevantRank = i + 1;
          break;
        }
      }

      if (firstRelevantRank !== null) {
        if (firstRelevantRank === 1) hit1 += 1;
        if (firstRelevantRank <= 3) hit3 += 1;
        if (firstRelevantRank <= 5) hit5 += 1;
        rrSum += 1 / firstRelevantRank;
      }

      perQuery.push({
        id: q.id,
        firstRelevantRank,
        topDocTitle: result.chunks[0]?.documentTitle ?? null,
        evidenceScore: result.evidenceScore,
      });
    }

    const n = queries.length;
    return {
      mode,
      totalQueries: n,
      hitAt1: hit1,
      hitAt3: hit3,
      hitAt5: hit5,
      hitRateAt5: n > 0 ? Math.round((hit5 / n) * 1000) / 1000 : 0,
      mrr: n > 0 ? Math.round((rrSum / n) * 1000) / 1000 : 0,
      perQuery,
    };
  })();
}

async function run(): Promise<void> {
  const args = process.argv.slice(2);
  const live = args.includes('--live');

  const manifestPath = resolve(import.meta.dirname, '../../eval/corpus_manifest.json');
  const benchmarkPath = resolve(import.meta.dirname, '../../eval/retrieval_benchmark.json');

  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8')) as {
    documents: ManifestDoc[];
  };
  const benchmark = JSON.parse(readFileSync(benchmarkPath, 'utf8')) as {
    queries: BenchmarkQuery[];
  };

  const modes: RetrievalMode[] = ['keyword', 'semantic', 'hybrid'];

  if (live) {
    const localEnvPath = resolve(process.cwd(), '.env');
    if (existsSync(localEnvPath) && typeof process.loadEnvFile === 'function') {
      process.loadEnvFile(localEnvPath);
    }
    const env = loadEnv();
    const factory = createSupabaseClientFactory(env);
    const adminClient = factory.createAdminClient();
    const { GeminiEmbeddingProvider } = await import('../src/rag/embeddings.js');
    const embedder = new GeminiEmbeddingProvider(env);
    const retriever = new Retriever({ env, client: adminClient, embedder });

    const { data: docs } = await adminClient.from('documents').select('id, title, source_url');
    const titleOrUrlToManifestId = new Map<string, string>();
    for (const m of manifest.documents) {
      titleOrUrlToManifestId.set(m.title.toLowerCase(), m.id);
      for (const row of (docs ?? []) as Array<{
        id: string;
        title: string;
        source_url: string | null;
      }>) {
        if (row.source_url === m.sourceUrl || row.title.toLowerCase() === m.title.toLowerCase()) {
          titleOrUrlToManifestId.set(row.id, m.id);
        }
      }
    }

    const metrics: ModeMetrics[] = [];
    for (const mode of modes) {
      const m = await evaluateModeRankings(
        mode,
        benchmark.queries,
        (q) =>
          retriever.retrieve({
            query: q.query,
            mode,
            topK: 5,
          }),
        titleOrUrlToManifestId
      );
      metrics.push(m);
    }

    console.log(
      JSON.stringify(
        {
          backend: 'live-supabase-and-gemini',
          queryCount: benchmark.queries.length,
          metrics,
        },
        null,
        2
      )
    );
    return;
  }

  // Offline evaluation over real fetched official HTML docs + deterministic local projections
  const corpus: LocalIndexedChunk[] = [];
  const docMap = new Map<string, string>();
  const nowIso = new Date().toISOString();

  for (const doc of manifest.documents) {
    const fetched = await fetchOfficialDocFromUrl({
      sourceUrl: doc.sourceUrl,
      maxUploadMb: 10,
    });
    const extracted = await extractDocumentFromBuffer({
      filename: fetched.filename,
      mimeType: fetched.mimeType,
      buffer: fetched.buffer,
      maxUploadMb: 10,
      titleOverride: doc.title,
    });
    docMap.set(doc.id, doc.id);
    docMap.set(extracted.title.toLowerCase(), doc.id);

    const chunks = chunkMarkdown(extracted.markdown);
    for (const chunk of chunks) {
      corpus.push({
        chunkId: `${doc.id}#${chunk.position}`,
        documentId: doc.id,
        documentTitle: extracted.title,
        sourceUrl: doc.sourceUrl,
        product: doc.product,
        version: doc.version,
        docType: extracted.docType,
        retrievedAt: nowIso,
        position: chunk.position,
        headingPath: chunk.headingPath,
        content: chunk.content,
        tokenCount: chunk.tokenCount,
        embedding: deterministicTextEmbedding(`${extracted.title}\n${chunk.content}`),
      });
    }
  }

  const metrics: ModeMetrics[] = [];
  for (const mode of modes) {
    const m = await evaluateModeRankings(
      mode,
      benchmark.queries,
      async (q) => {
        const queryVec = mode === 'keyword' ? null : deterministicTextEmbedding(q.query);
        const candidates = rankLocalCorpus({
          corpus,
          queryText: q.query,
          queryEmbedding: queryVec,
          mode,
          matchCount: 15,
        });
        const processed = postprocessRetrievedChunks(candidates, {
          topK: 5,
          requestedProduct: q.product,
          requestedVersion: q.version,
        });
        return { chunks: processed.chunks, evidenceScore: processed.evidenceScore };
      },
      docMap
    );
    metrics.push(m);
  }

  console.log(
    JSON.stringify(
      {
        backend: 'real-20-docs-fetched + local-deterministic-projection',
        indexedChunks: corpus.length,
        queryCount: benchmark.queries.length,
        metrics,
      },
      null,
      2
    )
  );
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  run().catch((err) => {
    console.error(err instanceof Error ? err.message : err);
    process.exitCode = 1;
  });
}
