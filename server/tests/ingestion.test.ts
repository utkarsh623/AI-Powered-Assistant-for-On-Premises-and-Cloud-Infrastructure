import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import type { SupabaseClient } from '@supabase/supabase-js';
import request from 'supertest';
import { describe, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import type { AppEnv } from '../src/config/env.js';
import { chunkMarkdown } from '../src/ingestion/chunker.js';
import {
  extractHtmlToMarkdown,
  extractPdfToMarkdown,
  fetchOfficialDocFromUrl,
} from '../src/ingestion/extractors.js';
import { IngestionService } from '../src/ingestion/pipeline.js';
import {
  assertPublicDnsResolution,
  detectAndValidateFile,
  isPrivateOrReservedIp,
  validateAllowedSourceUrl,
} from '../src/ingestion/validation.js';
import type { EmbeddingProvider } from '../src/rag/embeddings.js';
import type { SupabaseClientFactory } from '../src/services/supabase.js';

function buildMinimalValidPdf(text: string): Buffer {
  const safeText = text.replace(/[()\\]/g, '');
  const streamBody = `BT /F1 12 Tf 72 720 Td (${safeText}) Tj ET`;
  const objects = [
    '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n',
    '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n',
    '3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>\nendobj\n',
    `4 0 obj\n<< /Length ${Buffer.byteLength(streamBody, 'utf8')} >>\nstream\n${streamBody}\nendstream\nendobj\n`,
    '5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n',
  ];

  let pdf = '%PDF-1.4\n';
  const offsets: number[] = [];
  for (const obj of objects) {
    offsets.push(Buffer.byteLength(pdf, 'utf8'));
    pdf += obj;
  }
  const xrefPos = Buffer.byteLength(pdf, 'utf8');
  pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (const off of offsets) {
    pdf += `${String(off).padStart(10, '0')} 00000 n \n`;
  }
  pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefPos}\n%%EOF\n`;
  return Buffer.from(pdf, 'utf8');
}

type Row = Record<string, unknown>;

function createInMemoryIngestionDb() {
  const tables: Record<string, Row[]> = {
    profiles: [{ id: 'admin-1', name: 'Admin', role: 'admin' }],
    documents: [],
    chunks: [],
    ingestion_jobs: [],
  };
  const storageObjects = new Map<string, Buffer>();
  let seq = 1;
  const nextId = () => `10000000-0000-4000-8000-${String(seq++).padStart(12, '0')}`;

  const client = {
    auth: {
      async getUser(jwt: string) {
        if (jwt === 'admin-token')
          return { data: { user: { id: 'admin-1', email: 'a@b.com' } }, error: null };
        return { data: { user: null }, error: { message: 'Invalid' } };
      },
    },
    storage: {
      from() {
        return {
          async upload(path: string, buf: Buffer) {
            storageObjects.set(path, Buffer.from(buf));
            return { data: { path }, error: null };
          },
          async download(path: string) {
            const buf = storageObjects.get(path);
            if (!buf) return { data: null, error: { message: 'Not found' } };
            return { data: new Blob([new Uint8Array(buf)]), error: null };
          },
        };
      },
    },
    async rpc(name: string) {
      if (name !== 'infraassist_current_profile') throw new Error('Unexpected RPC');
      return { data: tables.profiles?.[0], error: null };
    },
    from(tableName: string) {
      const rows = (tables[tableName] ??= []);
      let op: 'select' | 'insert' | 'update' | 'upsert' | 'delete' = 'select';
      let payload: unknown = null;
      let onConflict = '';
      let headOnly = false;
      let countMode = false;
      const predicates: Array<(r: Row) => boolean> = [];
      let orderCol: string | null = null;
      let orderAsc = true;
      let rangeBounds: [number, number] | null = null;

      const exec = async (singleMode: 'none' | 'single' | 'maybeSingle') => {
        const now = new Date().toISOString();
        if (op === 'insert') {
          const items = (Array.isArray(payload) ? payload : [payload]) as Row[];
          const inserted = items.map((item) => {
            const row = { id: nextId(), created_at: now, updated_at: now, ...item };
            rows.push(row);
            return row;
          });
          return {
            data: singleMode === 'none' ? inserted : inserted[0],
            error: null,
          };
        }

        if (op === 'upsert') {
          const items = (Array.isArray(payload) ? payload : [payload]) as Row[];
          const out: Row[] = [];
          const conflictCols = onConflict
            .split(',')
            .map((c) => c.trim())
            .filter(Boolean);
          for (const item of items) {
            const idx = rows.findIndex((r) => conflictCols.every((c) => r[c] === item[c]));
            if (idx >= 0) {
              rows[idx] = { ...rows[idx], ...item, updated_at: now };
              out.push(rows[idx]!);
            } else {
              const row = { id: nextId(), created_at: now, updated_at: now, ...item };
              rows.push(row);
              out.push(row);
            }
          }
          return { data: singleMode === 'none' ? out : out[0], error: null };
        }

        let matched = rows.filter((r) => predicates.every((fn) => fn(r)));

        if (op === 'update') {
          const patch = payload as Row;
          for (const m of matched) Object.assign(m, patch, { updated_at: now });
        } else if (op === 'delete') {
          for (const m of matched) {
            const idx = rows.indexOf(m);
            if (idx >= 0) rows.splice(idx, 1);
          }
        }

        if (orderCol) {
          matched = [...matched].sort((a, b) => {
            const av = a[orderCol!];
            const bv = b[orderCol!];
            if (av === bv) return 0;
            const cmp = String(av ?? '') < String(bv ?? '') ? -1 : 1;
            return orderAsc ? cmp : -cmp;
          });
        }
        if (rangeBounds) {
          matched = matched.slice(rangeBounds[0], rangeBounds[1] + 1);
        }

        if (singleMode === 'single') {
          if (matched.length === 0)
            return { data: null, error: { code: 'PGRST116', message: 'Not found' } };
          return { data: matched[0], error: null };
        }
        if (singleMode === 'maybeSingle') {
          return { data: matched[0] ?? null, error: null };
        }
        return {
          data: headOnly ? null : matched,
          count: countMode ? matched.length : null,
          error: null,
        };
      };

      const builder = {
        select(_cols?: string, opts?: { count?: string; head?: boolean }) {
          if (opts?.head) headOnly = true;
          if (opts?.count === 'exact') countMode = true;
          return builder;
        },
        insert(data: unknown) {
          op = 'insert';
          payload = data;
          return builder;
        },
        update(data: unknown) {
          op = 'update';
          payload = data;
          return builder;
        },
        upsert(data: unknown, opts?: { onConflict?: string }) {
          op = 'upsert';
          payload = data;
          onConflict = opts?.onConflict ?? '';
          return builder;
        },
        delete() {
          op = 'delete';
          return builder;
        },
        eq(col: string, val: unknown) {
          predicates.push((r) => r[col] === val);
          return builder;
        },
        gte(col: string, val: number) {
          predicates.push((r) => Number(r[col] ?? 0) >= val);
          return builder;
        },
        order(col: string, opts?: { ascending?: boolean }) {
          orderCol = col;
          orderAsc = opts?.ascending ?? true;
          return builder;
        },
        range(from: number, to: number) {
          rangeBounds = [from, to];
          return builder;
        },
        limit() {
          return builder;
        },
        single() {
          return exec('single');
        },
        maybeSingle() {
          return exec('maybeSingle');
        },
        then<T1 = unknown, T2 = never>(
          onf?: ((v: unknown) => T1 | PromiseLike<T1>) | null,
          onr?: ((e: unknown) => T2 | PromiseLike<T2>) | null
        ) {
          return exec('none').then(onf, onr);
        },
      };
      return builder;
    },
  } as unknown as SupabaseClient;

  return { client, tables, storageObjects };
}

function createFakeEmbedder(failOnCall?: number): {
  embedder: EmbeddingProvider;
  calls: number;
} {
  let calls = 0;
  const embedder: EmbeddingProvider = {
    modelName: 'gemini-embedding-2',
    dimensions: 768,
    async embedOne() {
      calls += 1;
      if (failOnCall !== undefined && calls === failOnCall) {
        throw new Error('Simulated embedding failure');
      }
      return Array.from({ length: 768 }, (_, i) => (i === 0 ? 1 : 0));
    },
    async embedBatch(inputs, options) {
      const out: number[][] = [];
      for (let i = 0; i < inputs.length; i += 1) {
        out.push(await embedder.embedOne(inputs[i]!));
        await options?.onItemComplete?.(i + 1, inputs.length);
      }
      return out;
    },
  };

  return {
    embedder,
    get calls() {
      return calls;
    },
  };
}

const testEnv: AppEnv = {
  PORT: 8080,
  NODE_ENV: 'test',
  SUPABASE_URL: 'https://example.supabase.co',
  SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_test',
  SUPABASE_SECRET_KEY: 'sb_secret_test',
  GEMINI_API_KEY: 'test-gemini',
  GEMINI_EMBED_MODEL: 'gemini-embedding-2',
  GEMINI_CHAT_MODEL: 'gemini-3.8-flash',
  EMBED_DIM: 768,
  ALLOWED_ORIGINS: ['http://localhost:8080'],
  RETRIEVAL_TOP_K: 8,
  MIN_EVIDENCE_SCORE: 0.35,
  MAX_UPLOAD_MB: 10,
  DAILY_QUESTION_LIMIT: 50,
};

describe('Phase 4 Document Ingestion', () => {
  it('validates uploaded file magic bytes, extensions, and size limits', () => {
    const validMd = detectAndValidateFile({
      filename: 'guide.md',
      mimeType: 'text/markdown',
      buffer: Buffer.from('# DNS Guide\n\nCheck DNS forwarders.', 'utf8'),
      maxUploadMb: 10,
    });
    expect(validMd.docType).toBe('markdown');

    const exeAsPdf = Buffer.from([0x4d, 0x5a, 0x90, 0x00, 0x03]);
    expect(() =>
      detectAndValidateFile({
        filename: 'fake.pdf',
        mimeType: 'application/pdf',
        buffer: exeAsPdf,
        maxUploadMb: 10,
      })
    ).toThrow(/binary file signature/);

    const textAsPdf = Buffer.from('Just plain text', 'utf8');
    expect(() =>
      detectAndValidateFile({
        filename: 'not-pdf.pdf',
        buffer: textAsPdf,
        maxUploadMb: 10,
      })
    ).toThrow(/%PDF-/);

    const oversized = Buffer.alloc(2 * 1024 * 1024, 'a');
    expect(() =>
      detectAndValidateFile({
        filename: 'big.md',
        buffer: oversized,
        maxUploadMb: 1,
      })
    ).toThrow(/MAX_UPLOAD_MB/);
  });

  it('enforces official URL allow-list and blocks SSRF targets', async () => {
    const ok = validateAllowedSourceUrl(
      'https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-troubleshooting-guidance'
    );
    expect(ok.hostname).toBe('learn.microsoft.com');

    expect(() => validateAllowedSourceUrl('http://learn.microsoft.com/en-us/test')).toThrow(
      /HTTPS/
    );
    expect(() => validateAllowedSourceUrl('https://evil.example.com/guide')).toThrow(/allow-list/);
    expect(() => validateAllowedSourceUrl('https://127.0.0.1/admin')).toThrow(/Local, internal/);
    expect(isPrivateOrReservedIp('169.254.169.254')).toBe(true);
    expect(isPrivateOrReservedIp('10.20.0.5')).toBe(true);
    expect(isPrivateOrReservedIp('20.76.201.171')).toBe(false);

    await expect(
      assertPublicDnsResolution(ok, (async () => [{ address: '127.0.0.1', family: 4 }]) as never)
    ).rejects.toThrow(/non-public DNS/);

    // Verify redirect to disallowed host is blocked
    const fakeFetch = vi.fn(async () => {
      return new Response(null, {
        status: 302,
        headers: { location: 'https://untrusted.example.com/phish' },
      });
    });
    await expect(
      fetchOfficialDocFromUrl({
        sourceUrl: 'https://learn.microsoft.com/en-us/test',
        maxUploadMb: 10,
        fetchImpl: fakeFetch as unknown as typeof fetch,
        skipDnsCheck: true,
      })
    ).rejects.toThrow(/allow-list/);
  });

  it('cleans HTML nav/footers while keeping headings, code blocks, warnings, and GFM tables', () => {
    const sampleHtml = `
      <!doctype html>
      <html>
        <head><title>DNS Troubleshooting Guidance</title></head>
        <body>
          <header><nav>Skip to main content | Home | Products</nav></header>
          <main>
            <article>
              <h1>DNS Troubleshooting Guidance</h1>
              <p>Verify forwarders before restarting the DNS service.</p>
              <div class="WARNING">
                <p>Clearing the server cache temporarily increases upstream query traffic.</p>
              </div>
              <h2>Verify DNS Resolution</h2>
              <pre><code class="language-powershell">Resolve-DnsName -Name dc01.corp.local -Server 10.0.0.10</code></pre>
              <table>
                <thead><tr><th>Port</th><th>Protocol</th><th>Purpose</th></tr></thead>
                <tbody>
                  <tr><td>53</td><td>UDP/TCP</td><td>Standard DNS queries</td></tr>
                </tbody>
              </table>
            </article>
          </main>
          <footer>Copyright Microsoft Corp | Privacy | Terms of Use</footer>
        </body>
      </html>
    `;

    const extracted = extractHtmlToMarkdown(sampleHtml);
    expect(extracted.docType).toBe('html');
    expect(extracted.markdown).not.toContain('Skip to main content');
    expect(extracted.markdown).not.toContain('Copyright Microsoft Corp');
    expect(extracted.markdown).toContain('```powershell');
    expect(extracted.markdown).toContain('Resolve-DnsName -Name dc01.corp.local');
    expect(extracted.markdown).toContain('| Port | Protocol | Purpose |');
    expect(extracted.markdown).toContain('| 53 | UDP/TCP | Standard DNS queries |');
    expect(extracted.markdown).toContain('WARNING:');
  });

  it('keeps commands and caution labels in short HTML fragments', () => {
    const result = extractHtmlToMarkdown(
      '<nav>Site menu</nav><h1>Setup</h1><div class="caution"><p>Review first.</p>' +
        '<pre><code>Get-Service DNS</code></pre></div><script>discardMe()</script>'
    );
    expect(result.markdown).toContain('CAUTION:');
    expect(result.markdown).toContain('Get-Service DNS');
    expect(result.markdown).not.toMatch(/Site menu|discardMe/);
  });

  it('extracts text from a valid PDF buffer using unpdf', async () => {
    const pdfBuf = buildMinimalValidPdf('Windows Server DNS Resolution Check Event 1014');
    const extracted = await extractPdfToMarkdown(pdfBuf, 'DNS PDF');
    expect(extracted.docType).toBe('pdf');
    expect(extracted.pageCount).toBe(1);
    expect(extracted.markdown).toContain('Windows Server DNS Resolution Check Event 1014');
  });

  it('chunks by section and never separates a warning or prerequisite from its command', () => {
    const markdown = `
# WinRM HTTPS Setup

## Prerequisites

> [!WARNING]
> Do not delete an existing production WinRM listener without scheduling a maintenance window.

\`\`\`powershell
winrm delete winrm/config/Listener?Address=*+Transport=HTTPS
\`\`\`

## Create HTTPS Listener

Ensure the certificate Subject Alternative Name matches the server FQDN and Server Authentication EKU is present.

\`\`\`powershell
winrm create winrm/config/Listener?Address=*+Transport=HTTPS '@{Hostname="srv01.corp.local";CertificateThumbprint="ABC123"}'
\`\`\`
    `;

    const chunks = chunkMarkdown(markdown, { targetTokens: 90, maxTokens: 160, overlapTokens: 20 });
    expect(chunks.length).toBeGreaterThanOrEqual(2);

    const warningChunk = chunks.find((c) => c.content.includes('Do not delete an existing'));
    expect(warningChunk).toBeDefined();
    expect(warningChunk!.content).toContain('winrm delete winrm/config/Listener');
    expect(warningChunk!.headingPath).toContain('Prerequisites');
  });

  it('skips duplicate uploads by content hash, preserves chunks on failed reindex, resumes jobs, and reports coverage', async () => {
    const db = createInMemoryIngestionDb();
    const firstEmbed = createFakeEmbedder();
    const service = new IngestionService({
      env: testEnv,
      adminClient: db.client,
      embedder: firstEmbed.embedder,
    });

    const mdBuffer = Buffer.from(
      '# DNS Troubleshooting Guidance\n\nCheck `Resolve-DnsName` and UDP port 53.',
      'utf8'
    );

    // 1. Initial ingest
    const first = await service.ingestFromBuffer({
      filename: 'dns.md',
      buffer: mdBuffer,
      product: 'Windows Server',
      version: '2022',
      startedBy: 'admin-1',
    });
    expect(first.action).toBe('indexed');
    expect(first.chunkCount).toBeGreaterThan(0);
    expect(db.tables.documents).toHaveLength(1);
    const initialChunksCount = db.tables.chunks.length;

    // 2. Re-running same file skips without creating duplicates
    const second = await service.ingestFromBuffer({
      filename: 'dns.md',
      buffer: mdBuffer,
      product: 'Windows Server',
      version: '2022',
      startedBy: 'admin-1',
    });
    expect(second.action).toBe('skipped');
    expect(second.documentId).toBe(first.documentId);
    expect(db.tables.documents).toHaveLength(1);
    expect(db.tables.chunks).toHaveLength(initialChunksCount);

    // 3. Failed reindex preserves live ready chunks
    const failingEmbed = createFakeEmbedder(1);
    const failingService = new IngestionService({
      env: testEnv,
      adminClient: db.client,
      embedder: failingEmbed.embedder,
    });
    await expect(failingService.reindexDocument(first.documentId)).rejects.toThrow(
      /Simulated embedding failure/
    );
    expect(db.tables.chunks).toHaveLength(initialChunksCount);
    expect(db.tables.documents[0]?.status).toBe('ready');

    // 4. Interrupted initial job with partial chunks resumes cleanly
    const partialDocId = '90000000-0000-4000-8000-000000000001';
    const partialJobId = '90000000-0000-4000-8000-000000000002';
    db.tables.documents.push({
      id: partialDocId,
      title: 'Citrix VDA Registration',
      source_url: null,
      product: 'Citrix',
      version: '2402 LTSR',
      doc_type: 'markdown',
      content_hash: 'f'.repeat(64),
      storage_path: null,
      status: 'failed',
    });
    db.tables.chunks.push(
      {
        id: '90000000-0000-4000-8000-000000000011',
        document_id: partialDocId,
        position: 0,
        heading_path: 'Port 80',
        content: 'Verify TCP port 80.',
        token_count: 5,
        embedding: '[1,0]', // already embedded
      },
      {
        id: '90000000-0000-4000-8000-000000000012',
        document_id: partialDocId,
        position: 1,
        heading_path: 'Kerberos',
        content: 'Check time sync.',
        token_count: 4,
        embedding: null, // pending
      }
    );
    db.tables.ingestion_jobs.push({
      id: partialJobId,
      document_id: partialDocId,
      status: 'failed',
      stage: 'embedding',
      processed_chunks: 1,
      total_chunks: 2,
      started_by: 'admin-1',
    });

    const resumeEmbed = createFakeEmbedder();
    const resumeService = new IngestionService({
      env: testEnv,
      adminClient: db.client,
      embedder: resumeEmbed.embedder,
    });
    const resumed = await resumeService.resumeJob(partialJobId);
    expect(resumed.action).toBe('resumed');
    expect(resumeEmbed.calls).toBe(1); // Only the 1 missing chunk was embedded!
    expect(
      db.tables.chunks.find((c) => c.position === 1 && c.document_id === partialDocId)?.embedding
    ).not.toBeNull();

    // 5. Coverage report
    const coverage = await resumeService.getCoverageReport();
    expect(coverage.totals.readyDocuments).toBe(2);
    expect(
      coverage.scenarioChecks.find((s) => s.scenario === 'dns_resolution_failure')?.covered
    ).toBe(true);
    expect(
      coverage.scenarioChecks.find((s) => s.scenario === 'vda_registration_failure')?.covered
    ).toBe(true);
  });

  it('validates the curated 20-document corpus manifest against URL allow-list and demo scenarios', () => {
    const manifestPath = resolve(import.meta.dirname, '../../eval/corpus_manifest.json');
    const manifest = JSON.parse(readFileSync(manifestPath, 'utf8')) as {
      documents: Array<{ id: string; product: string; sourceUrl: string; scenario: string }>;
    };

    expect(manifest.documents.length).toBeGreaterThanOrEqual(15);
    expect(manifest.documents.length).toBeLessThanOrEqual(30);

    const scenarios = new Set(manifest.documents.map((d) => d.scenario));
    expect(scenarios.has('dns_resolution_failure')).toBe(true);
    expect(scenarios.has('unreachable_service_endpoint')).toBe(true);
    expect(scenarios.has('certificate_warning')).toBe(true);
    expect(scenarios.has('vda_registration_failure')).toBe(true);

    for (const doc of manifest.documents) {
      const url = validateAllowedSourceUrl(doc.sourceUrl);
      expect(url.protocol).toBe('https:');
    }
  });

  it('exposes admin upload, chunk inspection, and coverage endpoints via Express API', async () => {
    const db = createInMemoryIngestionDb();
    const { embedder } = createFakeEmbedder();
    const factory: SupabaseClientFactory = {
      createAuthClient: () => db.client,
      createUserClient: () => db.client,
      createAdminClient: () => db.client,
    };

    const app = createApp({ env: testEnv, supabaseFactory: factory, embedder });

    const uploadRes = await request(app)
      .post('/api/v1/admin/documents/upload')
      .set('Authorization', 'Bearer admin-token')
      .field('product', 'Azure')
      .field('version', 'current')
      .attach('file', Buffer.from('# Azure NSG\n\nVerify IP Flow Verify.', 'utf8'), 'nsg.md');

    expect(uploadRes.status).toBe(201);
    const docId = uploadRes.body.ingestion.documentId as string;

    const chunksRes = await request(app)
      .get(`/api/v1/admin/documents/${docId}/chunks`)
      .set('Authorization', 'Bearer admin-token');
    expect(chunksRes.status).toBe(200);
    expect(chunksRes.body.chunks.length).toBeGreaterThan(0);

    const reindexRes = await request(app)
      .post(`/api/v1/admin/documents/${docId}/reindex`)
      .set('Authorization', 'Bearer admin-token');
    expect(reindexRes.status).toBe(202);
    expect(reindexRes.body.ingestion.action).toBe('reindexed');

    const coverageRes = await request(app)
      .get('/api/v1/admin/coverage')
      .set('Authorization', 'Bearer admin-token');
    expect(coverageRes.status).toBe(200);
    expect(coverageRes.body.coverage.totals.readyDocuments).toBe(1);

    const disallowedUrlRes = await request(app)
      .post('/api/v1/admin/documents/import-url')
      .set('Authorization', 'Bearer admin-token')
      .send({
        sourceUrl: 'https://untrusted.example.com/bad',
        product: 'Azure',
      });
    expect(disallowedUrlRes.status).toBe(400);
  });
});
