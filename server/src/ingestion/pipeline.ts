import type { SupabaseClient } from '@supabase/supabase-js';
import type { AppEnv } from '../config/env.js';
import { type EmbeddingProvider, GeminiEmbeddingProvider } from '../rag/embeddings.js';
import { mapSupabaseError, notFound } from '../utils/errors.js';
import { chunkMarkdown, type ChunkingOptions, type DocumentChunk } from './chunker.js';
import {
  extractDocumentFromBuffer,
  type ExtractedDocument,
  fetchOfficialDocFromUrl,
} from './extractors.js';
import { sanitizeFilename, type SupportedDocType } from './validation.js';

export interface IngestBufferInput {
  filename: string;
  mimeType?: string;
  buffer: Buffer;
  product: string;
  version?: string;
  title?: string;
  sourceUrl?: string;
  startedBy?: string;
  forceReindex?: boolean;
  chunking?: ChunkingOptions;
}

export interface IngestUrlInput {
  sourceUrl: string;
  product: string;
  version?: string;
  title?: string;
  startedBy?: string;
  forceReindex?: boolean;
  allowedDomains?: readonly string[];
  fetchImpl?: typeof fetch;
  skipDnsCheck?: boolean;
  chunking?: ChunkingOptions;
}

export interface IngestionOutcome {
  action: 'indexed' | 'reindexed' | 'skipped' | 'resumed';
  documentId: string;
  jobId: string | null;
  title: string;
  docType: SupportedDocType;
  contentHash: string;
  chunkCount: number;
  totalTokens: number;
}

export interface CoverageBucket {
  product: string;
  version: string;
  documentCount: number;
  readyCount: number;
  chunkCount: number;
  tokenCount: number;
}

export interface CoverageReport {
  totals: {
    documents: number;
    readyDocuments: number;
    pendingDocuments: number;
    failedDocuments: number;
    chunks: number;
    totalTokens: number;
  };
  byDocType: Record<SupportedDocType, number>;
  byProduct: CoverageBucket[];
  scenarioChecks: Array<{
    scenario: string;
    matchedProducts: string[];
    readyDocuments: number;
    readyChunks: number;
    covered: boolean;
  }>;
}

interface ExistingDocRow {
  id: string;
  title: string;
  source_url: string | null;
  product: string;
  version: string;
  doc_type: SupportedDocType;
  content_hash: string;
  storage_path: string | null;
  status: 'pending' | 'processing' | 'ready' | 'failed';
}

export class IngestionService {
  private readonly env: AppEnv;
  private readonly adminClient: SupabaseClient;
  private readonly embedder: EmbeddingProvider;

  constructor(deps: { env: AppEnv; adminClient: SupabaseClient; embedder?: EmbeddingProvider }) {
    this.env = deps.env;
    this.adminClient = deps.adminClient;
    this.embedder = deps.embedder ?? new GeminiEmbeddingProvider(deps.env);
  }

  public async ingestFromBuffer(input: IngestBufferInput): Promise<IngestionOutcome> {
    const extracted = await extractDocumentFromBuffer({
      filename: input.filename,
      ...(input.mimeType !== undefined ? { mimeType: input.mimeType } : {}),
      buffer: input.buffer,
      maxUploadMb: this.env.MAX_UPLOAD_MB,
      ...(input.title !== undefined ? { titleOverride: input.title } : {}),
    });

    return this.ingestExtracted({
      extracted,
      rawBuffer: input.buffer,
      rawFilename: sanitizeFilename(input.filename),
      rawMimeType: input.mimeType ?? this.defaultMimeForType(extracted.docType),
      product: input.product,
      version: input.version ?? 'unversioned',
      ...(input.sourceUrl !== undefined ? { sourceUrl: input.sourceUrl } : {}),
      ...(input.startedBy !== undefined ? { startedBy: input.startedBy } : {}),
      ...(input.forceReindex !== undefined ? { forceReindex: input.forceReindex } : {}),
      ...(input.chunking !== undefined ? { chunking: input.chunking } : {}),
    });
  }

