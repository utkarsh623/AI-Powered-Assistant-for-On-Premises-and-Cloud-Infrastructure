import cors from 'cors';
import express, { type Express } from 'express';
import helmet from 'helmet';
import type { Logger } from 'pino';
import type { AppEnv } from './config/env.js';
import { createErrorHandler, notFoundHandler } from './middleware/errorHandler.js';
import type { RateLimitConfig } from './middleware/rateLimit.js';
import { createRequestContextMiddleware } from './middleware/requestId.js';
import { createV1Router } from './routes/v1.js';
import { type EmbeddingProvider, GeminiEmbeddingProvider } from './rag/embeddings.js';
import { type AnswerProvider, GeminiAnswerProvider } from './rag/llm.js';
import { type ChatResponder } from './services/chat.js';
import { GroundedChatResponder, type RetrieverLike } from './services/groundedChat.js';
import { type LogAnalyzerService, SanitizingLogAnalyzerService } from './services/logs.js';
import { createSupabaseClientFactory, type SupabaseClientFactory } from './services/supabase.js';
import { AppError } from './utils/errors.js';
import { createLogger } from './utils/logger.js';

export interface AppDependencies {
  env: AppEnv;
  logger?: Logger;
  supabaseFactory?: SupabaseClientFactory;
  chatResponder?: ChatResponder;
  logAnalyzer?: LogAnalyzerService;
  embedder?: EmbeddingProvider;
  answerProvider?: AnswerProvider;
  retriever?: RetrieverLike;
  rateLimits?: {
    api?: RateLimitConfig;
    chat?: RateLimitConfig;
  };
}

export function createApp(deps: AppDependencies): Express {
  const { env } = deps;
  const logger = deps.logger ?? createLogger();
  const supabaseFactory = deps.supabaseFactory ?? createSupabaseClientFactory(env);
  const embedder = deps.embedder ?? new GeminiEmbeddingProvider(env);
  // Only interactive traffic may switch models. Benchmark runs stay pinned.
  const backup =
    env.GEMINI_FALLBACK_MODEL ??
    (env.GEMINI_CHAT_MODEL === 'gemini-3.5-flash-lite' ? 'gemini-3.1-flash-lite' : undefined);
  const answerProvider =
    deps.answerProvider ??
    new GeminiAnswerProvider(env, {
      fallbackModel: backup === 'off' ? undefined : backup,
    });
  const chatResponder =
    deps.chatResponder ??
    new GroundedChatResponder({
      env,
      embedder,
      answerProvider,
      ...(deps.retriever !== undefined ? { retriever: deps.retriever } : {}),
    });
  const logAnalyzer =
    deps.logAnalyzer ??
    new SanitizingLogAnalyzerService({
      env,
      embedder,
      answerProvider,
      ...(deps.retriever !== undefined ? { retriever: deps.retriever } : {}),
    });

  const apiRateLimit: RateLimitConfig = deps.rateLimits?.api ?? {
    windowMs: 60_000,
    limit: 60,
    message: 'API request rate limit exceeded.',
  };
  const chatRateLimit: RateLimitConfig = deps.rateLimits?.chat ?? {
    windowMs: 60_000,
    limit: 15,
    message: 'Chat/log analysis rate limit exceeded.',
  };

  const app = express();
  app.disable('x-powered-by');

  if (env.NODE_ENV === 'production') {
    app.set('trust proxy', 1);
  }

  app.use(createRequestContextMiddleware(logger));
  app.use(helmet());

  const allowedOrigins = new Set(env.ALLOWED_ORIGINS);
  app.use(
    cors({
      origin(origin, callback) {
        if (!origin || allowedOrigins.has(origin)) {
          callback(null, true);
          return;
        }
        callback(new AppError(403, 'CORS_ORIGIN_DENIED', 'Origin is not allowed by CORS policy'));
      },
      methods: ['GET', 'POST', 'PATCH', 'DELETE', 'OPTIONS'],
      allowedHeaders: ['Content-Type', 'Authorization', 'X-Request-Id'],
      exposedHeaders: ['X-Request-Id', 'Retry-After', 'RateLimit'],
      maxAge: 600,
    })
  );

  app.use(express.json({ limit: '1mb' }));

  app.use(
    '/api/v1',
    createV1Router({
      env,
      supabaseFactory,
      chatResponder,
      logAnalyzer,
      ...(deps.embedder !== undefined ? { embedder: deps.embedder } : {}),
      ...(deps.answerProvider !== undefined ? { answerProvider: deps.answerProvider } : {}),
      ...(deps.retriever !== undefined ? { retriever: deps.retriever } : {}),
      rateLimits: {
        api: apiRateLimit,
        chat: chatRateLimit,
      },
    })
  );

  app.use(notFoundHandler);
  app.use(createErrorHandler(logger));

  return app;
}
