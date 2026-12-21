import { describe, expect, it, vi } from 'vitest';
import {
  buildEmbeddingRequest,
  GeminiEmbeddingProvider,
  normalizeL2,
  vectorNorm,
  withRetry,
} from '../src/rag/embeddings.js';

describe('Embedding helpers & GeminiEmbeddingProvider', () => {
  it('formats gemini-embedding-2 prompt instructions without legacy taskType', () => {
    const docReq = buildEmbeddingRequest('gemini-embedding-2', 768, {
      text: 'Run Resolve-DnsName server01',
      task: 'document',
      title: 'DNS Guidance',
    });
    expect(docReq.contents).toBe('title: DNS Guidance | text: Run Resolve-DnsName server01');
    expect(docReq.config).toEqual({ outputDimensionality: 768 });

    const queryReq = buildEmbeddingRequest('gemini-embedding-2', 768, {
      text: 'DNS fails to resolve internal host',
      task: 'query',
    });
    expect(queryReq.contents).toBe(
      'task: search result | query: DNS fails to resolve internal host'
    );
    expect(queryReq.config).toEqual({ outputDimensionality: 768 });
  });

  it('supports swappable legacy taskType models cleanly', () => {
    const legacyReq = buildEmbeddingRequest('gemini-embedding-001', 768, {
      text: 'Check WinRM HTTPS listener',
      task: 'document',
      title: 'WinRM Setup',
    });
    expect(legacyReq.config).toEqual({
      outputDimensionality: 768,
      taskType: 'RETRIEVAL_DOCUMENT',
      title: 'WinRM Setup',
    });
  });

  it('normalizes non-unit 768-dim vectors and rejects wrong dimensions or zero vectors', () => {
    const raw = Array.from({ length: 768 }, (_, i) => (i < 4 ? 3 : 0));
    const normalized = normalizeL2(raw, 768);
    expect(normalized).toHaveLength(768);
    expect(vectorNorm(normalized)).toBeCloseTo(1.0, 5);

    expect(() => normalizeL2([1, 2, 3], 768)).toThrow(/768/);
    expect(() => normalizeL2(new Array<number>(768).fill(0), 768)).toThrow(/zero L2 norm/);
  });

  it('retries transient 429/503 errors with backoff and succeeds', async () => {
    let attempts = 0;
    const delays: number[] = [];

    const result = await withRetry(
      async () => {
        attempts += 1;
        if (attempts < 3) {
          const err = new Error('429 rate limit exceeded') as Error & { status?: number };
          err.status = 429;
          throw err;
        }
        return 'ok';
      },
      {
        maxRetries: 3,
        baseDelayMs: 50,
        sleepFn: async (ms) => {
          delays.push(ms);
        },
      }
    );

    expect(result).toBe('ok');
    expect(attempts).toBe(3);
    expect(delays).toHaveLength(2);
    expect(delays[0]).toBeGreaterThanOrEqual(50);
    expect(delays[1]).toBeGreaterThanOrEqual(100);
  });

  it('honors server retryDelay for RPM 429s and aborts immediately on multi-hour daily caps', async () => {
    const delays: number[] = [];
    let rpmAttempts = 0;
    const res = await withRetry(
      async () => {
        rpmAttempts += 1;
        if (rpmAttempts === 1) {
          const err = new Error('Please retry in 24.4s') as Error & { status?: number };
          err.status = 429;
          throw err;
        }
        return 'recovered';
      },
      {
        maxRetries: 2,
        baseDelayMs: 100,
        sleepFn: async (ms) => {
          delays.push(ms);
        },
      }
    );
    expect(res).toBe('recovered');
    expect(delays).toHaveLength(1);
    expect(delays[0]).toBeGreaterThanOrEqual(24_500);

    await expect(
      withRetry(
        async () => {
          const err = new Error('Please retry in 16279s') as Error & { status?: number };
          err.status = 429;
          throw err;
        },
        {
          maxRetries: 3,
          sleepFn: async () => {
            throw new Error('Should not sleep on multi-hour RPD cap');
          },
        }
      )
    ).rejects.toThrow(/16279s/);
  });

  it('embeds batches independently per chunk and enforces 768 dimensions', async () => {
    const embedMock = vi.fn(async ({ contents }: { contents: string }) => {
      const seed = (contents.length % 10) + 1;
      const values = Array.from({ length: 768 }, (_, i) => (i === 0 ? seed : 0.01));
      return { embeddings: [{ values }] };
    });

    const provider = new GeminiEmbeddingProvider(
      {
        GEMINI_API_KEY: 'test-key',
        GEMINI_EMBED_MODEL: 'gemini-embedding-2',
        EMBED_DIM: 768,
      },
      {
        client: { embedContent: embedMock },
        retryOptions: { sleepFn: async () => {} },
      }
    );

    const progressUpdates: number[] = [];
    const vectors = await provider.embedBatch(
      [
        { text: 'Chunk one', task: 'document', title: 'Doc A' },
        { text: 'Chunk two text', task: 'document', title: 'Doc A' },
        { text: 'Chunk three longer text', task: 'document', title: 'Doc A' },
      ],
      {
        concurrency: 2,
        onItemComplete: (done) => {
          progressUpdates.push(done);
        },
      }
    );

    expect(embedMock).toHaveBeenCalledTimes(3);
    expect(vectors).toHaveLength(3);
    for (const vec of vectors) {
      expect(vec).toHaveLength(768);
      expect(vectorNorm(vec)).toBeCloseTo(1.0, 5);
    }
    expect(progressUpdates).toEqual([1, 2, 3]);
  });
});
