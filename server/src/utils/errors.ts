export type ErrorCode =
  | 'VALIDATION_ERROR'
  | 'UNAUTHORIZED'
  | 'FORBIDDEN'
  | 'NOT_FOUND'
  | 'CONFLICT'
  | 'RATE_LIMITED'
  | 'QUOTA_EXCEEDED'
  | 'FEATURE_NOT_ENABLED'
  | 'CORS_ORIGIN_DENIED'
  | 'DATABASE_ERROR'
  | 'INTERNAL_ERROR';

export interface ErrorEnvelope {
  error: {
    code: ErrorCode;
    message: string;
    requestId: string;
    details?: unknown;
  };
}

export class AppError extends Error {
  public readonly statusCode: number;
  public readonly code: ErrorCode;
  public readonly details?: unknown;
  public readonly expose: boolean;

  constructor(
    statusCode: number,
    code: ErrorCode,
    message: string,
    options?: { details?: unknown; expose?: boolean; cause?: unknown }
  ) {
    super(message, options?.cause !== undefined ? { cause: options.cause } : undefined);
    this.name = 'AppError';
    this.statusCode = statusCode;
    this.code = code;
    this.details = options?.details;
    this.expose = options?.expose ?? statusCode < 500;
  }
}

export function badRequest(message: string, details?: unknown): AppError {
  return new AppError(400, 'VALIDATION_ERROR', message, { details });
}

export function unauthorized(message = 'Authentication required'): AppError {
  return new AppError(401, 'UNAUTHORIZED', message);
}

export function forbidden(message = 'Insufficient permissions'): AppError {
  return new AppError(403, 'FORBIDDEN', message);
}

export function notFound(message = 'Resource not found'): AppError {
  return new AppError(404, 'NOT_FOUND', message);
}

export function conflict(message: string): AppError {
  return new AppError(409, 'CONFLICT', message);
}

export function rateLimited(message = 'Too many requests, please try again later'): AppError {
  return new AppError(429, 'RATE_LIMITED', message);
}

export function quotaExceeded(limit: number): AppError {
  return new AppError(
    429,
    'QUOTA_EXCEEDED',
    `Daily question limit (${limit}) reached. Please try again tomorrow.`
  );
}

export function featureNotEnabled(message: string): AppError {
  return new AppError(501, 'FEATURE_NOT_ENABLED', message, { expose: true });
}

export function databaseError(message: string, cause?: unknown): AppError {
  return new AppError(500, 'DATABASE_ERROR', message, { expose: false, cause });
}

export function mapSupabaseError(err: { code?: string; message: string }): AppError {
  if (err.code === 'PGRST116') {
    return notFound('Requested record was not found');
  }
  if (err.code === '23505') {
    return conflict('A record with the same unique identifier already exists');
  }
  if (err.code === '23503') {
    return badRequest('Referenced resource does not exist');
  }
  if (err.code === '42501') {
    return forbidden('Operation blocked by database security policy');
  }
  return databaseError('Database operation failed', err);
}
