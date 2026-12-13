import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { extname, join, resolve } from 'node:path';
import { loadEnv } from '../src/config/env.js';
import { chunkMarkdown } from '../src/ingestion/chunker.js';
import { extractDocumentFromBuffer, fetchOfficialDocFromUrl } from '../src/ingestion/extractors.js';
import { IngestionService } from '../src/ingestion/pipeline.js';
import { createSupabaseClientFactory } from '../src/services/supabase.js';

interface ManifestDoc {
  id: string;
  title: string;
  product: string;
  version: string;
  docType: string;
  sourceUrl: string;
  scenario?: string;
}

interface CorpusManifest {
  documents: ManifestDoc[];
}

interface CliFlags {
  manifestPath?: string;
  dirPath?: string;
  product?: string;
  version?: string;
  dryRun: boolean;
  force: boolean;
  resumeJobs: boolean;
  limit?: number;
  targetTokens?: number;
  overlapTokens?: number;
}

function parseFlags(argv: readonly string[]): CliFlags {
  const flags: CliFlags = {
    dryRun: false,
    force: false,
    resumeJobs: false,
  };

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i]!;
    const next = argv[i + 1];
    if (arg === '--dry-run') flags.dryRun = true;
    else if (arg === '--force') flags.force = true;
    else if (arg === '--resume') flags.resumeJobs = true;
    else if (arg === '--manifest' && next) {
      flags.manifestPath = next;
      i += 1;
    } else if (arg === '--dir' && next) {
      flags.dirPath = next;
      i += 1;
    } else if (arg === '--product' && next) {
      flags.product = next;
      i += 1;
    } else if (arg === '--version' && next) {
      flags.version = next;
      i += 1;
    } else if (arg === '--limit' && next) {
      flags.limit = Number.parseInt(next, 10);
      i += 1;
    } else if (arg === '--chunk-size' && next) {
      flags.targetTokens = Number.parseInt(next, 10);
      i += 1;
    } else if (arg === '--overlap' && next) {
      flags.overlapTokens = Number.parseInt(next, 10);
      i += 1;
    }
  }

  return flags;
}

function collectFilesRecursive(dir: string): string[] {
  const entries = readdirSync(dir);
  const files: string[] = [];
  for (const entry of entries) {
    const full = join(dir, entry);
    const st = statSync(full);
    if (st.isDirectory()) {
      files.push(...collectFilesRecursive(full));
    } else if (
      ['.pdf', '.html', '.htm', '.md', '.markdown'].includes(extname(full).toLowerCase())
    ) {
      files.push(full);
    }
  }
  return files;
}

