import { existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';

const localEnvPath = resolve(import.meta.dirname, '../.env');
if (existsSync(localEnvPath) && typeof process.loadEnvFile === 'function') {
  process.loadEnvFile(localEnvPath);
}

function requireEnv(name: string): string {
  const value = process.env[name]?.trim();
  if (!value) {
    throw new Error(
      `Missing ${name}. Configure server/.env with live Supabase credentials before running npm run test:rls.`
    );
  }
  return value;
}

interface TestUserSession {
  id: string;
  email: string;
  client: SupabaseClient;
}

async function createAuthenticatedUser(
  adminClient: SupabaseClient,
  supabaseUrl: string,
  publishableKey: string,
  email: string,
  password: string,
  name: string,
  role: 'user' | 'admin'
): Promise<TestUserSession> {
  const { data: created, error: createError } = await adminClient.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { name, role: 'admin' }, // Intentionally attempt role injection via metadata
  });
  if (createError || !created.user) {
    throw new Error(`Failed creating test user ${email}: ${createError?.message ?? 'unknown'}`);
  }

  const userId = created.user.id;
  if (role === 'admin') {
    const { error: promoteError } = await adminClient
      .from('profiles')
      .update({ role: 'admin' })
      .eq('id', userId);
    if (promoteError) {
      throw new Error(`Failed promoting test admin ${email}: ${promoteError.message}`);
    }
  }

  const client = createClient(supabaseUrl, publishableKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { error: signInError } = await client.auth.signInWithPassword({ email, password });
  if (signInError) {
    throw new Error(`Failed signing in test user ${email}: ${signInError.message}`);
  }

  return { id: userId, email, client };
}

