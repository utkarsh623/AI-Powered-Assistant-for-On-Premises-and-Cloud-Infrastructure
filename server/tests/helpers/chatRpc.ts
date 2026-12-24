import type { SupabaseClient } from '@supabase/supabase-js';

const logs = new Map<string, number>();
export function resetEphemeralQuotaTracker() {
  logs.clear();
}

// Mirror the database functions against the suites' existing per-user stores.
// The live RLS suite exercises the SQL itself, including transaction rollback.
export function fakeChatRpc(userId: string | null) {
  return async function (this: SupabaseClient, name: string, p: Record<string, unknown>) {
    if (name === 'infraassist_current_profile') {
      return this.from('profiles').select('id,name,role').eq('id', userId).single();
    }
    if (name === 'begin_chat_turn' || name === 'ai_usage') {
      const day = new Date();
      day.setUTCHours(0, 0, 0, 0);
      const { count, error } = await this.from('messages')
        .select('id', { count: 'exact', head: true })
        .eq('role', 'user')
        .gte('created_at', day.toISOString());
      if (error) return { data: null, error };
      const used = (count ?? 0) + (logs.get(userId!) ?? 0);
      if (name === 'ai_usage' && (!p.p_consume || used < Number(p.p_limit))) {
        if (p.p_consume) logs.set(userId!, (logs.get(userId!) ?? 0) + 1);
        return { data: { status: 'ok', used: used + Number(p.p_consume) }, error: null };
      }
      if (used >= Number(p.p_limit)) return { data: { status: 'quota_exceeded' }, error: null };
      let conversationId = p.p_conversation_id;
      let history: unknown[] = [];
      if (conversationId) {
        const existing = await this.from('conversations')
          .select('id')
          .eq('id', conversationId)
          .maybeSingle();
        if (!existing.data) return { data: { status: 'not_found' }, error: null };
        const messages = await this.from('messages')
          .select('role,content,status')
          .eq('conversation_id', conversationId);
        history = (messages.data ?? []).filter((m) => m.status !== 'error').slice(-6);
      } else {
        const created = await this.from('conversations')
          .insert({
            user_id: userId,
            title: p.p_title,
            product_filter: p.p_product,
            version_filter: p.p_version,
          })
          .select('id')
          .single();
        if (created.error) return created;
        conversationId = created.data.id;
      }
      const saved = await this.from('messages')
        .insert({
          conversation_id: conversationId,
          role: 'user',
          mode: p.p_mode,
          status: 'answered',
          content: p.p_question,
        })
        .select('id')
        .single();
      return {
        data: { status: 'ok', conversationId, userMessageId: saved.data?.id, history },
        error: saved.error,
      };
    }
    if (name === 'save_chat_answer') {
      const saved = await this.from('messages')
        .insert({
          conversation_id: p.p_conversation_id,
          role: 'assistant',
          mode: p.p_mode,
          status: p.p_status,
          content: p.p_content,
          latency_ms: p.p_latency_ms,
          model: p.p_model,
          citations_verified: p.p_verified,
        })
        .select('id')
        .single();
      if (saved.error) return saved;
      const citations = p.p_citations as Record<string, unknown>[];
      if (citations.length) {
        const result = await this.from('message_citations').insert(
          citations.map((c) => ({ ...c, message_id: saved.data.id }))
        );
        if (result.error) return result;
      }
      return { data: saved.data.id, error: null };
    }
    throw new Error('Unexpected RPC ' + name);
  };
}
