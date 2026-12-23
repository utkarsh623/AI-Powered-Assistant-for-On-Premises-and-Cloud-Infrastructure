import { fakeChatRpc } from './helpers/chatRpc.js';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { Writable } from 'node:stream';
import type { SupabaseClient } from '@supabase/supabase-js';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { parse as parseYaml } from 'yaml';
import { createApp } from '../src/app.js';
import type { AppEnv } from '../src/config/env.js';
import { openApiSpec } from '../src/config/openapi.js';
import type { AnswerProvider } from '../src/rag/llm.js';
import type { RetrieverLike } from '../src/services/groundedChat.js';
import { type ChatResponder, UnconfiguredChatResponder } from '../src/services/chat.js';
import { UnconfiguredLogAnalyzerService } from '../src/services/logs.js';
import type { SupabaseClientFactory } from '../src/services/supabase.js';
import { createLogger } from '../src/utils/logger.js';

type Row = Record<string, unknown>;

interface MemoryStore {
  profiles: Row[];
  documents: Row[];
  chunks: Row[];
  ingestion_jobs: Row[];
  conversations: Row[];
  messages: Row[];
  message_citations: Row[];
  feedback: Row[];
  eval_questions: Row[];
  eval_runs: Row[];
  eval_results: Row[];
  eval_scores: Row[];
}

const IDS = {
  userA: '11111111-1111-4111-8111-111111111111',
  userB: '22222222-2222-4222-8222-222222222222',
  admin: '33333333-3333-4333-8333-333333333333',
  docReady: '44444444-4444-4444-8444-444444444444',
  docPending: '55555555-5555-4555-8555-555555555555',
  chunkReady: '66666666-6666-4666-8666-666666666666',
  convA: '77777777-7777-4777-8777-777777777777',
  convB: '88888888-8888-4888-8888-888888888888',
  msgA: '99999999-9999-4999-8999-999999999999',
  evalQ1: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  evalRun1: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  evalRes1: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
};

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
  ALLOWED_ORIGINS: ['https://infraassist.web.app', 'http://localhost:8080'],
  RETRIEVAL_TOP_K: 8,
  MIN_EVIDENCE_SCORE: 0.35,
  MAX_UPLOAD_MB: 10,
  DAILY_QUESTION_LIMIT: 50,
};

function createTestStore(): MemoryStore {
  const now = new Date().toISOString();
  return {
    profiles: [
      { id: IDS.userA, name: 'User A', role: 'user' },
      { id: IDS.userB, name: 'User B', role: 'user' },
      { id: IDS.admin, name: 'Admin User', role: 'admin' },
    ],
    documents: [
      {
        id: IDS.docReady,
        title: 'Windows DNS Troubleshooting Guide',
        source_url: 'https://learn.microsoft.com/en-us/windows-server/',
        product: 'Windows Server',
        version: '2022',
        doc_type: 'html',
        retrieved_at: now,
        content_hash: 'a'.repeat(64),
        storage_path: null,
        status: 'ready',
        created_by: IDS.admin,
        created_at: now,
        updated_at: now,
      },
      {
        id: IDS.docPending,
        title: 'Draft Pending Doc',
        source_url: null,
        product: 'Azure',
        version: 'latest',
        doc_type: 'markdown',
        retrieved_at: now,
        content_hash: 'b'.repeat(64),
        storage_path: null,
        status: 'pending',
        created_by: IDS.admin,
        created_at: now,
        updated_at: now,
      },
    ],
    chunks: [
      {
        id: IDS.chunkReady,
        document_id: IDS.docReady,
        position: 0,
        heading_path: 'DNS > Forwarders',
        content: 'Run Resolve-DnsName to verify forwarder reachability.',
        token_count: 10,
        created_at: now,
      },
    ],
    ingestion_jobs: [
      {
        id: 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
        document_id: IDS.docReady,
        status: 'completed',
        stage: 'completed',
        processed_chunks: 1,
        total_chunks: 1,
        error_message: null,
        started_by: IDS.admin,
        started_at: now,
        completed_at: now,
        created_at: now,
        updated_at: now,
      },
    ],
    conversations: [
      {
        id: IDS.convA,
        user_id: IDS.userA,
        title: 'User A DNS Question',
        product_filter: 'Windows Server',
        version_filter: '2022',
        created_at: now,
        updated_at: now,
      },
      {
        id: IDS.convB,
        user_id: IDS.userB,
        title: 'User B Private Conversation',
        product_filter: 'Azure',
        version_filter: null,
        created_at: now,
        updated_at: now,
      },
    ],
    messages: [
      {
        id: IDS.msgA,
        conversation_id: IDS.convA,
        role: 'user',
        mode: 'rag',
        status: 'answered',
        content: 'How do I check DNS forwarders?',
        latency_ms: null,
        model: null,
        citations_verified: true,
        created_at: now,
      },
    ],
    message_citations: [],
    feedback: [],
    eval_questions: [
      {
        id: IDS.evalQ1,
        category: 'troubleshooting',
        product: 'Windows Server',
        version: '2022',
        symptom: 'DNS lookup timeout',
        question_text: 'How do I verify DNS forwarder connectivity?',
        expected_checks: 'Check Resolve-DnsName and UDP/TCP 53',
        expected_source: 'Windows DNS Troubleshooting Guide',
        is_unsupported: false,
        split: 'test',
        created_by: IDS.admin,
        created_at: now,
        updated_at: now,
      },
    ],
    eval_runs: [
      {
        id: IDS.evalRun1,
        name: 'Baseline Hybrid Run',
        mode: 'hybrid',
        chat_model: 'gemini-3.8-flash',
        embed_model: 'gemini-embedding-2',
        settings_json: { topK: 8 },
        status: 'completed',
        created_by: IDS.admin,
        created_at: now,
        completed_at: now,
      },
    ],
    eval_results: [
      {
        id: IDS.evalRes1,
        run_id: IDS.evalRun1,
        question_id: IDS.evalQ1,
        answer: '=cmd|check [S1]', // Intentionally starts with '=' to test CSV formula escaping
        status: 'answered',
        retrieved_chunk_ids: [IDS.chunkReady],
        latency_ms: 420,
        hit_at_k: true,
        mrr: 1.0,
        citation_support_rate: 1.0,
        refusal_correct: null,
        failure_label: null,
        created_at: now,
      },
    ],
    eval_scores: [],
  };
}

