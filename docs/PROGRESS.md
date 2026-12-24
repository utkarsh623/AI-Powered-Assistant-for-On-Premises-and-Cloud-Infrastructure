# InfraAssist Progress Log

**Project:** AI-Powered Assistant for On-Premises and Cloud Infrastructure Setup and Troubleshooting Using Retrieval-Augmented Generation  
**Institution:** IIT Patna — M.Tech. (Artificial Intelligence and Data Science)  
**Candidate:** Upkar Chaudhary (`PA2503MTH416`)  
**Supervisor:** Prashant Singh (Senior Solution Architect, HCL Technologies)  

---

## Completed Phases

### Phase 0: Plan (Completed & Approved)
- Reviewed Master Build Prompt and 14-page Semester III Thesis Progress Report.
- Identified environment baseline (`Node v24.18.0`, `npm 11.16.0`, `Git 2.55.0`, `Flutter 3.38.3`, `OpenJDK 21.0.12`, `Firebase CLI`, Android SDK present; `supabase`, `gitleaks`, `adb` on PATH, and `docker` absent).
- Produced architecture, data-flow, use-case, and ER diagrams, documented technical/operational risks, listed required accounts/keys, and mapped Phases 1–13 to January–May 2027.

### Phase 1: Foundation (Completed)
- Initialized dedicated Git repository on branch `main`.
- Established monorepo layout (`/app`, `/server`, `/supabase`, `/eval`, `/docs`, `/.github/workflows`).
- Added `.gitignore`, `.gitleaks.toml`, `.editorconfig`, `server/.env.example`, and `app/env.example.json`.
- Built strict Express 5 + TypeScript + ESLint + Prettier + Vitest/Supertest server skeleton (`server/package-lock.json` committed) with fail-fast Zod startup env validation and `GET /api/v1/health`.
- Built Flutter Web + Android skeleton (`app/pubspec.lock` committed) with `flutter_lints`, `AppConfig` compile-time define validation, and widget/unit tests.
- Configured GitHub Actions CI (`secret-scan` via pinned Gitleaks `v8.30.1`, `server-ci`, `app-ci`).
- Verified locally: server (`format:check`, `lint`, `typecheck`, `5/5` Vitest tests, `tsc` build) and app (`dart format`, `flutter analyze`, `3/3` Flutter tests, `flutter build web --no-pub`). *(Local `gitleaks` scan and remote GitHub Actions execution pending GitHub push.)*

### Phase 2: Database and Security Rules (Completed & Verified Live)
- Initialized Supabase config (`supabase/config.jsonc`) and generated three timestamped SQL migrations under `supabase/migrations/`:
  - `extensions_and_core_tables.sql`: `vector(768)`, `pg_trgm`, `private` schema, all 12 tables, FK/HNSW cosine/GIN FTS/trigram indexes, `handle_new_user()` and `prevent_role_self_promotion()` triggers.
  - `rls_grants_and_storage.sql`: RLS enabled on all 12 tables, `private.is_admin()` helper, least-privilege explicit `GRANT`s (including column-level `GRANT UPDATE (name)` on `profiles`), private bucket `knowledge-docs`, and admin-only `storage.objects` policies.
  - `hybrid_search.sql`: `SECURITY INVOKER` Reciprocal Rank Fusion function combining semantic, full-text, and exact-code matches filtered by `product` and `version`.
- Updated `supabase/seed.sql` to promote the first admin account safely without storing passwords in Git.
- Added offline SQL migration security audit (`server/tests/migrations.test.ts`) and live RLS isolation test suite (`server/tests/rls.integration.test.ts`, invoked via `npm run test:rls`).
- Pushed all three migrations to hosted Supabase (`gpxvvpdzplauknvnugbt`) via `supabase --workdir . db push --remote --yes` after fixing `hybrid_search` `set search_path = ''` + `operator(extensions.<=>)`, and passed all `6/6` live `npm run test:rls` verification tests.

