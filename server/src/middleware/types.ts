import type { SupabaseClient } from '@supabase/supabase-js';
import type { Logger } from 'pino';
import type { UserRole } from '../services/supabase.js';

export interface AuthContext {
  userId: string;
  email: string | null;
  name: string;
  role: UserRole;
  accessToken: string;
  userClient: SupabaseClient;
}

declare module 'express-serve-static-core' {
  interface Request {
    requestId?: string;
    log?: Logger;
    auth?: AuthContext;
    validatedBody?: unknown;
    validatedParams?: unknown;
    validatedQuery?: unknown;
  }
}

export {};
