import type { Request, Response } from 'express';
import type { z } from 'zod';
import { getAuthContext } from '../middleware/auth.js';
import type { idParamSchema } from '../schemas/api.js';
import { mapSupabaseError, notFound } from '../utils/errors.js';

type IdParams = z.infer<typeof idParamSchema>;

export async function getChunkById(req: Request, res: Response): Promise<void> {
  const auth = getAuthContext(req);
  const { id } = req.validatedParams as IdParams;

  const { data, error } = await auth.userClient
    .from('chunks')
    .select(
      'id, document_id, position, heading_path, content, token_count, created_at, documents(id, title, source_url, product, version, doc_type, retrieved_at, status)'
    )
    .eq('id', id)
    .maybeSingle();

  if (error) {
    throw mapSupabaseError(error);
  }
  if (!data) {
    throw notFound('Chunk not found');
  }

  res.status(200).json({ chunk: data });
}