  public async ingestFromUrl(input: IngestUrlInput): Promise<IngestionOutcome> {
    const fetched = await fetchOfficialDocFromUrl({
      sourceUrl: input.sourceUrl,
      maxUploadMb: this.env.MAX_UPLOAD_MB,
      ...(input.allowedDomains !== undefined ? { allowedDomains: input.allowedDomains } : {}),
      ...(input.fetchImpl !== undefined ? { fetchImpl: input.fetchImpl } : {}),
      ...(input.skipDnsCheck !== undefined ? { skipDnsCheck: input.skipDnsCheck } : {}),
    });

    const extracted = await extractDocumentFromBuffer({
      filename: fetched.filename,
      mimeType: fetched.mimeType,
      buffer: fetched.buffer,
      maxUploadMb: this.env.MAX_UPLOAD_MB,
      ...(input.title !== undefined ? { titleOverride: input.title } : {}),
    });

    return this.ingestExtracted({
      extracted,
      rawBuffer: fetched.buffer,
      rawFilename: sanitizeFilename(fetched.filename),
      rawMimeType: fetched.mimeType,
      product: input.product,
      version: input.version ?? 'unversioned',
      sourceUrl: fetched.finalUrl,
      ...(input.startedBy !== undefined ? { startedBy: input.startedBy } : {}),
      ...(input.forceReindex !== undefined ? { forceReindex: input.forceReindex } : {}),
      ...(input.chunking !== undefined ? { chunking: input.chunking } : {}),
    });
  }

  public async reindexDocument(
    documentId: string,
    options?: {
      startedBy?: string;
      allowedDomains?: readonly string[];
      fetchImpl?: typeof fetch;
      skipDnsCheck?: boolean;
      chunking?: ChunkingOptions;
    }
  ): Promise<IngestionOutcome> {
    const { data: doc, error } = await this.adminClient
      .from('documents')
      .select(
        'id, title, source_url, product, version, doc_type, content_hash, storage_path, status'
      )
      .eq('id', documentId)
      .maybeSingle();

    if (error) {
      throw mapSupabaseError(error);
    }
    if (!doc) {
      throw notFound('Document not found');
    }

    const existing = doc as ExistingDocRow;

    if (existing.storage_path) {
      const { data: blob, error: dlError } = await this.adminClient.storage
        .from('knowledge-docs')
        .download(existing.storage_path);
      if (!dlError && blob) {
        const buffer = Buffer.from(await blob.arrayBuffer());
        const filename =
          existing.storage_path.split('/').pop() ?? `${existing.id}.${existing.doc_type}`;
        const extracted = await extractDocumentFromBuffer({
          filename,
          buffer,
          maxUploadMb: this.env.MAX_UPLOAD_MB,
          titleOverride: existing.title,
        });
        return this.ingestExtracted({
          extracted,
          rawBuffer: buffer,
          rawFilename: sanitizeFilename(filename),
          rawMimeType: this.defaultMimeForType(extracted.docType),
          product: existing.product,
          version: existing.version,
          ...(existing.source_url !== null ? { sourceUrl: existing.source_url } : {}),
          ...(options?.startedBy !== undefined ? { startedBy: options.startedBy } : {}),
          forceReindex: true,
          targetDocumentId: existing.id,
          ...(options?.chunking !== undefined ? { chunking: options.chunking } : {}),
        });
      }
    }

    if (existing.source_url) {
      return this.ingestFromUrl({
        sourceUrl: existing.source_url,
        product: existing.product,
        version: existing.version,
        title: existing.title,
        forceReindex: true,
        ...(options?.startedBy !== undefined ? { startedBy: options.startedBy } : {}),
        ...(options?.allowedDomains !== undefined
          ? { allowedDomains: options.allowedDomains }
          : {}),
        ...(options?.fetchImpl !== undefined ? { fetchImpl: options.fetchImpl } : {}),
        ...(options?.skipDnsCheck !== undefined ? { skipDnsCheck: options.skipDnsCheck } : {}),
        ...(options?.chunking !== undefined ? { chunking: options.chunking } : {}),
      });
    }

    // Re-embed existing stored chunks cleanly if no raw artifact or source_url is stored.
    return this.reembedStoredChunks(existing, options?.startedBy);
  }

