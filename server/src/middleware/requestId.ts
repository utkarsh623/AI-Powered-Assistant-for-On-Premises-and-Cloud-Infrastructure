import { randomUUID } from 'node:crypto';
import type { NextFunction, Request, Response } from 'express';
import type { Logger } from 'pino';

const SAFE_REQUEST_ID_RE = /^[A-Za-z0-9._-]{1,64}$/;

export function createRequestContextMiddleware(baseLogger: Logger) {
  return (req: Request, res: Response, next: NextFunction): void => {
    const incomingId = req.header('x-request-id')?.trim();
    const requestId = incomingId && SAFE_REQUEST_ID_RE.test(incomingId) ? incomingId : randomUUID();

    req.requestId = requestId;
    req.log = baseLogger.child({ requestId });
    res.setHeader('X-Request-Id', requestId);

    const startNs = process.hrtime.bigint();
    res.on('finish', () => {
      const durationMs = Number(process.hrtime.bigint() - startNs) / 1_000_000;
      req.log?.info(
        {
          method: req.method,
          path: req.path,
          statusCode: res.statusCode,
          durationMs: Math.round(durationMs * 100) / 100,
          userId: req.auth?.userId,
        },
        'http request completed'
      );
    });

    next();
  };
}
