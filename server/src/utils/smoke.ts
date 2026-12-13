export interface SmokeTestOptions {
  apiBaseUrl: string;
  webBaseUrl?: string;
  supabaseUrl?: string;
  supabasePublishableKey?: string;
  email?: string;
  password?: string;
  question?: string;
  coldStartTimeoutMs?: number;
  retryIntervalMs?: number;
  fetchImpl?: typeof fetch;
}

export interface SmokeCheckStep {
  name: string;
  passed: boolean;
  statusCode?: number;
  attempts: number;
  elapsedMs: number;
  detail: string;
}

export interface SmokeTestSummary {
  passed: boolean;
  steps: SmokeCheckStep[];
}

function trimTrailingSlashes(url: string): string {
  return url.trim().replace(/\/+$/, '');
}

async function fetchWithColdStartRetry(input: {
  url: string;
  timeoutMs: number;
  retryIntervalMs: number;
  fetchImpl: typeof fetch;
}): Promise<{ response: Response; attempts: number; elapsedMs: number }> {
  const startedAt = Date.now();
  const deadline = startedAt + input.timeoutMs;
  let attempts = 0;
  let lastError: unknown;

  while (true) {
    attempts += 1;
    try {
      const res = await input.fetchImpl(input.url, {
        method: 'GET',
        headers: { Accept: 'application/json' },
      });
      if (res.status < 500 || Date.now() >= deadline) {
        return { response: res, attempts, elapsedMs: Date.now() - startedAt };
      }
      lastError = new Error(`HTTP ${res.status}`);
    } catch (err) {
      lastError = err;
      if (Date.now() >= deadline) {
        throw err instanceof Error ? err : new Error(String(lastError));
      }
    }

    if (Date.now() >= deadline) {
      throw lastError instanceof Error ? lastError : new Error('Health probe timed out');
    }
    await new Promise((resolve) => setTimeout(resolve, input.retryIntervalMs));
  }
}

/**
 * Executes an end-to-end deployment smoke check against live API, Firebase Web SPA, and auth/SSE flows.
 */