### Phase 3: Express API and Authentication (Completed)
- Separated Express app factory (`server/src/app.ts`) from HTTP entrypoint (`server/src/index.ts`) with graceful `SIGTERM`/`SIGINT` shutdown.
- Added Helmet security headers, strict `ALLOWED_ORIGINS` CORS policy, `X-Request-Id` context, Pino structured logging with `[REDACTED]` secret scrubbing, and a unified `{ error: { code, message, requestId, details? } }` format.
- Implemented Supabase Bearer JWT verification (`auth.getUser`) + authoritative `profiles.role` guard, per-user `express-rate-limit` (`429`), UTC daily question quota (`DAILY_QUESTION_LIMIT`), Zod v4 request validation (`400`), and strict separation of user-scoped RLS client vs. secret-key admin client.
- Built all `/api/v1` endpoints (`health`, `openapi.json`, `me`, `chat` SSE stream controller, `conversations`, `messages/:id/feedback`, `chunks/:id`, `logs/analyze`, and admin `documents`/`ingestion-jobs`/`evaluation` + formula-safe CSV export) plus `docs/openapi.yaml`.
- Verified with Vitest + Supertest (`tests/api.test.ts`, `tests/env.test.ts`, `tests/health.test.ts`, `tests/migrations.test.ts`). *(Supertest API tests use an in-memory `SupabaseClientFactory` stub; live Supabase HTTP integration awaits `server/.env`.)*

### Phase 4: Document Ingestion (Completed & Indexed Live)
- Curated 20 official documentation URLs across Windows Server, Azure, Citrix, Networking, and Virtualization covering all 4 demo scenarios (`docs/corpus-catalog.md`, `eval/corpus_manifest.json`).
- Implemented strict file validation (`server/src/ingestion/validation.ts`: PDF `%PDF-` magic bytes, HTML/UTF-8 content checks, size limits, binary rejection) and HTTPS official-domain allow-list + SSRF DNS/redirect guards.
- Implemented PDF (`unpdf` with repeated header/footer stripping), HTML (`cheerio` + `@mozilla/readability` + `linkedom` + `turndown` preserving headings, fenced code blocks, callouts, and GFM tables), and Markdown extractors (`server/src/ingestion/extractors.ts`).
- Built section-aware chunker (`server/src/ingestion/chunker.ts`) keeping warnings/prerequisites bonded to following commands, tables intact, and configurable size/overlap.
- Implemented swappable `EmbeddingProvider` + `GeminiEmbeddingProvider` (`@google/genai`, `gemini-embedding-2`, 768-dim L2 normalization, exponential backoff retries) in `server/src/rag/embeddings.ts`.
- Built resumable job & hash-deduplicated ingestion pipeline (`server/src/ingestion/pipeline.ts`), admin upload/import-url/chunks/resume/coverage routes, and CLI scripts (`scripts/ingest.ts`, `scripts/coverage.ts`).
- Added Vitest + Supertest tests (`tests/ingestion.test.ts`, `tests/embeddings.test.ts`). Indexed all 20 official documents live (`234` chunks, `48,571` tokens, `0` failures), verified duplicate skip (`20/20` skipped on second run), and confirmed `4/4` scenario coverage via `npm run coverage`.

### Phase 5: Retrieval (Completed & Benchmarked Live)
- Implemented `server/src/rag/queryAnalyzer.ts` detecting product, product version, error codes (`0x...`, `ERR_*`, `StuckOnBoot`), event IDs, ports, and host roles without rewriting technical identifiers away.
- Implemented `server/src/rag/postprocess.ts` with 3-shingle Jaccard near-duplicate removal, per-document diversity cap, token context budgeting, evidence scoring, and outdated/conflicting/mismatch version warnings.
- Implemented 3-mode `Retriever` (`keyword`, `semantic`, `hybrid`) in `server/src/rag/retriever.ts` calling `public.hybrid_search` plus a deterministic local RRF ranking helper.
- Created a 12-query labelled retrieval benchmark (`eval/retrieval_benchmark.json`) across all 4 demo scenarios and CLI runner (`server/scripts/benchmark-retrieval.ts`, `npm run benchmark:retrieval`).
- Verified offline tests (`tests/retrieval.test.ts`) and live `npm run benchmark:retrieval -- --live` against hosted Supabase `hybrid_search` + `gemini-embedding-2`: `12/12` Hit@1 (`HitRate@5 = 1.0`, `MRR = 1.0`) across `keyword`, `semantic`, and `hybrid`, with `hybrid` producing the highest evidence scores (`0.801–0.988`).