describe('Live Supabase RLS and Hybrid Search Isolation', () => {
  let supabaseUrl = '';
  let publishableKey = '';
  let secretKey = '';

  let adminServiceClient: SupabaseClient;
  let anonClient: SupabaseClient;
  let userA: TestUserSession;
  let userB: TestUserSession;
  let adminUser: TestUserSession;

  let docReadyId = '';
  let docPendingId = '';
  let readyChunkId = '';
  let userAConversationId = '';
  let userAMessageId = '';
  let userAFeedbackId = '';

  const runSuffix = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  const createdUserIds: string[] = [];
  const createdDocIds: string[] = [];

  beforeAll(async () => {
    supabaseUrl = requireEnv('SUPABASE_URL');
    publishableKey = requireEnv('SUPABASE_PUBLISHABLE_KEY');
    secretKey = requireEnv('SUPABASE_SECRET_KEY');

    adminServiceClient = createClient(supabaseUrl, secretKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    anonClient = createClient(supabaseUrl, publishableKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const password = `RlsTest!${runSuffix}_Pass9`;
    userA = await createAuthenticatedUser(
      adminServiceClient,
      supabaseUrl,
      publishableKey,
      `rls-user-a-${runSuffix}@example.com`,
      password,
      'User A',
      'user'
    );
    createdUserIds.push(userA.id);

    userB = await createAuthenticatedUser(
      adminServiceClient,
      supabaseUrl,
      publishableKey,
      `rls-user-b-${runSuffix}@example.com`,
      password,
      'User B',
      'user'
    );
    createdUserIds.push(userB.id);

    adminUser = await createAuthenticatedUser(
      adminServiceClient,
      supabaseUrl,
      publishableKey,
      `rls-admin-${runSuffix}@example.com`,
      password,
      'Admin User',
      'admin'
    );
    createdUserIds.push(adminUser.id);
  });

  afterAll(async () => {
    if (!adminServiceClient) return;
    if (createdDocIds.length > 0) {
      await adminServiceClient.from('documents').delete().in('id', createdDocIds);
    }
    for (const userId of createdUserIds) {
      await adminServiceClient.auth.admin.deleteUser(userId);
    }
  });

  it('ignores client metadata role injection and prevents self-promotion', async () => {
    const { data: profileA, error: selectErr } = await userA.client
      .from('profiles')
      .select('id, name, role')
      .eq('id', userA.id)
      .single();

    expect(selectErr).toBeNull();
    expect(profileA?.role).toBe('user');

    const { error: promoteErr } = await userA.client
      .from('profiles')
      .update({ role: 'admin' })
      .eq('id', userA.id);
    expect(promoteErr).not.toBeNull();

    const { data: renamed, error: renameErr } = await userA.client
      .from('profiles')
      .update({ name: 'User A Updated' })
      .eq('id', userA.id)
      .select('name, role')
      .single();
    expect(renameErr).toBeNull();
    expect(renamed?.name).toBe('User A Updated');
    expect(renamed?.role).toBe('user');

    const { data: crossProfile } = await userB.client
      .from('profiles')
      .select('id')
      .eq('id', userA.id);
    expect(crossProfile ?? []).toHaveLength(0);
  });

  it('blocks anonymous access to all tables', async () => {
    const { data: docs, error: docsErr } = await anonClient.from('documents').select('id');
    expect(docsErr ?? null).not.toBeNull();
    expect(docs).toBeNull();

    const { data: convs, error: convsErr } = await anonClient.from('conversations').select('id');
    expect(convsErr ?? null).not.toBeNull();
    expect(convs).toBeNull();
  });

  it('prevents normal users from performing admin document, eval, or storage actions', async () => {
    const { error: userInsertDocErr } = await userA.client.from('documents').insert({
      title: 'Unauthorized Doc',
      product: 'Windows Server',
      version: '2022',
      doc_type: 'markdown',
      content_hash: `unauth-${runSuffix}`,
      status: 'ready',
    });
    expect(userInsertDocErr).not.toBeNull();

    const { error: userInsertEvalErr } = await userA.client.from('eval_questions').insert({
      category: 'setup',
      product: 'Azure',
      version: 'latest',
      symptom: 'test',
      question_text: 'test',
      expected_checks: 'test',
    });
    expect(userInsertEvalErr).not.toBeNull();

    const { error: storageUploadErr } = await userA.client.storage
      .from('knowledge-docs')
      .upload(`unauth-${runSuffix}.txt`, new Blob(['denied'], { type: 'text/plain' }));
    expect(storageUploadErr).not.toBeNull();

    // Admin creates ready and pending documents
    const { data: readyDoc, error: readyDocErr } = await adminUser.client
      .from('documents')
      .insert({
        title: `WinRM Troubleshooting ${runSuffix}`,
        source_url: 'https://learn.microsoft.com/en-us/windows-server/',
        product: 'Windows Server',
        version: '2022',
        doc_type: 'markdown',
        content_hash: `ready-${runSuffix}`,
        status: 'ready',
        created_by: adminUser.id,
      })
      .select('id')
      .single();
    expect(readyDocErr).toBeNull();
    docReadyId = readyDoc!.id;
    createdDocIds.push(docReadyId);

    const { data: pendingDoc, error: pendingDocErr } = await adminUser.client
      .from('documents')
      .insert({
        title: `Pending Doc ${runSuffix}`,
        product: 'Azure',
        version: 'latest',
        doc_type: 'markdown',
        content_hash: `pending-${runSuffix}`,
        status: 'pending',
        created_by: adminUser.id,
      })
      .select('id')
      .single();
    expect(pendingDocErr).toBeNull();
    docPendingId = pendingDoc!.id;
    createdDocIds.push(docPendingId);

    // Normal user sees ready doc, NOT pending doc
    const { data: userVisibleDocs } = await userA.client
      .from('documents')
      .select('id, status')
      .in('id', [docReadyId, docPendingId]);
    expect(userVisibleDocs?.map((d) => d.id)).toEqual([docReadyId]);

    // Admin inserts chunk with 768-dim embedding and error code
    const unitVec = Array.from({ length: 768 }, (_, idx) => (idx === 0 ? 1 : 0));
    const { data: chunkRow, error: chunkErr } = await adminUser.client
      .from('chunks')
      .insert({
        document_id: docReadyId,
        position: 0,
        heading_path: 'DNS > Error 0x80070005',
        content: `Check DNS forwarders and WinRM permission error 0x80070005 on port 5985 (${runSuffix}).`,
        token_count: 14,
        embedding: JSON.stringify(unitVec),
      })
      .select('id')
      .single();
    expect(chunkErr).toBeNull();
    readyChunkId = chunkRow!.id;

    // Normal user cannot update or delete the document
    const { data: deletedRows } = await userA.client
      .from('documents')
      .delete()
      .eq('id', docReadyId)
      .select('id');
    expect(deletedRows ?? []).toHaveLength(0);
  });

  it('prevents User B from reading or modifying User A conversations, messages, citations, and feedback', async () => {
    const { data: convA, error: convErr } = await userA.client
      .from('conversations')
      .insert({
        user_id: userA.id,
        title: 'User A Private DNS Issue',
        product_filter: 'Windows Server',
      })
      .select('id')
      .single();
    expect(convErr).toBeNull();
    userAConversationId = convA!.id;

    const { data: msgA, error: msgErr } = await userA.client
      .from('messages')
      .insert({
        conversation_id: userAConversationId,
        role: 'assistant',
        mode: 'rag',
        status: 'answered',
        content: 'Check DNS service status [S1].',
      })
      .select('id')
      .single();
    expect(msgErr).toBeNull();
    userAMessageId = msgA!.id;

    const { error: citErr } = await userA.client.from('message_citations').insert({
      message_id: userAMessageId,
      chunk_id: readyChunkId,
      citation_label: 'S1',
      rank: 1,
      score: 0.9,
    });
    expect(citErr).toBeNull();

    const { data: fbA, error: fbErr } = await userA.client
      .from('feedback')
      .insert({
        message_id: userAMessageId,
        user_id: userA.id,
        rating: 1,
        comment: 'Clear steps',
      })
      .select('id')
      .single();
    expect(fbErr).toBeNull();
    userAFeedbackId = fbA!.id;

    // User B read checks
    const { data: bConvs } = await userB.client
      .from('conversations')
      .select('id')
      .eq('id', userAConversationId);
    expect(bConvs ?? []).toHaveLength(0);

    const { data: bMsgs } = await userB.client
      .from('messages')
      .select('id')
      .eq('id', userAMessageId);
    expect(bMsgs ?? []).toHaveLength(0);

    const { data: bCits } = await userB.client
      .from('message_citations')
      .select('id')
      .eq('message_id', userAMessageId);
    expect(bCits ?? []).toHaveLength(0);

    const { data: bFeedback } = await userB.client
      .from('feedback')
      .select('id')
      .eq('id', userAFeedbackId);
    expect(bFeedback ?? []).toHaveLength(0);

    // User B mutation checks
    const { data: bUpdatedConv } = await userB.client
      .from('conversations')
      .update({ title: 'Hijacked' })
      .eq('id', userAConversationId)
      .select('id');
    expect(bUpdatedConv ?? []).toHaveLength(0);

    const { error: bInjectMsgErr } = await userB.client.from('messages').insert({
      conversation_id: userAConversationId,
      role: 'user',
      content: 'Injected prompt',
    });
    expect(bInjectMsgErr).not.toBeNull();

    const { error: bInjectFbErr } = await userB.client.from('feedback').insert({
      message_id: userAMessageId,
      user_id: userB.id,
      rating: -1,
      comment: 'Cross-tenant tamper',
    });
    expect(bInjectFbErr).not.toBeNull();

    const { data: bDeletedConv } = await userB.client
      .from('conversations')
      .delete()
      .eq('id', userAConversationId)
      .select('id');
    expect(bDeletedConv ?? []).toHaveLength(0);
  });

  it('executes hybrid_search with RRF and product/version filtering for authenticated users', async () => {
    const queryVec = Array.from({ length: 768 }, (_, idx) => (idx === 0 ? 1 : 0));

    const { data: matched, error: searchErr } = await userA.client.rpc('hybrid_search', {
      query_text: 'WinRM DNS error 0x80070005',
      query_embedding: JSON.stringify(queryVec),
      exact_terms: ['0x80070005', '5985'],
      filter_product: 'Windows Server',
      filter_version: '2022',
      match_count: 5,
    });

    expect(searchErr).toBeNull();
    expect(Array.isArray(matched)).toBe(true);
    expect(matched!.some((row: { chunk_id: string }) => row.chunk_id === readyChunkId)).toBe(true);

    const { data: filteredOut, error: filterErr } = await userA.client.rpc('hybrid_search', {
      query_text: 'WinRM DNS error 0x80070005',
      query_embedding: JSON.stringify(queryVec),
      exact_terms: ['0x80070005'],
      filter_product: 'Citrix',
      filter_version: null,
      match_count: 5,
    });

    expect(filterErr).toBeNull();
    expect(
      (filteredOut ?? []).some((row: { chunk_id: string }) => row.chunk_id === readyChunkId)
    ).toBe(false);
  });

  it('blocks normal users from reading or modifying ingestion_jobs, eval_runs, eval_results, and eval_scores', async () => {
    const { data: runRow, error: runCreateErr } = await adminUser.client
      .from('eval_runs')
      .insert({
        name: `RLS Check Run ${runSuffix}`,
        mode: 'hybrid',
        chat_model: 'gemini-3.8-flash',
        embed_model: 'gemini-embedding-2',
        status: 'completed',
        created_by: adminUser.id,
      })
      .select('id')
      .single();
    expect(runCreateErr).toBeNull();

    const { data: questionRow, error: qCreateErr } = await adminUser.client
      .from('eval_questions')
      .insert({
        category: 'troubleshooting',
        product: 'Windows Server',
        version: '2022',
        symptom: 'RLS synthetic symptom',
        question_text: `RLS synthetic question ${runSuffix}`,
        expected_checks: 'Check DNS forwarding',
        split: 'tuning',
        created_by: adminUser.id,
      })
      .select('id')
      .single();
    expect(qCreateErr).toBeNull();

    const { data: resultRow, error: resCreateErr } = await adminUser.client
      .from('eval_results')
      .insert({
        run_id: runRow!.id,
        question_id: questionRow!.id,
        answer: 'Synthetic RLS eval answer [S1]',
        status: 'answered',
        latency_ms: 120,
      })
      .select('id')
      .single();
    expect(resCreateErr).toBeNull();

    const { data: scoreRow, error: scoreCreateErr } = await adminUser.client
      .from('eval_scores')
      .insert({
        result_id: resultRow!.id,
        reviewer_id: adminUser.id,
        correctness: 2,
        clarity: 2,
        is_ai_judge: false,
      })
      .select('id')
      .single();
    expect(scoreCreateErr).toBeNull();

    const { data: jobRow, error: jobErr } = await adminUser.client
      .from('ingestion_jobs')
      .insert({
        document_id: docReadyId,
        status: 'completed',
        stage: 'completed',
        started_by: adminUser.id,
      })
      .select('id')
      .single();
    expect(jobErr).toBeNull();

    try {
      const { data: userJobs } = await userA.client
        .from('ingestion_jobs')
        .select('id')
        .eq('id', jobRow!.id);
      expect(userJobs ?? []).toHaveLength(0);

      const { data: userRuns } = await userA.client
        .from('eval_runs')
        .select('id')
        .eq('id', runRow!.id);
      expect(userRuns ?? []).toHaveLength(0);

      const { data: userResults } = await userA.client
        .from('eval_results')
        .select('id')
        .eq('run_id', runRow!.id);
      expect(userResults ?? []).toHaveLength(0);

      const { data: userScores } = await userA.client
        .from('eval_scores')
        .select('id')
        .eq('id', scoreRow!.id);
      expect(userScores ?? []).toHaveLength(0);

      const { error: userWriteScoreErr } = await userA.client.from('eval_scores').insert({
        result_id: resultRow!.id,
        reviewer_id: userA.id,
        correctness: 2,
        clarity: 2,
        is_ai_judge: false,
      });
      expect(userWriteScoreErr).not.toBeNull();

      const { error: anonRunsErr } = await anonClient.from('eval_runs').select('id');
      expect(anonRunsErr).not.toBeNull();
    } finally {
      await adminServiceClient.from('eval_runs').delete().eq('id', runRow!.id);
      await adminServiceClient.from('eval_questions').delete().eq('id', questionRow!.id);
    }
  });
});
