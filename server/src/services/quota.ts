import type { SupabaseClient } from '@supabase/supabase-js';
import { mapSupabaseError, quotaExceeded } from '../utils/errors.js';

export interface QuotaStatus {
  dailyLimit: number;
  usedToday: number;
  remainingToday: number;
}

interface EphemeralUsageEntry {
  utcDay: string;
  count: number;
}

const MAX_TRACKED_USERS = 10_000;
const ephemeralQuotaUsage = new Map<string, EphemeralUsageEntry>();

export function getUtcDayStartIso(now: Date = new Date()): string {
  return new Date(
    Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate())
  ).toISOString();
}

function getUtcDayKey(now: Date): string {
  return getUtcDayStartIso(now).slice(0, 10);
}

export function getEphemeralQuotaCount(userId: string | undefined, now: Date = new Date()): number {
  if (!userId) return 0;
  const entry = ephemeralQuotaUsage.get(userId);
  if (!entry) return 0;
  if (entry.utcDay !== getUtcDayKey(now)) {
    ephemeralQuotaUsage.delete(userId);
    return 0;
  }
  return entry.count;
}

export function recordEphemeralQuotaUse(userId: string, now: Date = new Date()): void {
  const utcDay = getUtcDayKey(now);
  const existing = ephemeralQuotaUsage.get(userId);
  if (existing && existing.utcDay === utcDay) {
    existing.count += 1;
    return;
  }

  if (ephemeralQuotaUsage.size >= MAX_TRACKED_USERS) {
    for (const [key, val] of ephemeralQuotaUsage.entries()) {
      if (val.utcDay !== utcDay) {
        ephemeralQuotaUsage.delete(key);
      }
    }
    if (ephemeralQuotaUsage.size >= MAX_TRACKED_USERS) {
      const oldestKey = ephemeralQuotaUsage.keys().next().value;
      if (oldestKey !== undefined) {
        ephemeralQuotaUsage.delete(oldestKey);
      }
    }
  }

  ephemeralQuotaUsage.set(userId, { utcDay, count: 1 });
}

export function resetEphemeralQuotaTracker(): void {
  ephemeralQuotaUsage.clear();
}

export async function getUserDailyQuotaStatus(
  userClient: SupabaseClient,
  dailyLimit: number,
  now: Date = new Date(),
  userId?: string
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

  const persistentCount = count ?? 0;
  const ephemeralCount = getEphemeralQuotaCount(userId, now);
  const usedToday = persistentCount + ephemeralCount;

  return {
    dailyLimit,
    usedToday,
    remainingToday: Math.max(0, dailyLimit - usedToday),
  };
}

export async function assertWithinDailyQuota(
  userClient: SupabaseClient,
  dailyLimit: number,
  now: Date = new Date(),
  userId?: string
): Promise<QuotaStatus> {
  const status = await getUserDailyQuotaStatus(userClient, dailyLimit, now, userId);
  if (status.usedToday >= dailyLimit) {
    throw quotaExceeded(dailyLimit);
  }
  return status;
}
