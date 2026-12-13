# System Architecture

InfraAssist separates client presentation, authentication, API orchestration/RAG, and storage so that no client directly executes AI calls or bypasses Row Level Security (RLS).

## Components
1. **Flutter Client (`/app`):** Targets Web (Firebase Hosting) and Android (signed APK). Communicates directly with Supabase **only for authentication** (`signUp`, `signIn`, password reset, session refresh). All application data, chat streaming, ingestion, and evaluation calls go exclusively to the Express 5 API with the user's Supabase JWT.
2. **Express 5 API (`/server`):** Strict TypeScript backend exposing `/api/v1` endpoints. Validates configuration at startup, enforces Helmet security headers, CORS, rate limits, daily quotas, Zod request schemas, Pino redaction, and JWT verification. Creates user-scoped Supabase clients for user endpoints so Postgres RLS applies end-to-end.
3. **AI Provider Layer (`/server/src/rag`, `/server/src/ingestion`):** Wraps `gemini-embedding-2` (768 dimensions) and `gemini-3.8-flash` behind TypeScript interfaces for testability and model swappability.
4. **Supabase Data Layer (`/supabase`):** PostgreSQL with `pgvector` (768-dim HNSW cosine), `tsvector` GIN full-text index, `pg_trgm` trigram index, RLS policies, and private Storage buckets.

## Database Schema & Security Model (Phase 2)
- **Core Tables (12):** `profiles`, `documents`, `chunks`, `ingestion_jobs`, `conversations`, `messages`, `message_citations`, `feedback`, `eval_questions`, `eval_runs`, `eval_results`, `eval_scores`.
- **Hybrid Search (`public.hybrid_search`):** Combines semantic (`extensions.vector(768)`), full-text (`tsvector`), and exact-code (`pg_trgm` + regex boundary) rankings with Reciprocal Rank Fusion, filtered by `product`, `version`, and `status = 'ready'`.
- **Security Boundaries:**
  - `anon` role has zero table/function privileges.
  - `authenticated` users can only read `ready` documents/chunks, read/update only their own `profiles.name`, and manage only their own `conversations`, `messages`, `message_citations`, and `feedback`.
  - Admin actions (`documents`, `chunks`, `ingestion_jobs`, `eval_*`, and private Storage bucket `knowledge-docs`) require `private.is_admin()` (`profiles.role = 'admin'`).
  - `supabase/seed.sql` promotes the first administrator account by email without storing credentials in Git.

## Retrieval Pipeline (Phase 5)
1. **Signal Extraction (`queryAnalyzer.ts`):** Preserves error codes (`0x...`, `ERR_*`, `StuckOnBoot`), Event IDs, ports, host roles, and product/version hints without rewriting technical tokens away.
2. **Three-Mode RRF Search (`retriever.ts`):** Calls `public.hybrid_search` in `keyword`, `semantic`, or `hybrid` mode using weight presets (`semantic`, `full_text`, `exact`).
3. **Post-Processing (`postprocess.ts`):** Removes near-duplicate chunks (`>= 0.78` 3-shingle Jaccard), limits per-document concentration, enforces `RETRIEVAL_TOP_K` and token context budgets, scores evidence confidence, and flags version mismatches, conflicting versions, or outdated documents.

## Grounded Answer Pipeline (Phase 6)
1. **Pre-Generation Guards (`prompts.ts`):** Detects pure prompt-injection / exfiltration attempts (`insufficient_evidence`) and underspecified vague questions (`needs_more_info`) without generating procedural steps.
2. **Evidence Threshold Gate (`groundedChat.ts`):** In `rag` mode, checks hybrid retrieval results against `MIN_EVIDENCE_SCORE`; if below threshold, streams a structured `insufficient_evidence` refusal instead of calling the LLM.
3. **Streaming Generation (`llm.ts`):** Uses `AnswerProvider` (`GeminiAnswerProvider` over `@google/genai` `models.generateContentStream`) with sanitized untrusted delimiters, eight structured Markdown sections (`Summary`, `Possible causes` separating observed vs. suspected causes, `Prerequisites`, `Checks in order`, `Verification`, `Cautions` marking disruptive steps `"review with a qualified engineer"`, `When to escalate`, `Sources`), and typed handling for timeouts, quota limits, safety blocks, and client disconnects. Supports admin-only `llm_only` baseline comparisons.
4. **Post-Stream Verification (`citationVerifier.ts`):** Validates every streamed `[S#]` citation and URL against retrieved chunks, strips invalid citations and unverified links, flags `citations_verified`, emits `citations` + `done` SSE events, and persists verified rows to `messages` and `message_citations`.

## Flutter Client Architecture (Phase 7)
1. **Auth & Guarded Routing (`app_router.dart`, `auth_repository.dart`):** `SupabaseAuthRepository` handles sign up, sign in, sign out, and password recovery (`kIsWeb` origin URL on Web; `io.infraassist.app://reset-password` custom scheme on Android). `GoRouter` guards `/chat`, `/history`, `/sources/:chunkId`, `/admin`, and `/evaluation`.
2. **Cross-Platform SSE Networking (`api_client.dart`, `sse_parser.dart`, `web_fetch_adapter*.dart`):** Uses `Dio` with Bearer token injection and `WebFetchHttpClientAdapter` (`fetch_client`) on Web so `POST /api/v1/chat` streams incrementally across both Chrome/Web and Android, mapping cold-start timeouts (`server is waking up`), offline state, and `429` rate-limit/quota errors cleanly.
3. **Responsive UI & Features (`chat/`, `history/`, `sources/`, `admin/`, `evaluation/`, `logs/`, `responsive_shell.dart`):** Adapts `NavigationRail` vs. `NavigationBar` via `LayoutBuilder`, renders light/dark Material 3 themes, demo prompts, product/version filters, copyable fenced-code blocks, expandable source cards, thumbs up/down feedback with comments, history rename/delete dialogs, admin knowledge-source screens (multipart file upload via `file_picker` with live progress, allow-listed URL import, product/status filters, metadata editing, in-app delete confirmation, reindexing, paginated chunk preview, ingestion job error/resume controls, scenario coverage metrics, and feedback review), the Thesis Evaluation Dashboard (`fl_chart` multi-run quality & latency bar charts, model/settings comparison cards, human `0–2` scoring separated from AI-judge scores, 6-class failure labelling, question bank filters, and CSV export), and the Synthetic Log Analysis workflow (`logs_screen.dart` 3-step file/paste/sample input -> redacted review -> approved grounded troubleshooting).

