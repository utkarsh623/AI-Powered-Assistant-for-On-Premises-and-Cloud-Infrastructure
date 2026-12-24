# InfraAssist Quality, Security, and Test Report (Phase 11)

**Date:** 2026-12-13 / 2026-12-14  
**Scope:** End-to-end automated quality, OWASP API Top 10 (2023) security review, Postgres RLS & least-privilege audit, dependency vulnerability audit, Git history secret scan, 10-concurrent-user testing within free-tier limits, and Flutter unit/widget/E2E verification.

**Update (2026-12-24, `1.0.1+3` Release State):** Historical Phase 11 counts remain preserved below for audit traceability. Current suites pass **14/14 server files (`74/74` tests)** (`groundedChat.test.ts`: `20`, `ingestion.test.ts`: `9`, `embeddings.test.ts`: `6`, `smoke.test.ts`: `1`), **`0` npm audit vulnerabilities** (`css-what ^8.1.0` + `parse5 ^8.1.1` overrides), **`0` `audit:secrets` / `gitleaks v8.30.1` findings**, **`34/34` Flutter unit/widget tests** (including `account_privacy_test.dart` and `auth_callback_test.dart`), and live `test:rls` + `chatTurns.integration.test.ts` verified in [feature-verification.md](feature-verification.md).

---

## 1. Executive Summary (Original Phase 11 Snapshot)

| Gate | Scope & Method | Observed Status | Notes |
| :--- | :--- | :--- | :--- |
| Server Code Quality | `prettier --check .`, `eslint .`, `tsc --noEmit`, `tsc` | **Passed** | `0` lint warnings/errors; `0` TypeScript errors |
| Server Unit, API, Security, Concurrency & E2E | Vitest + Supertest (`13` suites, `56` tests) | **56 / 56 Passed** | Runs against realistic stubbed/stateful Supabase clients & spy Gemini/Retriever providers |
| Postgres Schema & Static RLS Audit | `tests/migrations.test.ts` (`6` tests) | **6 / 6 Passed** | Verifies all `12` tables have RLS enabled + policies, no `auth.role()`, no permissive `using (true)` |
| Live Supabase RLS Integration | `tests/rls.integration.test.ts` (`npm run test:rls`) | **Pending Live `.env`** | Covers `profiles`, `documents`, `chunks`, `conversations`, `messages`, `message_citations`, `feedback`, `ingestion_jobs`, `eval_*`, `storage.objects`, `hybrid_search` once `server/.env` is supplied |
| Dependency Vulnerability Audit | `npm audit`, `flutter pub outdated` | **Passed (`0` vulnerabilities)** | Remediated 4 moderate `css-what` advisories via `^8.1.0` override; Flutter deps at newest resolvable SDK constraints |
| Git History Secret Scan | `npm run audit:secrets` (`scripts/scan-secrets.ts`) & `.gitleaks.toml` | **0 Findings** | Scanned committed Git history; `.gitleaks.toml` allowlists only `.env.example` paths and exact documented Phase 10 synthetic test tokens |
| 10-Concurrent-User Free-Tier Check | `tests/concurrency.test.ts` (`2` tests) | **Passed** | Verified 10 simultaneous users across `/me`, `/chat` SSE, `/logs/analyze`, `/conversations` plus isolated per-user `429 RATE_LIMITED` & `QUOTA_EXCEEDED` |
| Flutter Format, Analysis & Widget Suite | `dart format --set-exit-if-changed`, `flutter analyze`, `flutter test` | **21 / 21 Passed (`0` analyzer issues)** | Includes `360x780` `2.0x` text-scale mobile `meetsGuideline` accessibility checks |
| Flutter End-to-End Integration Test | `flutter test integration_test/app_e2e_test.dart -d flutter-tester` | **1 / 1 Passed** | Covers Login -> Chat stream -> Feedback -> History rename -> Logs 2-stage redaction/RAG -> Sign Out |
| Flutter Builds | `flutter build web`, `flutter build apk --debug` | **Passed** | Both Web bundle (`build/web`) and Android debug APK (`app-debug.apk`) built cleanly |