export async function runLiveSmokeChecks(options: SmokeTestOptions): Promise<SmokeTestSummary> {
  const fetchFn = options.fetchImpl ?? fetch;
  const apiRoot = trimTrailingSlashes(options.apiBaseUrl);
  const apiV1 = apiRoot.endsWith('/api/v1') ? apiRoot : `${apiRoot}/api/v1`;
  const timeoutMs = options.coldStartTimeoutMs ?? 75_000;
  const retryIntervalMs = options.retryIntervalMs ?? 3_000;

  const steps: SmokeCheckStep[] = [];

  // 1. Health endpoint (handles Render free-tier cold start retries)
  const healthStart = Date.now();
  try {
    const health = await fetchWithColdStartRetry({
      url: `${apiV1}/health`,
      timeoutMs,
      retryIntervalMs,
      fetchImpl: fetchFn,
    });
    const json = (await health.response.json().catch(() => ({}))) as {
      status?: string;
      service?: string;
    };
    const ok =
      health.response.status === 200 && json.status === 'ok' && json.service === 'infraassist-api';
    steps.push({
      name: 'API /health',
      passed: ok,
      statusCode: health.response.status,
      attempts: health.attempts,
      elapsedMs: health.elapsedMs,
      detail: ok
        ? `Service healthy after ${health.attempts} attempt(s) (${health.elapsedMs}ms)`
        : `Unexpected response: ${JSON.stringify(json)}`,
    });
  } catch (err) {
    steps.push({
      name: 'API /health',
      passed: false,
      attempts: 1,
      elapsedMs: Date.now() - healthStart,
      detail: err instanceof Error ? err.message : String(err),
    });
  }

  // 2. Unauthenticated request blocked with 401 UNAUTHORIZED
  const unauthStart = Date.now();
  const unauthRes = await fetchFn(`${apiV1}/me`, { method: 'GET' });
  const unauthBody = (await unauthRes.json().catch(() => ({}))) as {
    error?: { code?: string };
  };
  steps.push({
    name: 'Auth Guard (GET /me unauthenticated)',
    passed: unauthRes.status === 401 && unauthBody.error?.code === 'UNAUTHORIZED',
    statusCode: unauthRes.status,
    attempts: 1,
    elapsedMs: Date.now() - unauthStart,
    detail: `Status ${unauthRes.status}, code=${unauthBody.error?.code ?? 'none'}`,
  });

  // 3. Firebase Hosting Web SPA & CORS checks (when --web provided)
  if (options.webBaseUrl) {
    const webRoot = trimTrailingSlashes(options.webBaseUrl);

    const webStart = Date.now();
    const indexRes = await fetchFn(`${webRoot}/`, { method: 'GET' });
    const indexHtml = await indexRes.text();
    const spaRes = await fetchFn(`${webRoot}/chat`, { method: 'GET' });
    const spaOk = indexRes.status === 200 && spaRes.status === 200 && indexHtml.includes('<html');
    steps.push({
      name: 'Firebase Web Root & SPA Rewrite (/chat)',
      passed: spaOk,
      statusCode: spaRes.status,
      attempts: 1,
      elapsedMs: Date.now() - webStart,
      detail: `Root HTTP ${indexRes.status}, /chat rewrite HTTP ${spaRes.status}`,
    });

    const corsStart = Date.now();
    const corsAllowedRes = await fetchFn(`${apiV1}/chat`, {
      method: 'OPTIONS',
      headers: {
        Origin: webRoot,
        'Access-Control-Request-Method': 'POST',
      },
    });
    const corsBlockedRes = await fetchFn(`${apiV1}/health`, {
      method: 'GET',
      headers: { Origin: 'https://untrusted-origin-check.example' },
    });
    const corsOk =
      (corsAllowedRes.status === 200 || corsAllowedRes.status === 204) &&
      corsBlockedRes.status === 403;
    steps.push({
      name: 'CORS Origin Policy',
      passed: corsOk,
      statusCode: corsAllowedRes.status,
      attempts: 1,
      elapsedMs: Date.now() - corsStart,
      detail: `Allowed origin HTTP ${corsAllowedRes.status}; untrusted origin HTTP ${corsBlockedRes.status}`,
    });
  }

  // 4. Optional Live Supabase Login + /me + SSE Chat Stream check
  if (options.supabaseUrl && options.supabasePublishableKey && options.email && options.password) {
    const authStart = Date.now();
    const supaRoot = trimTrailingSlashes(options.supabaseUrl);
    const loginRes = await fetchFn(`${supaRoot}/auth/v1/token?grant_type=password`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        apikey: options.supabasePublishableKey,
      },
      body: JSON.stringify({ email: options.email, password: options.password }),
    });
    const loginJson = (await loginRes.json().catch(() => ({}))) as { access_token?: string };
    const jwt = loginJson.access_token;

    if (loginRes.status === 200 && jwt) {
      const meRes = await fetchFn(`${apiV1}/me`, {
        method: 'GET',
        headers: { Authorization: `Bearer ${jwt}` },
      });
      steps.push({
        name: 'Live Auth + API /me',
        passed: meRes.status === 200,
        statusCode: meRes.status,
        attempts: 1,
        elapsedMs: Date.now() - authStart,
        detail: `Signed in via Supabase and called /api/v1/me -> HTTP ${meRes.status}`,
      });

      if (options.question) {
        const chatStart = Date.now();
        const chatRes = await fetchFn(`${apiV1}/chat`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${jwt}`,
          },
          body: JSON.stringify({ question: options.question }),
        });
        const sseText = await chatRes.text();
        const sseOk =
          chatRes.status === 200 &&
          sseText.includes('event: citations') &&
          sseText.includes('event: done');
        steps.push({
          name: 'Live Grounded SSE /chat',
          passed: sseOk,
          statusCode: chatRes.status,
          attempts: 1,
          elapsedMs: Date.now() - chatStart,
          detail: sseOk
            ? `SSE stream delivered citations + done (${sseText.length} bytes)`
            : `Chat stream returned HTTP ${chatRes.status}`,
        });
      }
    } else {
      steps.push({
        name: 'Live Auth + API /me',
        passed: false,
        statusCode: loginRes.status,
        attempts: 1,
        elapsedMs: Date.now() - authStart,
        detail: `Supabase sign-in failed with HTTP ${loginRes.status}`,
      });
    }
  }

  return {
    passed: steps.every((s) => s.passed),
    steps,
  };
}
