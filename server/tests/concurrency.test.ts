import { fakeChatRpc } from './helpers/chatRpc.js';
import type { SupabaseClient } from '@supabase/supabase-js';
import request from 'supertest';
import { beforeEach, describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import type { AppEnv } from '../src/config/env.js';
import type { EmbeddingProvider } from '../src/rag/embeddings.js';
import type { AnswerProvider } from '../src/rag/llm.js';
import type { RetrieverLike } from '../src/services/groundedChat.js';
import { resetEphemeralQuotaTracker } from '../src/services/quota.js';
import type { SupabaseClientFactory } from '../src/services/supabase.js';

const CONCURRENT_USER_COUNT = 10;

const baseEnv: AppEnv = {
  PORT: 8080,
  NODE_ENV: 'test',
  SUPABASE_URL: 'https://example.supabase.co',
  SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_test_key',
  SUPABASE_SECRET_KEY: 'sb_secret_test_key',
  GEMINI_API_KEY: 'test-gemini-key',
  GEMINI_EMBED_MODEL: 'gemini-embedding-2',
  GEMINI_CHAT_MODEL: 'gemini-3.8-flash',
  EMBED_DIM: 768,
  ALLOWED_ORIGINS: ['https://infraassist.web.app'],
  RETRIEVAL_TOP_K: 5,
  MIN_EVIDENCE_SCORE: 0.35,
  MAX_UPLOAD_MB: 5,
  DAILY_QUESTION_LIMIT: 50,
};

function makeUserId(index: number): string {
  const suffix = String(index).padStart(12, '0');
  return `10000000-0000-4000-8000-${suffix}`;
}

function makeToken(index: number): string {
  return `concurrent-token-${index}`;
}

function createMultiUserStubFactory(quotaCountByUser?: Map<string, number>): SupabaseClientFactory {
  const convOwner = new Map<string, string>();
  const msgOwner = new Map<string, string>();
  let convSeq = 1;
  let msgSeq = 1;

  function parseUserIndex(token: string): number | null {
    const match = /^concurrent-token-(\d+)$/.exec(token);
    if (!match) return null;
    const idx = Number.parseInt(match[1]!, 10);
    return idx >= 1 && idx <= CONCURRENT_USER_COUNT ? idx : null;
  }

  function makeClient(actorId: string | null): SupabaseClient {
    return {
      auth: {
        async getUser(jwt: string) {
          const idx = parseUserIndex(jwt);
          if (!idx) {
            return { data: { user: null }, error: { message: 'Invalid token' } };
          }
          return {
            data: { user: { id: makeUserId(idx), email: `user${idx}@example.com` } },
            error: null,
          };
        },
      },
      rpc: fakeChatRpc(actorId),
      from(table: string) {
        let mode: 'select' | 'insert' | 'update' = 'select';
        let countOnly = false;
        let insertPayload: Record<string, unknown> = {};
        let eqId: string | undefined;

        const chain = {
          select(_cols?: string, opts?: { count?: string; head?: boolean }) {
            if (opts?.count === 'exact' || opts?.head) countOnly = true;
            return chain;
          },
          insert(payload: Record<string, unknown>) {
            mode = 'insert';
            insertPayload = payload;
            return chain;
          },
          update() {
            mode = 'update';
            return chain;
          },
          eq(col: string, val: string) {
            if (col === 'id') eqId = val;
            return chain;
          },
          gte() {
            return chain;
          },
          order() {
            return chain;
          },
          range() {
            return chain;
          },
          limit() {
            return chain;
          },
          single() {
            if (table === 'profiles') {
              return Promise.resolve({
                data: { id: actorId, name: `Operator ${actorId?.slice(-2)}`, role: 'user' },
                error: null,
              });
            }
            if (table === 'conversations' && mode === 'insert') {
              const id = `c0000000-0000-4000-8000-${String(convSeq++).padStart(12, '0')}`;
              convOwner.set(id, actorId ?? 'anon');
              return Promise.resolve({ data: { id }, error: null });
            }
            if (table === 'messages' && mode === 'insert') {
              const id = `m0000000-0000-4000-8000-${String(msgSeq++).padStart(12, '0')}`;
              const owner = actorId ?? 'anon';
              msgOwner.set(id, owner);
              if (quotaCountByUser && insertPayload.role === 'user') {
                quotaCountByUser.set(owner, (quotaCountByUser.get(owner) ?? 0) + 1);
              }
              return Promise.resolve({ data: { id }, error: null });
            }
            return Promise.resolve({ data: null, error: null });
          },
          maybeSingle() {
            if (table === 'conversations' && eqId && convOwner.get(eqId) === actorId) {
              return Promise.resolve({ data: { id: eqId }, error: null });
            }
            return Promise.resolve({ data: null, error: null });
          },
          then<TResult1 = unknown>(
            onfulfilled?: ((value: unknown) => TResult1 | PromiseLike<TResult1>) | null
          ) {
            if (countOnly && table === 'messages') {
              const cnt = actorId ? (quotaCountByUser?.get(actorId) ?? 0) : 0;
              return Promise.resolve({ data: null, count: cnt, error: null }).then(onfulfilled);
            }
            if (table === 'conversations') {
              const ownConvs = Array.from(convOwner.entries())
                .filter(([, owner]) => owner === actorId)
                .map(([id]) => ({
                  id,
                  title: `Thread for ${actorId?.slice(-2)}`,
                  product_filter: null,
                  version_filter: null,
                  created_at: '2026-12-13T10:00:00Z',
                  updated_at: '2026-12-13T10:00:00Z',
                }));
              return Promise.resolve({ data: ownConvs, error: null }).then(onfulfilled);
            }
            return Promise.resolve({ data: [], error: null }).then(onfulfilled);
          },
        };
        return chain;
      },
    } as unknown as SupabaseClient;
  }

  return {
    createAuthClient: () => makeClient(null),
    createUserClient: (token: string) => {
      const idx = parseUserIndex(token);
      return makeClient(idx ? makeUserId(idx) : null);
    },
    createAdminClient: () => makeClient('admin'),
  };
}

describe('10 Concurrent Users Load & Isolation Verification Within Free Limits', () => {
  beforeEach(() => {
    resetEphemeralQuotaTracker();
  });

  const embedder: EmbeddingProvider = {
    modelName: 'gemini-embedding-2',
    dimensions: 768,
    async embedOne() {
      return new Array<number>(768).fill(0.02);
    },
    async embedBatch(inputs) {
      return inputs.map(() => new Array<number>(768).fill(0.02));
    },
  };

  const retriever: RetrieverLike = {
    async retrieve(input) {
      // Simulate tiny non-blocking async delay to interleave all 10 concurrent users
      await new Promise((resolve) => setTimeout(resolve, 4));
      return {
        chunks: [
          {
            chunkId: 'chunk-concurrent-1',
            documentId: 'doc-concurrent-1',
            documentTitle: 'DNS & Endpoint Connectivity Runbook',
            sourceUrl: 'https://learn.microsoft.com/en-us/dns-check',
            product: 'Windows Server',
            version: '2022',
            docType: 'html',
            retrievedAt: '2026-12-13T10:00:00Z',
            position: 0,
            headingPath: 'Troubleshooting',
            content: 'Run Test-NetConnection -Port 443 and Resolve-DnsName.',
            tokenCount: 14,
            semanticScore: 0.9,
            ftsScore: 0.85,
            exactScore: 0.9,
            rrfScore: 0.048,
          },
        ],
        evidenceScore: 0.92,
        versionWarnings: [],
        totalContextTokens: 14,
        droppedDuplicates: 0,
        mode: 'hybrid',
        candidateCount: 1,
        signals: {
          originalQuery: input.query,
          normalizedQuery: input.query,
          detectedProduct: 'Windows Server',
          detectedVersion: '2022',
          exactTerms: [],
          errorCodes: [],
          eventIds: ['1014'],
          ports: ['443'],
          hostRoles: [],
        },
      };
    },
  };

  const answerProvider: AnswerProvider = {
    modelName: 'gemini-3.8-flash',
    async *streamAnswer(req) {
      await new Promise((resolve) => setTimeout(resolve, 4));
      const markerMatch = /USER_MARKER_(\d+)/.exec(req.userPrompt);
      const marker = markerMatch?.[1] ?? '0';
      yield {
        type: 'delta',
        text: `## Summary\nChecked marker ${marker} [S1].\n## Sources\n- [S1] DNS & Endpoint Connectivity Runbook`,
      };
      yield { type: 'done', finishReason: 'STOP' };
    },
  };

  it('serves 10 simultaneous users with zero cross-user data leakage within free-tier rate bounds', async () => {
    const quotaMap = new Map<string, number>();
    const app = createApp({
      env: baseEnv,
      supabaseFactory: createMultiUserStubFactory(quotaMap),
      embedder,
      retriever,
      answerProvider,
      rateLimits: {
        api: { windowMs: 60_000, limit: 60 },
        chat: { windowMs: 60_000, limit: 15 },
      },
    });

    const indices = Array.from({ length: CONCURRENT_USER_COUNT }, (_, i) => i + 1);

    // Parallel /me + SSE /chat + local /logs/analyze across all 10 users simultaneously
    const startedAt = Date.now();
    const outcomes = await Promise.all(
      indices.map(async (idx) => {
        const token = makeToken(idx);
        const meRes = await request(app).get('/api/v1/me').set('Authorization', `Bearer ${token}`);

        const chatRes = await request(app)
          .post('/api/v1/chat')
          .set('Authorization', `Bearer ${token}`)
          .send({
            question: `Troubleshoot DNS failure Event ID 1014 USER_MARKER_${idx}`,
            productFilter: 'Windows Server',
          });

        const logRes = await request(app)
          .post('/api/v1/logs/analyze')
          .set('Authorization', `Bearer ${token}`)
          .send({
            filename: `user-${idx}.log`,
            content: `2026-12-13T10:14:05Z ERROR Event ID 1014 on 10.20.0.${idx} user${idx}@corp.test`,
          });

        const convsRes = await request(app)
          .get('/api/v1/conversations')
          .set('Authorization', `Bearer ${token}`);

        return { idx, meRes, chatRes, logRes, convsRes };
      })
    );
    const elapsedMs = Date.now() - startedAt;

    expect(elapsedMs).toBeLessThan(10_000);
    for (const item of outcomes) {
      expect(item.meRes.status).toBe(200);
      expect(item.meRes.body.user.id).toBe(makeUserId(item.idx));

      expect(item.chatRes.status).toBe(200);
      expect(item.chatRes.text).toContain(`Checked marker ${item.idx} [S1].`);
      for (let other = 1; other <= CONCURRENT_USER_COUNT; other += 1) {
        if (other !== item.idx) {
          expect(item.chatRes.text).not.toContain(`Checked marker ${other} `);
        }
      }

      expect(item.logRes.status).toBe(200);
      expect(item.logRes.body.analysis.externalCallMade).toBe(false);
      expect(item.logRes.body.analysis.redactedText).not.toContain(`10.20.0.${item.idx}`);
      expect(item.logRes.body.analysis.redactedText).not.toContain(`user${item.idx}@corp.test`);

      expect(item.convsRes.status).toBe(200);
      expect(item.convsRes.body.conversations).toHaveLength(1);
    }
  });

  it('isolates per-user rate limits (429 RATE_LIMITED) and daily quotas without impacting other concurrent users', async () => {
    const quotaMap = new Map<string, number>();
    const app = createApp({
      env: { ...baseEnv, DAILY_QUESTION_LIMIT: 2 },
      supabaseFactory: createMultiUserStubFactory(quotaMap),
      embedder,
      retriever,
      answerProvider,
      rateLimits: {
        api: { windowMs: 60_000, limit: 60 },
        chat: { windowMs: 60_000, limit: 3 },
      },
    });

    // User 1 hits daily quota (2) and then rate limit (4th request exceeds limit: 3)
    const u1Token = makeToken(1);
    const u1Res1 = await request(app)
      .post('/api/v1/chat')
      .set('Authorization', `Bearer ${u1Token}`)
      .send({ question: 'DNS 1014 USER_MARKER_1' });
    const u1Res2 = await request(app)
      .post('/api/v1/chat')
      .set('Authorization', `Bearer ${u1Token}`)
      .send({ question: 'DNS 1014 USER_MARKER_1 again' });
    const u1Res3Quota = await request(app)
      .post('/api/v1/chat')
      .set('Authorization', `Bearer ${u1Token}`)
      .send({ question: 'DNS 1014 USER_MARKER_1 over quota' });
    const u1Res4Rate = await request(app)
      .post('/api/v1/chat')
      .set('Authorization', `Bearer ${u1Token}`)
      .send({ question: 'DNS 1014 USER_MARKER_1 rate limited' });

    expect(u1Res1.status).toBe(200);
    expect(u1Res2.status).toBe(200);
    expect(u1Res3Quota.status).toBe(429);
    expect(u1Res3Quota.body.error.code).toBe('QUOTA_EXCEEDED');
    expect(u1Res4Rate.status).toBe(429);
    expect(u1Res4Rate.body.error.code).toBe('RATE_LIMITED');
    expect(u1Res4Rate.headers['retry-after']).toBeDefined();

    // Users 2 through 10 running concurrently are completely unaffected
    const otherUsers = Array.from({ length: CONCURRENT_USER_COUNT - 1 }, (_, i) => i + 2);
    const peerResults = await Promise.all(
      otherUsers.map((idx) =>
        request(app)
          .post('/api/v1/chat')
          .set('Authorization', `Bearer ${makeToken(idx)}`)
          .send({ question: `Endpoint timeout USER_MARKER_${idx}` })
      )
    );

    for (const [offset, res] of peerResults.entries()) {
      const idx = offset + 2;
      expect(res.status).toBe(200);
      expect(res.text).toContain(`Checked marker ${idx} [S1].`);
    }
  });
});