---

## 2. Automated Test Suite Inventory

### 2.1 Server Tests (`cd server; npm test`)

| Test File | Test Count | Focus Area |
| :--- | :--- | :--- |
| `tests/health.test.ts` | 1 | Health endpoint availability & request ID header propagation |
| `tests/env.test.ts` | 4 | Fail-fast Zod startup environment validation (`SUPABASE_*`, `GEMINI_*`, `EMBED_DIM`) |
| `tests/migrations.test.ts` | 6 | SQL migration completeness: 12 tables, `pgvector`/HNSW/`pg_trgm`/FTS, explicit RLS policies across all tables & storage without `using (true)` bypasses |
| `tests/embeddings.test.ts` | 5 | Gemini embedding adapter normalization (`768` dims), task types (`RETRIEVAL_QUERY` / `RETRIEVAL_DOCUMENT`), retry/backoff |
| `tests/ingestion.test.ts` | 8 | Magic-byte / UTF-8 file validation, HTML/Markdown/PDF extraction, section-aware chunking, URL domain allow-list, hash dedupe |
| `tests/retrieval.test.ts` | 4 | Technical entity preservation, hybrid/semantic/keyword weighting, near-duplicate pruning, conflicting/stale version warnings |
| `tests/groundedChat.test.ts` | 5 | Pre-generation injection/clarity guards, `MIN_EVIDENCE_SCORE` gate, post-stream citation verifier, admin-only `llm_only` mode, error mapping |
| `tests/evaluation.test.ts` | 4 | Hit@k, MRR, claim-level citation support, refusal accuracy, median/p95 latency, separated `humanScores` vs. `aiJudgeScores`, formula-safe CSV export |
| `tests/logs.test.ts` | 3 | OWASP binary signature rejection, `Buffer.fill(0)` memory scrub, 16 seeded secrets + 4 step-2 edits proven never to leave the server |
| `tests/api.test.ts` | 9 | API contract coverage (`200`, `400`, `401`, `403`, `429`, SSE streaming, feedback, admin docs/eval) |
| `tests/security.owasp.test.ts` | 4 | OWASP API1–API10 regression checks (BOLA, broken auth, strict mass-assignment, shared quota, streaming byte-cap abort, headers, SSRF redirects) |
| `tests/concurrency.test.ts` | 2 | 10 concurrent users executing parallel SSE chat + local log redaction + isolation under per-user rate limit & daily quota pressure |
| `tests/e2e.lifecycle.test.ts` | 1 | Stateful multi-user workflow: Admin ingest -> User A RAG SSE -> Chunk view -> Feedback -> History -> User B denial -> Log redact/troubleshoot -> Eval CSV |
| **Total** | **56** | **13 passed files, 56 passed tests (0 skipped, 0 failed)** |

### 2.2 Flutter Tests (`cd app; flutter test` & `integration_test`)

