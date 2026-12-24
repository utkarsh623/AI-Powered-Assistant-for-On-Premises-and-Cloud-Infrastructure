import { setTimeout as sleep } from 'node:timers/promises';
import { GoogleGenAI } from '@google/genai';
import type { AppEnv } from '../config/env.js';
import { extractRetryDelayMs } from './embeddings.js';

export type AnswerErrorKind =
  'timeout' | 'quota_exceeded' | 'safety_blocked' | 'aborted' | 'upstream_error';

/**
 * Typed domain error for LLM answer generation failures so timeouts,
 * provider quota errors, safety blocks, and client disconnects surface cleanly.
 */
export class AnswerGenerationError extends Error {
  public readonly kind: AnswerErrorKind;
  public readonly retryable: boolean;
  public readonly detail: string | undefined;

  constructor(
    kind: AnswerErrorKind,
    message: string,
    options?: { retryable?: boolean; detail?: string; cause?: unknown }
  ) {
    super(message, options?.cause !== undefined ? { cause: options.cause } : undefined);
    this.name = 'AnswerGenerationError';
    this.kind = kind;
    this.retryable = options?.retryable ?? (kind === 'timeout' || kind === 'quota_exceeded');
    this.detail = options?.detail;
  }
}

export interface GenerateAnswerRequest {
  onAttempt?: (model: string) => void;
  /** Opt in only when the consumer can discard all previously streamed text. */
  discardPartial?: () => void;
  systemInstruction: string;
  userPrompt: string;
  temperature?: number;
  maxOutputTokens?: number;
  timeoutMs?: number;
  signal?: AbortSignal;
}

export type LlmStreamEvent =
  { type: 'delta'; text: string } | { type: 'done'; finishReason: string };

/**
 * Swappable LLM answer-generation abstraction (Section 4 & ADR-001).
 */
export interface AnswerProvider {
  readonly modelName: string;
  streamAnswer(req: GenerateAnswerRequest): AsyncIterable<LlmStreamEvent>;
}

const SAFETY_FINISH_REASONS = new Set([
  'SAFETY',
  'PROHIBITED_CONTENT',
  'BLOCKLIST',
  'SPII',
  'RECITATION',
]);

export function isSafetyFinishReason(finishReason: string | undefined): boolean {
  if (!finishReason) return false;
  return SAFETY_FINISH_REASONS.has(finishReason.toUpperCase());
}

export function classifyLlmError(
  err: unknown,
  context: { timedOut: boolean; callerAborted: boolean }
): AnswerGenerationError {
  if (err instanceof AnswerGenerationError) {
    return err;
  }
  if (context.timedOut) {
    return new AnswerGenerationError(
      'timeout',
      'The AI model timed out while generating the response. Please retry.',
      { retryable: true, cause: err }
    );
  }
  if (context.callerAborted) {
    return new AnswerGenerationError(
      'aborted',
      'Client disconnected before generation completed.',
      {
        retryable: false,
        cause: err,
      }
    );
  }

  const maybe = (err && typeof err === 'object' ? err : {}) as {
    status?: number;
    code?: string | number;
    name?: string;
    message?: string;
  };
  const status = typeof maybe.status === 'number' ? maybe.status : undefined;
  const code = typeof maybe.code === 'string' ? maybe.code.toUpperCase() : '';
  const msg = typeof maybe.message === 'string' ? maybe.message.toLowerCase() : '';

  if (
    status === 429 ||
    code === 'RESOURCE_EXHAUSTED' ||
    msg.includes('429') ||
    msg.includes('quota') ||
    msg.includes('rate limit') ||
    msg.includes('resource_exhausted')
  ) {
    return new AnswerGenerationError(
      'quota_exceeded',
      'AI model quota or rate limit exceeded. Please wait briefly and try again.',
      { retryable: true, cause: err }
    );
  }

  if (
    status === 408 ||
    status === 504 ||
    code === 'DEADLINE_EXCEEDED' ||
    code === 'ETIMEDOUT' ||
    maybe.name === 'AbortError' ||
    msg.includes('timeout') ||
    msg.includes('timed out') ||
    msg.includes('deadline exceeded')
  ) {
    return new AnswerGenerationError(
      'timeout',
      'The AI model timed out while generating the response. Please retry.',
      { retryable: true, cause: err }
    );
  }

  if (msg.includes('safety') || msg.includes('prohibited') || msg.includes('blocked')) {
    return new AnswerGenerationError(
      'safety_blocked',
      'The request or generated response was blocked by safety filters.',
      { retryable: false, cause: err }
    );
  }

  if (
    status === 503 ||
    code === 'UNAVAILABLE' ||
    msg.includes('high demand') ||
    msg.includes('overloaded') ||
    msg.includes('service unavailable')
  ) {
    return new AnswerGenerationError(
      'upstream_error',
      'The AI model is temporarily experiencing high demand. Please retry in a moment.',
      {
        retryable: true,
        detail: typeof maybe.message === 'string' ? maybe.message : undefined,
        cause: err,
      }
    );
  }

  return new AnswerGenerationError(
    'upstream_error',
    'The AI generation service encountered an unexpected error.',
    {
      retryable: true,
      detail: typeof maybe.message === 'string' ? maybe.message : undefined,
      cause: err,
    }
  );
}

