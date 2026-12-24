import type { SupabaseClient } from '@supabase/supabase-js';
import type { AppEnv } from '../config/env.js';
import { mapSupabaseError } from '../utils/errors.js';
import type { EmbeddingProvider } from './embeddings.js';
import {
  postprocessRetrievedChunks,
  type ProcessedContext,
  type RetrievedChunk,
} from './postprocess.js';
import { analyzeQuery, type QuerySignals } from './queryAnalyzer.js';
import { promoteCoverage, queryAspects } from './coverage.js';

export type RetrievalMode = 'keyword' | 'semantic' | 'hybrid';

export interface RetrieveInput {
  query: string;
  mode?: RetrievalMode;
  productFilter?: string;
  versionFilter?: string;
  topK?: number;
  maxContextTokens?: number;
  similarityThreshold?: number;
  maxPerDocument?: number;
  staleAfterDays?: number;
  signal?: AbortSignal;
}

export interface RetrievalResult extends ProcessedContext {
  mode: RetrievalMode;
  signals: QuerySignals;
  candidateCount: number;
}

interface HybridSearchRpcRow {
  chunk_id: string;
  document_id: string;
  document_title: string;
  source_url: string | null;
  product: string;
  version: string;
  doc_type: string;
  retrieved_at: string;
  position: number;
  heading_path: string;
  content: string;
  token_count: number;
  semantic_score: number | null;
  fts_score: number | null;
  exact_score: number | null;
  rrf_score: number;
}

export function getModeWeights(mode: RetrievalMode): {
  semanticWeight: number;
  fullTextWeight: number;
  exactWeight: number;
} {
  if (mode === 'keyword') {
    return { semanticWeight: 0.0, fullTextWeight: 1.0, exactWeight: 1.2 };
  }
  if (mode === 'semantic') {
    return { semanticWeight: 1.0, fullTextWeight: 0.0, exactWeight: 0.0 };
  }
  return { semanticWeight: 1.0, fullTextWeight: 1.0, exactWeight: 1.2 };
}

function mapRpcRow(row: HybridSearchRpcRow): RetrievedChunk {
  return {
    chunkId: row.chunk_id,
    documentId: row.document_id,
    documentTitle: row.document_title,
    sourceUrl: row.source_url,
    product: row.product,
    version: row.version,
    docType: row.doc_type,
    retrievedAt: row.retrieved_at,
    position: row.position,
    headingPath: row.heading_path,
    content: row.content,
    tokenCount: row.token_count,
    semanticScore: row.semantic_score,
    ftsScore: row.fts_score,
    exactScore: row.exact_score,
    rrfScore: row.rrf_score,
  };
}

export class Retriever {
  private readonly env: Pick<AppEnv, 'RETRIEVAL_TOP_K'>;
  private readonly client: SupabaseClient;
  private readonly embedder: EmbeddingProvider | undefined;

  constructor(deps: {
    env: Pick<AppEnv, 'RETRIEVAL_TOP_K'>;
    client: SupabaseClient;
    embedder?: EmbeddingProvider;
  }) {
    this.env = deps.env;
    this.client = deps.client;
    this.embedder = deps.embedder;
  }

