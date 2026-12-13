import pino, { type DestinationStream, type Logger } from 'pino';

export const REDACT_PATHS = [
  'req.headers.authorization',
  'req.headers.cookie',
  'req.headers["x-api-key"]',
  'headers.authorization',
  'headers.cookie',
  'password',
  'token',
  'accessToken',
  'refreshToken',
  'apiKey',
  'secret',
  'secretKey',
  'GEMINI_API_KEY',
  'SUPABASE_SECRET_KEY',
  '*.password',
  '*.token',
  '*.accessToken',
  '*.refreshToken',
  '*.apiKey',
  '*.secret',
  '*.secretKey',
  '*.authorization',
];

export interface LoggerOptions {
  level?: string;
  destination?: DestinationStream;
}

export function createLogger(options?: LoggerOptions): Logger {
  const defaultLevel = process.env.NODE_ENV === 'test' ? 'silent' : 'info';
  const config: pino.LoggerOptions = {
    level: options?.level ?? defaultLevel,
    base: { service: 'infraassist-api' },
    timestamp: pino.stdTimeFunctions.isoTime,
    redact: {
      paths: REDACT_PATHS,
      censor: '[REDACTED]',
    },
  };

  return options?.destination ? pino(config, options.destination) : pino(config);
}