## Evaluation Architecture (Phase 9)
1. **Benchmarks (`/eval/questions/`):** Curated `benchmark_30.json` (`test` split: `10 setup`, `10 troubleshooting`, `5 error_message`, `5 unsupported`), `tuning_questions.json` (`tuning` split: `10` non-overlapping queries), and human review table `REVIEW.md`.
2. **Metrics & Execution (`/server/src/evaluation/`):** `metrics.ts` computes Hit@k, MRR, claim-by-claim citation support, refusal correctness, empirical median/p95 latency, separated human vs. AI-judge averages, and failure label counts. `runner.ts` and `suite.ts` execute runs against live `Retriever`/`AnswerProvider` or isolated chunk-size corpora without mutating production chunks, preserving all error cases.
3. **API & CLI (`adminEvaluation.ts`, `scripts/run-eval.ts`):** Supports question import (`POST /admin/evaluation/questions/import`), run execution (`POST /admin/evaluation/runs/:id/execute`), failure taxonomy patching (`PATCH /admin/evaluation/results/:id`), human scoring, cross-run/per-run formula-safe CSV export (`export.ts`), and single-command reproduction via `npm run eval`.

## Log Analysis Privacy Pipeline (Phase 10)
1. **Validation & Zero Raw Retention (`logs/validation.ts`, `routes/v1.ts`):** `.log` and `.txt` uploads use in-memory `multer` buffering (`<= 256 KB`), verify extension/binary magic signatures/fatal UTF-8 decoding, and zero-fill raw buffers inside `finally` blocks (`rawDeleted: true`) without database or Storage persistence.
2. **Local Redaction & Signal Extraction (`logs/redactor.ts`, `logs/extractor.ts`):** Stage 1 (`POST /api/v1/logs/upload` and `POST /api/v1/logs/analyze`) redacts PEM blocks, API keys, Bearer/JWT tokens, Azure SAS/`SharedAccessKey`, URIs/key-value passwords, emails, IPv4/IPv6 addresses, and UNC/XML/key-value/FQDN hostnames locally (`externalCallMade: false`) while extracting timestamps, log levels, error codes, Event IDs, and nearby redacted context lines.
3. **Explicit Approval & Grounded Retrieval (`services/logs.ts`):** Stage 2 (`POST /api/v1/logs/troubleshoot`) accepts the user-reviewed `approvedRedactedText` via `troubleshootApproved`, defensively re-redacts any edited log lines and optional `userQuestion`, applies `detectPromptInjection` and `assertWithinDailyQuota`, queries hybrid RAG retrieval (`Retriever`), generates a structured answer with `AnswerProvider`, and verifies `[S#]` citations via `verifyCitationsAndAnswer`.

## Security & Quality Assurance Architecture (Phase 11)
1. **OWASP API Defense Layers:** Fail-fast startup config, Helmet headers, `no-store` authenticated cache policy, strict CORS origin check, Zod `.strict()` schema rejection, per-user rate limits, unified `chat + logs` daily quota (`quota.ts`), SSRF DNS-on-every-hop + streaming byte-cap (`extractors.ts`), Postgres RLS with `private.is_admin()`, and zeroed upload buffers.
2. **Verification Matrix (`docs/test-report.md`):** Automated Vitest suites cover unit modules, Supertest API contracts, OWASP API1–API10 (`security.owasp.test.ts`), 10 concurrent users (`concurrency.test.ts`), stateful multi-user API E2E (`e2e.lifecycle.test.ts`), SQL RLS audits (`migrations.test.ts` + `rls.integration.test.ts`), and full Git-history secret scanning (`scripts/scan-secrets.ts` + `.gitleaks.toml`), paired with Flutter unit, accessible `2.0x` widget, and `integration_test` E2E verification.

## Deployment & Operations Architecture (Phase 12)
1. **API & Container (`render.yaml`, `server/Dockerfile`):** Render Blueprint binds Express 5 cleanly to `0.0.0.0:$PORT`, enables single-hop `trust proxy` in `production`, exposes fast `/api/v1/health` checks, sets `autoDeploy: false`, and verifies live health, CORS, SPA fallback, and SSE streams via `server/scripts/smoke-test.ts`.
2. **Web & Android (`firebase.json`, `app/android/app/build.gradle.kts`):** Firebase Hosting serves `app/build/web` with SPA rewrites to `/index.html` and strict no-cache headers for bootstrap files; Android pairs branded adaptive/mipmap launcher icons with strict fail-closed `key.properties` / `INFRAASSIST_KEYSTORE_*` release signing.
3. **Test-Gated CI/CD (`.github/workflows/deploy.yml`):** Invokes reusable `ci.yml` (`secret-scan`, `server-ci`, `app-ci`) before triggering Supabase migrations, Render deploy hooks, Firebase release hosting, signed release APK artifacts, and post-deploy smoke checks.

*(Full architecture, data-flow, use-case, and ER Mermaid diagrams will be expanded alongside Phase 2–3 schema and endpoint details.)*
