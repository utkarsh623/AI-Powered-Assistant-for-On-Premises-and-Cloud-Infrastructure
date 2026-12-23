import { fakeChatRpc } from './helpers/chatRpc.js';
import type { SupabaseClient } from '@supabase/supabase-js';
import request from 'supertest';
import { beforeEach, describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import type { AppEnv } from '../src/config/env.js';
import type { EmbeddingProvider } from '../src/rag/embeddings.js';
import type { AnswerProvider } from '../src/rag/llm.js';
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
  MAX_UPLOAD_MB: 10,
  DAILY_QUESTION_LIMIT: 50,
};

const ADMIN_ID = 'aaaaaaaa-0000-4000-8000-000000000001';
const USER_A_ID = 'bbbbbbbb-0000-4000-8000-000000000002';
const USER_B_ID = 'cccccccc-0000-4000-8000-000000000003';

interface InMemoryRow {
  id: string;
  [key: string]: unknown;
}

function createStatefulSupabaseFactory(): SupabaseClientFactory {
  const tables: Record<string, InMemoryRow[]> = {
    profiles: [
      { id: ADMIN_ID, name: 'Admin', role: 'admin' },
      { id: USER_A_ID, name: 'User A', role: 'user' },
      { id: USER_B_ID, name: 'User B', role: 'user' },
    ],
    documents: [],
    chunks: [],
    ingestion_jobs: [],
    conversations: [],
    messages: [],
    message_citations: [],
    feedback: [],
    eval_questions: [],
    eval_runs: [],
    eval_results: [],
    eval_scores: [],
  };

  let idSeq = 1;
  const nextUuid = () => `dddddddd-0000-4000-8000-${String(idSeq++).padStart(12, '0')}`;

  function visibleRows(table: string, actorId: string | null, isService: boolean): InMemoryRow[] {
    const rows = tables[table] ?? [];
    if (isService || actorId === ADMIN_ID) {
      return rows;
    }
    if (table === 'profiles') return rows.filter((r) => r.id === actorId);
    if (table === 'documents') return rows.filter((r) => r.status === 'ready');
    if (table === 'chunks') {
      const readyDocIds = new Set(
        tables.documents!.filter((d) => d.status === 'ready').map((d) => d.id)
      );
      return rows.filter((r) => readyDocIds.has(String(r.document_id)));
    }
    if (table === 'conversations' || table === 'feedback') {
      return rows.filter((r) => r.user_id === actorId);
    }
    if (table === 'messages') {
      const ownConvs = new Set(
        tables.conversations!.filter((c) => c.user_id === actorId).map((c) => c.id)
      );
      return rows.filter((m) => ownConvs.has(String(m.conversation_id)));
    }
    if (table === 'message_citations') {
      const ownConvs = new Set(
        tables.conversations!.filter((c) => c.user_id === actorId).map((c) => c.id)
      );
      const ownMsgs = new Set(
        tables.messages!.filter((m) => ownConvs.has(String(m.conversation_id))).map((m) => m.id)
      );
      return rows.filter((mc) => ownMsgs.has(String(mc.message_id)));
    }
    return [];
  }

  function makeClient(actorId: string | null, isService: boolean): SupabaseClient {
    return {
      auth: {
        async getUser(jwt: string) {
          if (jwt === 'token-admin') {
            return { data: { user: { id: ADMIN_ID, email: 'admin@example.com' } }, error: null };
          }
          if (jwt === 'token-user-a') {
            return { data: { user: { id: USER_A_ID, email: 'a@example.com' } }, error: null };
          }
          if (jwt === 'token-user-b') {
            return { data: { user: { id: USER_B_ID, email: 'b@example.com' } }, error: null };
          }
          return { data: { user: null }, error: { message: 'Invalid' } };
        },
      },
      storage: {
        from() {
          return {
            async upload(path: string) {
              return { data: { path }, error: null };
            },
            async download() {
              return { data: new Blob(['placeholder']), error: null };
            },
          };
        },
      },
      async rpc(this: SupabaseClient, fnName: string, params: Record<string, unknown>) {
        if (fnName !== 'hybrid_search') {
          return fakeChatRpc(actorId).call(this, fnName, params);
        }
        const productFilter = params.filter_product as string | null;
        const limit = Number(params.match_count ?? 5);
        const docsById = new Map(tables.documents!.map((d) => [d.id, d]));

        const matched = tables
          .chunks!.filter((c) => {
            const doc = docsById.get(String(c.document_id));
            if (!doc || doc.status !== 'ready') return false;
            if (productFilter && doc.product !== productFilter) return false;
            return true;
          })
          .slice(0, limit)
          .map((c) => {
            const doc = docsById.get(String(c.document_id))!;
            return {
              chunk_id: c.id,
              document_id: doc.id,
              document_title: doc.title,
              source_url: doc.source_url,
              product: doc.product,
              version: doc.version,
              doc_type: doc.doc_type,
              retrieved_at: doc.retrieved_at ?? '2026-12-13T10:00:00Z',
              position: c.position,
              heading_path: c.heading_path,
              content: c.content,
              token_count: c.token_count,
              semantic_score: 0.91,
              fts_score: 0.88,
              exact_score: 0.94,
              rrf_score: 0.049,
            };
          });
        return { data: matched, error: null };
      },
      from(table: string) {
        let op: 'select' | 'insert' | 'update' | 'delete' | 'upsert' = 'select';
        let payload: Record<string, unknown> | Array<Record<string, unknown>> = {};
        let countOnly = false;
        const eqFilters: Array<[string, unknown]> = [];
        const gteFilters: Array<[string, unknown]> = [];
        const inFilters: Array<[string, unknown[]]> = [];
        let limitVal: number | undefined;
        let rangeWindow: [number, number] | undefined;

        const applyFilters = (rows: InMemoryRow[]) =>
          rows.filter((row) => {
            for (const [k, v] of eqFilters) {
              if (row[k] !== v) return false;
            }
            for (const [k, v] of gteFilters) {
              const rowVal = row[k];
              if (typeof rowVal === 'number' && typeof v === 'number') {
                if (rowVal < v) return false;
              } else if (String(rowVal ?? '') < String(v ?? '')) {
                return false;
              }
            }
            for (const [k, list] of inFilters) {
              if (!list.includes(row[k])) return false;
            }
            return true;
          });

        const hydrateJoins = (row: InMemoryRow): InMemoryRow => {
          const cloned: InMemoryRow = { ...row };
          if (table === 'chunks') {
            cloned.documents = tables.documents!.find((d) => d.id === row.document_id) ?? null;
          } else if (table === 'messages') {
            cloned.message_citations = tables.message_citations!.filter(
              (mc) => mc.message_id === row.id
            );
          } else if (table === 'feedback') {
            cloned.messages = tables.messages!.find((m) => m.id === row.message_id) ?? null;
          } else if (table === 'eval_results') {
            cloned.eval_questions =
              tables.eval_questions!.find((q) => q.id === row.question_id) ?? null;
            cloned.eval_scores = tables.eval_scores!.filter((s) => s.result_id === row.id);
          }
          return cloned;
        };

        const execute = (): { data: InMemoryRow[]; count: number | null; error: null } => {
          const allRows = tables[table]!;
          const now = new Date().toISOString();

          if (op === 'insert') {
            const list = Array.isArray(payload) ? payload : [payload];
            const inserted = list.map((item) => {
              const row: InMemoryRow = {
                id: nextUuid(),
                created_at: now,
                updated_at: now,
                ...item,
              };
              allRows.push(row);
              return hydrateJoins(row);
            });
            return { data: inserted, count: null, error: null };
          }

          if (op === 'upsert') {
            const list = Array.isArray(payload) ? payload : [payload];
            const upserted: InMemoryRow[] = [];
            for (const item of list) {
              const existing = allRows.find(
                (r) =>
                  (table === 'feedback' &&
                    r.message_id === item.message_id &&
                    r.user_id === item.user_id) ||
                  (table === 'eval_scores' &&
                    r.result_id === item.result_id &&
                    r.reviewer_id === item.reviewer_id) ||
                  (table === 'chunks' &&
                    r.document_id === item.document_id &&
                    r.position === item.position)
              );
              if (existing) {
                Object.assign(existing, item, { updated_at: now });
                upserted.push(hydrateJoins(existing));
              } else {
                const created: InMemoryRow = {
                  id: nextUuid(),
                  created_at: now,
                  updated_at: now,
                  ...item,
                };
                allRows.push(created);
                upserted.push(hydrateJoins(created));
              }
            }
            return { data: upserted, count: null, error: null };
          }

          const scoped = applyFilters(visibleRows(table, actorId, isService));

          if (op === 'update') {
            const patch = payload as Record<string, unknown>;
            for (const row of scoped) {
              Object.assign(row, patch, { updated_at: now });
            }
            return { data: scoped.map(hydrateJoins), count: null, error: null };
          }

          if (op === 'delete') {
            const deleteIds = new Set(scoped.map((r) => r.id));
            tables[table] = allRows.filter((r) => !deleteIds.has(r.id));
            return { data: scoped, count: null, error: null };
          }

          if (countOnly) {
            return { data: [], count: scoped.length, error: null };
          }

          let out = scoped.map(hydrateJoins);
          if (rangeWindow) {
            out = out.slice(rangeWindow[0], rangeWindow[1] + 1);
          } else if (limitVal !== undefined) {
            out = out.slice(0, limitVal);
          }
          return { data: out, count: null, error: null };
        };

        const chain = {
          select(_cols?: string, opts?: { count?: string; head?: boolean }) {
            if (opts?.count === 'exact' || opts?.head) countOnly = true;
            return chain;
          },
          insert(p: Record<string, unknown> | Array<Record<string, unknown>>) {
            op = 'insert';
            payload = p;
            return chain;
          },
          upsert(p: Record<string, unknown> | Array<Record<string, unknown>>) {
            op = 'upsert';
            payload = p;
            return chain;
          },
          update(p: Record<string, unknown>) {
            op = 'update';
            payload = p;
            return chain;
          },
          delete() {
            op = 'delete';
            return chain;
          },
          eq(col: string, val: unknown) {
            eqFilters.push([col, val]);
            return chain;
          },
          in(col: string, vals: unknown[]) {
            inFilters.push([col, vals]);
            return chain;
          },
          gte(col: string, val: unknown) {
            gteFilters.push([col, val]);
            return chain;
          },
          order() {
            return chain;
          },
          limit(n: number) {
            limitVal = n;
            return chain;
          },
          range(from: number, to: number) {
            rangeWindow = [from, to];
            return chain;
          },
          single() {
            const res = execute();
            const first = res.data[0] ?? null;
            return Promise.resolve({
              data: first,
              error: first ? null : { code: 'PGRST116', message: 'Not found' },
            });
          },
          maybeSingle() {
            const res = execute();
            return Promise.resolve({ data: res.data[0] ?? null, error: null });
          },
          then<TResult1 = unknown>(
            onfulfilled?: ((value: unknown) => TResult1 | PromiseLike<TResult1>) | null
          ) {
            return Promise.resolve(execute()).then(onfulfilled);
          },
        };

        return chain;
      },
    } as unknown as SupabaseClient;
  }

  return {
    createAuthClient: () => makeClient(null, false),
    createUserClient: (token: string) => {
      if (token === 'token-admin') return makeClient(ADMIN_ID, false);
      if (token === 'token-user-a') return makeClient(USER_A_ID, false);
      if (token === 'token-user-b') return makeClient(USER_B_ID, false);
      return makeClient(null, false);
    },
    createAdminClient: () => makeClient(ADMIN_ID, true),
  };
}

