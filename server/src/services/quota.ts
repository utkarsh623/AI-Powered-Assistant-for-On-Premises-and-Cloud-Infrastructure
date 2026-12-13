import type { SupabaseClient } from '@supabase/supabase-js';
import { mapSupabaseError, quotaExceeded } from '../utils/errors.js';

export interface QuotaStatus {
  dailyLimit: number;
  usedToday: number;
  remainingToday: number;
}

export function getUtcDayStartIso(now: Date = new Date()): string {
  return new Date(
    Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate())
  ).toISOString();
}

export async function getUserDailyQuotaStatus(
  userClient: SupabaseClient,
  dailyLimit: number,
  now: Date = new Date()
): Promise<QuotaStatus> {
  const dayStartIso = getUtcDayStartIso(now);
  const { count, error } = await userClient
    .from('messages')
    .select('id', { count: 'exact', head: true })
    .eq('role', 'user')
    .gte('created_at', dayStartIso);

  if (error) {
    throw mapSupabaseError(error);
  }

  const usedToday = count ?? 0;
  return {
    dailyLimit,
    usedToday,
    remainingToday: Math.max(0, dailyLimit - usedToday),
  };
}

export async function assertWithinDailyQuota(
  userClient: SupabaseClient,
  dailyLimit: number,
  now: Date = new Date()
): Promise<QuotaStatus> {
  const status = await getUserDailyQuotaStatus(userClient, dailyLimit, now);
  if (status.usedToday >= dailyLimit) {
    throw quotaExceeded(dailyLimit);
  }
  return status;
}