### Phase 6: Grounded Answers (Completed; Live Gemini/Supabase E2E Stream Pending `.env`)
- Added swappable `AnswerProvider` and `GeminiAnswerProvider` (`server/src/rag/llm.ts`) wrapping `@google/genai` `models.generateContentStream` with `systemInstruction`, timeout/caller `AbortSignal` linking, quota (`429`), timeout, safety-block (`promptFeedback` & `FinishReason`), and disconnect error classification.
- Built prompt templates, untrusted delimiter sanitization, anti-prompt-injection detection, and vague-query clarity assessment (`server/src/rag/prompts.ts`) enforcing the eight-section structure, observed vs. suspected separation, beginner clarity, and `"review with a qualified engineer"` markers on disruptive steps.
- Implemented post-stream `verifyCitationsAndAnswer` (`server/src/rag/citationVerifier.ts`) removing invalid `[S#]` markers and invented URLs while persisting `citations_verified` flags.
- Wired `GroundedChatResponder` (`server/src/services/groundedChat.ts`) into `createApp` (`server/src/app.ts`) for streamed SSE `rag` answers (using user-scoped RLS client) and admin-only `llm_only` comparisons, synced `docs/openapi.yaml`, and verified offline Supertest coverage (`tests/groundedChat.test.ts`). *(Live Gemini API + Supabase streaming awaits `server/.env`.)*

### Phase 7: Flutter App (Completed; Live Web Chrome & Physical Android E2E Run Pending `env.json` / `.env`)
- Implemented Material 3 light/dark themes (`lib/core/theme/app_theme.dart`), responsive `LayoutBuilder` navigation shell (`lib/core/widgets/responsive_shell.dart`), and `GoRouter` auth + admin role guards (`lib/core/routing/app_router.dart`).
- Built auth-only `SupabaseAuthRepository` and screens (`SplashScreen`, `LoginScreen`, `SignUpScreen`, `ResetPasswordScreen`) supporting Web redirect URLs and Android custom-scheme deep links (`io.infraassist.app://reset-password`) alongside `AndroidManifest.xml` `INTERNET` permission and URL launcher `<queries>`.
- Implemented `DioInfraApiClient` (`lib/core/network/api_client.dart`) with chunk-safe `SseStreamParser` and `WebFetchHttpClientAdapter` (`fetch_client`) so SSE streaming works incrementally on Flutter Web without XHR buffering.
- Built streaming `ChatScreen` (stop, retry, copyable fenced code blocks via `flutter_markdown_plus`, demo prompts, product/version filters, admin-only `llm_only` toggle, source cards + `SourceDetailScreen`, thumbs up/down feedback with comments), `HistoryScreen` (rename/delete dialogs), and loading/empty/error/offline/rate-limit/"server is waking up" states.
- Audited and fixed accessibility issues across tap targets (`48x48dp`), WCAG contrast (Markdown links + outlined fields), `SelectionArea` + `Semantics` roles/headers, and `2.0x` text-scale reflow, verified via `flutter analyze` (0 issues), `10/10` widget/unit tests (`app_config_test.dart`, `widget_test.dart`, `sse_and_api_test.dart`, `app_flow_widget_test.dart` including all 4 `meetsGuideline` checks), `flutter build web` (`Wasm` dry-run green), and `flutter build apk --debug`. *(Live runtime verification against Chrome/Android hardware awaits live `server/.env` and `app/env.json`.)*

