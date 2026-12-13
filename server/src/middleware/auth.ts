import type { NextFunction, Request, Response } from 'express';
import type { SupabaseClientFactory, UserRole } from '../services/supabase.js';
import { forbidden, mapSupabaseError, unauthorized } from '../utils/errors.js';

function extractBearerToken(headerValue: string | undefined): string | null {
  if (!headerValue) {
    return null;
  }
  const match = /^Bearer\s+(.+)$/i.exec(headerValue.trim());
  const token = match?.[1]?.trim();
  return token && token.length > 0 ? token : null;
}

export function createRequireAuth(supabaseFactory: SupabaseClientFactory) {
  return async (req: Request, _res: Response, next: NextFunction): Promise<void> => {
    const token = extractBearerToken(req.header('authorization'));
    if (!token) {
      next(unauthorized('Missing or malformed Bearer token'));
      return;
    }

    const authClient = supabaseFactory.createAuthClient();
    const {
      data: { user },
      error: authError,
    } = await authClient.auth.getUser(token);

    if (authError || !user) {
      next(unauthorized('Invalid or expired authentication token'));
      return;
    }

    const userClient = supabaseFactory.createUserClient(token);
    const { data: profile, error: profileError } = await userClient
      .from('profiles')
      .select('id, name, role')
      .eq('id', user.id)
      .single();

    if (profileError || !profile) {
      if (profileError && profileError.code !== 'PGRST116') {
        next(mapSupabaseError(profileError));
        return;
      }
      next(unauthorized('User profile is missing or inaccessible'));
      return;
    }

    const role: UserRole = profile.role === 'admin' ? 'admin' : 'user';
    req.auth = {
      userId: user.id,
      email: user.email ?? null,
      name: typeof profile.name === 'string' ? profile.name : '',
      role,
      accessToken: token,
      userClient,
    };

    next();
  };
}

export function requireRole(requiredRole: UserRole) {
  return (req: Request, _res: Response, next: NextFunction): void => {
    if (!req.auth) {
      next(unauthorized());
      return;
    }
    if (req.auth.role !== requiredRole) {
      next(forbidden('Administrator access required'));
      return;
    }
    next();
  };
}

export function getAuthContext(req: Request) {
  if (!req.auth) {
    throw unauthorized();
  }
  return req.auth;
}