  public async resumeJob(jobId: string): Promise<IngestionOutcome> {
    const { data: job, error: jobErr } = await this.adminClient
      .from('ingestion_jobs')
      .select('id, document_id, status, stage, started_by')
      .eq('id', jobId)
      .maybeSingle();

    if (jobErr) {
      throw mapSupabaseError(jobErr);
    }
    if (!job) {
      throw notFound('Ingestion job not found');
    }

    const docId = job.document_id as string;
    const { data: doc, error: docErr } = await this.adminClient
      .from('documents')
      .select(
        'id, title, source_url, product, version, doc_type, content_hash, storage_path, status'
      )
      .eq('id', docId)
      .maybeSingle();

    if (docErr || !doc) {
      throw mapSupabaseError(docErr ?? { code: 'PGRST116', message: 'Document not found' });
    }

    const { data: existingChunks, error: chunkErr } = await this.adminClient
      .from('chunks')
      .select('id, position, heading_path, content, token_count, embedding')
      .eq('document_id', docId)
      .order('position', { ascending: true });

    if (chunkErr) {
      throw mapSupabaseError(chunkErr);
    }

    const typedDoc = doc as ExistingDocRow;
    const chunks = (existingChunks ?? []) as Array<{
      id: string;
      position: number;
      heading_path: string;
      content: string;
      token_count: number;
      embedding: unknown;
    }>;

    // If chunks haven't been persisted yet, re-run from raw storage/URL.
    if (chunks.length === 0) {
      const outcome = await this.reindexDocument(docId, {
        ...(job.started_by ? { startedBy: job.started_by as string } : {}),
      });
      return { ...outcome, action: 'resumed' };
    }

    const missing = chunks.filter((c) => c.embedding === null || c.embedding === undefined);
    const alreadyEmbeddedCount = chunks.length - missing.length;

    await this.updateJobProgress(jobId, {
      status: 'running',
      stage: 'embedding',
      processed_chunks: alreadyEmbeddedCount,
      total_chunks: chunks.length,
      error_message: null,
    });

    try {
      if (missing.length > 0) {
        let doneCount = alreadyEmbeddedCount;
        const vectors = await this.embedder.embedBatch(
          missing.map((c) => ({
            text: c.content,
            task: 'document' as const,
            title: `${typedDoc.title} — ${c.heading_path}`,
          })),
          {
            concurrency: 3,
            onItemComplete: async () => {
              doneCount += 1;
              await this.updateJobProgress(jobId, {
                processed_chunks: doneCount,
              });
            },
          }
        );

        await this.updateJobProgress(jobId, { stage: 'indexing' });
        for (let i = 0; i < missing.length; i += 1) {
          const { error: upErr } = await this.adminClient
            .from('chunks')
            .update({ embedding: JSON.stringify(vectors[i]) })
            .eq('id', missing[i]!.id);
          if (upErr) {
            throw mapSupabaseError(upErr);
          }
        }
      }

      const nowIso = new Date().toISOString();
      await this.adminClient
        .from('documents')
        .update({ status: 'ready', retrieved_at: nowIso })
        .eq('id', docId);
      await this.updateJobProgress(jobId, {
        status: 'completed',
        stage: 'completed',
        processed_chunks: chunks.length,
        total_chunks: chunks.length,
        completed_at: nowIso,
      });

      return {
        action: 'resumed',
        documentId: docId,
        jobId,
        title: typedDoc.title,
        docType: typedDoc.doc_type,
        contentHash: typedDoc.content_hash,
        chunkCount: chunks.length,
        totalTokens: chunks.reduce((acc, c) => acc + c.token_count, 0),
      };
    } catch (err) {
      await this.markJobFailed(jobId, docId, typedDoc.status === 'ready', err);
      throw err;
    }
  }