| Test File | Tests | Scope |
| :--- | :--- | :--- |
| `test/app_config_test.dart` | 2 | `AppConfig.fromValues` validation of Supabase URL, publishable key, and API URL |
| `test/widget_test.dart` | 2 | Unauthenticated login routing guard & `InfraAssist` shell boot check |
| `test/app_flow_widget_test.dart` | 3 | Login, password recovery, dark theme, `1.5x`/`2.0x` text scaling, copy command, source cards, feedback, history rename/delete, `meetsGuideline` |
| `test/admin_flow_widget_test.dart` | 3 | Role-based nav hiding, upload with progress, metadata edit, reindex, delete confirm, chunk preview, job resume, coverage, feedback, `2.0x` mobile a11y |
| `test/evaluation_flow_widget_test.dart` | 2 | `fl_chart` quality/latency charts, human vs. AI score isolation, scoring/failure dialogs, question bank, CSV export, `2.0x` mobile a11y |
| `test/logs_flow_widget_test.dart` | 2 | Local-only `.log`/`.txt` upload redaction before external AI call, edited approval troubleshooting, `2.0x` mobile `meetsGuideline` a11y |
| `test/sse_and_api_test.dart` | 7 | Multi-line SSE parser, waking-up/offline/`429` retry mapping, admin/evaluation/log Dio client requests |
| `integration_test/app_e2e_test.dart` | 1 | End-to-end Flutter operator journey across Login -> Ask -> Feedback -> History -> Logs -> Sign Out (`flutter_tester`) |
| **Total** | **22** | **21 unit/widget + 1 E2E integration test (all passing)** |

---

## 3. OWASP API Security Top 10 (2023) Review & Remediations

| OWASP API Risk | Control & Verification | Finding / Remediation Applied in Phase 11 |
| :--- | :--- | :--- |
| **API1: Broken Object Level Authorization** | Every user endpoint uses a user-scoped Supabase client (`auth.userClient`) enforcing RLS on `conversations`, `messages`, `message_citations`, `feedback`, and `chunks`. | Verified in `security.owasp.test.ts` and `e2e.lifecycle.test.ts` (cross-tenant access returns `404` / empty). |
| **API2: Broken Authentication** | Bearer JWT verified server-side via `auth.getUser(token)`; `profiles.role` read strictly from Postgres, ignoring `user_metadata`. Missing/orphan profiles fail closed (`401`). | Verified against missing, malformed (`Basic`), invalid JWTs, and orphan profiles. |
| **API3: Broken Object Property Level Auth** | Postgres restricts `profiles` user updates strictly to `update (name)`. | **Fixed (Finding):** Enabled Zod `.strict()` on all JSON mutation schemas (`server/src/schemas/api.ts`) so unexpected mass-assignment properties (`role`, `user_id`, `is_ai_judge`) are rejected cleanly with `400 VALIDATION_ERROR`. |
| **API4: Unrestricted Resource Consumption** | Express `json({ limit: '1mb' })`, Multer size limits (`MAX_UPLOAD_MB`, `MAX_LOG_FILE_BYTES`), pagination `max(100)`/`max(200)`, per-user rate limiter (`60/min` API, `15/min` chat/logs). | **Fixed 3 Findings:** (1) Closed quota bypass on `POST /api/v1/logs/troubleshoot` via shared per-UTC-day usage tracking (`recordEphemeralQuotaUse`) counted alongside DB `messages`; (2) Added bounded streaming reader abort in `fetchOfficialDocFromUrl` (`extractors.ts`) to prevent OOM when remote docs omit `Content-Length`; (3) Added explicit `.limit(...)` caps to `listConversationMessages` (`500`) and unbounded admin evaluation queries (`listQuestions`, `listRuns`, `eval_results`). |
| **API5: Broken Function Level Auth** | `requireRole('admin')` wraps `/api/v1/admin/*`; `createChatController` restricts `mode: 'llm_only'` to `auth.role === 'admin'`. | Audited all routes; confirmed non-admin receives `403 FORBIDDEN`. |
| **API6: Unrestricted Access to Sensitive Business Flows** | Ingestion domain allow-list, two-stage log approval, and per-user rate + daily quota caps protect costly Gemini/ingestion endpoints. | Shared quota enforcement now covers both conversational RAG and log troubleshooting. |
| **API7: Server-Side Request Forgery (SSRF)** | URL import enforces `https:`, rejects raw IPs/`localhost`/`.local`/`.internal`, validates DNS via `assertPublicDnsResolution` on every redirect hop (`redirect: 'manual'`, max `3` hops). | Verified HTTP `302 -> http://169.254.169.254/...` redirects are aborted in `security.owasp.test.ts`. |
| **API8: Security Misconfiguration** | `helmet()`, `x-powered-by` disabled, explicit CORS origin allow-list (`403 CORS_ORIGIN_DENIED`), generic 5xx error envelope (`expose: false`), Pino log header/secret redaction, Multer raw buffer zeroing. | **Fixed (Finding):** Added `Cache-Control: no-store` header across authenticated `/api/v1/*` routes and `finally { req.file.buffer.fill(0); }` scrubbing in `adminDocuments.uploadDocument`. |
| **API9: Improper Inventory Management** | All active endpoints are versioned under `/api/v1/*` and exported in `docs/openapi.yaml` (`GET /api/v1/openapi.json`). | No shadow or unversioned mutation endpoints exist. |
| **API10: Unsafe Consumption of APIs** | External documentation HTML/PDFs pass magic-byte validation, LinkeDOM/Readability sanitization, citation/URL verification against retrieved chunks, and prompt-injection delimiters. | Streaming byte-cap + HTML DOM stripping verified. |