describe('End-to-End Stateful API Lifecycle (Ingest -> Chat SSE -> Sources -> History -> Logs -> Eval)', () => {
  beforeEach(() => {
    resetEphemeralQuotaTracker();
  });

  it('completes a full multi-user knowledge lifecycle end-to-end without skipping layers', async () => {
    const supabaseFactory = createStatefulSupabaseFactory();

    const embedder: EmbeddingProvider = {
      modelName: 'gemini-embedding-2',
      dimensions: 768,
      async embedOne() {
        return new Array<number>(768).fill(0.05);
      },
      async embedBatch(inputs) {
        return inputs.map(() => new Array<number>(768).fill(0.05));
      },
    };

    const answerProvider: AnswerProvider = {
      modelName: 'gemini-3.8-flash',
      async *streamAnswer() {
        yield {
          type: 'delta',
          text: [
            '## Summary',
            'DNS Event ID 1014 occurs when configured forwarders time out [S1].',
            '',
            '## Checks in order',
            '1. Run `Resolve-DnsName learn.microsoft.com` to test resolution [S1].',
            '',
            '## Sources',
            '- [S1] DNS Client 1014 Guide',
          ].join('\n'),
        };
        yield { type: 'done', finishReason: 'STOP' };
      },
    };

    const app = createApp({
      env: testEnv,
      supabaseFactory,
      embedder,
      answerProvider,
    });

    // 1. Admin uploads and indexes an official Markdown runbook
    const markdownRunbook = [
      '# DNS Client 1014 Troubleshooting',
      '',
      '## Root Cause Checks',
      'Event ID 1014 occurs when DNS servers do not respond within timeout.',
      '',
      '```powershell',
      'Resolve-DnsName learn.microsoft.com',
      '```',
    ].join('\n');

    const uploadRes = await request(app)
      .post('/api/v1/admin/documents/upload')
      .set('Authorization', 'Bearer token-admin')
      .attach('file', Buffer.from(markdownRunbook, 'utf8'), {
        filename: 'dns-1014.md',
        contentType: 'text/markdown',
      })
      .field('title', 'DNS Client 1014 Guide')
      .field('sourceUrl', 'https://learn.microsoft.com/en-us/dns-1014')
      .field('product', 'Windows Server')
      .field('version', '2022');

    expect(uploadRes.status).toBe(201);
    expect(uploadRes.body.ingestion.action).toBe('indexed');
    expect(uploadRes.body.ingestion.chunkCount).toBeGreaterThanOrEqual(1);
    const documentId = uploadRes.body.ingestion.documentId as string;

    // 2. User A asks a question -> streamed SSE response references [S1] from indexed chunk
    const chatRes = await request(app)
      .post('/api/v1/chat')
      .set('Authorization', 'Bearer token-user-a')
      .send({
        question: 'How do I check DNS Event ID 1014 timeouts on Windows Server 2022?',
        productFilter: 'Windows Server',
        versionFilter: '2022',
      });

    expect(chatRes.status).toBe(200);
    expect(chatRes.headers['content-type']).toContain('text/event-stream');
    expect(chatRes.text).toContain('event: citations');
    expect(chatRes.text).toContain('event: done');

    // Parse SSE done payload & meta payload cleanly
    const metaMatch = /event: meta\ndata: (.+)\n/.exec(chatRes.text);
    const citationsMatch = /event: citations\ndata: (.+)\n/.exec(chatRes.text);
    const doneMatch = /event: done\ndata: (.+)\n/.exec(chatRes.text);
    expect(metaMatch).not.toBeNull();
    expect(citationsMatch).not.toBeNull();
    expect(doneMatch).not.toBeNull();

    const conversationId = JSON.parse(metaMatch![1]!).conversationId as string;
    const citations = JSON.parse(citationsMatch![1]!).citations as Array<{ chunkId: string }>;
    const assistantMessageId = JSON.parse(doneMatch![1]!).messageId as string;
    expect(assistantMessageId).toBeTruthy();
    expect(citations).toHaveLength(1);

    // 3. User A inspects the cited chunk and submits thumbs-up feedback
    const chunkRes = await request(app)
      .get(`/api/v1/chunks/${citations[0]!.chunkId}`)
      .set('Authorization', 'Bearer token-user-a');
    expect(chunkRes.status).toBe(200);
    expect(chunkRes.body.chunk.document_id).toBe(documentId);
    expect(chunkRes.body.chunk.content).toContain('Event ID 1014');

    const fbRes = await request(app)
      .post(`/api/v1/messages/${assistantMessageId}/feedback`)
      .set('Authorization', 'Bearer token-user-a')
      .send({ rating: 1, comment: 'Exact match with PowerShell check' });
    expect(fbRes.status).toBe(200);

    // 4. User A renames & loads history; User B cannot access User A's conversation
    const renameRes = await request(app)
      .patch(`/api/v1/conversations/${conversationId}`)
      .set('Authorization', 'Bearer token-user-a')
      .send({ title: 'DNS 1014 Runbook Resolved' });
    expect(renameRes.status).toBe(200);

    const historyRes = await request(app)
      .get(`/api/v1/conversations/${conversationId}/messages`)
      .set('Authorization', 'Bearer token-user-a');
    expect(historyRes.status).toBe(200);
    expect(historyRes.body.messages.length).toBeGreaterThanOrEqual(2);

    const userBCrossRead = await request(app)
      .get(`/api/v1/conversations/${conversationId}/messages`)
      .set('Authorization', 'Bearer token-user-b');
    expect(userBCrossRead.status).toBe(404);

    // 5. User A redacts and troubleshoots a synthetic log against the indexed runbook
    const analyzeRes = await request(app)
      .post('/api/v1/logs/analyze')
      .set('Authorization', 'Bearer token-user-a')
      .send({
        filename: 'dns-e2e.log',
        content:
          '2026-12-13T10:14:05Z ERROR Event ID 1014 timeout against dc01.corp.local (10.1.2.3)',
      });
    expect(analyzeRes.status).toBe(200);
    expect(analyzeRes.body.analysis.externalCallMade).toBe(false);

    const troubleshootRes = await request(app)
      .post('/api/v1/logs/troubleshoot')
      .set('Authorization', 'Bearer token-user-a')
      .send({
        filename: 'dns-e2e.log',
        approvedRedactedText: analyzeRes.body.analysis.redactedText,
        productFilter: 'Windows Server',
      });
    expect(troubleshootRes.status).toBe(200);
    expect(troubleshootRes.body.troubleshooting.citations).toHaveLength(1);

    // 6. Admin reviews feedback and runs an evaluation cycle + CSV export
    const adminFbRes = await request(app)
      .get('/api/v1/admin/feedback')
      .set('Authorization', 'Bearer token-admin');
    expect(adminFbRes.status).toBe(200);
    expect(adminFbRes.body.feedback).toHaveLength(1);

    const createQRes = await request(app)
      .post('/api/v1/admin/evaluation/questions')
      .set('Authorization', 'Bearer token-admin')
      .send({
        category: 'error_message',
        product: 'Windows Server',
        version: '2022',
        symptom: 'Event ID 1014 timeout',
        questionText: 'How to verify DNS Event ID 1014 timeouts on Windows Server 2022?',
        expectedChecks: 'Resolve-DnsName',
        expectedSource: 'DNS Client 1014 Guide',
        isUnsupported: false,
        split: 'test',
      });
    expect(createQRes.status).toBe(201);

    const createRunRes = await request(app)
      .post('/api/v1/admin/evaluation/runs')
      .set('Authorization', 'Bearer token-admin')
      .send({ name: 'E2E Verification Run', mode: 'hybrid' });
    expect(createRunRes.status).toBe(202);
    const runId = createRunRes.body.run.id as string;

    const execRunRes = await request(app)
      .post(`/api/v1/admin/evaluation/runs/${runId}/execute`)
      .set('Authorization', 'Bearer token-admin');
    expect(execRunRes.status).toBe(200);
    expect(execRunRes.body.results).toHaveLength(1);
    const resultId = execRunRes.body.results[0].id as string;

    const scoreRes = await request(app)
      .post(`/api/v1/admin/evaluation/results/${resultId}/scores`)
      .set('Authorization', 'Bearer token-admin')
      .send({ correctness: 2, clarity: 2, notes: 'Clean verified citation' });
    expect(scoreRes.status).toBe(200);

    const csvRes = await request(app)
      .get(`/api/v1/admin/evaluation/runs/${runId}/export`)
      .set('Authorization', 'Bearer token-admin');
    expect(csvRes.status).toBe(200);
    expect(csvRes.headers['content-type']).toContain('text/csv');
    expect(csvRes.text).toContain('E2E Verification Run');
  });
});