### Phase 8: Admin Screens (Completed; Live Supabase/Gemini End-to-End Pending `.env`)
- Added `GET /api/v1/admin/feedback` endpoint in Express (`server/src/controllers/feedback.ts`, `server/src/schemas/api.ts`, `server/src/routes/v1.ts`, `server/src/config/openapi.ts`, synced to `docs/openapi.yaml`) joining feedback ratings/comments with assistant message excerpts, mode, model, and `citations_verified` status, covered in `server/tests/api.test.ts`.
- Added `file_picker` (`^13.6.0`) and admin models/API methods (`lib/core/models/admin_models.dart`, `lib/core/network/api_client.dart`) supporting multipart file uploads with byte-level `onSendProgress`, URL import, metadata updates, deletion, reindexing, paginated chunk inspection, job error reporting & resume, scenario coverage, and feedback listing.
- Built Riverpod `AdminController` (`lib/features/admin/admin_controller.dart`), `AdminScreen` (`lib/features/admin/admin_screen.dart`), and dialog workflows (`lib/features/admin/widgets/admin_dialogs.dart`) wired at `/admin` in `app_router.dart` (`AdminScreen` guarded by `isAdmin`).
- Verified server checks (`format:check`, `lint`, `typecheck`, Vitest `40` tests, `tsc` build) and Flutter checks (`dart format --output=none --set-exit-if-changed`, `flutter analyze` `0` issues, `15/15` Flutter tests including `admin_flow_widget_test.dart` and `2.0x` mobile `meetsGuideline` checks, `flutter build web`, and `flutter build apk --debug`). *(Live end-to-end document upload/indexing verification against Supabase Storage/Postgres and Gemini API awaits `server/.env` and `app/env.json`.)*

### Phase 9: Evaluation (Live Automated Suites Completed; Dual Human Scoring Pending)
- Authored 30 reviewed held-out test questions (`10 setup`, `10 troubleshooting`, `5 error_message`, `5 deliberately unsupported` in `eval/questions/benchmark_30.json`), 10 non-overlapping tuning questions (`eval/questions/tuning_questions.json`), and human review table (`eval/questions/REVIEW.md`).
- Implemented server evaluation modules (`server/src/evaluation/metrics.ts`, `runner.ts`, `suite.ts`, `export.ts`) measuring Hit@k, MRR, claim-by-claim citation support, refusal accuracy, median/p95 latency, separated human vs. AI-judge scores (`0/1/2`), 6 failure taxonomy labels, isolated chunk-size (`250`/`450`/`750` token) and `semantic` vs. `hybrid` tuning comparisons, and single-command reproduction + CSV/JSON export (`server/scripts/run-eval.ts`, `npm run eval`).
- Extended Express admin evaluation APIs (`POST /admin/evaluation/questions/import`, `POST /admin/evaluation/runs/:id/execute`, `PATCH /admin/evaluation/results/:id`, `GET /admin/evaluation/runs/export-summary`, plus run summaries and separated AI/human columns in CSV export) and synced `docs/openapi.yaml`.
- Added `fl_chart` (`^1.3.2`) and built `EvaluationController`, `EvaluationScreen`, `EvalQualityBarChartCard` / `EvalLatencyBarChartCard`, scoring/run/question/CSV dialogs (`app/lib/features/evaluation/`), and `/evaluation` router wiring (`app_router.dart`).
- Verified server (`format:check`, `lint`, `typecheck`, Vitest `14` files / `58` tests, `tsc` build) and Flutter (`dart format`, `flutter analyze` `0` issues, `22` tests + `1` headless E2E). Executed live `npm run eval -- --suite test --delay-ms 4500` on `gemini-3.5-flash-lite` + `gemini-embedding-2` (`hybrid` Hit@K `0.96`, MRR `0.802`, Citation Support `0.794`, Correct Refusal `1.00` vs. `keyword` `0.80`/`0.720`/`0.782` and `llm_only` `0.00` refusal; initial `gemini-3.8-flash` 20-RPD quota exhaustion preserved cleanly) plus complete tuning split (`semantic@450`, `semantic@750`, `hybrid@250`, `hybrid@450`, and `hybrid@750` all `10/10` Hit@K; `hybrid@250`/`450` with `0` errors/failures). Dual human `0–2` reviewer scoring remains pending inside the Evaluation UI.

