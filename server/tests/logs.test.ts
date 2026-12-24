import type { SupabaseClient } from '@supabase/supabase-js';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import type { AppEnv } from '../src/config/env.js';
import { extractLogSignalsFromRedacted } from '../src/logs/extractor.js';
import { redactLogContent } from '../src/logs/redactor.js';
import { MAX_LOG_FILE_BYTES, validateAndDecodeLogUpload } from '../src/logs/validation.js';
import type { EmbeddingProvider } from '../src/rag/embeddings.js';
import type { AnswerProvider } from '../src/rag/llm.js';
import type { RetrieverLike } from '../src/services/groundedChat.js';
import type { SupabaseClientFactory } from '../src/services/supabase.js';

const testEnv: AppEnv = {
  PORT: 8080,
  NODE_ENV: 'test',
  SUPABASE_URL: 'https://example.supabase.co',
  SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_test_key',
  SUPABASE_SECRET_KEY: 'sb_secret_test_key',
  GEMINI_API_KEY: 'test-gemini-key',
  GEMINI_EMBED_MODEL: 'gemini-embedding-2',
  GEMINI_CHAT_MODEL: 'gemini-3.8-flash',
  EMBED_DIM: 768,
  ALLOWED_ORIGINS: ['https://infraassist.web.app'],
  RETRIEVAL_TOP_K: 5,
  MIN_EVIDENCE_SCORE: 0.35,
  MAX_UPLOAD_MB: 10,
  DAILY_QUESTION_LIMIT: 50,
};

function createUserStubFactory(): SupabaseClientFactory {
  const client = {
    auth: {
      async getUser(jwt: string) {
        if (jwt !== 'token-user-a') {
          return { data: { user: null }, error: { message: 'Invalid' } };
        }
        return {
          data: {
            user: { id: '11111111-1111-4111-8111-111111111111', email: 'op@example.com' },
          },
          error: null,
        };
      },
    },
    async rpc(name: string) {
      if (name === 'ai_usage') return { data: { status: 'ok', used: 1 }, error: null };
      if (name !== 'infraassist_current_profile') throw new Error('Unexpected RPC');
      return {
        data: { id: '11111111-1111-4111-8111-111111111111', role: 'user', name: 'Operator' },
        error: null,
      };
    },
    from(table: string) {
      let countOnly = false;
      const chain = {
        select(_cols?: string, opts?: { count?: string; head?: boolean }) {
          if (opts?.count === 'exact' || opts?.head) countOnly = true;
          return chain;
        },
        eq() {
          return chain;
        },
        gte() {
          return chain;
        },
        single() {
          return Promise.resolve({
            data: table === 'profiles' ? { role: 'user', name: 'Operator' } : null,
            error: null,
          });
        },
        maybeSingle() {
          return Promise.resolve({
            data: table === 'profiles' ? { role: 'user', name: 'Operator' } : null,
            error: null,
          });
        },
        then<TResult1 = unknown>(
          onfulfilled?: ((value: unknown) => TResult1 | PromiseLike<TResult1>) | null
        ) {
          const payload = countOnly
            ? { data: null, count: 0, error: null }
            : { data: [], error: null };
          return Promise.resolve(payload).then(onfulfilled);
        },
      };
      return chain;
    },
  } as unknown as SupabaseClient;

  return {
    createAuthClient: () => client,
    createUserClient: () => client,
    createAdminClient: () => client,
  };
}

const SEEDED_SECRETS = [
  'SuperSecretBindPass99!',
  'DbPass!2026',
  'AIzaSyDummySyntheticKeyValue1234567890abcd',
  'AQ.Ab8DummySyntheticGeminiKey1234567890abcdef',
  'AKIAIOSFODNN7EXAMPLE',
  'ghp_SyntheticGitHubTokenValue1234567890ab',
  'sb_secret_SyntheticSupabaseKey999',
  'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJvcCJ9.signatureTokenPart99',
  'SharedAccessKey=SyntheticSasKeyValueBase64==',
  'alice.admin@corp-infra-test.com',
  '10.24.18.42',
  '192.168.55.101',
  '2001:db8:85a3::8a2e:370:7334',
  'dc01.corp.contoso.com',
  'ddc-west-02.prod.internal',
  'WIN-FILESVR-09',
  'SRV-VDA-77',
] as const;

