import { randomUUID } from 'node:crypto';
import { existsSync } from 'node:fs';
import { createClient } from '@supabase/supabase-js';
import { it, expect } from 'vitest';

if (existsSync('.env')) process.loadEnvFile('.env');

it('isolates chat turns, serializes the last quota slot and rolls back incomplete answers', async () => {
  const {
    SUPABASE_URL: url,
    SUPABASE_PUBLISHABLE_KEY: key,
    SUPABASE_SECRET_KEY: secret,
  } = process.env;
  if (!url || !key || !secret) throw new Error('Live Supabase test configuration required');
  const options = { auth: { persistSession: false, autoRefreshToken: false } };
  const admin = createClient(url, secret, options);
  const ids: string[] = [];
  async function createFixture() {
    const email = 'chat-turn-' + randomUUID() + '@example.com';
    const password = randomUUID() + 'Aa8!';
    const created = await admin.auth.admin.createUser({ email, password, email_confirm: true });
    if (created.error) throw created.error;
    ids.push(created.data.user.id);
    const client = createClient(url!, key!, options);
    const login = await client.auth.signInWithPassword({ email, password });
    if (login.error) throw login.error;
    return client;
  }
  try {
    const owner = await createFixture();
    const other = await createFixture();
    const [profileA, profileB] = await Promise.all([
      owner.rpc('infraassist_current_profile'),
      other.rpc('infraassist_current_profile'),
    ]);
    expect(profileA.data).toMatchObject({ id: ids[0], role: 'user' });
    expect(profileB.data).toMatchObject({ id: ids[1], role: 'user' });
    const start = {
      p_conversation_id: null,
      p_title: 'Test',
      p_question: 'First',
      p_mode: 'rag',
      p_product: null,
      p_version: null,
      p_limit: 1,
    };
    const attempts = await Promise.all([
      owner.rpc('begin_chat_turn', start),
      owner.rpc('begin_chat_turn', start),
    ]);
    for (const attempt of attempts) expect(attempt.error).toBeNull();
    expect(attempts.map((r) => r.data.status).sort()).toEqual(['ok', 'quota_exceeded']);
    const thread = attempts.find((r) => r.data.status === 'ok')!.data.conversationId;
    const followUp = { ...start, p_conversation_id: thread, p_question: 'Next', p_limit: 2 };
    const blocked = await other.rpc('begin_chat_turn', followUp);
    expect(blocked.data).toEqual({ status: 'not_found' });
    const answer = {
      p_conversation_id: thread,
      p_mode: 'rag',
      p_status: 'answered',
      p_content: 'Reply',
      p_latency_ms: 10,
      p_model: 'fixture',
      p_verified: true,
      p_citations: [],
    };
    expect((await other.rpc('save_chat_answer', answer)).error).toBeTruthy();
    const invalid = await owner.rpc('save_chat_answer', {
      ...answer,
      p_citations: [{ chunk_id: randomUUID(), citation_label: 'S1', rank: 1, score: 1 }],
    });
    expect(invalid.error).toBeTruthy();
    const saved = await owner.rpc('save_chat_answer', answer);
    expect(saved.error).toBeNull();
    const next = await owner.rpc('begin_chat_turn', followUp);
    expect(next.error).toBeNull();
    expect(next.data.history).toEqual([
      { role: 'user', content: 'First' },
      { role: 'assistant', content: 'Reply' },
    ]);
    const last = await Promise.all([
      owner.rpc('ai_usage', { p_consume: true, p_limit: 3 }),
      owner.rpc('begin_chat_turn', { ...followUp, p_limit: 3 }),
    ]);
    expect(last.map((r) => r.data?.status).sort()).toEqual(['ok', 'quota_exceeded']);
    const status = { p_consume: false, p_limit: 3 };
    expect((await other.rpc('ai_usage', status)).data.used).toBe(0);
    const deleted = await owner.from('conversations').delete().eq('id', thread);
    expect(deleted.error).toBeNull();
    expect((await owner.rpc('ai_usage', status)).data.used).toBe(3);
    expect((await owner.rpc('begin_chat_turn', { ...start, p_limit: 3 })).data.status).toBe(
      'quota_exceeded'
    );
  } finally {
    const cleanup = await Promise.all(ids.map((id) => admin.auth.admin.deleteUser(id)));
    for (const result of cleanup) expect(result.error).toBeNull();
  }
}, 60000);