### Phase 10: Log Analysis (Completed; Live Knowledge-Base Log Troubleshooting Pending `.env`)
- Implemented `.log`/`.txt` upload and text validation (`server/src/logs/validation.ts`), enforcing `<= 256 KB` (`MAX_LOG_FILE_BYTES`), filename sanitization, OWASP binary magic-signature rejection, fatal UTF-8 decoding, RAM-only `multer.memoryStorage()`, and `finally`-block buffer zero-filling (`req.file.buffer.fill(0)`) so raw logs never touch disk, Postgres, or Storage (`rawDeleted: true`).
- Added local credential/identifier redaction (`server/src/logs/redactor.ts`: PEM blocks, Gemini/AWS/GitHub/Supabase/Bearer/JWT/SAS keys, key-value & URI passwords, emails, IPv4/IPv6 while preserving `HH:MM:SS` timestamps and exception stacks, and UNC/XML/key-value/FQDN hostnames) and signal extraction (`server/src/logs/extractor.ts`: timestamps, log levels, error codes, Event IDs, and redacted nearby lines).
- Implemented two-stage Express endpoints (`POST /api/v1/logs/upload`, `POST /api/v1/logs/analyze` local-only with `externalCallMade: false`, and `POST /api/v1/logs/troubleshoot` accepting `approvedRedactedText`, defensively re-redacting edits/questions, checking `detectPromptInjection` & `assertWithinDailyQuota`, running hybrid RAG + `verifyCitationsAndAnswer`, and documented in `docs/openapi.yaml`).
- Built `/logs` 3-step approval UI (`app/lib/features/logs/logs_controller.dart`, `logs_screen.dart`, `app/lib/core/models/log_models.dart`) with `file_picker`, synthetic log presets, local log paste/edit, redacted-text inspection before approval, copyable command blocks, and clickable source cards.
- Verified server checks (`format:check`, `lint`, `typecheck`, Vitest `10` files / `48` tests including `tests/logs.test.ts` proving 16 seeded secret values and 4 step-2 injected secrets never leave the server, `tsc` build) and Flutter checks (`dart format --output=none --set-exit-if-changed`, `flutter analyze` `0` issues, `21` passing Flutter tests including `logs_flow_widget_test.dart` and `2.0x` mobile `meetsGuideline` checks, `flutter build web`, and `flutter build apk --debug`). *(Live end-to-end grounded troubleshooting against Supabase Postgres + Gemini API awaits `server/.env` and `app/env.json`.)*

### Phase 11: Quality and Security (Completed; Live `test:rls` & Remote CI Trigger Pending `.env` & Push)
- Conducted an OWASP API Security Top 10 (2023) audit across Express routes, middleware, schemas, ingestion, and quota modules; resolved 4 security findings (shared `chat + logs` daily quota in `server/src/services/quota.ts`, streaming byte-cap abort in `fetchOfficialDocFromUrl`, query bounds & `Cache-Control: no-store` headers + buffer scrubbing, and Zod `.strict()` rejection of mass-assignment properties).
- Resolved all 4 moderate `css-what` transitive dependency advisories (`npm audit` now passes with `0 vulnerabilities` via `"overrides": { "css-what": "^8.1.0" }`), verified Flutter package currency via `flutter pub outdated`, updated `.gitleaks.toml` to exact synthetic-token regex allowlists, and built a Git history scanner (`server/scripts/scan-secrets.ts`, `npm run audit:secrets`).
- Added OWASP security regression tests (`server/tests/security.owasp.test.ts`), 10-concurrent-user free-tier load & rate/quota isolation tests (`server/tests/concurrency.test.ts`), stateful multi-user E2E lifecycle tests (`server/tests/e2e.lifecycle.test.ts`), extended RLS assertions across all 12 tables in `migrations.test.ts` and `rls.integration.test.ts`, and Flutter E2E integration tests (`app/integration_test/app_e2e_test.dart`).
- Hardened `.github/workflows/ci.yml` (`npm audit --audit-level=moderate`, `audit:secrets`, `flutter test integration_test/app_e2e_test.dart -d flutter-tester`, and `--dart-define-from-file=env.example.json` Web build) and published the formal QA & Security report in `docs/test-report.md`.
- Verified server checks (`format:check`, `lint`, `typecheck`, `13` Vitest files / `56` tests passing, `tsc` build, `0` `npm audit` vulnerabilities, `0` secret scan findings) and Flutter checks (`dart format --set-exit-if-changed`, `flutter analyze` `0` issues, `21` unit/widget tests + `1` headless E2E `integration_test`, `flutter build web`, and `flutter build apk --debug`).