  public async getCoverageReport(): Promise<CoverageReport> {
    const { data: docs, error: docsErr } = await this.adminClient
      .from('documents')
      .select('id, title, product, version, doc_type, status');
    if (docsErr) {
      throw mapSupabaseError(docsErr);
    }

    const { data: chunks, error: chunksErr } = await this.adminClient
      .from('chunks')
      .select('id, document_id, token_count');
    if (chunksErr) {
      throw mapSupabaseError(chunksErr);
    }

    const docRows = (docs ?? []) as Array<{
      id: string;
      title: string;
      product: string;
      version: string;
      doc_type: SupportedDocType;
      status: 'pending' | 'processing' | 'ready' | 'failed';
    }>;
    const chunkRows = (chunks ?? []) as Array<{
      id: string;
      document_id: string;
      token_count: number;
    }>;

    const chunkStatsByDoc = new Map<string, { count: number; tokens: number }>();
    for (const chunk of chunkRows) {
      const current = chunkStatsByDoc.get(chunk.document_id) ?? { count: 0, tokens: 0 };
      current.count += 1;
      current.tokens += chunk.token_count;
      chunkStatsByDoc.set(chunk.document_id, current);
    }

    const byDocType: Record<SupportedDocType, number> = { pdf: 0, html: 0, markdown: 0 };
    const bucketMap = new Map<string, CoverageBucket>();

    let readyDocuments = 0;
    let pendingDocuments = 0;
    let failedDocuments = 0;
    let totalTokens = 0;

    for (const doc of docRows) {
      byDocType[doc.doc_type] += 1;
      if (doc.status === 'ready') readyDocuments += 1;
      else if (doc.status === 'failed') failedDocuments += 1;
      else pendingDocuments += 1;

      const stats = chunkStatsByDoc.get(doc.id) ?? { count: 0, tokens: 0 };
      totalTokens += stats.tokens;

      const key = `${doc.product}::${doc.version}`;
      const bucket = bucketMap.get(key) ?? {
        product: doc.product,
        version: doc.version,
        documentCount: 0,
        readyCount: 0,
        chunkCount: 0,
        tokenCount: 0,
      };
      bucket.documentCount += 1;
      if (doc.status === 'ready') bucket.readyCount += 1;
      bucket.chunkCount += stats.count;
      bucket.tokenCount += stats.tokens;
      bucketMap.set(key, bucket);
    }

    const scenarioTargets: Array<{ scenario: string; keywords: string[] }> = [
      { scenario: 'dns_resolution_failure', keywords: ['dns', 'private-link', 'private endpoint'] },
      {
        scenario: 'unreachable_service_endpoint',
        keywords: ['tcp/ip', 'winrm', 'network security', 'ip flow', 'traffic filter', 'bastion'],
      },
      { scenario: 'certificate_warning', keywords: ['certificate', 'https', 'tls'] },
      { scenario: 'vda_registration_failure', keywords: ['vda', 'delivery controller', 'hyper-v'] },
    ];

    const scenarioChecks = scenarioTargets.map((target) => {
      const matched = docRows.filter((doc) => {
        if (doc.status !== 'ready') return false;
        const text = `${doc.title} ${doc.product}`.toLowerCase();
        return target.keywords.some((kw) => text.includes(kw));
      });
      const readyChunks = matched.reduce(
        (sum, d) => sum + (chunkStatsByDoc.get(d.id)?.count ?? 0),
        0
      );
      return {
        scenario: target.scenario,
        matchedProducts: Array.from(new Set(matched.map((d) => d.product))),
        readyDocuments: matched.length,
        readyChunks,
        covered: matched.length > 0 && readyChunks > 0,
      };
    });

    return {
      totals: {
        documents: docRows.length,
        readyDocuments,
        pendingDocuments,
        failedDocuments,
        chunks: chunkRows.length,
        totalTokens,
      },
      byDocType,
      byProduct: Array.from(bucketMap.values()).sort((a, b) =>
        `${a.product}:${a.version}`.localeCompare(`${b.product}:${b.version}`)
      ),
      scenarioChecks,
    };
  }

  private defaultMimeForType(docType: SupportedDocType): string {
    if (docType === 'pdf') return 'application/pdf';
    if (docType === 'html') return 'text/html';
    return 'text/markdown';
  }

