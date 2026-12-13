import type { Request, Response } from 'express';
import type { z } from 'zod';
import { getAuthContext } from '../middleware/auth.js';
import type {
  createDocumentSchema,
  idParamSchema,
  listDocumentsQuerySchema,
  listIngestionJobsQuerySchema,
  updateDocumentSchema,
} from '../schemas/api.js';
import type { SupabaseClientFactory } from '../services/supabase.js';
import { mapSupabaseError, notFound } from '../utils/errors.js';

type IdParams = z.infer<typeof idParamSchema>;
type ListDocsQuery = z.infer<typeof listDocumentsQuerySchema>;
type CreateDocBody = z.infer<typeof createDocumentSchema>;
type UpdateDocBody = z.infer<typeof updateDocumentSchema>;
type ListJobsQuery = z.infer<typeof listIngestionJobsQuerySchema>;

export function createAdminDocumentsController(supabaseFactory: SupabaseClientFactory) {
  return {
    async listDocuments(req: Request, res: Response): Promise<void> {
      const query = req.validatedQuery as ListDocsQuery;
      const adminClient = supabaseFactory.createAdminClient();

      let dbQuery = adminClient
        .from('documents')
        .select(
          'id, title, source_url, product, version, doc_type, retrieved_at, content_hash, storage_path, status, created_by, created_at, updated_at'
        )
        .order('updated_at', { ascending: false })
        .limit(query.limit);

      if (query.status) {
        dbQuery = dbQuery.eq('status', query.status);
      }
      if (query.product) {
        dbQuery = dbQuery.eq('product', query.product);
      }

      const { data, error } = await dbQuery;
      if (error) {
        throw mapSupabaseError(error);
      }

      res.status(200).json({ documents: data ?? [] });
    },

    async createDocument(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      const body = req.validatedBody as CreateDocBody;
      const adminClient = supabaseFactory.createAdminClient();

      const { data: doc, error: docError } = await adminClient
        .from('documents')
        .insert({
          title: body.title,
          source_url: body.sourceUrl ?? null,
          product: body.product,
          version: body.version,
          doc_type: body.docType,
          content_hash: body.contentHash,
          storage_path: body.storagePath ?? null,
          status: 'pending',
          created_by: auth.userId,
        })
        .select(
          'id, title, source_url, product, version, doc_type, retrieved_at, content_hash, storage_path, status, created_by, created_at, updated_at'
        )
        .single();

      if (docError || !doc) {
        throw mapSupabaseError(docError ?? { message: 'Failed to register document' });
      }

      const { data: job, error: jobError } = await adminClient
        .from('ingestion_jobs')
        .insert({
          document_id: doc.id,
          status: 'queued',
          stage: 'queued',
          started_by: auth.userId,
        })
        .select('id, document_id, status, stage, created_at')
        .single();

      if (jobError || !job) {
        throw mapSupabaseError(jobError ?? { message: 'Failed to queue ingestion job' });
      }

      res.status(202).json({ document: doc, job });
    },

    async updateDocument(req: Request, res: Response): Promise<void> {
      const { id } = req.validatedParams as IdParams;
      const body = req.validatedBody as UpdateDocBody;
      const adminClient = supabaseFactory.createAdminClient();

      const patch: Record<string, unknown> = {};
      if (body.title !== undefined) patch.title = body.title;
      if (body.sourceUrl !== undefined) patch.source_url = body.sourceUrl;
      if (body.product !== undefined) patch.product = body.product;
      if (body.version !== undefined) patch.version = body.version;

      const { data, error } = await adminClient
        .from('documents')
        .update(patch)
        .eq('id', id)
        .select(
          'id, title, source_url, product, version, doc_type, retrieved_at, content_hash, storage_path, status, created_by, created_at, updated_at'
        )
        .maybeSingle();

      if (error) {
        throw mapSupabaseError(error);
      }
      if (!data) {
        throw notFound('Document not found');
      }

      res.status(200).json({ document: data });
    },

    async deleteDocument(req: Request, res: Response): Promise<void> {
      const { id } = req.validatedParams as IdParams;
      const adminClient = supabaseFactory.createAdminClient();

      const { data, error } = await adminClient
        .from('documents')
        .delete()
        .eq('id', id)
        .select('id')
        .maybeSingle();

      if (error) {
        throw mapSupabaseError(error);
      }
      if (!data) {
        throw notFound('Document not found');
      }

      res.status(200).json({ deleted: true, id: data.id });
    },

    async reindexDocument(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      const { id } = req.validatedParams as IdParams;
      const adminClient = supabaseFactory.createAdminClient();

      const { data: doc, error: docError } = await adminClient
        .from('documents')
        .update({ status: 'pending' })
        .eq('id', id)
        .select('id, status')
        .maybeSingle();

      if (docError) {
        throw mapSupabaseError(docError);
      }
      if (!doc) {
        throw notFound('Document not found');
      }

      const { data: job, error: jobError } = await adminClient
        .from('ingestion_jobs')
        .insert({
          document_id: id,
          status: 'queued',
          stage: 'queued',
          started_by: auth.userId,
        })
        .select('id, document_id, status, stage, created_at')
        .single();

      if (jobError || !job) {
        throw mapSupabaseError(jobError ?? { message: 'Failed to queue reindex job' });
      }

      res.status(202).json({ document: doc, job });
    },

    async listIngestionJobs(req: Request, res: Response): Promise<void> {
      const query = req.validatedQuery as ListJobsQuery;
      const adminClient = supabaseFactory.createAdminClient();

      let dbQuery = adminClient
        .from('ingestion_jobs')
        .select(
          'id, document_id, status, stage, processed_chunks, total_chunks, error_message, started_by, started_at, completed_at, created_at, updated_at'
        )
        .order('created_at', { ascending: false })
        .limit(query.limit);

      if (query.documentId) {
        dbQuery = dbQuery.eq('document_id', query.documentId);
      }
      if (query.status) {
        dbQuery = dbQuery.eq('status', query.status);
      }

      const { data, error } = await dbQuery;
      if (error) {
        throw mapSupabaseError(error);
      }

      res.status(200).json({ jobs: data ?? [] });
    },
  };
}