  public async retrieve(input: RetrieveInput): Promise<RetrievalResult> {
    const mode: RetrievalMode = input.mode ?? 'hybrid';
    const topK = input.topK ?? this.env.RETRIEVAL_TOP_K;
    const signals = analyzeQuery(input.query, {
      ...(input.productFilter !== undefined ? { product: input.productFilter } : {}),
      ...(input.versionFilter !== undefined ? { version: input.versionFilter } : {}),
    });

    const weights = getModeWeights(mode);
    let queryEmbedding: string | null = null;
    if (weights.semanticWeight > 0) {
      if (!this.embedder) {
        throw new Error(`EmbeddingProvider is required for retrieval mode "${mode}"`);
      }
      const vec = await this.embedder.embedOne(
        { text: signals.normalizedQuery, task: 'query' },
        input.signal
      );
      queryEmbedding = JSON.stringify(vec);
    }

    // Only apply hard SQL filters when explicitly requested by user/filter;
    // detected product/version inform version checks and soft preference.
    const aspects = mode === 'hybrid' ? queryAspects(input.query) : [];
    const candidateLimit = Math.max(topK * 3, aspects.length ? 40 : 24);
    const { data, error } = await this.client.rpc('hybrid_search', {
      query_text: signals.normalizedQuery,
      query_embedding: queryEmbedding,
      exact_terms: [...new Set([...signals.exactTerms, ...aspects.flat()])],
      filter_product: input.productFilter?.trim() || null,
      filter_version: input.versionFilter?.trim() || null,
      match_count: candidateLimit,
      candidate_count: Math.max(candidateLimit * 2, 40),
      semantic_weight: weights.semanticWeight,
      full_text_weight: weights.fullTextWeight,
      exact_weight: weights.exactWeight,
      rrf_k: 50,
    });

    if (error) {
      throw mapSupabaseError(error);
    }

    const rawCandidates = ((data ?? []) as HybridSearchRpcRow[]).map(mapRpcRow);
    const ordered = promoteCoverage(
      rawCandidates,
      aspects,
      input.productFilter || signals.detectedProduct,
      topK
    );
    const processed = postprocessRetrievedChunks(ordered, {
      topK,
      requestedProduct: input.productFilter ?? signals.detectedProduct,
      requestedVersion: input.versionFilter ?? signals.detectedVersion,
      ...(input.maxContextTokens !== undefined ? { maxContextTokens: input.maxContextTokens } : {}),
      ...(input.similarityThreshold !== undefined
        ? { similarityThreshold: input.similarityThreshold }
        : {}),
      ...(input.maxPerDocument !== undefined ? { maxPerDocument: input.maxPerDocument } : {}),
      ...(input.staleAfterDays !== undefined ? { staleAfterDays: input.staleAfterDays } : {}),
    });

    return {
      ...processed,
      mode,
      signals,
      candidateCount: rawCandidates.length,
    };
  }
}

export interface LocalIndexedChunk {
  chunkId: string;
  documentId: string;
  documentTitle: string;
  sourceUrl: string | null;
  product: string;
  version: string;
  docType: string;
  retrievedAt: string;
  position: number;
  headingPath: string;
  content: string;
  tokenCount: number;
  embedding: number[];
}

function cosineSimilarity(a: readonly number[], b: readonly number[]): number {
  const len = Math.min(a.length, b.length);
  if (len === 0) return 0;
  let dot = 0;
  let normA = 0;
  let normB = 0;
  for (let i = 0; i < len; i += 1) {
    const va = a[i]!;
    const vb = b[i]!;
    dot += va * vb;
    normA += va * va;
    normB += vb * vb;
  }
  const denom = Math.sqrt(normA) * Math.sqrt(normB);
  return denom === 0 ? 0 : dot / denom;
}

const STOP_WORDS = new Set([
  'the',
  'is',
  'a',
  'an',
  'to',
  'of',
  'in',
  'on',
  'for',
  'and',
  'or',
  'with',
  'how',
  'do',
  'i',
  'why',
  'what',
  'when',
  'are',
  'my',
  'not',
]);

function tokenizeLexical(text: string): string[] {
  return text
    .toLowerCase()
    .split(/[^a-z0-9_.-]+/)
    .filter((t) => t.length >= 2 && !STOP_WORDS.has(t));
}

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

/**
 * Deterministic TypeScript mirror of SQL `hybrid_search` RRF ranking
 * for offline unit tests and local benchmark verification.
 */