  private async ingestExtracted(params: {
    extracted: ExtractedDocument;
    rawBuffer: Buffer;
    rawFilename: string;
    rawMimeType: string;
    product: string;
    version: string;
    sourceUrl?: string;
    startedBy?: string;
    forceReindex?: boolean;
    targetDocumentId?: string;
    chunking?: ChunkingOptions;
  }): Promise<IngestionOutcome> {
    const { extracted } = params;

    // 1. Deduplicate unchanged content by SHA-256 content_hash
    const { data: hashMatch, error: hashErr } = await this.adminClient
      .from('documents')
      .select(
        'id, title, source_url, product, version, doc_type, content_hash, storage_path, status'
      )
      .eq('content_hash', extracted.contentHash)
      .maybeSingle();

    if (hashErr) {
      throw mapSupabaseError(hashErr);
    }

    if (hashMatch && (hashMatch as ExistingDocRow).status === 'ready' && !params.forceReindex) {
      const existing = hashMatch as ExistingDocRow;
      const { count } = await this.adminClient
        .from('chunks')
        .select('id', { count: 'exact', head: true })
        .eq('document_id', existing.id);

      const { data: tokenRows } = await this.adminClient
        .from('chunks')
        .select('token_count')
        .eq('document_id', existing.id);
      const totalTokens = ((tokenRows ?? []) as Array<{ token_count: number }>).reduce(
        (sum, r) => sum + r.token_count,
        0
      );

      return {
        action: 'skipped',
        documentId: existing.id,
        jobId: null,
        title: existing.title,
        docType: existing.doc_type,
        contentHash: existing.content_hash,
        chunkCount: count ?? 0,
        totalTokens,
      };
    }

    // 2. Check if updating an existing document by targetDocumentId or source_url
    let existingDoc: ExistingDocRow | null = (hashMatch as ExistingDocRow | null) ?? null;
    if (!existingDoc && params.targetDocumentId) {
      const { data } = await this.adminClient
        .from('documents')
        .select(
          'id, title, source_url, product, version, doc_type, content_hash, storage_path, status'
        )
        .eq('id', params.targetDocumentId)
        .maybeSingle();
      existingDoc = (data as ExistingDocRow | null) ?? null;
    } else if (!existingDoc && params.sourceUrl) {
      const { data } = await this.adminClient
        .from('documents')
        .select(
          'id, title, source_url, product, version, doc_type, content_hash, storage_path, status'
        )
        .eq('source_url', params.sourceUrl)
        .maybeSingle();
      existingDoc = (data as ExistingDocRow | null) ?? null;
    }

    const wasAlreadyReady = existingDoc?.status === 'ready';
    const nowIso = new Date().toISOString();
    let docId: string;

    if (existingDoc) {
      docId = existingDoc.id;
      const { error: updateErr } = await this.adminClient
        .from('documents')
        .update({
          title: extracted.title,
          source_url: params.sourceUrl ?? existingDoc.source_url,
          product: params.product,
          version: params.version,
          doc_type: extracted.docType,
          content_hash: extracted.contentHash,
          retrieved_at: nowIso,
          status: wasAlreadyReady ? 'ready' : 'processing',
        })
        .eq('id', docId);
      if (updateErr) {
        throw mapSupabaseError(updateErr);
      }
    } else {
      const { data: inserted, error: insertErr } = await this.adminClient
        .from('documents')
        .insert({
          title: extracted.title,
          source_url: params.sourceUrl ?? null,
          product: params.product,
          version: params.version,
          doc_type: extracted.docType,
          retrieved_at: nowIso,
          content_hash: extracted.contentHash,
          storage_path: null,
          status: 'processing',
          created_by: params.startedBy ?? null,
        })
        .select('id')
        .single();
      if (insertErr || !inserted) {
        throw mapSupabaseError(insertErr ?? { message: 'Failed to create document' });
      }
      docId = inserted.id as string;
    }

    // Best-effort raw upload to private Storage bucket when storage is available
    const storagePath = `${docId}/${params.rawFilename}`;
    if (this.adminClient.storage) {
      const { error: uploadErr } = await this.adminClient.storage
        .from('knowledge-docs')
        .upload(storagePath, params.rawBuffer, {
          contentType: params.rawMimeType,
          upsert: true,
        });
      if (!uploadErr) {
        await this.adminClient
          .from('documents')
          .update({ storage_path: storagePath })
          .eq('id', docId);
      }
    }

    // 3. Create tracked ingestion job
    const { data: jobRow, error: jobErr } = await this.adminClient
      .from('ingestion_jobs')
      .insert({
        document_id: docId,
        status: 'running',
        stage: 'chunking',
        processed_chunks: 0,
        started_by: params.startedBy ?? null,
        started_at: nowIso,
      })
      .select('id')
      .single();

    if (jobErr || !jobRow) {
      throw mapSupabaseError(jobErr ?? { message: 'Failed to create ingestion job' });
    }
    const jobId = jobRow.id as string;

    try {
      // 4. Section-aware chunking
      const chunks = chunkMarkdown(extracted.markdown, params.chunking);
      await this.updateJobProgress(jobId, {
        stage: 'embedding',
        total_chunks: chunks.length,
        processed_chunks: 0,
      });

      if (wasAlreadyReady) {
        // Safe reindex: embed ALL chunks in memory before touching live chunks
        const embeddings = await this.embedChunksWithProgress(chunks, extracted.title, jobId);
        await this.updateJobProgress(jobId, { stage: 'indexing' });
        await this.replaceDocumentChunksSafely(docId, chunks, embeddings);
      } else {
        // Initial / failed-recovery ingest: persist chunk rows first so crashed jobs can resume per-chunk
        await this.stageChunksForResumableIngest(docId, chunks, extracted.title, jobId);
      }

      const completedIso = new Date().toISOString();
      await this.adminClient
        .from('documents')
        .update({ status: 'ready', retrieved_at: completedIso })
        .eq('id', docId);
      await this.updateJobProgress(jobId, {
        status: 'completed',
        stage: 'completed',
        processed_chunks: chunks.length,
        total_chunks: chunks.length,
        completed_at: completedIso,
      });

      return {
        action: wasAlreadyReady ? 'reindexed' : 'indexed',
        documentId: docId,
        jobId,
        title: extracted.title,
        docType: extracted.docType,
        contentHash: extracted.contentHash,
        chunkCount: chunks.length,
        totalTokens: chunks.reduce((sum, c) => sum + c.tokenCount, 0),
      };
    } catch (err) {
      await this.markJobFailed(jobId, docId, wasAlreadyReady, err);
      throw err;
    }
  }