### Phase 12: Deployment (Completed — Supabase, Render, Firebase Hosting & Signed Release APK Delivered)
- Added Render Blueprint (`render.yaml` with `autoDeploy: false`, `rootDir: server`, `/api/v1/health`, and explicit env variable mapping) plus multi-stage non-root `server/Dockerfile` and `.dockerignore` complementing existing `0.0.0.0:$PORT`, `trust proxy`, and graceful shutdown handlers.
- Added Firebase Hosting configuration (`firebase.json` serving `app/build/web` with SPA `** -> /index.html` rewrite and bootstrap `no-cache` headers), `.firebaserc.example`, and updated `app/web/manifest.json` metadata.
- Updated `supabase/config.jsonc` (`additional_redirect_urls` including `io.infraassist.app://reset-password` and documented `email_sent = 2`/hour limit).
- Configured branded Android & Web launcher icons (`app/android/app/src/main/res/mipmap-*`, XML adaptive icon `mipmap-anydpi-v26/ic_launcher.xml`, `app/web/icons/*`), added `app/android/key.properties.example`, and updated `app/android/app/build.gradle.kts` to fail release builds cleanly unless untracked `android/key.properties` or `INFRAASSIST_KEYSTORE_*` signing env vars are supplied.
- Built reusable CI-gated release workflow (`.github/workflows/deploy.yml` requiring passing `ci.yml` gates via `workflow_call` before Supabase/Render/Firebase/APK release jobs) and cold-start-aware live smoke CLI (`server/src/utils/smoke.ts`, `scripts/smoke-test.ts`, `tests/smoke.test.ts`).
- Documented Supabase/Render/Firebase/Android rollout, free-tier DB backup (`supabase db dump`) and rollback steps, cold-start/7-day DB pausing/2-email/hour SMTP warnings, and Demo-Day checklist in `docs/deployment.md` + `docs/setup.md`.
- Verified server checks (`format:check`, `lint`, `typecheck`, `14` Vitest files / `60` tests passing, `tsc` build, `0` `npm audit` vulnerabilities after `parse5 ^8.1.1` override, `0` secret leaks) and Flutter checks (`dart format --set-exit-if-changed`, `flutter analyze` `0` issues, `22` unit/widget tests + `1` headless `integration_test`, `flutter build web --release` with `env.prod.json`). Deployed live to **Render** (`https://infraassist-api.onrender.com`) and **Firebase Hosting** (`https://infraassist-5fa92.web.app`, `32/32` files) and verified `4/4` `npm run smoke` checks plus live browser navigation (`18/18` HTTP `200`, `0` console errors). Full end-to-end audit verified all 4 demo scenarios, unsupported refusal (`Cisco IOS XR`, `AWS EKS`), punctuated vague-query handling, prompt-injection refusal, and RAM log redaction (`0` leaks); updated `render.yaml` default to `gemini-3.5-flash-lite` with `503` pre-stream retry. Built and signed production Android APK (`app/build/app/outputs/flutter-apk/app-release.apk`, `55.1MB`) without `--no-pub` after fixing `IntegrationTestPlugin` registrant exclusion, verified live Android runtime on `RMX3085`, and fixed mobile bottom `NavigationBar` label wrapping (`Ask` / `Sources`).