const SYNTHETIC_LOG_PAYLOAD = [
  '2026-12-13T10:14:02Z INFO Starting WinRM and DNS diagnostic trace on HostName=SRV-VDA-77',
  '2026-12-13T10:14:04Z WARN Connecting to https://adminUser:SuperSecretBindPass99!@dc01.corp.contoso.com:5986/wsman from 192.168.55.101',
  '2026-12-13T10:14:05Z ERROR Event ID 1014 DNS Client Events resolution timed out for ddc-west-02.prod.internal (10.24.18.42)',
  '2026-12-13T10:14:06Z ERROR PowerShell WinRM failed with error 0x80090322 using Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJvcCJ9.signatureTokenPart99',
  '12/13/2026 10:14:07 AM DEBUG System.Net.Sockets.SocketException from IPv6 2001:db8:85a3::8a2e:370:7334 target \\\\WIN-FILESVR-09\\logs',
  '2026-12-13T10:14:08Z WARN Operator email alice.admin@corp-infra-test.com password=DbPass!2026 api_key=AIzaSyDummySyntheticKeyValue1234567890abcd aws=AKIAIOSFODNN7EXAMPLE',
  '2026-12-13T10:14:09Z INFO Secondary gh=ghp_SyntheticGitHubTokenValue1234567890ab supa=sb_secret_SyntheticSupabaseKey999 SharedAccessKey=SyntheticSasKeyValueBase64==',
  '2026-12-13T10:14:09Z WARN Diagnostic trace leaked alt_gemini=AQ.Ab8DummySyntheticGeminiKey1234567890abcdef',
  '2026-12-13T10:14:10Z ERROR Citrix VDA registration EventID=1022 ListOfDDCs check failed with 0xA8B',
].join('\n');

