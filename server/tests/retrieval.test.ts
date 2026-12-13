import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import {
  deterministicTextEmbedding,
  evaluateModeRankings,
} from '../scripts/benchmark-retrieval.js';
import type { AppEnv } from '../src/config/env.js';
import type { EmbeddingProvider } from '../src/rag/embeddings.js';
import {
  computeEvidenceScore,
  postprocessRetrievedChunks,
  type RetrievedChunk,
} from '../src/rag/postprocess.js';
import { analyzeQuery } from '../src/rag/queryAnalyzer.js';
import { type LocalIndexedChunk, rankLocalCorpus, Retriever } from '../src/rag/retriever.js';

const testEnv: Pick<AppEnv, 'RETRIEVAL_TOP_K'> = {
  RETRIEVAL_TOP_K: 8,
};

function makeChunk(overrides: Partial<RetrievedChunk>): RetrievedChunk {
  return {
    chunkId: 'chunk-1',
    documentId: 'doc-1',
    documentTitle: 'DNS Guidance',
    sourceUrl:
      'https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/troubleshoot-dns-guidance',
    product: 'Windows Server',
    version: '2022',
    docType: 'html',
    retrievedAt: new Date().toISOString(),
    position: 0,
    headingPath: 'DNS > Forwarders',
    content: 'Run Resolve-DnsName to verify forwarders on port 53.',
    tokenCount: 14,
    semanticScore: 0.85,
    ftsScore: 0.4,
    exactScore: 1.0,
    rrfScore: 0.04,
    ...overrides,
  };
}