### Phase 13: Documentation and Thesis Support (Completed)
- Replaced [README.md](../README.md) with a fresh-clone developer and evaluator guide embedding 5 rasterized Flutter UI previews (`docs/screenshots/01-login.png`–`05-log-redaction-approval.png`) captured via `app/test/screenshot_capture_test.dart`, setup prerequisites, live/offline test commands, and complete `/docs` index.
- Expanded [docs/architecture.md](architecture.md) with complete Mermaid system architecture, 12-table PostgreSQL/`pgvector` ER diagram, SSE chat & 2-stage log redaction sequence diagrams, and production deployment topology.
- Updated [docs/api.md](api.md) (`/api/v1` REST + SSE reference synchronized with `docs/openapi.yaml`), [docs/user-guide.md](user-guide.md) (standard user & administrator manual), and [docs/REFERENCES.md](REFERENCES.md) (Phase 13 conventions & Mermaid attribution).
- Authored [docs/evaluation-report.md](evaluation-report.md) (held-out 30-question + 10-tuning split design, formulas, offline verification, and live `npm run eval` reproduction without fabricating metrics) and [docs/thesis-notes.md](thesis-notes.md) (limitations & future work, revised progress-report tech sections replacing the Semester III Python/Streamlit/ChromaDB stack, 7-chapter dissertation outline, 16-slide defense outline, 7-minute demo script, and 30 codebase-grounded viva questions & answers).
- Verified complete final offline checks: server (`format:check`, `lint`, `typecheck`, `14` Vitest files / `57` tests, `tsc` build, `0` `npm audit` vulnerabilities) and Flutter (`dart format`, `flutter analyze` `0` issues, `22` unit/widget tests + `1` headless `integration_test`, Web `--release` build).

---

## Phase Matrix (Phases 0–13 Implemented)

| Phase | Name | Target Window | Status |
| :--- | :--- | :--- | :--- |
| Phase 2 | Database and Security Rules | Jan 2027 | Completed & verified live (`6/6` `npm run test:rls` green) |
| Phase 3 | Express API and Authentication | Jan 2027 | Completed (offline Supertest suite green) |
| Phase 4 | Document Ingestion | Feb 2027 | Completed & indexed live (`20/20` docs, `234` chunks, duplicate-free) |
| Phase 5 | Retrieval | Feb 2027 | Completed & benchmarked live (`12/12` Hit@1, `MRR = 1.0`, `hybrid` `0.801–0.988`) |
| Phase 6 | Grounded Answers | Feb 2027 | Completed (streaming, verifier & Supertest green; live `.env` stream pending) |
| Phase 7 | Flutter App | Mar 2027 | Completed (tests, web & debug APK builds green; live E2E pending `.env`) |
| Phase 8 | Admin Screens | Mar 2027 | Completed (server & Flutter suites + Web/APK builds green; live `.env` E2E pending) |
| Phase 9 | Evaluation (Core Thesis) | Apr 2027 | Live test + complete tuning (`250`/`450`/`750`) exported; human `0–2` scoring pending |
| Phase 10 | Log Analysis (Optional) | Apr 2027 | Completed (tests, secret-leakage proof, web & APK builds green; live `.env` E2E pending) |
| Phase 11 | Quality and Security | May 2027 | Completed (56 server + 22 Flutter tests, 0 vulnerabilities, 0 secret leaks, test report done) |
| Phase 12 | Deployment | May 2027 | Completed (Supabase, Render, Firebase Hosting & signed `55.1MB` APK live/built) |
| Phase 13 | Documentation and Thesis Support | May 2027 | Completed (README + 5 UI screenshots, Mermaid diagrams, guides, eval/test reports, 30 viva Q&As) |

---

## Final Acceptance Checklist Status