/**
 * Gemini streaming implementation backed by `@google/genai` (`GEMINI_CHAT_MODEL`).
 */
export class GeminiAnswerProvider implements AnswerProvider {
  public readonly modelName: string;
  private readonly defaultTimeoutMs: number;
  private readonly client: GoogleGenAI;
  private readonly fallbackModel: string | undefined;

  constructor(
    env: Pick<AppEnv, 'GEMINI_API_KEY' | 'GEMINI_CHAT_MODEL'>,
    options?: { client?: GoogleGenAI; defaultTimeoutMs?: number; fallbackModel?: string }
  ) {
    this.modelName = env.GEMINI_CHAT_MODEL;
    this.defaultTimeoutMs = options?.defaultTimeoutMs ?? 45_000;
    this.fallbackModel =
      options?.fallbackModel === this.modelName ? undefined : options?.fallbackModel;
    // The outer loop owns the entire attempt budget, including model changes.
    this.client =
      options?.client ??
      new GoogleGenAI({
        apiKey: env.GEMINI_API_KEY,
        httpOptions: { retryOptions: { attempts: 1 } },
      });
  }

  /**
   * Builds the SDK parameter object for `@google/genai` `models.generateContentStream`.
   */
  public buildGenerateParams(
    req: GenerateAnswerRequest,
    abortSignal: AbortSignal
  ): {
    model: string;
    contents: string;
    config: {
      systemInstruction: string;
      abortSignal: AbortSignal;
      temperature: number;
      maxOutputTokens: number;
    };
  } {
    return {
      model: this.modelName,
      contents: req.userPrompt,
      config: {
        systemInstruction: req.systemInstruction,
        abortSignal,
        temperature: req.temperature ?? 0.2,
        maxOutputTokens: req.maxOutputTokens ?? 2048,
      },
    };
  }

