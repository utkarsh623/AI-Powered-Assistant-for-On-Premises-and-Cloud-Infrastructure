import type { Request, Response } from 'express';
import type { z } from 'zod';
import type { AppEnv } from '../config/env.js';
import { IngestionService } from '../ingestion/pipeline.js';
import { getAuthContext } from '../middleware/auth.js';
import type { EmbeddingProvider } from '../rag/embeddings.js';
import type {
  createDocumentSchema,
  idParamSchema,
  importUrlDocumentSchema,
  listDocumentChunksQuerySchema,
  listDocumentsQuerySchema,
  listIngestionJobsQuerySchema,
  updateDocumentSchema,
  uploadDocumentFieldsSchema,
} from '../schemas/api.js';
import type { SupabaseClientFactory } from '../services/supabase.js';
import { badRequest, mapSupabaseError, notFound } from '../utils/errors.js';

type IdParams = z.infer<typeof idParamSchema>;
type ListDocsQuery = z.infer<typeof listDocumentsQuerySchema>;
type CreateDocBody = z.infer<typeof createDocumentSchema>;
type UpdateDocBody = z.infer<typeof updateDocumentSchema>;
type UploadDocFields = z.infer<typeof uploadDocumentFieldsSchema>;
type ImportUrlBody = z.infer<typeof importUrlDocumentSchema>;
type ListChunksQuery = z.infer<typeof listDocumentChunksQuerySchema>;
type ListJobsQuery = z.infer<typeof listIngestionJobsQuerySchema>;

export function createAdminDocumentsController(
  env: AppEnv,
  supabaseFactory: SupabaseClientFactory,
  embedder?: EmbeddingProvider
) {
  const buildIngestionService = () =>
    new IngestionService({
      env,
      adminClient: supabaseFactory.createAdminClient(),
      ...(embedder !== undefined ? { embedder } : {}),
    });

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

    async uploadDocument(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      if (!req.file) {
        throw badRequest('A file field named "file" (PDF, HTML, or Markdown) is required');
      }
      const fields = req.validatedBody as UploadDocFields;
      const service = buildIngestionService();

      try {
        const outcome = await service.ingestFromBuffer({
          filename: req.file.originalname,
          mimeType: req.file.mimetype,
          buffer: req.file.buffer,
          product: fields.product,
          version: fields.version,
          ...(fields.title !== undefined ? { title: fields.title } : {}),
          ...(fields.sourceUrl !== undefined ? { sourceUrl: fields.sourceUrl } : {}),
          startedBy: auth.userId,
          forceReindex: fields.forceReindex,
          chunking: {
            ...(fields.targetTokens !== undefined ? { targetTokens: fields.targetTokens } : {}),
            ...(fields.overlapTokens !== undefined ? { overlapTokens: fields.overlapTokens } : {}),
          },
        });

        res.status(outcome.action === 'skipped' ? 200 : 201).json({ ingestion: outcome });
      } finally {
        req.file.buffer.fill(0);
      }
    },

    async importUrlDocument(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      const body = req.validatedBody as ImportUrlBody;
      const service = buildIngestionService();

      const outcome = await service.ingestFromUrl({
        sourceUrl: body.sourceUrl,
        product: body.product,
        version: body.version,
        ...(body.title !== undefined ? { title: body.title } : {}),
        startedBy: auth.userId,
        forceReindex: body.forceReindex,
        chunking: {
          ...(body.targetTokens !== undefined ? { targetTokens: body.targetTokens } : {}),
          ...(body.overlapTokens !== undefined ? { overlapTokens: body.overlapTokens } : {}),
        },
      });

      res.status(outcome.action === 'skipped' ? 200 : 201).json({ ingestion: outcome });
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

      const { data: existing, error: lookupErr } = await adminClient
        .from('documents')
        .select('id, status, storage_path, source_url')
        .eq('id', id)
        .maybeSingle();

      if (lookupErr) {
        throw mapSupabaseError(lookupErr);
      }
      if (!existing) {
        throw notFound('Document not found');
      }

      if (existing.storage_path || (existing.source_url && existing.status === 'ready')) {
        const service = buildIngestionService();
        const outcome = await service.reindexDocument(id, { startedBy: auth.userId });
        res.status(202).json({
          document: { id: outcome.documentId, status: 'ready' },
          job: { id: outcome.jobId, document_id: outcome.documentId, status: 'completed' },
          ingestion: outcome,
        });
        return;
      }

      const { data: doc, error: docError } = await adminClient
        .from('documents')
        .update({ status: 'pending' })
        .eq('id', id)
        .select('id, status')
        .single();

      if (docError || !doc) {
        throw mapSupabaseError(docError ?? { message: 'Failed to update document' });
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

    async listDocumentChunks(req: Request, res: Response): Promise<void> {
      const { id } = req.validatedParams as IdParams;
      const query = req.validatedQuery as ListChunksQuery;
      const adminClient = supabaseFactory.createAdminClient();

      const { data: doc, error: docErr } = await adminClient
        .from('documents')
        .select('id, title, product, version, status')
        .eq('id', id)
        .maybeSingle();

      if (docErr) {
        throw mapSupabaseError(docErr);
      }
      if (!doc) {
        throw notFound('Document not found');
      }

      const { data: chunks, error: chunkErr } = await adminClient
        .from('chunks')
        .select('id, document_id, position, heading_path, content, token_count, created_at')
        .eq('document_id', id)
        .order('position', { ascending: true })
        .range(query.offset, query.offset + query.limit - 1);

      if (chunkErr) {
        throw mapSupabaseError(chunkErr);
      }

      res.status(200).json({ document: doc, chunks: chunks ?? [] });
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

    async resumeIngestionJob(req: Request, res: Response): Promise<void> {
      const { id } = req.validatedParams as IdParams;
      const service = buildIngestionService();
      const outcome = await service.resumeJob(id);
      res.status(200).json({ ingestion: outcome });
    },

    async getCoverage(_req: Request, res: Response): Promise<void> {
      const service = buildIngestionService();
      const coverage = await service.getCoverageReport();
      res.status(200).json({ coverage });
    },
  };
}
