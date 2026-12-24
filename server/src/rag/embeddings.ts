import { GoogleGenAI } from '@google/genai';
import type { AppEnv } from '../config/env.js';
import { AppError } from '../utils/errors.js';

export type EmbeddingTask = 'document' | 'query';

export interface EmbedInput {
  text: string;
  task: EmbeddingTask;
  title?: string;
}

export interface EmbedBatchOptions {
  concurrency?: number;
  signal?: AbortSignal;
  onItemComplete?: (completed: number, total: number) => void | Promise<void>;
}

export interface EmbeddingProvider {
  readonly modelName: string;
  readonly dimensions: number;
  embedOne(input: EmbedInput, signal?: AbortSignal): Promise<number[]>;
  embedBatch(inputs: readonly EmbedInput[], options?: EmbedBatchOptions): Promise<number[][]>;
}

export function vectorNorm(values: readonly number[]): number {
  let sumSq = 0;
  for (const val of values) {
    sumSq += val * val;
  }
  return Math.sqrt(sumSq);
}

export function normalizeL2(values: readonly number[], expectedDim: number): number[] {
  if (values.length !== expectedDim) {
    throw new AppError(
      502,
      'INTERNAL_ERROR',
      `Expected ${expectedDim}-dim embedding vector, received ${values.length}`,
      { expose: false }
    );
  }

  for (const v of values) {
    if (!Number.isFinite(v)) {
      throw new AppError(502, 'INTERNAL_ERROR', 'Embedding vector contains non-finite numbers', {
        expose: false,
      });
    }
  }

  const norm = vectorNorm(values);
  if (norm === 0) {
    throw new AppError(502, 'INTERNAL_ERROR', 'Embedding vector has zero L2 norm', {
      expose: false,
    });
  }

  if (Math.abs(norm - 1.0) <= 1e-4) {
    return [...values];
  }

  return values.map((v) => v / norm);
}

export function usesLegacyTaskTypeParam(modelName: string): boolean {
  const lower = modelName.toLowerCase();
  return lower.includes('embedding-001') || lower.includes('text-embedding-004');
}

export function buildEmbeddingRequest(
  modelName: string,
  dimensions: number,
  input: EmbedInput
): {
  model: string;
  contents: string;
  config: Record<string, unknown>;
} {
  const cleanText = input.text.trim();
  const cleanTitle = input.title?.trim();

  if (usesLegacyTaskTypeParam(modelName)) {
    return {
      model: modelName,
      contents: cleanText,
      config: {
        outputDimensionality: dimensions,
        taskType: input.task === 'document' ? 'RETRIEVAL_DOCUMENT' : 'RETRIEVAL_QUERY',
        ...(input.task === 'document' && cleanTitle ? { title: cleanTitle } : {}),
      },
    };
  }

  // Gemini Embedding 2 uses prompt-level task instructions instead of legacy taskType enum.
  const formattedContents =
    input.task === 'query'
      ? `task: search result | query: ${cleanText}`
      : cleanTitle
        ? `title: ${cleanTitle} | text: ${cleanText}`
        : `text: ${cleanText}`;

  return {
    model: modelName,
    contents: formattedContents,
    config: {
      outputDimensionality: dimensions,
    },
  };
}

export interface RetryOptions {
  maxRetries?: number;
  baseDelayMs?: number;
  maxDelayMs?: number;
  signal?: AbortSignal;
  sleepFn?: (ms: number) => Promise<void>;
}

function defaultSleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

export function isRetryableError(err: unknown): boolean {
  if (!err || typeof err !== 'object') return false;
  const maybe = err as { status?: number; code?: string | number; message?: string };
  if (typeof maybe.status === 'number') {
    return maybe.status === 429 || maybe.status >= 500;
  }
  if (typeof maybe.code === 'string') {
    const code = maybe.code.toUpperCase();
    if (
      code === 'ECONNRESET' ||
      code === 'ETIMEDOUT' ||
      code === 'EAI_AGAIN' ||
      code === 'RESOURCE_EXHAUSTED' ||
      code === 'UNAVAILABLE'
    ) {
      return true;
    }
  }
  if (typeof maybe.message === 'string') {
    const msg = maybe.message.toLowerCase();
    return (
      msg.includes('429') ||
      msg.includes('rate limit') ||
      msg.includes('quota') ||
      msg.includes('503') ||
      msg.includes('unavailable') ||
      msg.includes('timeout') ||
      msg.includes('econnreset')
    );
  }
  return false;
}

export function extractRetryDelayMs(err: unknown): number | null {
  if (!err || typeof err !== 'object') return null;
  const msg = (err as { message?: unknown }).message;
  if (typeof msg !== 'string') return null;

  const textMatch = /retry in\s+(\d+(?:\.\d+)?)\s*s/i.exec(msg);
  if (textMatch?.[1]) {
    const secs = Number.parseFloat(textMatch[1]);
    if (Number.isFinite(secs) && secs >= 0) {
      return Math.ceil(secs * 1000);
    }
  }

  const jsonMatch = /"retryDelay"\s*:\s*"(\d+(?:\.\d+)?)s"/i.exec(msg);
  if (jsonMatch?.[1]) {
    const secs = Number.parseFloat(jsonMatch[1]);
    if (Number.isFinite(secs) && secs >= 0) {
      return Math.ceil(secs * 1000);
    }
  }

  return null;
}

