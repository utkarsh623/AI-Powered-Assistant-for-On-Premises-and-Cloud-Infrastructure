import type { Request, Response } from 'express';
import type { z } from 'zod';
import { getAuthContext } from '../middleware/auth.js';
import type {
  feedbackRequestSchema,
  idParamSchema,
  listFeedbackQuerySchema,
} from '../schemas/api.js';
import type { SupabaseClientFactory } from '../services/supabase.js';
import { mapSupabaseError, notFound } from '../utils/errors.js';

type IdParams = z.infer<typeof idParamSchema>;
type FeedbackBody = z.infer<typeof feedbackRequestSchema>;
type ListFeedbackQuery = z.infer<typeof listFeedbackQuerySchema>;

export async function submitMessageFeedback(req: Request, res: Response): Promise<void> {
  const auth = getAuthContext(req);
  const { id: messageId } = req.validatedParams as IdParams;
  const body = req.validatedBody as FeedbackBody;

  const { data: message, error: msgError } = await auth.userClient
    .from('messages')
    .select('id')
    .eq('id', messageId)
    .maybeSingle();

  if (msgError) {
    throw mapSupabaseError(msgError);
  }
  if (!message) {
    throw notFound('Message not found');
  }

  const { data: feedback, error: fbError } = await auth.userClient
    .from('feedback')
    .upsert(
      {
        message_id: messageId,
        user_id: auth.userId,
        rating: body.rating,
        comment: body.comment ?? null,
      },
      { onConflict: 'message_id,user_id' }
    )
    .select('id, message_id, rating, comment, created_at, updated_at')
    .single();

  if (fbError || !feedback) {
    throw mapSupabaseError(fbError ?? { message: 'Failed to save feedback' });
  }

  res.status(200).json({ feedback });
}

export function createAdminFeedbackController(supabaseFactory: SupabaseClientFactory) {
  return {
    async listFeedback(req: Request, res: Response): Promise<void> {
      const query = req.validatedQuery as ListFeedbackQuery;
      const adminClient = supabaseFactory.createAdminClient();

      let dbQuery = adminClient
        .from('feedback')
        .select(
          'id, message_id, user_id, rating, comment, created_at, updated_at, messages(id, conversation_id, mode, status, content, model, citations_verified)'
        )
        .order('created_at', { ascending: false })
        .limit(query.limit);

      if (query.rating !== undefined) {
        dbQuery = dbQuery.eq('rating', query.rating);
      }

      const { data, error } = await dbQuery;
      if (error) {
        throw mapSupabaseError(error);
      }

      res.status(200).json({ feedback: data ?? [] });
    },
  };
}