describe('Phase 10 log validation, redaction, extraction, and secret-leakage prevention', () => {
  it('redacts every seeded secret category while preserving technical error signals and timestamps', () => {
    const result = redactLogContent(SYNTHETIC_LOG_PAYLOAD);

    for (const secret of SEEDED_SECRETS) {
      expect(result.redactedText).not.toContain(secret);
    }

    expect(result.breakdown.passwords).toBeGreaterThanOrEqual(2);
    expect(result.breakdown.keysAndTokens).toBeGreaterThanOrEqual(5);
    expect(result.breakdown.emails).toBe(1);
    expect(result.breakdown.ips).toBeGreaterThanOrEqual(3);
    expect(result.breakdown.hostnames).toBeGreaterThanOrEqual(4);

    // Preserves technical identifiers and stack trace class names needed for RAG troubleshooting
    expect(result.redactedText).toContain('0x80090322');
    expect(result.redactedText).toContain('0xA8B');
    expect(result.redactedText).toContain('Event ID 1014');
    expect(result.redactedText).toContain('EventID=1022');
    expect(result.redactedText).toContain('ListOfDDCs');
    expect(result.redactedText).toContain('System.Net.Sockets.SocketException');
    expect(result.redactedText).toContain(':5986');
    expect(result.redactedText).toContain('10:14:05');

    const signals = extractLogSignalsFromRedacted(result.redactedText);
    expect(signals.timestamps.length).toBeGreaterThanOrEqual(3);
    expect(signals.levels).toEqual(expect.arrayContaining(['INFO', 'WARN', 'ERROR', 'DEBUG']));
    expect(signals.errorCodes).toEqual(expect.arrayContaining(['0x80090322', '0xA8B']));
    expect(signals.eventIds).toEqual(expect.arrayContaining(['1014', '1022']));
    expect(signals.nearbyLines.length).toBeGreaterThanOrEqual(3);

    const nearbyJoined = signals.nearbyLines.join('\n');
    for (const secret of SEEDED_SECRETS) {
      expect(nearbyJoined).not.toContain(secret);
    }
  });

  it('rejects disallowed binary uploads and scrubs raw memory buffer after decoding valid small logs', () => {
    expect(() =>
      validateAndDecodeLogUpload({
        filename: 'payload.exe',
        buffer: Buffer.from('test'),
      })
    ).toThrow(/\.log and \.txt/i);

    expect(() =>
      validateAndDecodeLogUpload({
        filename: 'fake.log',
        buffer: Buffer.from([0x4d, 0x5a, 0x90, 0x00, 0x03]),
      })
    ).toThrow(/binary/i);

    expect(() =>
      validateAndDecodeLogUpload({
        filename: 'huge.txt',
        buffer: Buffer.alloc(MAX_LOG_FILE_BYTES + 10, 0x61),
      })
    ).toThrow(/exceeds maximum allowed size/i);

    const rawBuf = Buffer.from(SYNTHETIC_LOG_PAYLOAD, 'utf8');
    const decoded = validateAndDecodeLogUpload({
      filename: '../../winrm-check.log',
      buffer: rawBuf,
    });
    expect(decoded.filename).toBe('winrm-check.log');
    expect(decoded.text).toContain('0x80090322');
    // Raw uploaded bytes must be scrubbed to zeroes immediately
    expect(rawBuf.every((b) => b === 0)).toBe(true);
  });

  it('proves seeded secrets never leave the server to Embedder, Retriever, or Gemini during upload, inspect, or troubleshoot', async () => {
    const outboundQueries: string[] = [];
    const outboundPrompts: string[] = [];
    let embedCalls = 0;

    const spyEmbedder: EmbeddingProvider = {
      modelName: 'gemini-embedding-2',
      dimensions: 768,
      async embedOne(input) {
        embedCalls += 1;
        outboundQueries.push(input.text);
        return new Array<number>(768).fill(0.01);
      },
      async embedBatch() {
        embedCalls += 1;
        return [];
      },
    };

    const spyRetriever: RetrieverLike = {
      async retrieve(input) {
        outboundQueries.push(input.query);
        return {
          chunks: [
            {
              chunkId: 'chunk-winrm-1',
              documentId: 'doc-winrm-1',
              documentTitle: 'Error 0x80090322 Connecting via WinRM',
              sourceUrl: 'https://learn.microsoft.com/en-us/winrm-0x80090322',
              product: 'Windows Server',
              version: '2022',
              docType: 'html',
              retrievedAt: '2026-12-13T10:00:00Z',
              position: 0,
              headingPath: 'SPN Verification',
              content: 'Error 0x80090322 happens when HTTP/WSMAN SPN does not match target FQDN.',
              tokenCount: 16,
              semanticScore: 0.9,
              ftsScore: 0.85,
              exactScore: 0.95,
              rrfScore: 0.045,
            },
          ],
          evidenceScore: 0.91,
          versionWarnings: [],
          totalContextTokens: 16,
          droppedDuplicates: 0,
          mode: 'hybrid',
          candidateCount: 1,
          signals: {
            originalQuery: input.query,
            normalizedQuery: input.query,
            detectedProduct: 'Windows Server',
            detectedVersion: '2022',
            exactTerms: ['0x80090322'],
            errorCodes: ['0x80090322'],
            eventIds: ['1014', '1022'],
            ports: ['5986'],
            hostRoles: ['WinRM Host'],
          },
        };
      },
    };

    const spyAnswerProvider: AnswerProvider = {
      modelName: 'gemini-3.8-flash',
      async *streamAnswer(req) {
        outboundPrompts.push(`${req.systemInstruction}\n${req.userPrompt}`);
        yield {
          type: 'delta',
          text: '## Summary\nWinRM error 0x80090322 indicates an SPN mismatch [S1].\n## Sources\n- [S1] Error 0x80090322',
        };
        yield { type: 'done', finishReason: 'STOP' };
      },
    };

    const app = createApp({
      env: testEnv,
      supabaseFactory: createUserStubFactory(),
      embedder: spyEmbedder,
      retriever: spyRetriever,
      answerProvider: spyAnswerProvider,
    });

    // Step 1A: Multipart file upload -> local redaction ONLY, zero external calls
    const uploadRes = await request(app)
      .post('/api/v1/logs/upload')
      .set('Authorization', 'Bearer token-user-a')
      .attach('file', Buffer.from(SYNTHETIC_LOG_PAYLOAD, 'utf8'), {
        filename: 'synthetic-winrm.log',
        contentType: 'text/plain',
      })
      .field('productFilter', 'Windows Server')
      .field('versionFilter', '2022');

    expect(uploadRes.status).toBe(200);
    expect(uploadRes.body.analysis.rawDeleted).toBe(true);
    expect(uploadRes.body.analysis.externalCallMade).toBe(false);
    expect(uploadRes.body.analysis.redactionCount).toBeGreaterThanOrEqual(10);
    expect(outboundQueries).toHaveLength(0);
    expect(outboundPrompts).toHaveLength(0);
    expect(embedCalls).toBe(0);

    for (const secret of SEEDED_SECRETS) {
      expect(uploadRes.body.analysis.redactedText).not.toContain(secret);
    }

    // Step 1B: Raw text /analyze endpoint also makes zero external calls
    const analyzeRes = await request(app)
      .post('/api/v1/logs/analyze')
      .set('Authorization', 'Bearer token-user-a')
      .send({
        filename: 'synthetic-winrm.txt',
        content: SYNTHETIC_LOG_PAYLOAD,
      });
    expect(analyzeRes.status).toBe(200);
    expect(analyzeRes.body.analysis.externalCallMade).toBe(false);
    expect(outboundPrompts).toHaveLength(0);

    // Step 2: Explicitly approve log (even injecting an extra unredacted secret in userQuestion/log
    // to verify server defensive re-redaction before any outbound AI/Retrieval call!)
    const troubleshootRes = await request(app)
      .post('/api/v1/logs/troubleshoot')
      .set('Authorization', 'Bearer token-user-a')
      .send({
        filename: 'synthetic-winrm.log',
        approvedRedactedText: `${uploadRes.body.analysis.redactedText}\npassword=ExtraEditedSecret! ip=172.16.8.9`,
        userQuestion:
          'Check 0x80090322 from op@leak-test.org using token=ghp_ExtraLeakedToken123456789012',
        productFilter: 'Windows Server',
        versionFilter: '2022',
      });

    expect(troubleshootRes.status).toBe(200);
    expect(troubleshootRes.body.troubleshooting.rawDeleted).toBe(true);
    expect(troubleshootRes.body.troubleshooting.externalCallMade).toBe(true);
    expect(troubleshootRes.body.troubleshooting.status).toBe('answered');
    expect(troubleshootRes.body.troubleshooting.citations).toHaveLength(1);
    expect(outboundQueries.length).toBeGreaterThan(0);
    expect(outboundPrompts).toHaveLength(1);

    const allOutboundTraffic = [...outboundQueries, ...outboundPrompts].join('\n');
    for (const secret of [
      ...SEEDED_SECRETS,
      'ExtraEditedSecret!',
      '172.16.8.9',
      'op@leak-test.org',
      'ghp_ExtraLeakedToken123456789012',
    ]) {
      expect(allOutboundTraffic).not.toContain(secret);
    }
    expect(allOutboundTraffic).toContain('0x80090322');
    expect(allOutboundTraffic).toContain('1014');
  });
});
