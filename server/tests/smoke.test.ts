import { describe, expect, it } from 'vitest';
import { runLiveSmokeChecks } from '../src/utils/smoke.js';

describe('Deployment smoke-test verifier', () => {
  it('retries cold-start 503 health responses and verifies SPA rewrites, CORS, and auth', async () => {
    let healthCalls = 0;

    const mockFetch: typeof fetch = async (input, init) => {
      const url = typeof input === 'string' ? input : input.toString();

      if (url === 'https://api.example.com/api/v1/health') {
        if (
          init?.headers &&
          (init.headers as Record<string, string>).Origin ===
            'https://untrusted-origin-check.example'
        ) {
          return new Response(JSON.stringify({ error: { code: 'CORS_ORIGIN_DENIED' } }), {
            status: 403,
          });
        }
        healthCalls += 1;
        if (healthCalls === 1) {
          return new Response('booting', { status: 503 });
        }
        return new Response(
          JSON.stringify({
            status: 'ok',
            service: 'infraassist-api',
            timestamp: '2026-12-14T00:00:00Z',
          }),
          { status: 200 }
        );
      }

      if (url === 'https://api.example.com/api/v1/me') {
        const headers = (init?.headers ?? {}) as Record<string, string>;
        if (!headers.Authorization) {
          return new Response(JSON.stringify({ error: { code: 'UNAUTHORIZED' } }), { status: 401 });
        }
        return new Response(JSON.stringify({ user: { id: 'u1' } }), { status: 200 });
      }

      if (url === 'https://web.example.com/' || url === 'https://web.example.com/chat') {
        return new Response('<!DOCTYPE html><html><title>InfraAssist</title></html>', {
          status: 200,
        });
      }

      if (url === 'https://api.example.com/api/v1/chat' && init?.method === 'OPTIONS') {
        return new Response(null, { status: 204 });
      }

      if (url === 'https://auth.example.supabase.co/auth/v1/token?grant_type=password') {
        return new Response(JSON.stringify({ access_token: 'live-jwt-stub' }), { status: 200 });
      }

      if (url === 'https://api.example.com/api/v1/chat' && init?.method === 'POST') {
        return new Response('event: citations\ndata: {}\n\nevent: done\ndata: {}\n\n', {
          status: 200,
        });
      }

      return new Response('not found', { status: 404 });
    };

    const summary = await runLiveSmokeChecks({
      apiBaseUrl: 'https://api.example.com',
      webBaseUrl: 'https://web.example.com',
      supabaseUrl: 'https://auth.example.supabase.co',
      supabasePublishableKey: 'sb_publishable_test_key',
      email: 'op@example.com',
      password: 'Password123!',
      question: 'Check DNS 1014',
      retryIntervalMs: 5,
      coldStartTimeoutMs: 1000,
      fetchImpl: mockFetch,
    });

    expect(summary.passed).toBe(true);
    expect(summary.steps).toHaveLength(6);
    expect(summary.steps[0]!.attempts).toBe(2);
  });
});
