import type { Request, Response } from 'express';
import type { z } from 'zod';
import { getAuthContext } from '../middleware/auth.js';
import type {
  idParamSchema,
  listConversationsQuerySchema,
  updateConversationSchema,
} from '../schemas/api.js';
import { mapSupabaseError, notFound } from '../utils/errors.js';

type IdParams = z.infer<typeof idParamSchema>;
type ListQuery = z.infer<typeof listConversationsQuerySchema>;
type UpdateBody = z.infer<typeof updateConversationSchema>;

export async function listConversations(req: Request, res: Response): Promise<void> {
  const auth = getAuthContext(req);
  const query = req.validatedQuery as ListQuery;

  const { data, error } = await auth.userClient
    .from('conversations')
    .select('id, title, product_filter, version_filter, created_at, updated_at')
    .order('updated_at', { ascending: false })
    .range(query.offset, query.offset + query.limit - 1);

  if (error) {
    throw mapSupabaseError(error);
  }

  res.status(200).json({ conversations: data ?? [] });
}

export async function updateConversation(req: Request, res: Response): Promise<void> {
  const auth = getAuthContext(req);
  const { id } = req.validatedParams as IdParams;
  const body = req.validatedBody as UpdateBody;

  const { data, error } = await auth.userClient
    .from('conversations')
    .update({ title: body.title })
    .eq('id', id)
    .select('id, title, product_filter, version_filter, created_at, updated_at')
    .maybeSingle();

  if (error) {
    throw mapSupabaseError(error);
  }
  if (!data) {
    throw notFound('Conversation not found');
  }

  res.status(200).json({ conversation: data });
}

export async function deleteConversation(req: Request, res: Response): Promise<void> {
  const auth = getAuthContext(req);
  const { id } = req.validatedParams as IdParams;

  const { data, error } = await auth.userClient
    .from('conversations')
    .delete()
    .eq('id', id)
    .select('id')
    .maybeSingle();

  if (error) {
    throw mapSupabaseError(error);
  }
  if (!data) {
    throw notFound('Conversation not found');
  }

  res.status(200).json({ deleted: true, id: data.id });
}

export async function listConversationMessages(req: Request, res: Response): Promise<void> {
  const auth = getAuthContext(req);
  const { id } = req.validatedParams as IdParams;

  const { data: conversation, error: convError } = await auth.userClient
    .from('conversations')
    .select('id, title, product_filter, version_filter, created_at, updated_at')
    .eq('id', id)
    .maybeSingle();

  if (convError) {
    throw mapSupabaseError(convError);
  }
  if (!conversation) {
    throw notFound('Conversation not found');
  }

  const { data: messages, error: msgError } = await auth.userClient
    .from('messages')
    .select(
      'id, conversation_id, role, mode, status, content, latency_ms, model, citations_verified, created_at, message_citations(id, chunk_id, citation_label, rank, score)'
    )
    .eq('conversation_id', id)
    .order('created_at', { ascending: true })
    .limit(500);

  if (msgError) {
    throw mapSupabaseError(msgError);
  }

  res.status(200).json({
    conversation,
    messages: messages ?? [],
  });
}