describe('Phase 5 Retrieval', () => {
  it('detects product, version, error codes, event IDs, ports, and host roles without rewriting them away', () => {
    const signals = analyzeQuery(
      'WinRM HTTPS on Windows Server 2022 fails with TLS 1.2 error 0x80090322 on TCP/5986 and Event ID 1014 reaching Domain Controller'
    );

    expect(signals.detectedProduct).toBe('Windows Server');
    expect(signals.detectedVersion).toBe('2022'); // Not confused with TLS 1.2
    expect(signals.errorCodes).toContain('0x80090322');
    expect(signals.eventIds).toContain('1014');
    expect(signals.ports).toContain('5986');
    expect(signals.hostRoles).toContain('WinRM Host');
    expect(signals.hostRoles).toContain('Domain Controller');
    expect(signals.exactTerms).toEqual(
      expect.arrayContaining(['0x80090322', '1014', '5986', 'TLS 1.2'])
    );
    expect(signals.normalizedQuery).toContain('0x80090322');
    expect(signals.normalizedQuery).toContain('5986');

    const citrixSignals = analyzeQuery(
      'VDA stuck on StuckOnBoot contacting Delivery Controller via ListOfDDCs port 80 on 2402 LTSR',
      { product: 'Citrix' }
    );
    expect(citrixSignals.detectedProduct).toBe('Citrix');
    expect(citrixSignals.detectedVersion).toBe('2402 LTSR');
    expect(citrixSignals.errorCodes).toContain('StuckOnBoot');
    expect(citrixSignals.ports).toContain('80');
    expect(citrixSignals.hostRoles).toEqual(
      expect.arrayContaining(['Delivery Controller', 'Virtual Delivery Agent (VDA)'])
    );
    expect(citrixSignals.exactTerms).toContain('ListOfDDCs');
  });

  it('deduplicates near-identical chunks, limits context tokens, and flags outdated/conflicting versions', () => {
    const now = new Date('2026-12-13T12:00:00Z');
    const oldDate = '2025-01-01T00:00:00Z';

    const candidates: RetrievedChunk[] = [
      makeChunk({
        chunkId: 'c1',
        documentId: 'd1',
        version: '2022',
        tokenCount: 150,
        content:
          'Verify forwarder reachability using Resolve-DnsName and confirm UDP and TCP port 53 are open on the firewall.',
      }),
      // Near duplicate of c1 from another doc
      makeChunk({
        chunkId: 'c2',
        documentId: 'd2',
        version: '2022',
        tokenCount: 150,
        content:
          'Verify forwarder reachability using Resolve-DnsName and confirm UDP and TCP port 53 are open on the local firewall.',
      }),
      // Conflicting older version + outdated retrieved_at
      makeChunk({
        chunkId: 'c3',
        documentId: 'd3',
        documentTitle: 'Legacy DNS Guide',
        version: '2012 R2',
        retrievedAt: oldDate,
        tokenCount: 150,
        content:
          'Use dnscmd /info to inspect legacy Windows Server DNS configuration parameters and zones.',
      }),
      // Exceeds token budget
      makeChunk({
        chunkId: 'c4',
        documentId: 'd4',
        version: '2022',
        tokenCount: 500,
        content: 'Completely separate long diagnostics guide about Azure Private Link forwarders.',
      }),
    ];

    const processed = postprocessRetrievedChunks(candidates, {
      topK: 5,
      maxContextTokens: 320,
      similarityThreshold: 0.75,
      requestedProduct: 'Windows Server',
      requestedVersion: '2022',
      staleAfterDays: 180,
      now,
    });

    expect(processed.duplicatesRemoved).toBe(1);
    expect(processed.chunks.map((c) => c.chunkId)).toEqual(['c1', 'c3']);
    expect(processed.totalTokens).toBe(300);

    const warningKinds = processed.versionWarnings.map((w) => w.kind);
    expect(warningKinds).toContain('version_mismatch');
    expect(warningKinds).toContain('conflicting_versions');
    expect(warningKinds).toContain('outdated_document');

    const keywordStrong = computeEvidenceScore([
      makeChunk({
        semanticScore: null,
        ftsScore: 0.4,
        exactScore: 0,
        rrfScore: 1 / 51,
      }),
    ]);
    expect(keywordStrong).toBeGreaterThanOrEqual(0.35);

    const keywordWeak = computeEvidenceScore([
      makeChunk({
        semanticScore: null,
        ftsScore: 0,
        exactScore: 0,
        rrfScore: 1 / 60,
      }),
    ]);
    expect(keywordWeak).toBeLessThan(0.35);
  });

  it('calls Supabase hybrid_search RPC with accurate mode weights for keyword, semantic, and hybrid', async () => {
    const rpcCalls: Array<{ fn: string; params: Record<string, unknown> }> = [];
    const fakeClient = {
      async rpc(fn: string, params: Record<string, unknown>) {
        rpcCalls.push({ fn, params });
        return {
          data: [
            {
              chunk_id: 'c1',
              document_id: 'd1',
              document_title: 'Error 0x80090322 Guide',
              source_url: 'https://learn.microsoft.com/example',
              product: 'Windows Server',
              version: '2022',
              doc_type: 'html',
              retrieved_at: new Date().toISOString(),
              position: 0,
              heading_path: 'WinRM',
              content: 'Check SPN and WinRM error 0x80090322.',
              token_count: 10,
              semantic_score: 0.88,
              fts_score: 0.5,
              exact_score: 1.0,
              rrf_score: 0.045,
            },
          ],
          error: null,
        };
      },
    } as unknown as SupabaseClient;

    const embedMock = vi.fn(async () => Array.from({ length: 768 }, (_, i) => (i === 0 ? 1 : 0)));
    const embedder: EmbeddingProvider = {
      modelName: 'gemini-embedding-2',
      dimensions: 768,
      embedOne: embedMock,
      embedBatch: async () => [],
    };

    const retriever = new Retriever({ env: testEnv, client: fakeClient, embedder });

    await retriever.retrieve({ query: 'WinRM error 0x80090322', mode: 'keyword' });
    expect(embedMock).toHaveBeenCalledTimes(0);
    expect(rpcCalls[0]?.params.query_embedding).toBeNull();
    expect(rpcCalls[0]?.params.semantic_weight).toBe(0);

    await retriever.retrieve({ query: 'WinRM error 0x80090322', mode: 'semantic' });
    expect(embedMock).toHaveBeenCalledTimes(1);
    expect(rpcCalls[1]?.params.full_text_weight).toBe(0);
    expect(rpcCalls[1]?.params.exact_weight).toBe(0);

    const hybrid = await retriever.retrieve({
      query: 'WinRM error 0x80090322',
      mode: 'hybrid',
      productFilter: 'Windows Server',
      versionFilter: '2022',
    });
    expect(embedMock).toHaveBeenCalledTimes(2);
    expect(rpcCalls[2]?.params.exact_terms).toContain('0x80090322');
    expect(rpcCalls[2]?.params.filter_product).toBe('Windows Server');
    expect(rpcCalls[2]?.params.filter_version).toBe('2022');
    expect(hybrid.evidenceScore).toBeGreaterThan(0.5);
  });

  it('evaluates hit rate and MRR across all three modes on the 12-query labelled benchmark', async () => {
    const manifestPath = resolve(import.meta.dirname, '../../eval/corpus_manifest.json');
    const benchmarkPath = resolve(import.meta.dirname, '../../eval/retrieval_benchmark.json');

    const manifest = JSON.parse(readFileSync(manifestPath, 'utf8')) as {
      documents: Array<{
        id: string;
        title: string;
        product: string;
        version: string;
        sourceUrl: string;
      }>;
    };
    const benchmark = JSON.parse(readFileSync(benchmarkPath, 'utf8')) as {
      queries: Array<{
        id: string;
        scenario: string;
        product: string;
        version: string;
        query: string;
        expectedDocIds: string[];
        expectedKeywords: string[];
      }>;
    };

    expect(benchmark.queries.length).toBeGreaterThanOrEqual(10);

    // Build synthetic chunks mirroring each of the 20 manifest documents for deterministic offline testing
    const nowIso = new Date().toISOString();
    const corpus: LocalIndexedChunk[] = manifest.documents.map((doc) => {
      const matchingQueries = benchmark.queries.filter((q) => q.expectedDocIds.includes(doc.id));
      const keywords = matchingQueries.flatMap((q) => q.expectedKeywords).join(' ');
      const text = `${doc.title} (${doc.product} ${doc.version}). Guidance covering ${keywords}.`;
      return {
        chunkId: `${doc.id}#0`,
        documentId: doc.id,
        documentTitle: doc.title,
        sourceUrl: doc.sourceUrl,
        product: doc.product,
        version: doc.version,
        docType: 'html',
        retrievedAt: nowIso,
        position: 0,
        headingPath: doc.title,
        content: text,
        tokenCount: 25,
        embedding: deterministicTextEmbedding(text),
      };
    });

    const docMap = new Map(manifest.documents.map((d) => [d.id, d.id]));
    for (const mode of ['keyword', 'semantic', 'hybrid'] as const) {
      const metrics = await evaluateModeRankings(
        mode,
        benchmark.queries,
        async (q) => {
          const queryVec = mode === 'keyword' ? null : deterministicTextEmbedding(q.query);
          const ranked = rankLocalCorpus({
            corpus,
            queryText: q.query,
            queryEmbedding: queryVec,
            mode,
            matchCount: 10,
          });
          const processed = postprocessRetrievedChunks(ranked, { topK: 5 });
          return { chunks: processed.chunks, evidenceScore: processed.evidenceScore };
        },
        docMap
      );

      expect(metrics.totalQueries).toBe(12);
      expect(metrics.hitRateAt5).toBeGreaterThanOrEqual(0.75);
      expect(metrics.mrr).toBeGreaterThan(0.5);
    }
  });
});
