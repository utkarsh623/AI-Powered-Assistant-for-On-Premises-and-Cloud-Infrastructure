import type { SupabaseClient } from '@supabase/supabase-js';
import { mapSupabaseError, quotaExceeded } from '../utils/errors.js';

export interface QuotaStatus {
  dailyLimit: number;
  usedToday: number;
  remainingToday: number;
}

// PostgreSQL serializes reservations with begin_chat_turn under the same profile lock.
export async function getUserDailyQuotaStatus(
  userClient: SupabaseClient,
  dailyLimit: number,
  consume = false
): Promise<QuotaStatus> {
  const { data, error } = await userClient.rpc('ai_usage', {
    p_limit: dailyLimit,
    p_consume: consume,
  });
  if (error) throw mapSupabaseError(error);
  if (data?.status === 'quota_exceeded') throw quotaExceeded(dailyLimit);
  if (data?.status !== 'ok' || !Number.isSafeInteger(data.used) || data.used < 0)
    throw new Error('Invalid daily usage result');
  return { dailyLimit, usedToday: data.used, remainingToday: Math.max(0, dailyLimit - data.used) };
}
