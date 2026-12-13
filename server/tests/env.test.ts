import { describe, expect, it } from 'vitest';
import { parseEnv } from '../src/config/env.js';

const validRawEnv: Record<string, string> = {
  PORT: '8080',
  NODE_ENV: 'test',
  SUPABASE_URL: 'https://example.supabase.co',
  SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_test_key',
  SUPABASE_SECRET_KEY: 'sb_secret_test_key',
  GEMINI_API_KEY: 'test-gemini-key',
  GEMINI_EMBED_MODEL: 'gemini-embedding-2',
  GEMINI_CHAT_MODEL: 'gemini-3.8-flash',
  EMBED_DIM: '768',
  ALLOWED_ORIGINS: 'http://localhost:8080, https://infraassist.web.app',
  RETRIEVAL_TOP_K: '8',
  MIN_EVIDENCE_SCORE: '0.35',
  MAX_UPLOAD_MB: '10',
  DAILY_QUESTION_LIMIT: '50',
};

describe('parseEnv', () => {
  it('parses a complete and valid environment configuration', () => {
    const parsed = parseEnv(validRawEnv);
    expect(parsed.PORT).toBe(8080);
    expect(parsed.EMBED_DIM).toBe(768);
    expect(parsed.ALLOWED_ORIGINS).toEqual([
      'http://localhost:8080',
      'https://infraassist.web.app',
    ]);
    expect(parsed.MIN_EVIDENCE_SCORE).toBe(0.35);
  });

  it('fails fast when a required variable is missing', () => {
    const { GEMINI_API_KEY: _omitted, ...incomplete } = validRawEnv;
    expect(() => parseEnv(incomplete)).toThrow(/GEMINI_API_KEY/);
  });

  it('fails fast when numeric variables are empty strings', () => {
    expect(() =>
      parseEnv({
        ...validRawEnv,
        PORT: '   ',
        MIN_EVIDENCE_SCORE: '',
      })
    ).toThrow(/PORT.*MIN_EVIDENCE_SCORE/);
  });

  it('rejects invalid SUPABASE_URL values', () => {
    expect(() =>
      parseEnv({
        ...validRawEnv,
        SUPABASE_URL: 'not-a-url',
      })
    ).toThrow(/SUPABASE_URL/);
  });
});