  private async embedChunksWithProgress(
    chunks: readonly DocumentChunk[],
    docTitle: string,
    jobId: string
  ): Promise<number[][]> {
    let completed = 0;
    return this.embedder.embedBatch(
      chunks.map((c) => ({
        text: c.content,
        task: 'document' as const,
        title: `${docTitle} — ${c.headingPath}`,
      })),
      {
        concurrency: 3,
        onItemComplete: async () => {
          completed += 1;
          await this.updateJobProgress(jobId, { processed_chunks: completed });
        },
      }
    );
  }

  private async replaceDocumentChunksSafely(
    docId: string,
    chunks: readonly DocumentChunk[],
    embeddings: readonly number[][]
  ): Promise<void> {
    if (chunks.length > 0) {
      const rows = chunks.map((c, idx) => ({
        document_id: docId,
        position: c.position,
        heading_path: c.headingPath,
        content: c.content,
        token_count: c.tokenCount,
        embedding: JSON.stringify(embeddings[idx]),
      }));
      const { error: upsertErr } = await this.adminClient
        .from('chunks')
        .upsert(rows, { onConflict: 'document_id,position' });
      if (upsertErr) {
        throw mapSupabaseError(upsertErr);
      }
    }

    const { error: trimErr } = await this.adminClient
      .from('chunks')
      .delete()
      .eq('document_id', docId)
      .gte('position', chunks.length);
    if (trimErr) {
      throw mapSupabaseError(trimErr);
    }
  }

  private async stageChunksForResumableIngest(
    docId: string,
    chunks: readonly DocumentChunk[],
    docTitle: string,
    jobId: string
  ): Promise<void> {
    if (chunks.length === 0) {
      await this.adminClient.from('chunks').delete().eq('document_id', docId);
      return;
    }

    const { data: existingRows } = await this.adminClient
      .from('chunks')
      .select('position, content, embedding')
      .eq('document_id', docId);

    const preservedByPos = new Map<number, { content: string; embedding: unknown }>();
    for (const row of (existingRows ?? []) as Array<{
      position: number;
      content: string;
      embedding: unknown;
    }>) {
      preservedByPos.set(row.position, row);
    }

    const stagedRows = chunks.map((c) => {
      const prev = preservedByPos.get(c.position);
      const keepEmbedding =
        prev &&
        prev.content === c.content &&
        prev.embedding !== null &&
        prev.embedding !== undefined
          ? prev.embedding
          : null;
      return {
        document_id: docId,
        position: c.position,
        heading_path: c.headingPath,
        content: c.content,
        token_count: c.tokenCount,
        embedding: keepEmbedding,
      };
    });

    const { error: upsertErr } = await this.adminClient
      .from('chunks')
      .upsert(stagedRows, { onConflict: 'document_id,position' });
    if (upsertErr) {
      throw mapSupabaseError(upsertErr);
    }

    await this.adminClient
      .from('chunks')
      .delete()
      .eq('document_id', docId)
      .gte('position', chunks.length);

    const toEmbed = stagedRows.filter((r) => r.embedding === null);
    let processed = stagedRows.length - toEmbed.length;
    await this.updateJobProgress(jobId, { processed_chunks: processed });

    if (toEmbed.length > 0) {
      const vectors = await this.embedder.embedBatch(
        toEmbed.map((c) => ({
          text: c.content,
          task: 'document' as const,
          title: `${docTitle} — ${c.heading_path}`,
        })),
        {
          concurrency: 3,
          onItemComplete: async () => {
            processed += 1;
            await this.updateJobProgress(jobId, { processed_chunks: processed });
          },
        }
      );

      await this.updateJobProgress(jobId, { stage: 'indexing' });
      for (let i = 0; i < toEmbed.length; i += 1) {
        const { error: embErr } = await this.adminClient
          .from('chunks')
          .update({ embedding: JSON.stringify(vectors[i]) })
          .eq('document_id', docId)
          .eq('position', toEmbed[i]!.position);
        if (embErr) {
          throw mapSupabaseError(embErr);
        }
      }
    }
  }