export async function withRetry<T>(fn: () => Promise<T>, options: RetryOptions = {}): Promise<T> {
  const maxRetries = options.maxRetries ?? 6;
  const baseDelayMs = options.baseDelayMs ?? 1_000;
  const maxDelayMs = options.maxDelayMs ?? 70_000;
  const sleep = options.sleepFn ?? defaultSleep;

  let lastError: unknown;
  for (let attempt = 0; attempt <= maxRetries; attempt += 1) {
    if (options.signal?.aborted) {
      throw new AppError(499, 'INTERNAL_ERROR', 'Embedding request was aborted');
    }

    try {
      return await fn();
    } catch (err) {
      lastError = err;
      if (attempt === maxRetries || !isRetryableError(err)) {
        throw err;
      }
      const serverDelayMs = extractRetryDelayMs(err);
      if (serverDelayMs !== null && serverDelayMs + 500 > maxDelayMs) {
        // Long delays (e.g., hours for daily RPD caps) cannot clear within request retries.
        throw err;
      }
      const expDelay = Math.min(maxDelayMs, baseDelayMs * 2 ** attempt);
      const effectiveBase =
        serverDelayMs !== null
          ? Math.min(maxDelayMs, Math.max(expDelay, serverDelayMs + 500))
          : expDelay;
      const jitter = Math.floor(Math.random() * Math.max(50, Math.floor(effectiveBase * 0.15)));
      await sleep(effectiveBase + jitter);
    }
  }

  throw lastError;
}

export interface GeminiEmbedClient {
  embedContent(params: {
    model: string;
    contents: string;
    config?: Record<string, unknown>;
  }): Promise<{
    embeddings?: Array<{ values?: number[] }>;
    embedding?: { values?: number[] };
  }>;
}

export class GeminiEmbeddingProvider implements EmbeddingProvider {
  public readonly modelName: string;
  public readonly dimensions: number;
  private readonly client: GeminiEmbedClient;
  private readonly retryOptions: RetryOptions;

  constructor(
    env: Pick<AppEnv, 'GEMINI_API_KEY' | 'GEMINI_EMBED_MODEL' | 'EMBED_DIM'>,
    deps?: { client?: GeminiEmbedClient; retryOptions?: RetryOptions }
  ) {
    this.modelName = env.GEMINI_EMBED_MODEL;
    this.dimensions = env.EMBED_DIM;
    this.retryOptions = deps?.retryOptions ?? {};

    if (deps?.client) {
      this.client = deps.client;
    } else {
      const sdk = new GoogleGenAI({
        apiKey: env.GEMINI_API_KEY,
        httpOptions: { retryOptions: { attempts: 1 }, timeout: 30000 },
      });
      this.client = {
        embedContent: (params) => sdk.models.embedContent(params),
      };
    }
  }

  public async embedOne(input: EmbedInput, signal?: AbortSignal): Promise<number[]> {
    const req = buildEmbeddingRequest(this.modelName, this.dimensions, input);
    const bound = input.task === 'query' ? AbortSignal.timeout(12000) : undefined;
    const abortSignal = bound && signal ? AbortSignal.any([bound, signal]) : (bound ?? signal);
    const response = await withRetry(
      () =>
        this.client.embedContent({
          ...req,
          config: { ...req.config, ...(abortSignal ? { abortSignal } : {}) },
        }),
      {
        ...(bound ? { maxRetries: 1, maxDelayMs: 1200 } : {}),
        ...this.retryOptions,
        ...(abortSignal !== undefined ? { signal: abortSignal } : {}),
      }
    );

    const values = response.embeddings?.[0]?.values ?? response.embedding?.values;
    if (!values || values.length === 0) {
      throw new AppError(502, 'INTERNAL_ERROR', 'Gemini embedContent returned empty vector', {
        expose: false,
      });
    }

    return normalizeL2(values, this.dimensions);
  }

  public async embedBatch(
    inputs: readonly EmbedInput[],
    options: EmbedBatchOptions = {}
  ): Promise<number[][]> {
    if (inputs.length === 0) {
      return [];
    }

    const concurrency = Math.max(1, Math.min(options.concurrency ?? 3, inputs.length));
    const results: number[][] = new Array<number[]>(inputs.length);
    let nextIndex = 0;
    let completed = 0;

    const worker = async (): Promise<void> => {
      while (true) {
        if (options.signal?.aborted) {
          throw new AppError(499, 'INTERNAL_ERROR', 'Batch embedding was aborted');
        }
        const idx = nextIndex;
        nextIndex += 1;
        if (idx >= inputs.length) {
          return;
        }
        const item = inputs[idx]!;
        results[idx] = await this.embedOne(item, options.signal);
        completed += 1;
        await options.onItemComplete?.(completed, inputs.length);
      }
    };

    await Promise.all(Array.from({ length: concurrency }, () => worker()));
    return results;
  }
}