let idCounter = 1;
function nextUuid(): string {
  const hex = (idCounter++).toString(16).padStart(12, '0');
  return `eeeeeeee-eeee-4eee-8eee-${hex}`;
}

function buildFakeClient(
  store: MemoryStore,
  actingUserId: string | null,
  isServiceRole: boolean
): SupabaseClient {
  const tokenMap: Record<string, { id: string; email: string }> = {
    'token-user-a': { id: IDS.userA, email: 'usera@example.com' },
    'token-user-b': { id: IDS.userB, email: 'userb@example.com' },
    'token-admin': { id: IDS.admin, email: 'admin@example.com' },
  };

  const applyVisibility = (table: keyof MemoryStore, rows: Row[]): Row[] => {
    if (isServiceRole) return rows;
    if (!actingUserId) return [];

    if (table === 'profiles') {
      return rows.filter((r) => r.id === actingUserId);
    }
    if (table === 'documents') {
      return rows.filter((r) => r.status === 'ready');
    }
    if (table === 'chunks') {
      return rows
        .filter((c) => {
          const doc = store.documents.find((d) => d.id === c.document_id);
          return doc?.status === 'ready';
        })
        .map((c) => ({
          ...c,
          documents: store.documents.find((d) => d.id === c.document_id) ?? null,
        }));
    }
    if (table === 'conversations') {
      return rows.filter((r) => r.user_id === actingUserId);
    }
    if (table === 'messages') {
      return rows.filter((m) => {
        const conv = store.conversations.find((c) => c.id === m.conversation_id);
        return conv?.user_id === actingUserId;
      });
    }
    if (table === 'feedback') {
      return rows.filter((f) => f.user_id === actingUserId);
    }
    return [];
  };

  const createTableQuery = (table: keyof MemoryStore) => {
    let op: 'select' | 'insert' | 'update' | 'upsert' | 'delete' = 'select';
    let payload: Row | Row[] = {};
    let headOnly = false;
    let countMode = false;
    const filters: Array<(r: Row) => boolean> = [];
    let rangeBounds: [number, number] | null = null;
    let limitNum: number | null = null;

    const execute = async (expectSingle: 'none' | 'single' | 'maybeSingle') => {
      const tableRows = store[table];
      const now = new Date().toISOString();

      if (op === 'insert') {
        if (Array.isArray(payload)) {
          const inserted = payload.map((item) => {
            const newRow: Row = {
              id: nextUuid(),
              created_at: now,
              updated_at: now,
              ...item,
            };
            tableRows.push(newRow);
            return newRow;
          });
          return {
            data: expectSingle === 'none' ? inserted : (inserted[0] ?? null),
            error: null,
            count: inserted.length,
          };
        }
        const newRow: Row = {
          id: nextUuid(),
          created_at: now,
          updated_at: now,
          ...payload,
        };
        tableRows.push(newRow);
        return { data: newRow, error: null, count: 1 };
      }

      if (op === 'upsert') {
        const items = Array.isArray(payload) ? payload : [payload];
        const savedRows: Row[] = [];
        for (const item of items) {
          const existingIdx = tableRows.findIndex((r) => {
            if (table === 'feedback') {
              return r.message_id === item.message_id && r.user_id === item.user_id;
            }
            if (table === 'eval_results') {
              return r.run_id === item.run_id && r.question_id === item.question_id;
            }
            return (
              r.result_id === item.result_id &&
              r.reviewer_id === item.reviewer_id &&
              r.is_ai_judge === item.is_ai_judge
            );
          });
          if (existingIdx >= 0) {
            const updated = { ...tableRows[existingIdx], ...item, updated_at: now };
            tableRows[existingIdx] = updated;
            savedRows.push(updated);
          } else {
            const inserted = { id: nextUuid(), created_at: now, updated_at: now, ...item };
            tableRows.push(inserted);
            savedRows.push(inserted);
          }
        }
        return {
          data: Array.isArray(payload) && expectSingle === 'none' ? savedRows : savedRows[0],
          error: null,
        };
      }

      const visible = applyVisibility(table, tableRows);
      let matched = visible.filter((row) => filters.every((fn) => fn(row)));

      if (op === 'update') {
        const patch = Array.isArray(payload) ? (payload[0] ?? {}) : payload;
        for (const m of matched) {
          Object.assign(m, patch, { updated_at: now });
        }
      } else if (op === 'delete') {
        for (const m of matched) {
          const idx = tableRows.findIndex((r) => r.id === m.id);
          if (idx >= 0) tableRows.splice(idx, 1);
        }
      }

      if (table === 'eval_results' && op === 'select') {
        matched = matched.map((r) => ({
          ...r,
          eval_questions: store.eval_questions.find((q) => q.id === r.question_id) ?? null,
          eval_scores: store.eval_scores.filter((s) => s.result_id === r.id),
        }));
      }
      if (table === 'feedback' && op === 'select') {
        matched = matched.map((r) => ({
          ...r,
          messages: store.messages.find((m) => m.id === r.message_id) ?? null,
        }));
      }

      if (rangeBounds) {
        matched = matched.slice(rangeBounds[0], rangeBounds[1] + 1);
      } else if (limitNum !== null) {
        matched = matched.slice(0, limitNum);
      }

      if (expectSingle === 'single') {
        if (matched.length === 0) {
          return { data: null, error: { code: 'PGRST116', message: 'Not found' } };
        }
        return { data: matched[0], error: null };
      }
      if (expectSingle === 'maybeSingle') {
        return { data: matched[0] ?? null, error: null };
      }

      return {
        data: headOnly ? null : matched,
        count: countMode ? matched.length : null,
        error: null,
      };
    };

    const builder = {
      select(_cols?: string, opts?: { count?: string; head?: boolean }) {
        if (opts?.head) headOnly = true;
        if (opts?.count === 'exact') countMode = true;
        return builder;
      },
      insert(row: Row | Row[]) {
        op = 'insert';
        payload = row;
        return builder;
      },
      update(row: Row) {
        op = 'update';
        payload = row;
        return builder;
      },
      upsert(row: Row | Row[]) {
        op = 'upsert';
        payload = row;
        return builder;
      },
      delete() {
        op = 'delete';
        return builder;
      },
      eq(col: string, val: unknown) {
        filters.push((r) => r[col] === val);
        return builder;
      },
      in(col: string, vals: unknown[]) {
        const allowed = new Set(vals);
        filters.push((r) => allowed.has(r[col]));
        return builder;
      },
      gte(col: string, val: string) {
        filters.push((r) => String(r[col] ?? '') >= val);
        return builder;
      },
      order() {
        return builder;
      },
      range(from: number, to: number) {
        rangeBounds = [from, to];
        return builder;
      },
      limit(n: number) {
        limitNum = n;
        return builder;
      },
      single() {
        return execute('single');
      },
      maybeSingle() {
        return execute('maybeSingle');
      },
      then<TResult1 = unknown, TResult2 = never>(
        onfulfilled?: ((value: unknown) => TResult1 | PromiseLike<TResult1>) | null,
        onrejected?: ((reason: unknown) => TResult2 | PromiseLike<TResult2>) | null
      ) {
        return execute('none').then(onfulfilled, onrejected);
      },
    };

    return builder;
  };

  return {
    auth: {
      async getUser(jwt: string) {
        const user = tokenMap[jwt];
        if (!user) {
          return { data: { user: null }, error: { message: 'Invalid JWT' } };
        }
        return { data: { user }, error: null };
      },
    },
    rpc: fakeChatRpc(actingUserId),
    from(table: keyof MemoryStore) {
      return createTableQuery(table);
    },
  } as unknown as SupabaseClient;
}

