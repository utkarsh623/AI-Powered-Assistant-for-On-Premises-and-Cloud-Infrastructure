import type { Request, Response } from 'express';
import type { z } from 'zod';
import type { AppEnv } from '../config/env.js';
import { getAuthContext } from '../middleware/auth.js';
import type { chatRequestSchema } from '../schemas/api.js';
import type { ChatResponder } from '../services/chat.js';
import { getEphemeralQuotaCount } from '../services/quota.js';
import {
  featureNotEnabled,
  forbidden,
  mapSupabaseError,
  notFound,
  quotaExceeded,
} from '../utils/errors.js';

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

    if (!chatResponder.isConfigured) {
      throw featureNotEnabled(
        'Grounded answer generation is scheduled for Phase 6 and is not configured yet.'
      );
    }

    const { data: turn, error } = await auth.userClient.rpc('begin_chat_turn', {
      p_conversation_id: body.conversationId ?? null,
      p_title: deriveConversationTitle(body.question),
      p_question: body.question,
      p_mode: body.mode,
      p_product: body.productFilter ?? null,
      p_version: body.versionFilter ?? null,
      p_limit: env.DAILY_QUESTION_LIMIT - getEphemeralQuotaCount(auth.userId),
    });
    if (error) throw mapSupabaseError(error);
    if (turn?.status === 'quota_exceeded') throw quotaExceeded(env.DAILY_QUESTION_LIMIT);
    if (turn?.status === 'not_found') throw notFound('Conversation not found');
    if (
      turn?.status !== 'ok' ||
      !turn.conversationId ||
      !turn.userMessageId ||
      !Array.isArray(turn.history)
    ) {
      throw mapSupabaseError({ message: 'Failed to start chat turn' });
    }
    const { conversationId, userMessageId, history } = turn;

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
        newConversation: !body.conversationId,
        history,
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