async function run(): Promise<void> {
  const localEnvPath = resolve(process.cwd(), '.env');
  if (existsSync(localEnvPath) && typeof process.loadEnvFile === 'function') {
    process.loadEnvFile(localEnvPath);
  }

  const flags = parseFlags(process.argv.slice(2));
  const defaultManifest = resolve(import.meta.dirname, '../../eval/corpus_manifest.json');
  const manifestPath = flags.manifestPath
    ? resolve(process.cwd(), flags.manifestPath)
    : defaultManifest;
  const chunking = {
    ...(flags.targetTokens !== undefined ? { targetTokens: flags.targetTokens } : {}),
    ...(flags.overlapTokens !== undefined ? { overlapTokens: flags.overlapTokens } : {}),
  };

  if (flags.dryRun) {
    const maxUploadMb = Number.parseInt(process.env.MAX_UPLOAD_MB ?? '10', 10) || 10;
    if (flags.dirPath) {
      const files = collectFilesRecursive(resolve(process.cwd(), flags.dirPath));
      const slice = flags.limit ? files.slice(0, flags.limit) : files;
      for (const file of slice) {
        const buffer = readFileSync(file);
        const extracted = await extractDocumentFromBuffer({
          filename: file,
          buffer,
          maxUploadMb,
        });
        const chunks = chunkMarkdown(extracted.markdown, chunking);
        console.log(
          JSON.stringify({
            mode: 'dry-run',
            file,
            title: extracted.title,
            docType: extracted.docType,
            contentHash: extracted.contentHash,
            chunkCount: chunks.length,
            sampleChunk: chunks[0] ?? null,
          })
        );
      }
      return;
    }

    const manifest = JSON.parse(readFileSync(manifestPath, 'utf8')) as CorpusManifest;
    const items = flags.limit ? manifest.documents.slice(0, flags.limit) : manifest.documents;
    for (const item of items) {
      const fetched = await fetchOfficialDocFromUrl({
        sourceUrl: item.sourceUrl,
        maxUploadMb,
      });
      const extracted = await extractDocumentFromBuffer({
        filename: fetched.filename,
        mimeType: fetched.mimeType,
        buffer: fetched.buffer,
        maxUploadMb,
        titleOverride: item.title,
      });
      const chunks = chunkMarkdown(extracted.markdown, chunking);
      console.log(
        JSON.stringify({
          mode: 'dry-run',
          id: item.id,
          product: item.product,
          version: item.version,
          title: extracted.title,
          contentHash: extracted.contentHash,
          chunkCount: chunks.length,
          firstHeading: chunks[0]?.headingPath ?? null,
        })
      );
    }
    return;
  }

  const env = loadEnv();
  const factory = createSupabaseClientFactory(env);
  const adminClient = factory.createAdminClient();
  const service = new IngestionService({ env, adminClient });

  if (flags.resumeJobs) {
    const { data: incompleteJobs, error } = await adminClient
      .from('ingestion_jobs')
      .select('id, document_id, status')
      .in('status', ['failed', 'queued', 'running'])
      .order('created_at', { ascending: true });
    if (error) {
      throw new Error(`Failed to load incomplete jobs: ${error.message}`);
    }
    for (const job of incompleteJobs ?? []) {
      const res = await service.resumeJob(job.id as string);
      console.log(JSON.stringify(res));
    }
  }

  if (flags.dirPath) {
    const files = collectFilesRecursive(resolve(process.cwd(), flags.dirPath));
    const slice = flags.limit ? files.slice(0, flags.limit) : files;
    for (const file of slice) {
      const buffer = readFileSync(file);
      const outcome = await service.ingestFromBuffer({
        filename: file,
        buffer,
        product: flags.product ?? 'General',
        version: flags.version ?? 'unversioned',
        forceReindex: flags.force,
        chunking,
      });
      console.log(JSON.stringify({ file, ...outcome }));
    }
    return;
  }

  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8')) as CorpusManifest;
  const docs = flags.limit ? manifest.documents.slice(0, flags.limit) : manifest.documents;
  const summary = { indexed: 0, reindexed: 0, skipped: 0, failed: 0 };

  for (const doc of docs) {
    try {
      const outcome = await service.ingestFromUrl({
        sourceUrl: doc.sourceUrl,
        product: doc.product,
        version: doc.version,
        title: doc.title,
        forceReindex: flags.force,
        chunking,
      });
      if (outcome.action === 'indexed') summary.indexed += 1;
      else if (outcome.action === 'reindexed') summary.reindexed += 1;
      else if (outcome.action === 'skipped') summary.skipped += 1;
      console.log(JSON.stringify({ manifestId: doc.id, ...outcome }));
    } catch (err) {
      summary.failed += 1;
      console.error(
        JSON.stringify({
          manifestId: doc.id,
          sourceUrl: doc.sourceUrl,
          error: err instanceof Error ? err.message : String(err),
        })
      );
    }
  }

  console.log('Ingestion summary:', JSON.stringify(summary));
  if (summary.failed > 0) {
    process.exitCode = 1;
  }
}

run().catch((err) => {
  console.error(err instanceof Error ? err.message : err);
  process.exitCode = 1;
});