  private async reembedStoredChunks(
    doc: ExistingDocRow,
    startedBy?: string
  ): Promise<IngestionOutcome> {
    const nowIso = new Date().toISOString();
    const { data: jobRow, error: jobErr } = await this.adminClient
      .from('ingestion_jobs')
      .insert({
        document_id: doc.id,
        status: 'running',
        stage: 'embedding',
        processed_chunks: 0,
        started_by: startedBy ?? null,
        started_at: nowIso,
      })
      .select('id')
      .single();
    if (jobErr || !jobRow) {
      throw mapSupabaseError(jobErr ?? { message: 'Failed to create reindex job' });
    }
    const jobId = jobRow.id as string;

    try {
      const { data: chunkRows, error: chunksErr } = await this.adminClient
        .from('chunks')
        .select('id, position, heading_path, content, token_count')
        .eq('document_id', doc.id)
        .order('position', { ascending: true });
      if (chunksErr) {
        throw mapSupabaseError(chunksErr);
      }
      const chunks = (chunkRows ?? []) as Array<{
        id: string;
        position: number;
        heading_path: string;
        content: string;
        token_count: number;
      }>;

      await this.updateJobProgress(jobId, { total_chunks: chunks.length });
      let completed = 0;
      const vectors = await this.embedder.embedBatch(
        chunks.map((c) => ({
          text: c.content,
          task: 'document' as const,
          title: `${doc.title} — ${c.heading_path}`,
        })),
        {
          concurrency: 3,
          onItemComplete: async () => {
            completed += 1;
            await this.updateJobProgress(jobId, { processed_chunks: completed });
          },
        }
      );

      await this.updateJobProgress(jobId, { stage: 'indexing' });
      for (let i = 0; i < chunks.length; i += 1) {
        const { error: upErr } = await this.adminClient
          .from('chunks')
          .update({ embedding: JSON.stringify(vectors[i]) })
          .eq('id', chunks[i]!.id);
        if (upErr) {
          throw mapSupabaseError(upErr);
        }
      }

      const doneIso = new Date().toISOString();
      await this.adminClient
        .from('documents')
        .update({ status: 'ready', retrieved_at: doneIso })
        .eq('id', doc.id);
      await this.updateJobProgress(jobId, {
        status: 'completed',
        stage: 'completed',
        completed_at: doneIso,
      });

      return {
        action: 'reindexed',
        documentId: doc.id,
        jobId,
        title: doc.title,
        docType: doc.doc_type,
        contentHash: doc.content_hash,
        chunkCount: chunks.length,
        totalTokens: chunks.reduce((sum, c) => sum + c.token_count, 0),
      };
    } catch (err) {
      await this.markJobFailed(jobId, doc.id, doc.status === 'ready', err);
      throw err;
    }
  }

  private async updateJobProgress(jobId: string, patch: Record<string, unknown>): Promise<void> {
    await this.adminClient.from('ingestion_jobs').update(patch).eq('id', jobId);
  }

  private async markJobFailed(
    jobId: string,
    docId: string,
    preserveReadyStatus: boolean,
    err: unknown
  ): Promise<void> {
    const message = err instanceof Error ? err.message : 'Unknown ingestion failure';
    await this.adminClient
      .from('ingestion_jobs')
      .update({
        status: 'failed',
        stage: 'failed',
        error_message: message.slice(0, 1000),
      })
      .eq('id', jobId);

    if (!preserveReadyStatus) {
      await this.adminClient.from('documents').update({ status: 'failed' }).eq('id', docId);
    }
  }
}