export function rankLocalCorpus(params: {
  corpus: readonly LocalIndexedChunk[];
  queryText: string;
  queryEmbedding: readonly number[] | null;
  mode: RetrievalMode;
  productFilter?: string | null;
  versionFilter?: string | null;
  matchCount?: number;
  rrfK?: number;
}): RetrievedChunk[] {
  const weights = getModeWeights(params.mode);
  const kVal = params.rrfK ?? 50;
  const signals = analyzeQuery(params.queryText, {
    ...(params.productFilter ? { product: params.productFilter } : {}),
    ...(params.versionFilter ? { version: params.versionFilter } : {}),
  });

  const eligible = params.corpus.filter((c) => {
    if (params.productFilter && c.product.toLowerCase() !== params.productFilter.toLowerCase()) {
      return false;
    }
    if (params.versionFilter && c.version.toLowerCase() !== params.versionFilter.toLowerCase()) {
      return false;
    }
    return true;
  });

  const semanticRanked =
    weights.semanticWeight > 0 && params.queryEmbedding
      ? eligible
          .map((c) => ({
            chunk: c,
            score: cosineSimilarity(c.embedding, params.queryEmbedding!),
          }))
          .sort((a, b) => b.score - a.score)
      : [];

  const qTokens = Array.from(new Set(tokenizeLexical(signals.normalizedQuery)));
  const ftsRanked =
    weights.fullTextWeight > 0 && qTokens.length > 0
      ? eligible
          .map((c) => {
            const haystack = `${c.headingPath} ${c.content}`.toLowerCase();
            let hits = 0;
            for (const tok of qTokens) {
              if (haystack.includes(tok)) hits += 1;
            }
            return { chunk: c, score: hits / qTokens.length };
          })
          .filter((x) => x.score > 0)
          .sort((a, b) => b.score - a.score)
      : [];

  const exactRanked =
    weights.exactWeight > 0 && signals.exactTerms.length > 0
      ? eligible
          .map((c) => {
            const haystack = `${c.headingPath} ${c.content}`;
            let matches = 0;
            for (const term of signals.exactTerms) {
              const boundaryRe = new RegExp(
                `(^|[^A-Za-z0-9_])${escapeRegExp(term)}([^A-Za-z0-9_]|$)`,
                'i'
              );
              if (boundaryRe.test(haystack)) matches += 1;
            }
            return { chunk: c, score: matches / signals.exactTerms.length };
          })
          .filter((x) => x.score > 0)
          .sort((a, b) => b.score - a.score)
      : [];

  const fused = new Map<
    string,
    {
      chunk: LocalIndexedChunk;
      semanticScore: number | null;
      ftsScore: number | null;
      exactScore: number | null;
      rrfScore: number;
    }
  >();

  const upsert = (c: LocalIndexedChunk) => {
    let entry = fused.get(c.chunkId);
    if (!entry) {
      entry = { chunk: c, semanticScore: null, ftsScore: null, exactScore: null, rrfScore: 0 };
      fused.set(c.chunkId, entry);
    }
    return entry;
  };

  semanticRanked.forEach((item, idx) => {
    const entry = upsert(item.chunk);
    entry.semanticScore = item.score;
    entry.rrfScore += weights.semanticWeight / (kVal + idx + 1);
  });

  ftsRanked.forEach((item, idx) => {
    const entry = upsert(item.chunk);
    entry.ftsScore = item.score;
    entry.rrfScore += weights.fullTextWeight / (kVal + idx + 1);
  });

  exactRanked.forEach((item, idx) => {
    const entry = upsert(item.chunk);
    entry.exactScore = item.score;
    entry.rrfScore += weights.exactWeight / (kVal + idx + 1);
  });

  return Array.from(fused.values())
    .sort((a, b) => {
      if (b.rrfScore !== a.rrfScore) return b.rrfScore - a.rrfScore;
      return (b.semanticScore ?? -1) - (a.semanticScore ?? -1);
    })
    .slice(0, params.matchCount ?? 24)
    .map((e) => ({
      chunkId: e.chunk.chunkId,
      documentId: e.chunk.documentId,
      documentTitle: e.chunk.documentTitle,
      sourceUrl: e.chunk.sourceUrl,
      product: e.chunk.product,
      version: e.chunk.version,
      docType: e.chunk.docType,
      retrievedAt: e.chunk.retrievedAt,
      position: e.chunk.position,
      headingPath: e.chunk.headingPath,
      content: e.chunk.content,
      tokenCount: e.chunk.tokenCount,
      semanticScore: e.semanticScore,
      ftsScore: e.ftsScore,
      exactScore: e.exactScore,
      rrfScore: e.rrfScore,
    }));
}