  public async *streamAnswer(req: GenerateAnswerRequest): AsyncIterable<LlmStreamEvent> {
    if (req.signal?.aborted) {
      throw new AnswerGenerationError('aborted', 'Client disconnected before generation started.', {
        retryable: false,
      });
    }

    const timeoutMs = req.timeoutMs ?? this.defaultTimeoutMs;
    const combinedController = new AbortController();
    let timedOut = false;

    const onCallerAbort = () => {
      combinedController.abort();
    };
    req.signal?.addEventListener('abort', onCallerAbort, { once: true });

    const timeoutTimer = setTimeout(() => {
      timedOut = true;
      combinedController.abort();
    }, timeoutMs);
    timeoutTimer.unref?.();

    let hasContent = false;
    let emittedDelta = false;
    let restartedModel: string | undefined;
    const maxAttempts = 3;
    const deadline = Date.now() + timeoutMs;

    try {
      const params = this.buildGenerateParams(req, combinedController.signal);
      for (let attempt = 1; attempt <= maxAttempts; attempt += 1) {
        let lastFinishReason: string | undefined;
        const model =
          restartedModel ??
          (attempt === 2 && this.fallbackModel ? this.fallbackModel : this.modelName);
        try {
          req.onAttempt?.(model);
          const stream = await this.client.models.generateContentStream({ ...params, model });

          for await (const chunk of stream) {
            if (combinedController.signal.aborted) {
              throw classifyLlmError(new Error('Aborted'), {
                timedOut,
                callerAborted: Boolean(req.signal?.aborted),
              });
            }

            const blockReason = chunk.promptFeedback?.blockReason;
            if (blockReason) {
              throw new AnswerGenerationError(
                'safety_blocked',
                'The prompt was blocked by model safety filters.',
                { retryable: false, detail: String(blockReason) }
              );
            }

            const candidate = chunk.candidates?.[0];
            if (candidate?.finishReason) {
              lastFinishReason = String(candidate.finishReason);
              if (isSafetyFinishReason(lastFinishReason)) {
                throw new AnswerGenerationError(
                  'safety_blocked',
                  'Generation stopped due to model safety or policy filters.',
                  { retryable: false, detail: lastFinishReason }
                );
              }
            }

            const text = chunk.text;
            if (typeof text === 'string' && text.length > 0) {
              emittedDelta = true;
              if (text.trim()) hasContent = true;
              yield { type: 'delta', text };
            }
          }

          if (combinedController.signal.aborted) {
            throw classifyLlmError(new Error('Aborted'), {
              timedOut,
              callerAborted: Boolean(req.signal?.aborted),
            });
          }
          // A partial command must never be recorded as a completed answer.
          if (!hasContent || lastFinishReason !== 'STOP') {
            throw new AnswerGenerationError(
              'upstream_error',
              lastFinishReason === 'MAX_TOKENS'
                ? 'The answer reached its length limit. Ask for one step at a time.'
                : 'The model returned an incomplete answer. Please retry.',
              { retryable: true, detail: lastFinishReason ?? 'Missing finish reason' }
            );
          }
          yield { type: 'done', finishReason: lastFinishReason };
          return;
        } catch (err) {
          const classified = classifyLlmError(err, {
            timedOut,
            callerAborted: Boolean(req.signal?.aborted),
          });
          // Only retry explicitly short provider windows on the original model.
          // Do not switch models for quota exhaustion or start a second draft.
          const retryMs = classified.kind === 'quota_exceeded' ? extractRetryDelayMs(err) : null;
          if (
            retryMs !== null &&
            retryMs <= 15000 &&
            attempt === 1 &&
            !emittedDelta &&
            Date.now() + retryMs + 3000 < deadline &&
            !combinedController.signal.aborted
          ) {
            restartedModel = model;
            try {
              await sleep(retryMs + 150 + Math.floor(Math.random() * 350), undefined, {
                signal: combinedController.signal,
              });
            } catch (interrupted) {
              throw classifyLlmError(interrupted, {
                timedOut,
                callerAborted: Boolean(req.signal?.aborted),
              });
            }
            continue;
          }
          const isTransientUnavailable =
            classified.kind === 'upstream_error' &&
            /high demand|overloaded|service unavailable|\b503\b|unavailable/i.test(
              `${classified.message} ${classified.detail ?? ''}`
            );
          if (
            attempt < maxAttempts &&
            !restartedModel &&
            (!emittedDelta || req.discardPartial) &&
            !timedOut &&
            !req.signal?.aborted &&
            isTransientUnavailable
          ) {
            // A 503 can occur after tokens reached the UI. Discard that draft
            // before a single fresh attempt on the same model. Never append
            // another procedure to an unfinished command.
            if (emittedDelta) {
              req.discardPartial!();
              restartedModel = model;
              emittedDelta = false;
              hasContent = false;
            }
            // Keep retries within the original deadline. Spread callers out
            // during load spikes and stop waiting if the user presses Stop.
            const base =
              attempt === 1 && this.fallbackModel && !restartedModel
                ? 250
                : 1_000 * 2 ** (attempt - 1);
            const delay = base + Math.floor(Math.random() * 500);
            try {
              await sleep(delay, undefined, { signal: combinedController.signal });
            } catch (interrupted) {
              throw classifyLlmError(interrupted, {
                timedOut,
                callerAborted: Boolean(req.signal?.aborted),
              });
            }
            continue;
          }
          throw classified;
        }
      }
    } finally {
      clearTimeout(timeoutTimer);
      req.signal?.removeEventListener('abort', onCallerAbort);
    }
  }
}
