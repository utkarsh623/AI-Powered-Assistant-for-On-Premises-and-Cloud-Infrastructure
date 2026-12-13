import type { Request, Response } from 'express';
import type { z } from 'zod';
import type { AppEnv } from '../config/env.js';
import { getAuthContext } from '../middleware/auth.js';
import type { chatRequestSchema } from '../schemas/api.js';
import type { ChatResponder } from '../services/chat.js';
import { assertWithinDailyQuota } from '../services/quota.js';
import { featureNotEnabled, forbidden, mapSupabaseError, notFound } from '../utils/errors.js';

type ChatBody = z.infer<typeof chatRequestSchema>;

function writeSseEvent(res: Response, event: string, payload: unknown): void {
  if (res.writableEnded || res.destroyed) {
    return;
  }
  res.write(`event: ${event}\n`);
  res.write(`data: ${JSON.stringify(payload)}\n\n`);
}

function deriveConversationTitle(question: string): string {
  const normalized = question.replace(/\s+/g, ' ').trim();
  if (normalized.length <= 72) {
    return normalized;
  }
  return `${normalized.slice(0, 69)}...`;
}

export function createChatController(env: AppEnv, chatResponder: ChatResponder) {
  return async (req: Request, res: Response): Promise<void> => {
    const auth = getAuthContext(req);
    const body = req.validatedBody as ChatBody;

    if (body.mode === 'llm_only' && auth.role !== 'admin') {
      throw forbidden('llm_only mode is restricted to administrators');
    }

    await assertWithinDailyQuota(
      auth.userClient,
      env.DAILY_QUESTION_LIMIT,
      new Date(),
      auth.userId
    );

    if (!chatResponder.isConfigured) {
      throw featureNotEnabled(
        'Grounded answer generation is scheduled for Phase 6 and is not configured yet.'
      );
    }

    let conversationId = body.conversationId;
    if (conversationId) {
      const { data: existing, error: lookupError } = await auth.userClient
        .from('conversations')
        .select('id')
        .eq('id', conversationId)
        .maybeSingle();

      if (lookupError) {
        throw mapSupabaseError(lookupError);
      }
      if (!existing) {
        throw notFound('Conversation not found');
      }
    } else {
      const { data: created, error: createError } = await auth.userClient
        .from('conversations')
        .insert({
          user_id: auth.userId,
          title: deriveConversationTitle(body.question),
          product_filter: body.productFilter ?? null,
          version_filter: body.versionFilter ?? null,
        })
        .select('id')
        .single();

      if (createError || !created) {
        throw mapSupabaseError(createError ?? { message: 'Failed to create conversation' });
      }
      conversationId = created.id as string;
    }

    const { data: userMessage, error: messageError } = await auth.userClient
      .from('messages')
      .insert({
        conversation_id: conversationId,
        role: 'user',
        mode: body.mode,
        status: 'answered',
        content: body.question,
      })
      .select('id')
      .single();

    if (messageError || !userMessage) {
      throw mapSupabaseError(messageError ?? { message: 'Failed to persist user message' });
    }

    const userMessageId = userMessage.id as string;

    res.status(200);
    res.setHeader('Content-Type', 'text/event-stream; charset=utf-8');
    res.setHeader('Cache-Control', 'no-cache, no-transform');
    res.setHeader('Connection', 'keep-alive');
    res.setHeader('X-Accel-Buffering', 'no');
    res.flushHeaders?.();

    const abortController = new AbortController();
    res.on('close', () => {
      if (!res.writableEnded) {
        abortController.abort();
      }
    });

    writeSseEvent(res, 'meta', { conversationId, userMessageId, mode: body.mode });

    try {
      await chatResponder.streamAnswer({
        userId: auth.userId,
        userClient: auth.userClient,
        question: body.question,
        conversationId,
        userMessageId,
        ...(body.productFilter !== undefined ? { productFilter: body.productFilter } : {}),
        ...(body.versionFilter !== undefined ? { versionFilter: body.versionFilter } : {}),
        mode: body.mode,
        signal: abortController.signal,
        emitEvent: (event, payload) => writeSseEvent(res, event, payload),
      });
    } catch (err) {
      if (!abortController.signal.aborted) {
        req.log?.error({ err, conversationId }, 'chat stream failed');
        writeSseEvent(res, 'error', {
          code: 'INTERNAL_ERROR',
          message: 'An error occurred while streaming the response',
          requestId: req.requestId ?? 'unknown',
        });
      }
    } finally {
      if (!res.writableEnded) {
        res.end();
      }
    }
  };
}
