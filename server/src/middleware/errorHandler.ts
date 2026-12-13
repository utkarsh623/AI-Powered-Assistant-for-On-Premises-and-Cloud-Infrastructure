import type { NextFunction, Request, Response } from 'express';
import { MulterError } from 'multer';
import type { Logger } from 'pino';
import { ZodError } from 'zod';
import { AppError, type ErrorEnvelope } from '../utils/errors.js';

export function notFoundHandler(req: Request, res: Response): void {
  const body: ErrorEnvelope = {
    error: {
      code: 'NOT_FOUND',
      message: `Route ${req.method} ${req.path} was not found`,
      requestId: req.requestId ?? 'unknown',
    },
  };
  res.status(404).json(body);
}

export function createErrorHandler(baseLogger: Logger) {
  return (err: unknown, req: Request, res: Response, _next: NextFunction): void => {
    const requestId = req.requestId ?? 'unknown';
    const logger = req.log ?? baseLogger;

    if (res.headersSent) {
      logger.error({ err, requestId }, 'error occurred after headers were already sent');
      res.end();
      return;
    }

    if (err instanceof AppError) {
      if (err.statusCode >= 500) {
        logger.error({ err, requestId, code: err.code }, err.message);
      } else {
        logger.warn({ requestId, code: err.code, statusCode: err.statusCode }, err.message);
      }

      const body: ErrorEnvelope = {
        error: {
          code: err.code,
          message: err.expose ? err.message : 'An unexpected internal error occurred',
          requestId,
          ...(err.details !== undefined ? { details: err.details } : {}),
        },
      };
      res.status(err.statusCode).json(body);
      return;
    }

    if (err instanceof MulterError) {
      const message =
        err.code === 'LIMIT_FILE_SIZE'
          ? 'Uploaded file exceeds maximum allowed upload size'
          : `Upload failed: ${err.message}`;
      const body: ErrorEnvelope = {
        error: {
          code: 'VALIDATION_ERROR',
          message,
          requestId,
        },
      };
      res.status(400).json(body);
      return;
    }

    if (err instanceof ZodError) {
      const body: ErrorEnvelope = {
        error: {
          code: 'VALIDATION_ERROR',
          message: 'Validation failed',
          requestId,
          details: err.issues.map((i) => ({ path: i.path.join('.'), message: i.message })),
        },
      };
      res.status(400).json(body);
      return;
    }

    if (
      err instanceof SyntaxError &&
      'status' in err &&
      (err as { status?: number }).status === 400
    ) {
      const body: ErrorEnvelope = {
        error: {
          code: 'VALIDATION_ERROR',
          message: 'Malformed JSON request body',
          requestId,
        },
      };
      res.status(400).json(body);
      return;
    }

    logger.error({ err, requestId }, 'unhandled application error');
    const body: ErrorEnvelope = {
      error: {
        code: 'INTERNAL_ERROR',
        message: 'An unexpected internal error occurred',
        requestId,
      },
    };
    res.status(500).json(body);
  };
}
