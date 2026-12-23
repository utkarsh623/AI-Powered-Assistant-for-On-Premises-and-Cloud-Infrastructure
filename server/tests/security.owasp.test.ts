import { fakeChatRpc } from './helpers/chatRpc.js';
import type { SupabaseClient } from '@supabase/supabase-js';
import request from 'supertest';
import { beforeEach, describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import type { AppEnv } from '../src/config/env.js';
import { fetchOfficialDocFromUrl } from '../src/ingestion/extractors.js';
import type { EmbeddingProvider } from '../src/rag/embeddings.js';
import type { AnswerProvider } from '../src/rag/llm.js';
import type { RetrieverLike } from '../src/services/groundedChat.js';
import { resetEphemeralQuotaTracker } from '../src/services/quota.js';
import type { SupabaseClientFactory } from '../src/services/supabase.js';

const testEnv: AppEnv = {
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
  MAX_UPLOAD_MB: 1,
  DAILY_QUESTION_LIMIT: 2,
};

const USER_A_ID = '11111111-1111-4111-8111-111111111111';
const USER_B_ID = '22222222-2222-4222-8222-222222222222';
const ADMIN_ID = '33333333-3333-4333-8333-333333333333';
const CONV_A_ID = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const MSG_A_ID = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

function createSecurityStubFactory(options?: {
  simulateDbLeakError?: boolean;
  dbUserAMessageCount?: number;
}): SupabaseClientFactory {
  function makeClient(actorId: string | null): SupabaseClient {
    const isAdmin = actorId === ADMIN_ID;
    return {
      auth: {
        async getUser(jwt: string) {
          if (jwt === 'token-user-a') {
            return {
              data: { user: { id: USER_A_ID, email: 'a@example.com' } },
              error: null,
            };
          }
          if (jwt === 'token-user-b') {
            return {
              data: { user: { id: USER_B_ID, email: 'b@example.com' } },
              error: null,
            };
          }
          if (jwt === 'token-admin') {
            return {
              data: { user: { id: ADMIN_ID, email: 'admin@example.com' } },
              error: null,
            };
          }
          if (jwt === 'token-missing-profile') {
            return {
              data: {
                user: { id: '44444444-4444-4444-8444-444444444444', email: 'orphan@example.com' },
              },
              error: null,
            };
          }
          return { data: { user: null }, error: { message: 'Invalid JWT' } };
        },
      },
      rpc: fakeChatRpc(actorId),
      from(table: string) {
        let countOnly = false;
        let eqId: string | undefined;
        let eqConvId: string | undefined;
        const chain = {
          select(_cols?: string, opts?: { count?: string; head?: boolean }) {
            if (opts?.count === 'exact' || opts?.head) countOnly = true;
            return chain;
          },
          insert() {
            return chain;
          },
          update() {
            return chain;
          },
          delete() {
            return chain;
          },
          upsert() {
            return chain;
          },
          eq(col: string, val: string) {
            if (col === 'id') eqId = val;
            if (col === 'conversation_id') eqConvId = val;
            return chain;
          },
          gte() {
            return chain;
          },
          order() {
            return chain;
          },
          limit() {
            return chain;
          },
          range() {
            return chain;
          },
          single() {
            if (table === 'profiles') {
              if (actorId === '44444444-4444-4444-8444-444444444444') {
                return Promise.resolve({
                  data: null,
                  error: { code: 'PGRST116', message: 'None' },
                });
              }
              return Promise.resolve({
                data: {
                  id: actorId,
                  name: isAdmin ? 'Admin' : 'User',
                  role: isAdmin ? 'admin' : 'user',
                },
                error: null,
              });
            }
            if (options?.simulateDbLeakError) {
              return Promise.resolve({
                data: null,
                error: {
                  code: '42P01',
                  message: 'relation "internal_secret_audit_log" does not exist at char 14',
                },
              });
            }
            return Promise.resolve({ data: null, error: null });
          },
          maybeSingle() {
            if (options?.simulateDbLeakError && table === 'conversations') {
              return Promise.resolve({
                data: null,
                error: {
                  code: 'XX000',
                  message: 'FATAL internal pg_hba constraint failure on secret column',
                },
              });
            }
            // Enforce tenant ownership as Postgres RLS does
            if (table === 'conversations') {
              if (eqId === CONV_A_ID && actorId === USER_A_ID) {
                return Promise.resolve({
                  data: {
                    id: CONV_A_ID,
                    title: 'User A Thread',
                    product_filter: null,
                    version_filter: null,
                    created_at: '2026-12-13T10:00:00Z',
                    updated_at: '2026-12-13T10:00:00Z',
                  },
                  error: null,
                });
              }
              return Promise.resolve({ data: null, error: null });
            }
            if (table === 'messages' && eqId === MSG_A_ID && actorId === USER_A_ID) {
              return Promise.resolve({ data: { id: MSG_A_ID }, error: null });
            }
            return Promise.resolve({ data: null, error: null });
          },
          then<TResult1 = unknown>(
            onfulfilled?: ((value: unknown) => TResult1 | PromiseLike<TResult1>) | null
          ) {
            if (countOnly && table === 'messages') {
              return Promise.resolve({
                data: null,
                count: actorId === USER_A_ID ? (options?.dbUserAMessageCount ?? 0) : 0,
                error: null,
              }).then(onfulfilled);
            }
            if (table === 'messages' && eqConvId === CONV_A_ID && actorId === USER_A_ID) {
              return Promise.resolve({ data: [], error: null }).then(onfulfilled);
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
      if (token === 'token-user-a') return makeClient(USER_A_ID);
      if (token === 'token-user-b') return makeClient(USER_B_ID);
      if (token === 'token-admin') return makeClient(ADMIN_ID);
      if (token === 'token-missing-profile') {
        return makeClient('44444444-4444-4444-8444-444444444444');
      }
      return makeClient(null);
    },
    createAdminClient: () => makeClient(ADMIN_ID),
  };
}

const dummyEmbedder: EmbeddingProvider = {
  modelName: 'gemini-embedding-2',
  dimensions: 768,
  async embedOne() {
    return new Array<number>(768).fill(0.01);
  },
  async embedBatch(inputs) {
    return inputs.map(() => new Array<number>(768).fill(0.01));
  },
};

const dummyRetriever: RetrieverLike = {
  async retrieve(input) {
    return {
      chunks: [
        {
          chunkId: '12345678-1234-4123-8123-123456789012',
          documentId: '22345678-1234-4123-8123-123456789012',
          documentTitle: 'DNS Client 1014 Guide',
          sourceUrl: 'https://learn.microsoft.com/en-us/dns-1014',
          product: 'Windows Server',
          version: '2022',
          docType: 'html',
          retrievedAt: '2026-12-13T10:00:00Z',
          position: 0,
          headingPath: 'Checks',
          content: 'Verify DNS forwarders and run ipconfig /flushdns.',
          tokenCount: 10,
          semanticScore: 0.9,
          ftsScore: 0.85,
          exactScore: 0.9,
          rrfScore: 0.045,
        },
      ],
      evidenceScore: 0.9,
      versionWarnings: [],
      totalContextTokens: 10,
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
        ports: [],
        hostRoles: [],
      },
    };
  },
};

const dummyAnswerProvider: AnswerProvider = {
  modelName: 'gemini-3.8-flash',
  async *streamAnswer() {
    yield {
      type: 'delta',
      text: '## Summary\nCheck DNS forwarders [S1].\n## Sources\n- [S1] DNS Client 1014 Guide',
    };
    yield { type: 'done', finishReason: 'STOP' };
  },
};

describe('OWASP API Security Top 10 Regression Suite (Phase 11)', () => {
  beforeEach(() => {
    resetEphemeralQuotaTracker();
  });

  it('API1 & API5: blocks BOLA cross-tenant conversation/feedback access and non-admin privilege escalation', async () => {
    const app = createApp({
      env: testEnv,
      supabaseFactory: createSecurityStubFactory(),
      embedder: dummyEmbedder,
      retriever: dummyRetriever,
      answerProvider: dummyAnswerProvider,
    });

    // User B attempts BOLA read/update/delete/feedback on User A resources
    const readRes = await request(app)
      .get(`/api/v1/conversations/${CONV_A_ID}/messages`)
      .set('Authorization', 'Bearer token-user-b');
    expect(readRes.status).toBe(404);

    const renameRes = await request(app)
      .patch(`/api/v1/conversations/${CONV_A_ID}`)
      .set('Authorization', 'Bearer token-user-b')
      .send({ title: 'Hijacked' });
    expect(renameRes.status).toBe(404);

    const deleteRes = await request(app)
      .delete(`/api/v1/conversations/${CONV_A_ID}`)
      .set('Authorization', 'Bearer token-user-b');
    expect(deleteRes.status).toBe(404);

    const feedbackRes = await request(app)
      .post(`/api/v1/messages/${MSG_A_ID}/feedback`)
      .set('Authorization', 'Bearer token-user-b')
      .send({ rating: 1 });
    expect(feedbackRes.status).toBe(404);

    // Non-admin attempts BFLA on admin routes and admin-only llm_only chat mode
    const adminPaths: Array<{ method: 'get' | 'post'; path: string; body?: object }> = [
      { method: 'get', path: '/api/v1/admin/documents' },
      { method: 'get', path: '/api/v1/admin/feedback' },
      { method: 'get', path: '/api/v1/admin/evaluation/runs' },
      {
        method: 'post',
        path: '/api/v1/admin/evaluation/runs/11111111-1111-4111-8111-111111111111/execute',
      },
      {
        method: 'post',
        path: '/api/v1/admin/documents/import-url',
        body: {
          sourceUrl: 'https://learn.microsoft.com/en-us/test',
          product: 'Azure',
          version: 'latest',
        },
      },
    ];

    for (const check of adminPaths) {
      const reqBuilder =
        check.method === 'get'
          ? request(app).get(check.path)
          : request(app)
              .post(check.path)
              .send(check.body ?? {});
      const res = await reqBuilder.set('Authorization', 'Bearer token-user-a');
      expect(res.status).toBe(403);
      expect(res.body.error.code).toBe('FORBIDDEN');
    }

    const llmOnlyRes = await request(app)
      .post('/api/v1/chat')
      .set('Authorization', 'Bearer token-user-a')
      .send({ question: 'Explain DNS timeouts.', mode: 'llm_only' });
    expect(llmOnlyRes.status).toBe(403);
  });

  it('API2 & API3: rejects malformed auth, orphan profiles, and strict mass-assignment properties', async () => {
    const app = createApp({
      env: testEnv,
      supabaseFactory: createSecurityStubFactory(),
      embedder: dummyEmbedder,
      retriever: dummyRetriever,
      answerProvider: dummyAnswerProvider,
    });

    const missingAuth = await request(app).get('/api/v1/me');
    expect(missingAuth.status).toBe(401);

    const basicAuth = await request(app)
      .get('/api/v1/me')
      .set('Authorization', 'Basic dXNlcjpwYXNz');
    expect(basicAuth.status).toBe(401);

    const orphanProfile = await request(app)
      .get('/api/v1/me')
      .set('Authorization', 'Bearer token-missing-profile');
    expect(orphanProfile.status).toBe(401);

    // Mass-assignment probes rejected strictly via .strict() schemas
    const extraChatProp = await request(app)
      .post('/api/v1/chat')
      .set('Authorization', 'Bearer token-user-a')
      .send({ question: 'Why is DNS down?', role: 'admin' });
    expect(extraChatProp.status).toBe(400);
    expect(extraChatProp.body.error.code).toBe('VALIDATION_ERROR');

    const extraRenameProp = await request(app)
      .patch(`/api/v1/conversations/${CONV_A_ID}`)
      .set('Authorization', 'Bearer token-user-a')
      .send({ title: 'Valid Title', user_id: USER_B_ID });
    expect(extraRenameProp.status).toBe(400);

    const extraScoreProp = await request(app)
      .post('/api/v1/admin/evaluation/results/11111111-1111-4111-8111-111111111111/scores')
      .set('Authorization', 'Bearer token-admin')
      .send({ correctness: 2, clarity: 2, is_ai_judge: true });
    expect(extraScoreProp.status).toBe(400);
  });

  it('API4: enforces shared chat+log daily quota, pagination limits, and streaming URL size cap', async () => {
    const app = createApp({
      env: testEnv,
      supabaseFactory: createSecurityStubFactory({ dbUserAMessageCount: 1 }),
      embedder: dummyEmbedder,
      retriever: dummyRetriever,
      answerProvider: dummyAnswerProvider,
    });

    // Limit is 2; DB has 1 chat message => 1 remaining
    const meBefore = await request(app)
      .get('/api/v1/me')
      .set('Authorization', 'Bearer token-user-a');
    expect(meBefore.status).toBe(200);
    expect(meBefore.body.quota).toEqual({
      dailyLimit: 2,
      usedToday: 1,
      remainingToday: 1,
    });

    // Troubleshooting a redacted log consumes the remaining 1 quota unit
    const logRes1 = await request(app)
      .post('/api/v1/logs/troubleshoot')
      .set('Authorization', 'Bearer token-user-a')
      .send({
        filename: 'dns.log',
        approvedRedactedText: '2026-12-13T10:14:05Z ERROR Event ID 1014 DNS timeout',
      });
    expect(logRes1.status).toBe(200);

    // /me reflects 2 used and 0 remaining
    const meAfter = await request(app)
      .get('/api/v1/me')
      .set('Authorization', 'Bearer token-user-a');
    expect(meAfter.body.quota).toEqual({
      dailyLimit: 2,
      usedToday: 2,
      remainingToday: 0,
    });

    // Both /logs/troubleshoot AND /chat are now blocked with 429 QUOTA_EXCEEDED
    const logRes2 = await request(app)
      .post('/api/v1/logs/troubleshoot')
      .set('Authorization', 'Bearer token-user-a')
      .send({
        filename: 'dns.log',
        approvedRedactedText: '2026-12-13T10:14:05Z ERROR Event ID 1014 DNS timeout',
      });
    expect(logRes2.status).toBe(429);
    expect(logRes2.body.error.code).toBe('QUOTA_EXCEEDED');

    const chatResBlocked = await request(app)
      .post('/api/v1/chat')
      .set('Authorization', 'Bearer token-user-a')
      .send({ question: 'DNS Event ID 1014 check' });
    expect(chatResBlocked.status).toBe(429);
    expect(chatResBlocked.body.error.code).toBe('QUOTA_EXCEEDED');

    // Pagination caps rejected cleanly
    const overLimitRes = await request(app)
      .get('/api/v1/conversations?limit=500')
      .set('Authorization', 'Bearer token-user-a');
    expect(overLimitRes.status).toBe(400);

    // Unbounded streaming remote fetch WITHOUT Content-Length header is aborted at maxBytes
    const oversizedChunk = new Uint8Array(600 * 1024).fill(0x61);
    const stream = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(oversizedChunk);
        controller.enqueue(oversizedChunk);
        controller.close();
      },
    });
    const streamingFetch: typeof fetch = async () =>
      new Response(stream, {
        status: 200,
        headers: { 'content-type': 'text/html' },
      });

    await expect(
      fetchOfficialDocFromUrl({
        sourceUrl: 'https://learn.microsoft.com/en-us/large-doc',
        maxUploadMb: 1,
        skipDnsCheck: true,
        fetchImpl: streamingFetch,
      })
    ).rejects.toThrow(/exceeds MAX_UPLOAD_MB/i);
  });

  it('API8 & API10: hardens security/cache/CORS headers, redacts internal DB errors, and blocks SSRF redirects', async () => {
    const app = createApp({
      env: testEnv,
      supabaseFactory: createSecurityStubFactory({ simulateDbLeakError: true }),
      embedder: dummyEmbedder,
      retriever: dummyRetriever,
      answerProvider: dummyAnswerProvider,
    });

    const healthRes = await request(app)
      .get('/api/v1/health')
      .set('Origin', 'https://infraassist.web.app');
    expect(healthRes.status).toBe(200);
    expect(healthRes.headers['x-powered-by']).toBeUndefined();
    expect(healthRes.headers['x-content-type-options']).toBe('nosniff');

    const meRes = await request(app).get('/api/v1/me').set('Authorization', 'Bearer token-user-a');
    expect(meRes.status).toBe(200);
    expect(meRes.headers['cache-control']).toBe('no-store');

    const evilOriginRes = await request(app)
      .get('/api/v1/health')
      .set('Origin', 'https://evil-attacker.example');
    expect(evilOriginRes.status).toBe(403);
    expect(evilOriginRes.body.error.code).toBe('CORS_ORIGIN_DENIED');

    // Internal database error must NOT expose table/column/pg_hba strings
    const dbErrRes = await request(app)
      .get(`/api/v1/conversations/${CONV_A_ID}/messages`)
      .set('Authorization', 'Bearer token-user-a');
    expect(dbErrRes.status).toBe(500);
    expect(dbErrRes.body.error.code).toBe('DATABASE_ERROR');
    expect(JSON.stringify(dbErrRes.body)).not.toContain('pg_hba');
    expect(JSON.stringify(dbErrRes.body)).not.toContain('internal_secret_audit_log');

    // SSRF: reject private metadata redirects even if initial URL is allow-listed
    const redirectFetch: typeof fetch = async () =>
      new Response(null, {
        status: 302,
        headers: { location: 'http://169.254.169.254/latest/meta-data/' },
      });

    await expect(
      fetchOfficialDocFromUrl({
        sourceUrl: 'https://learn.microsoft.com/en-us/redirect-ssrf',
        maxUploadMb: 1,
        skipDnsCheck: true,
        fetchImpl: redirectFetch,
      })
    ).rejects.toThrow(/HTTPS official documentation/i);

    await expect(
      fetchOfficialDocFromUrl({
        sourceUrl: 'https://169.254.169.254/latest/meta-data/',
        maxUploadMb: 1,
        skipDnsCheck: true,
        fetchImpl: redirectFetch,
      })
    ).rejects.toThrow(/raw IP URLs are not permitted/i);
  });
});
