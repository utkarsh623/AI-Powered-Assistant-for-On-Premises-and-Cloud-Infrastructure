import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import type { AppEnv } from '../config/env.js';

export type UserRole = 'user' | 'admin';

export interface SupabaseClientFactory {
  createAuthClient(): SupabaseClient;
  createUserClient(accessToken: string): SupabaseClient;
  createAdminClient(): SupabaseClient;
}

export function createSupabaseClientFactory(env: AppEnv): SupabaseClientFactory {
  const clientAuthOptions = {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
    },
  };

  return {
    createAuthClient(): SupabaseClient {
      return createClient(env.SUPABASE_URL, env.SUPABASE_PUBLISHABLE_KEY, clientAuthOptions);
    },

    createUserClient(accessToken: string): SupabaseClient {
      return createClient(env.SUPABASE_URL, env.SUPABASE_PUBLISHABLE_KEY, {
        ...clientAuthOptions,
        global: {
          headers: {
            Authorization: `Bearer ${accessToken}`,
          },
        },
      });
    },

    createAdminClient(): SupabaseClient {
      return createClient(env.SUPABASE_URL, env.SUPABASE_SECRET_KEY, clientAuthOptions);
    },
  };
}