function createFakeFactory(store: MemoryStore) {
  const calls = {
    userTokens: [] as string[],
    adminClientCreations: 0,
  };

  const tokenToUserId: Record<string, string> = {
    'token-user-a': IDS.userA,
    'token-user-b': IDS.userB,
    'token-admin': IDS.admin,
  };

  const factory: SupabaseClientFactory = {
    createAuthClient() {
      return buildFakeClient(store, null, false);
    },
    createUserClient(accessToken: string) {
      calls.userTokens.push(accessToken);
      return buildFakeClient(store, tokenToUserId[accessToken] ?? null, false);
    },
    createAdminClient() {
      calls.adminClientCreations += 1;
      return buildFakeClient(store, null, true);
    },
  };

  return { factory, calls };
}

describe('Phase 3 Express API and Authentication', () => {
  it('returns 401 when Authorization header is missing or token is invalid', async () => {
    const store = createTestStore();
    const { factory } = createFakeFactory(store);
    const app = createApp({ env: baseEnv, supabaseFactory: factory });

    const missing = await request(app).get('/api/v1/me').set('X-Request-Id', 'req-401-missing');
    expect(missing.status).toBe(401);
    expect(missing.headers['x-request-id']).toBe('req-401-missing');
    expect(missing.body).toEqual({
      error: {
        code: 'UNAUTHORIZED',
        message: 'Missing or malformed Bearer token',
        requestId: 'req-401-missing',
      },
    });

    const badToken = await request(app)
      .get('/api/v1/me')
      .set('Authorization', 'Bearer expired-token');
    expect(badToken.status).toBe(401);
    expect(badToken.body.error.code).toBe('UNAUTHORIZED');
  });

  it('returns user profile, quota, conversations, citations, and feedback using user-scoped client only', async () => {
    const store = createTestStore();
    const { factory, calls } = createFakeFactory(store);
    const app = createApp({ env: baseEnv, supabaseFactory: factory });

    const meRes = await request(app).get('/api/v1/me').set('Authorization', 'Bearer token-user-a');
    expect(meRes.status).toBe(200);
    expect(meRes.body.user).toEqual({
      id: IDS.userA,
      email: 'usera@example.com',
      name: 'User A',
      role: 'user',
    });
    expect(meRes.body.quota).toEqual({
      dailyLimit: 50,
      usedToday: 1,
      remainingToday: 49,
    });

    const convRes = await request(app)
      .get('/api/v1/conversations')
      .set('Authorization', 'Bearer token-user-a');
    expect(convRes.status).toBe(200);
    expect(convRes.body.conversations).toHaveLength(1);
    expect(convRes.body.conversations[0].id).toBe(IDS.convA);

    const renameRes = await request(app)
      .patch(`/api/v1/conversations/${IDS.convA}`)
      .set('Authorization', 'Bearer token-user-a')
      .send({ title: 'Renamed DNS Conversation' });
    expect(renameRes.status).toBe(200);
    expect(renameRes.body.conversation.title).toBe('Renamed DNS Conversation');

    // User B cannot access User A conversation
    const crossTenant = await request(app)
      .get(`/api/v1/conversations/${IDS.convA}/messages`)
      .set('Authorization', 'Bearer token-user-b');
    expect(crossTenant.status).toBe(404);

    const fbRes = await request(app)
      .post(`/api/v1/messages/${IDS.msgA}/feedback`)
      .set('Authorization', 'Bearer token-user-a')
      .send({ rating: 1, comment: 'Helpful!' });
    expect(fbRes.status).toBe(200);
    expect(fbRes.body.feedback.rating).toBe(1);

    const chunkRes = await request(app)
      .get(`/api/v1/chunks/${IDS.chunkReady}`)
      .set('Authorization', 'Bearer token-user-a');
    expect(chunkRes.status).toBe(200);
    expect(chunkRes.body.chunk.id).toBe(IDS.chunkReady);

    const delRes = await request(app)
      .delete(`/api/v1/conversations/${IDS.convA}`)
      .set('Authorization', 'Bearer token-user-a');
    expect(delRes.status).toBe(200);
    expect(delRes.body.deleted).toBe(true);

    // User endpoints never touch secret-key admin client
    expect(calls.adminClientCreations).toBe(0);
    expect(calls.userTokens.length).toBeGreaterThan(0);
  });

  it('returns 403 for standard user on admin routes, llm_only chat mode, and disallowed CORS origins', async () => {
    const store = createTestStore();
    const { factory } = createFakeFactory(store);
    const app = createApp({ env: baseEnv, supabaseFactory: factory });

    const adminDocsRes = await request(app)
      .get('/api/v1/admin/documents')
      .set('Authorization', 'Bearer token-user-a');
    expect(adminDocsRes.status).toBe(403);
    expect(adminDocsRes.body.error.code).toBe('FORBIDDEN');

    const evalRes = await request(app)
      .get('/api/v1/admin/evaluation/runs')
      .set('Authorization', 'Bearer token-user-a');
    expect(evalRes.status).toBe(403);

    const feedbackAdminForbidden = await request(app)
      .get('/api/v1/admin/feedback')
      .set('Authorization', 'Bearer token-user-a');
    expect(feedbackAdminForbidden.status).toBe(403);

    const llmOnlyRes = await request(app)
      .post('/api/v1/chat')
      .set('Authorization', 'Bearer token-user-a')
      .send({ question: 'Why is DNS failing?', mode: 'llm_only' });
    expect(llmOnlyRes.status).toBe(403);
    expect(llmOnlyRes.body.error.code).toBe('FORBIDDEN');

    const badCorsRes = await request(app)
      .get('/api/v1/health')
      .set('Origin', 'https://untrusted.example.com');
    expect(badCorsRes.status).toBe(403);
    expect(badCorsRes.body.error.code).toBe('CORS_ORIGIN_DENIED');

    const goodCorsRes = await request(app)
      .get('/api/v1/health')
      .set('Origin', 'https://infraassist.web.app');
    expect(goodCorsRes.status).toBe(200);
    expect(goodCorsRes.headers['access-control-allow-origin']).toBe('https://infraassist.web.app');
  });

  it('returns 400 on Zod validation failures and malformed JSON', async () => {
    const store = createTestStore();
    const { factory } = createFakeFactory(store);
    const app = createApp({ env: baseEnv, supabaseFactory: factory });

    const badUuid = await request(app)
      .get('/api/v1/chunks/not-a-uuid')
      .set('Authorization', 'Bearer token-user-a');
    expect(badUuid.status).toBe(400);
    expect(badUuid.body.error.code).toBe('VALIDATION_ERROR');

    const badFeedback = await request(app)
      .post(`/api/v1/messages/${IDS.msgA}/feedback`)
      .set('Authorization', 'Bearer token-user-a')
      .send({ rating: 5 });
    expect(badFeedback.status).toBe(400);
    expect(badFeedback.body.error.code).toBe('VALIDATION_ERROR');

    const badDoc = await request(app)
      .post('/api/v1/admin/documents')
      .set('Authorization', 'Bearer token-admin')
      .send({
        title: 'Doc',
        product: 'Azure',
        docType: 'pdf',
        contentHash: 'too-short',
      });
    expect(badDoc.status).toBe(400);

    const badLogName = await request(app)
      .post('/api/v1/logs/analyze')
      .set('Authorization', 'Bearer token-user-a')
      .send({ filename: 'payload.exe', content: 'line' });
    expect(badLogName.status).toBe(400);

    const badJson = await request(app)
      .post('/api/v1/chat')
      .set('Authorization', 'Bearer token-user-a')
      .set('Content-Type', 'application/json')
      .send('{"question": ');
    expect(badJson.status).toBe(400);
    expect(badJson.body.error.code).toBe('VALIDATION_ERROR');
  });

  it('enforces per-user rate limits (429) and daily question quota (429)', async () => {
    const store = createTestStore();
    const { factory } = createFakeFactory(store);

    const app = createApp({
      env: { ...baseEnv, DAILY_QUESTION_LIMIT: 1 },
      supabaseFactory: factory,
      rateLimits: {
        api: { windowMs: 60_000, limit: 2 },
        chat: { windowMs: 60_000, limit: 10 },
      },
    });

    // User A uses 2 requests -> 3rd gets 429 RATE_LIMITED
    const r1 = await request(app).get('/api/v1/me').set('Authorization', 'Bearer token-user-a');
    const r2 = await request(app).get('/api/v1/me').set('Authorization', 'Bearer token-user-a');
    const r3 = await request(app).get('/api/v1/me').set('Authorization', 'Bearer token-user-a');
    expect(r1.status).toBe(200);
    expect(r2.status).toBe(200);
    expect(r3.status).toBe(429);
    expect(r3.body.error.code).toBe('RATE_LIMITED');

    // User B is unaffected by User A's rate limit
    const userBMe = await request(app)
      .get('/api/v1/me')
      .set('Authorization', 'Bearer token-user-b');
    expect(userBMe.status).toBe(200);

    // User A already has 1 message today and DAILY_QUESTION_LIMIT=1 -> 429 QUOTA_EXCEEDED
    const quotaApp = createApp({
      env: { ...baseEnv, DAILY_QUESTION_LIMIT: 1 },
      supabaseFactory: factory,
    });
    const quotaRes = await request(quotaApp)
      .post('/api/v1/chat')
      .set('Authorization', 'Bearer token-user-a')
      .send({ question: 'Why is port 443 failing?' });
    expect(quotaRes.status).toBe(429);
    expect(quotaRes.body.error.code).toBe('QUOTA_EXCEEDED');
  });

  it('streams SSE events when ChatResponder is configured and returns 501 when unconfigured', async () => {
    const store = createTestStore();
    const { factory } = createFakeFactory(store);

    const unconfiguredApp = createApp({
      env: baseEnv,
      supabaseFactory: factory,
      chatResponder: new UnconfiguredChatResponder(),
      logAnalyzer: new UnconfiguredLogAnalyzerService(),
    });
    const unconfiguredChat = await request(unconfiguredApp)
      .post('/api/v1/chat')
      .set('Authorization', 'Bearer token-user-a')
      .send({ question: 'How do I inspect DNS forwarders?' });
    expect(unconfiguredChat.status).toBe(501);
    expect(unconfiguredChat.body.error.code).toBe('FEATURE_NOT_ENABLED');

    const unconfiguredLogs = await request(unconfiguredApp)
      .post('/api/v1/logs/analyze')
      .set('Authorization', 'Bearer token-user-a')
      .send({ filename: 'dns.log', content: '2026-12-13 ERROR DNS timeout' });
    expect(unconfiguredLogs.status).toBe(501);

    const stubResponder: ChatResponder = {
      isConfigured: true,
      async streamAnswer({ emitEvent }) {
        emitEvent('token', { text: 'Check DNS service [S1].' });
        emitEvent('done', {
          status: 'answered',
          citations: [{ label: 'S1', chunkId: IDS.chunkReady }],
        });
      },
    };
    const sseApp = createApp({
      env: baseEnv,
      supabaseFactory: factory,
      chatResponder: stubResponder,
    });

    const sseRes = await request(sseApp)
      .post('/api/v1/chat')
      .set('Authorization', 'Bearer token-user-a')
      .send({ question: 'How do I test DNS?' });

    expect(sseRes.status).toBe(200);
    expect(sseRes.headers['content-type']).toContain('text/event-stream');
    expect(sseRes.text).toContain('event: meta');
    expect(sseRes.text).toContain('event: token');
    expect(sseRes.text).toContain('Check DNS service [S1].');
    expect(sseRes.text).toContain('event: done');
  });

  it('supports admin document CRUD, reindex, jobs, evaluation CRUD, and formula-safe CSV export', async () => {
    const store = createTestStore();
    const { factory, calls } = createFakeFactory(store);
    const app = createApp({ env: baseEnv, supabaseFactory: factory });

    const createDocRes = await request(app)
      .post('/api/v1/admin/documents')
      .set('Authorization', 'Bearer token-admin')
      .send({
        title: 'Citrix VDA Registration Guide',
        sourceUrl: 'https://docs.citrix.com/en-us/citrix-daas',
        product: 'Citrix',
        version: '2402 LTSR',
        docType: 'html',
        contentHash: 'c'.repeat(64),
      });
    expect(createDocRes.status).toBe(202);
    const createdDocId = createDocRes.body.document.id as string;

    const patchDocRes = await request(app)
      .patch(`/api/v1/admin/documents/${createdDocId}`)
      .set('Authorization', 'Bearer token-admin')
      .send({ version: '2402 LTSR CU1' });
    expect(patchDocRes.status).toBe(200);
    expect(patchDocRes.body.document.version).toBe('2402 LTSR CU1');

    const reindexRes = await request(app)
      .post(`/api/v1/admin/documents/${createdDocId}/reindex`)
      .set('Authorization', 'Bearer token-admin');
    expect(reindexRes.status).toBe(202);

    const jobsRes = await request(app)
      .get('/api/v1/admin/ingestion-jobs')
      .set('Authorization', 'Bearer token-admin');
    expect(jobsRes.status).toBe(200);
    expect(jobsRes.body.jobs.length).toBeGreaterThanOrEqual(2);

    const scoreRes = await request(app)
      .post(`/api/v1/admin/evaluation/results/${IDS.evalRes1}/scores`)
      .set('Authorization', 'Bearer token-admin')
      .send({ correctness: 2, clarity: 2, notes: 'Accurate and concise' });
    expect(scoreRes.status).toBe(200);
    expect(scoreRes.body.score.is_ai_judge).toBe(false);

    // Admin can review user feedback joined with message summary
    await request(app)
      .post(`/api/v1/messages/${IDS.msgA}/feedback`)
      .set('Authorization', 'Bearer token-user-a')
      .send({ rating: -1, comment: 'Needed clearer firewall check' });

    const adminFbRes = await request(app)
      .get('/api/v1/admin/feedback?rating=-1')
      .set('Authorization', 'Bearer token-admin');
    expect(adminFbRes.status).toBe(200);
    expect(adminFbRes.body.feedback).toHaveLength(1);
    expect(adminFbRes.body.feedback[0].comment).toBe('Needed clearer firewall check');
    expect(adminFbRes.body.feedback[0].messages).toBeTruthy();

    const csvRes = await request(app)
      .get(`/api/v1/admin/evaluation/runs/${IDS.evalRun1}/export`)
      .set('Authorization', 'Bearer token-admin');
    expect(csvRes.status).toBe(200);
    expect(csvRes.headers['content-type']).toContain('text/csv');
    expect(csvRes.text).toContain('run_id,run_name,mode');
    expect(csvRes.text).toContain('Baseline Hybrid Run');
    expect(csvRes.text).toContain('2.00,2.00');

    const delDocRes = await request(app)
      .delete(`/api/v1/admin/documents/${createdDocId}`)
      .set('Authorization', 'Bearer token-admin');
    expect(delDocRes.status).toBe(200);
    expect(calls.adminClientCreations).toBeGreaterThan(0);
  });

  it('redacts sensitive secrets from Pino logs and keeps docs/openapi.yaml synchronized', async () => {
    const loggedChunks: string[] = [];
    const destination = new Writable({
      write(chunk, _encoding, callback) {
        loggedChunks.push(chunk.toString());
        callback();
      },
    });

    const logger = createLogger({ level: 'info', destination });
    logger.info(
      {
        req: { headers: { authorization: 'Bearer super-secret-jwt' } },
        apiKey: 'AIzaSecretGeminiKey',
        secretKey: 'sb_secret_live_value',
      },
      'redaction check'
    );

    const logOutput = loggedChunks.join('');
    expect(logOutput).not.toContain('super-secret-jwt');
    expect(logOutput).not.toContain('AIzaSecretGeminiKey');
    expect(logOutput).not.toContain('sb_secret_live_value');
    expect(logOutput).toContain('[REDACTED]');

    const store = createTestStore();
    const { factory } = createFakeFactory(store);
    const app = createApp({ env: baseEnv, supabaseFactory: factory });

    const specRes = await request(app).get('/api/v1/openapi.json');
    expect(specRes.status).toBe(200);

    const yamlPath = resolve(import.meta.dirname, '../../docs/openapi.yaml');
    const yamlObj = parseYaml(readFileSync(yamlPath, 'utf8'));
    expect(yamlObj).toEqual(openApiSpec);
    expect(specRes.body).toEqual(openApiSpec);
  });

  it('supports bulk question import, run execution, failure labelling, summary CSV export, and separated human vs AI scores', async () => {
    const store = createTestStore();
    store.eval_scores.push({
      id: '99999999-aaaa-4aaa-8aaa-999999999999',
      result_id: IDS.evalRes1,
      reviewer_id: IDS.admin,
      correctness: 1,
      clarity: 1,
      notes: 'Synthetic AI judge score',
      is_ai_judge: true,
      created_at: new Date().toISOString(),
    });

    const mockRetriever: RetrieverLike = {
      async retrieve() {
        return {
          chunks: [
            {
              chunkId: IDS.chunkReady,
              documentId: IDS.docReady,
              documentTitle: 'Windows DNS Troubleshooting Guide',
              sourceUrl: 'https://learn.microsoft.com/en-us/windows-server/',
              product: 'Windows Server',
              version: '2022',
              docType: 'html',
              retrievedAt: new Date().toISOString(),
              position: 0,
              headingPath: 'DNS > Forwarders',
              content: 'Run Resolve-DnsName against your forwarder on port 53 to check resolution.',
              tokenCount: 15,
              semanticScore: 0.9,
              ftsScore: 0.85,
              exactScore: 0.8,
              rrfScore: 0.04,
            },
          ],
          evidenceScore: 0.88,
          versionWarnings: [],
          totalContextTokens: 15,
          droppedDuplicates: 0,
          mode: 'hybrid',
          candidateCount: 1,
          signals: {
            originalQuery: 'DNS forwarders check',
            normalizedQuery: 'DNS forwarders check',
            exactTerms: [],
            errorCodes: [],
            eventIds: [],
            ports: ['53'],
            hostRoles: [],
          },
        };
      },
    };

    const mockAnswerProvider: AnswerProvider = {
      modelName: 'gemini-3.8-flash-eval-stub',
      async *streamAnswer() {
        yield {
          type: 'delta',
          text: '## Summary\nRun Resolve-DnsName against your forwarder on port 53 to verify resolution [S1].',
        };
        yield { type: 'done', finishReason: 'STOP' };
      },
    };

    const { factory } = createFakeFactory(store);
    const app = createApp({
      env: baseEnv,
      supabaseFactory: factory,
      retriever: mockRetriever,
      answerProvider: mockAnswerProvider,
    });

    // Bulk import deduplicates existing questions by split + text
    const importRes = await request(app)
      .post('/api/v1/admin/evaluation/questions/import')
      .set('Authorization', 'Bearer token-admin')
      .send({
        questions: [
          {
            category: 'setup',
            product: 'Windows Server',
            version: '2022',
            symptom: 'DNS setup needed',
            questionText: 'How do I check DNS forwarders on Windows Server 2022?',
            expectedChecks: 'Check Resolve-DnsName against forwarders on port 53',
            expectedSource: 'https://learn.microsoft.com/en-us/windows-server/',
            isUnsupported: false,
            split: 'test',
          },
        ],
      });
    expect(importRes.status).toBe(201);
    expect(importRes.body.importedCount + importRes.body.skippedCount).toBe(1);

    const createRunRes = await request(app)
      .post('/api/v1/admin/evaluation/runs')
      .set('Authorization', 'Bearer token-admin')
      .send({
        name: 'Phase 9 API Run',
        mode: 'hybrid',
        settingsJson: { split: 'test', topK: 5 },
      });
    expect(createRunRes.status).toBe(202);
    const runId = createRunRes.body.run.id as string;

    const execRes = await request(app)
      .post(`/api/v1/admin/evaluation/runs/${runId}/execute`)
      .set('Authorization', 'Bearer token-admin');
    expect(execRes.status).toBe(200);
    expect(execRes.body.run.status).toBe('completed');
    expect(execRes.body.summary.hitRateAtK).toBe(1);
    expect(execRes.body.summary.meanCitationSupportRate).toBe(1);

    const listRunsRes = await request(app)
      .get('/api/v1/admin/evaluation/runs')
      .set('Authorization', 'Bearer token-admin');
    expect(listRunsRes.status).toBe(200);
    const baselineRun = (
      listRunsRes.body.runs as Array<{ id: string; summary: Record<string, unknown> }>
    ).find((r) => r.id === IDS.evalRun1);
    expect(baselineRun?.summary.aiJudgeScores).toEqual({
      scoreCount: 1,
      scoredResultsCount: 1,
      avgCorrectness: 1,
      avgClarity: 1,
    });
    expect(baselineRun?.summary.humanScores).toEqual({
      reviewCount: 0,
      scoredResultsCount: 0,
      avgCorrectness: null,
      avgClarity: null,
    });

    const patchRes = await request(app)
      .patch(`/api/v1/admin/evaluation/results/${IDS.evalRes1}`)
      .set('Authorization', 'Bearer token-admin')
      .send({ failureLabel: 'unclear_instructions' });
    expect(patchRes.status).toBe(200);
    expect(patchRes.body.result.failure_label).toBe('unclear_instructions');

    const summaryCsvRes = await request(app)
      .get('/api/v1/admin/evaluation/runs/export-summary')
      .set('Authorization', 'Bearer token-admin');
    expect(summaryCsvRes.status).toBe(200);
    expect(summaryCsvRes.headers['content-type']).toContain('text/csv');
    expect(summaryCsvRes.text).toContain(
      'human_correctness_avg,human_clarity_avg,ai_judge_score_count'
    );
    expect(summaryCsvRes.text).toContain('Phase 9 API Run');
  });
});