---

## 4. Dependency Audit Summary

1. **Server (`server/`):** Initial `npm audit` identified **4 moderate** advisories in transitive dependency `css-what` (`2.0.0 - 8.0.0`: `GHSA-4x64-245j-54h4`, `GHSA-2xp8-p559-r942`, `GHSA-9j36-46c5-8qff`, pulled via `cheerio` -> `cheerio-select` / `css-select`). Added `"overrides": { "css-what": "^8.1.0" }` cleanly in `server/package.json` and regenerated `server/package-lock.json`. Post-fix `npm audit` reports **`0 vulnerabilities`**, and all 8 HTML/ingestion tests pass. CI now runs `npm audit --audit-level=moderate`.
2. **Flutter (`app/`):** Ran `flutter pub outdated` — every direct and dev dependency (`flutter_riverpod 3.3.2`, `go_router 17.5.0`, `supabase_flutter 2.18.5`, `dio 5.11.1`, `file_picker 13.6.0`, `fl_chart 1.3.2`, `integration_test`) sits at the newest resolvable version compatible with Flutter SDK `3.38.3` / Dart `3.10.1`.

---

## 5. Git History Secret Scan & CI Posture

- `.github/workflows/ci.yml` runs three jobs:
  1. `secret-scan`: full-history checkout (`fetch-depth: 0`) running `gitleaks v8.30.1` with `.gitleaks.toml`.
  2. `server-ci`: Prettier format check, ESLint, TypeScript check, Vitest (`unit`, `API`, `OWASP`, `10-user concurrency`, `E2E`), `npm audit --audit-level=moderate`, `npm run audit:secrets`, and `tsc` build.
  3. `app-ci`: `flutter pub get`, `dart format --output=none --set-exit-if-changed .`, `flutter analyze`, `flutter test`, `flutter test integration_test/app_e2e_test.dart -d flutter-tester`, and `flutter build web --no-pub --dart-define-from-file=env.example.json`.
- Updated `.gitleaks.toml` so Phase 10's synthetic log/test placeholders (`SEEDED_SECRETS` and synthetic presets) use exact string-regex allowlists rather than path-wide test exclusions, keeping detection strict across all files.

---

## 6. Known Gaps / Items Pending Live Environment

1. **Live Supabase RLS Run (`npm run test:rls`):** Local execution requires live `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, and `SUPABASE_SECRET_KEY` in `server/.env`. Static SQL audits and extended RLS tests covering all 12 tables are ready.
2. **Live Gemini / Supabase End-to-End Smoke & Thesis Evaluation Run (`npm run eval`):** Planned for Phase 12 once cloud secrets and Render/Firebase environments are provisioned.
3. **Remote GitHub Actions Trigger:** Pushing `main` triggers live Ubuntu runners for `secret-scan` (`gitleaks`), `server-ci`, and `app-ci`.
