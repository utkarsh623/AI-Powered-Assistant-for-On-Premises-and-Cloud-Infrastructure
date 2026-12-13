import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import type { AppEnv } from '../src/config/env.js';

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
  ALLOWED_ORIGINS: ['http://localhost:8080'],
  RETRIEVAL_TOP_K: 8,
  MIN_EVIDENCE_SCORE: 0.35,
  MAX_UPLOAD_MB: 10,
  DAILY_QUESTION_LIMIT: 50,
};

describe('GET /api/v1/health', () => {
  it('returns 200 ok with service metadata and X-Request-Id', async () => {
    const app = createApp({ env: testEnv });
    const res = await request(app).get('/api/v1/health');

    expect(res.status).toBe(200);
    expect(res.body.status).toBe('ok');
    expect(res.body.service).toBe('infraassist-api');
    expect(typeof res.body.timestamp).toBe('string');
    expect(typeof res.headers['x-request-id']).toBe('string');
  });
});