- `[ ]` Sign up, log in and password reset work on the live app *(implemented & widget/E2E tested offline; live verification awaits Supabase/Firebase/APK deployment).*
- `[x]` An admin can upload, index, update and delete documents *(implemented & API/widget tested offline, plus `20/20` official URLs indexed & deduplicated live into Supabase Storage & `pgvector`).*
- `[x]` Supported questions get cited answers; each citation opens the right passage *(verified in E2E/widget suites and live RAG test on Supabase + Gemini; full `30`-question eval achieved `0.794` claim citation support).*
- `[x]` Unsupported questions are refused; vague ones ask for detail *(verified offline and live: `5/5 = 100%` refusal in live `hybrid` eval vs. `0/5` in `llm_only`).*
- `[~]` All four demo scenarios work *(curated corpus `DOC-01`–`DOC-20` live-indexed & verified `covered: true` across all 4 scenarios plus `12/12` live retrieval queries; interactive UI walkthrough on live Web & phone remains).*
- `[x]` Users cannot see each other's data *(RLS SQL + OWASP/E2E/concurrency suites + `6/6` live `npm run test:rls` checks green against hosted Supabase).*
- `[x]` No secrets in Git, logs or the app build *(verified via `npm run audit:secrets`, Pino log redaction, `.gitleaks.toml`, `.gitignore`, and untracked `key.properties` guard).*
- `[~]` All tests and CI pass *(all `60` server tests + `6/6` live RLS tests + `23` Flutter tests + `0` lint/type/audit errors pass locally; GitHub Actions runs on push to `main`).*
- `[x]` Web app, API and APK are delivered *(live API `https://infraassist-api.onrender.com`, live Web app `https://infraassist-5fa92.web.app`, and signed release APK `app/build/app/outputs/flutter-apk/app-release.apk` `55.1MB` all delivered).*
- `[~]` Evaluation results come from real runs *(live `test` comparison `keyword` vs `llm_only` vs `hybrid` + full `tuning` `250`/`450`/`750` comparisons saved to Supabase & exported CSVs; dual-human `0–2` scoring remains).*
- `[x]` Documentation and references are complete *(Phase 13 docs, screenshots, Mermaid diagrams, guides, thesis notes & references complete).*

---

## Feature review and release verification

- See [feature verification](feature-verification.md) for the seven objectives, test evidence and remaining review work.
- Signup and resend now use separate callbacks from password recovery. Normal sessions cannot reach the update form via old links.
- **2026-12-23 / 2026-12-24 Release `1.0.1+3` & Reliability Hardening (`8186cba`):** Added `begin_chat_turn` / `save_chat_answer` and `infraassist_current_profile` `SECURITY INVOKER` migrations, separate signup/resend callback (`io.infraassist.app://confirm-email`) with `EmailLinkStorage` PKCE rollback, public `privacy.html` + `delete-account` Edge Function, `GEMINI_FALLBACK_MODEL` (`gemini-3.1-flash-lite`) + single mid-stream `503` draft-discard restart + pre-token related-reading fallback, 30-document / 434-chunk corpus, blinded offline human review kit (`eval/review/`), and updated `docs/corpus-catalog.md`, `render.yaml`, `deploy.yml`, `openapi.yaml`, and `docs/InfraAssist_Complete_Project_Guide.pdf`.
- Current verified local checks: **74/74 server tests** (`14` Vitest files), **34/34 Flutter unit/widget tests**, `0` lint/format/type/analyzer issues, `0` npm audit vulnerabilities, and `0` Gitleaks/secret-scan findings across all commits. *(Live `test:rls` + `chatTurns.integration.test.ts` reported `7/7` in `docs/feature-verification.md`; independent dual human `0–2` scoring and physical Android testing remain pending.)*
- HTML ingestion now uses LinkeDOM for cleanup and Readability for article extraction. The tests cover full pages and short fragments with commands and warnings.

## How a New Session Should Resume
1. Read `docs/PROGRESS.md` and `docs/decisions.md`.
2. Check `git log -n 5` and `git status`.
3. Proceed to the next pending phase, verifying current official docs before adopting new packages or APIs.
