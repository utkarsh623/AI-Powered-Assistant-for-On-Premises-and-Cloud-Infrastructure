import type { Request, Response } from 'express';
import { ipKeyGenerator, rateLimit } from 'express-rate-limit';
import type { ErrorEnvelope } from '../utils/errors.js';

export interface RateLimitConfig {
  windowMs: number;
  limit: number;
  message?: string;
}

export function createPerUserRateLimiter(config: RateLimitConfig) {
  return rateLimit({
    windowMs: config.windowMs,
    limit: config.limit,
    standardHeaders: 'draft-8',
    legacyHeaders: false,
    keyGenerator: (req: Request): string => {
      if (req.auth?.userId) {
        return `user:${req.auth.userId}`;
      }
      return `ip:${ipKeyGenerator(req.ip ?? '127.0.0.1')}`;
    },
    handler: (req: Request, res: Response, _next, options): void => {
      const retryAfterSeconds = Math.max(1, Math.ceil(options.windowMs / 1000));
      res.setHeader('Retry-After', String(retryAfterSeconds));

      const body: ErrorEnvelope = {
        error: {
          code: 'RATE_LIMITED',
          message: config.message ?? 'Rate limit exceeded. Please wait before retrying.',
          requestId: req.requestId ?? 'unknown',
          details: { retryAfterSeconds },
        },
      };
      res.status(options.statusCode).json(body);
    },
  });
}
