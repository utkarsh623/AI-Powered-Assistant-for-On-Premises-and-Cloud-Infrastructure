# Architecture Decision Records (ADRs)

## ADR-001: Production Web/Mobile & TypeScript Stack Replacement
- **Date:** 2026-12-13
- **Context:** The Semester III Progress Report proposed a single-process Python prototype (Python, Streamlit, PyMuPDF, Sentence Transformers, ChromaDB). Production deployment requires multi-user authentication, strict data isolation, web + Android delivery, hybrid vector + lexical search, and reliable evaluation persistence.
- **Decision:** Replace the prototype stack with:
  - **Client:** Flutter (Web + Android) using Riverpod, `go_router`, `dio`, and `supabase_flutter` (Auth only).
  - **Server:** Node.js LTS (`>= 22`), Express 5, strict TypeScript, Zod v4, Pino, Helmet, Vitest + Supertest.
  - **Database & Vector Store:** Supabase Auth + PostgreSQL (`pgvector` 768-dim HNSW cosine + `tsvector` GIN + `pg_trgm`) + RLS + private Storage.
  - **AI:** `@google/genai` (`gemini-embedding-2` at 768 dims via MRL; `gemini-3.8-flash` for generation), abstracted behind provider interfaces.
- **Consequences:** Enables strict per-user RLS, mobile + web clients, repeatable evaluation tracking in Postgres, and provider swappability; requires revising Section 6.2 of the thesis report in Phase 13.

## ADR-002: Independent Server & App Packages in a Monorepo
- **Date:** 2026-12-13
- **Context:** The backend deploys to Render (`/server`) while the frontend builds to Firebase Hosting and Android APK (`/app`), alongside SQL migrations (`/supabase`) and thesis artifacts (`/eval`, `/docs`).
- **Decision:** Keep `/server` (standard npm + lockfile) and `/app` (Flutter + `pubspec.lock`) self-contained inside one repository without workspace-tool coupling.
- **Consequences:** Independent CI jobs, clean Render root-directory deployment, and simple local development on Windows.

## ADR-003: Fail-Fast Startup Environment Validation
- **Date:** 2026-12-13
- **Context:** Missing API keys, invalid embedding dimensions, or malformed allowed origins must never silently fail during a live user query or viva demo.
- **Decision:** Validate all 14 server environment variables at boot using Zod (`server/src/config/env.ts`) and expose compile-time validation (`AppConfig.validate`) in Flutter (`app/lib/core/config/app_config.dart`).
- **Consequences:** Misconfigured deployments terminate immediately with explicit error diagnostics.

## ADR-004: Direct MIT-Licensed Gitleaks Binary in CI
- **Date:** 2026-12-13
- **Context:** `gitleaks/gitleaks-action` enforces a paid `GITLEAKS_LICENSE` key on GitHub organization repositories, whereas the underlying `gitleaks/gitleaks` CLI binary is MIT-licensed.
- **Decision:** Run the pinned MIT-licensed `gitleaks` CLI release (`v8.30.1`) directly inside `.github/workflows/ci.yml` with `.gitleaks.toml`.
- **Consequences:** Zero licensing friction across personal or organization repositories while scanning full commit history (`fetch-depth: 0`).

## ADR-005: Unexposed `private` Schema & Column-Level `profiles` Protection
- **Date:** 2026-12-13
- **Context:** Exposing `SECURITY DEFINER` helpers in `public` turns them into PostgREST RPC endpoints, and row-level `UPDATE` policies alone do not prevent a user from patching their own `role` column to `'admin'`.
- **Decision:** Place `handle_new_user()`, `prevent_role_self_promotion()`, and `is_admin()` inside an unexposed `private` schema (`"schemas": ["public", "graphql_public"]`), use column-level `GRANT UPDATE (name)` on `public.profiles`, and enforce a `BEFORE UPDATE` trigger blocking role changes from non-`service_role` sessions.
- **Consequences:** Client-editable `raw_user_meta_data` can never escalate roles, and self-promotion fails at both the Postgres privilege layer and trigger layer.

## ADR-006: Three-Leg Reciprocal Rank Fusion (`hybrid_search`) with `SECURITY INVOKER`
- **Date:** 2026-12-13
- **Context:** Infrastructure queries mix paraphrased descriptions with exact error codes (`0x80070005`), ports (`5985`), and product/version names. Combining cosine distance, `ts_rank_cd`, and trigram similarity directly fails because raw score scales are incompatible.
- **Decision:** Implement `public.hybrid_search` using `SECURITY INVOKER` (so RLS on `documents` and `chunks` remains active) and fuse semantic (`vector_cosine_ops` HNSW), English FTS (`websearch_to_tsquery` + GIN), and exact/trigram (`pg_trgm` GIN + boundary regex) ranks using Reciprocal Rank Fusion (`rrf_k = 50`).
- **Consequences:** Single SQL RPC supports hybrid, semantic-only, and keyword-only evaluation modes cleanly by adjusting weights.

## ADR-007: Per-Request User-Scoped Supabase Client vs. Admin Service Client
- **Date:** 2026-12-13
- **Context:** Calling Supabase from Express using `SUPABASE_SECRET_KEY` on user routes bypasses PostgreSQL Row Level Security and weakens multi-tenant isolation.
- **Decision:** After verifying the caller's JWT via `auth.getUser(token)`, attach a per-request **user-scoped** client (`SUPABASE_PUBLISHABLE_KEY` + `Authorization: Bearer <jwt>`) for all user endpoints (`/me`, `/chat`, `/conversations`, `/feedback`, `/chunks`), and isolate `createAdminClient()` (`SUPABASE_SECRET_KEY`) strictly behind `requireRole('admin')`.
- **Consequences:** Defense-in-depth—even an application-layer query bug on user routes remains constrained by PostgreSQL RLS.

## ADR-008: Express 5 `req.validated*` Separation & Explicit `501` Hooks
- **Date:** 2026-12-13
- **Context:** Express 5 makes `req.query` a read-only getter, so mutating `req.query` inside validation middleware throws at runtime. Additionally, `/chat` generation and `/logs/analyze` belong to Phases 6 and 10.
- **Decision:** Store Zod-validated payloads on `req.validatedBody` / `req.validatedParams` / `req.validatedQuery`, and inject `ChatResponder` / `LogAnalyzerService` interfaces that return an explicit `501 FEATURE_NOT_ENABLED` JSON error until Phases 6 and 10 wire their implementations.
- **Consequences:** Express 5 strict routing works without prototype errors, zero fake answers are returned, and future phases plug in cleanly.

## ADR-009: Independent Per-Chunk Embedding Calls for `gemini-embedding-2`
- **Date:** 2026-12-13
- **Context:** Per current `ai.google.dev` documentation, `gemini-embedding-2` uses prompt-level task instructions instead of the legacy `taskType` parameter, auto-normalizes Matryoshka truncated dimensions (`outputDimensionality: 768`), and can aggregate multi-part `contents` arrays into a single vector rather than emitting independent per-chunk vectors.
- **Decision:** Embed each chunk individually with bounded concurrency (`3`) and exponential backoff retry (`withRetry`), applying prompt formatting (`title: ... | text: ...` / `task: search result | query: ...`) for `gemini-embedding-2` while preserving `taskType` fallback for legacy models behind `EmbeddingProvider`, plus an explicit L2-norm guard (`normalizeL2`).
- **Consequences:** Prevents accidental vector aggregation across chunks, ensures 768-dim unit-norm vectors, and keeps embedding models swappable via `GEMINI_EMBED_MODEL`.

## ADR-010: Structure-Aware Atomic Chunking & Safe Reindexing
- **Date:** 2026-12-13
- **Context:** Naive fixed-character splitting breaks CLI commands across chunks or detaches warning/prerequisite notices from the command they guard, while deleting chunks before re-embedding drops searchable evidence on API failure.
- **Decision:** Group warning/prerequisite admonitions with their following command/step block, keep fenced code blocks and GFM tables intact, embed all new chunks before modifying live chunks on ready-document reindex, and stage initial ingests so failed jobs resume only missing chunk embeddings.
- **Consequences:** Safer advisory outputs and zero chunk loss or duplicate rows on repeated ingestion runs.

## ADR-011: Explicit-Only Hard SQL Filters with Soft Entity Preservation in Retrieval
- **Date:** 2026-12-13
- **Context:** Users frequently omit product filters or mention protocol versions like `TLS 1.2` alongside Windows Server `2022`. Turning implicit keyword guesses into strict SQL `WHERE` filters drops valid cross-product answers (e.g., Windows Server TCP/IP docs vs. Networking).
- **Decision:** Keep error codes, event IDs, ports, and host roles intact via `analyzeQuery`, pass explicit `exactTerms` to `hybrid_search`, apply hard `filter_product`/`filter_version` only when explicitly selected, and surface version mismatches, conflicting versions, and stale documents as explicit `VersionWarning` flags.
- **Consequences:** Preserves high recall for exact error codes and cross-product issues while transparently warning users about version discrepancies.

## ADR-012: Pre-Generation Evidence/Clarity Gates, Prompt Isolation, and Post-Stream Citation Verification
- **Date:** 2026-12-13
- **Context:** Calling an answer LLM on unsupported topics, ambiguous queries, or direct prompt-injection overrides risks hallucinated commands and wasted quota, while buffered responses degrade perceived latency.
- **Decision:** Put text generation behind `AnswerProvider` (`GeminiAnswerProvider` using `@google/genai` `generateContentStream`), block underspecified (`needs_more_info`), low-evidence (`insufficient_evidence` below `MIN_EVIDENCE_SCORE`), and pure injection queries prior to procedure generation, wrap untrusted user/history/chunk content in sanitized XML boundaries, stream tokens live over SSE, and run deterministic post-stream `verifyCitationsAndAnswer` to remove invalid `[S#]` tags or invented URLs and persist `citations_verified` on `public.messages`.
- **Consequences:** Real-time token streaming coexists with zero procedural hallucinations below the evidence threshold, full auditability in `message_citations`, clean error handling (timeout, 429 quota, safety block, client abort), and model swappability via `GEMINI_CHAT_MODEL`.

## ADR-013: Web Fetch Adapter for Incremental Dio SSE Streaming
- **Date:** 2026-12-13
- **Context:** Inspecting `dio_web_adapter` (`2.2.2`) confirmed its default `BrowserHttpClientAdapter` buffers `XMLHttpRequest` until `onLoad` and emits `ResponseBody.fromBytes`, preventing live token-by-token SSE rendering in Flutter Web.
- **Decision:** Implement a conditional Dio `HttpClientAdapter` (`web_fetch_adapter_web.dart` under `dart.library.js_interop`) backed by `fetch_client` (`RequestMode.cors`) with `CancelToken` abort propagation, while preserving standard `IOHttpClientAdapter` streaming on Android/desktop (`web_fetch_adapter_io.dart`).
- **Consequences:** Both Web (Chrome/Wasm) and Android stream incremental SSE `meta`, `token`, `citations`, `done`, and `error` frames identically through `DioInfraApiClient`.

## ADR-014: Auth-Only Supabase Usage & Stateful Dialog Lifecycle in Flutter
- **Date:** 2026-12-13
- **Context:** Enforcing Section 6 architecture requires isolating all RAG, conversation history, citation lookup, and feedback persistence behind Express `/api/v1`, and Riverpod 3 (`3.3.2`) moved `StateProvider` out of core into `NotifierProvider`.
- **Decision:** Restrict `SupabaseAuthRepository` strictly to Supabase Auth (`signIn`, `signUp`, `resetPasswordForEmail` with web URL / Android `io.infraassist.app://reset-password`, `updateUser`), route all data calls through `DioInfraApiClient` using Riverpod 3 `Notifier` controllers, adapt layouts cleanly with `LayoutBuilder`, and encapsulate `AlertDialog` `TextEditingController`s inside private `StatefulWidget`s so controllers never dispose during closing route animations.
- **Consequences:** Zero direct database calls from Flutter, zero RenderFlex overflows at `1.5x` text scaling, and clean full-flow widget testability via `ProviderScope` overrides.

## ADR-015: Cross-Platform File Upload (`file_picker` 13.6) & Admin Feedback Listing Endpoint
- **Date:** 2026-12-13
- **Context:** Admin document management requires picking local PDF/HTML/Markdown files with live upload progress on both Flutter Web (where filesystem `path` is unavailable) and Android, and reviewing user feedback alongside answer provenance.
- **Decision:**
  1. Adopt `file_picker` (`^13.6.0`) using its 13.x static API `FilePicker.pickFile(...)` and `PlatformFile.readAsBytes()`, injecting the picker behind `documentFilePickerProvider` for testability and uploading via Dio `FormData` / `MultipartFile.fromBytes` with `onSendProgress`.
  2. Add `GET /api/v1/admin/feedback` (joining `feedback` with `messages` metadata such as `mode`, `status`, `model`, and `citations_verified`) behind `requireAdmin` and document it in `docs/openapi.yaml`.
  3. Scroll header/banners and tab filter bars cleanly inside `AdminScreen` so compact screens remain overflow-free even at `2.0x` text scaling.
- **Consequences:** Identical upload and administration workflows on Web and Android, end-to-end admin widget/API test coverage, and accessible layout behavior across compact and desktop viewports.

## ADR-016: Phase 9 Evaluation Pipeline, Human/AI Score Isolation, and Sandboxed Chunk-Size Tuning
- **Date:** 2026-12-13
- **Context:** Phase 9 requires running the exact 30-question test split (`10 setup`, `10 troubleshooting`, `5 error_message`, `5 unsupported`) across `keyword`, `llm_only`, and `hybrid` (RAG), comparing `semantic` vs. `hybrid` and multiple chunk sizes on a separate tuning split, supporting two independent human reviewers (`0/1/2` correctness and clarity) while strictly separating AI-judge scores, and preventing synthetic thesis numbers.
- **Decision:**
  1. Compute claim-by-claim citation support deterministically (`evaluateClaimCitationSupport`) by isolating substantive prose claims (outside `## Sources` and fenced code wrappers) and checking both `[S#]` citation presence and token overlap against the cited chunk text.
  2. Enforce `is_ai_judge` isolation at both aggregation (`EvalRunSummary.humanScores` vs. `aiJudgeScores`), CSV exports (`export.ts`), and Flutter UI cards (`EvaluationScreen`), allowing multiple authenticated human reviewers per result via Postgres `unique (result_id, reviewer_id, is_ai_judge)`.
  3. Execute chunk-size (`250`, `450`, `750` token) and `semantic` vs. `hybrid` tuning comparisons using an isolated in-memory vector corpus (`createIsolatedChunkRetriever`) with live embeddings (`GeminiEmbeddingProvider.embedBatch`) rather than overwriting production Postgres `chunks`.
  4. Require live `SUPABASE_*` and `GEMINI_API_KEY` credentials in `npm run eval` (no fake metric generation) and always persist failed/error results with 6 taxonomy failure labels (`missing_source`, `irrelevant_retrieval`, `ambiguous_query`, `outdated_document`, `unsupported_inference`, `unclear_instructions`).
- **Consequences:** One reproducible CLI command (`cd server; npm run eval`) and Admin UI flow run end-to-end evaluations cleanly without contaminating chat history, human scores, or production chunk indexes.

## ADR-017: Local-First Synthetic Log Redaction, Dual-Stage User Approval, and Zero Raw Retention
- **Date:** 2026-12-13
- **Context:** Phase 10 adds optional troubleshooting of small `.log` and `.txt` files (`<= 256 KB`), where raw operational logs frequently contain credentials, API keys, JWTs/Bearer tokens, SAS secrets, emails, IP addresses, and internal hostnames that must never reach external embedding or LLM APIs unredacted.
- **Decision:**
  1. Process uploaded log bytes exclusively in RAM (`multer.memoryStorage()` up to `MAX_LOG_FILE_BYTES`), enforce `.log`/`.txt` filename and OWASP binary/magic validation + fatal UTF-8 decoding in `server/src/logs/validation.ts`, and zero-fill raw buffers (`input.buffer.fill(0)`) inside `finally` blocks so unredacted log payloads are neither written to disk/database/object storage nor retained after parsing (`rawDeleted: true`).
  2. Enforce a strict two-stage HTTP workflow in `SanitizingLogAnalyzerService` (`server/src/services/logs.ts`): `POST /api/v1/logs/upload` and `POST /api/v1/logs/analyze` run `redactLogContent` and `extractLogSignalsFromRedacted` strictly locally (`externalCallMade: false`) and return the redacted preview plus counts to the user for inspection and explicit approval.
  3. Require an explicit second-stage call to `POST /api/v1/logs/troubleshoot` carrying `approvedRedactedText` (calling `logAnalyzer.troubleshootApproved`), re-run `redactLogContent` defensively on user-edited text and optional `userQuestion` before calling `Retriever` or `AnswerProvider`, enforce `assertWithinDailyQuota`, and verify `[S#]` citations via `verifyCitationsAndAnswer`.
- **Consequences:** Automated leakage tests with 16 seeded secret classes (plus 4 step-2 injected edits) confirm secrets never reach outbound embedder/LLM clients, and timestamps (`HH:MM:SS`) plus runtime exception namespaces (`System.Net.Sockets.SocketException`) remain intact without leaking IPs or FQDNs.

## ADR-018: Phase 11 OWASP API Hardening, Shared Quota Enforcement, Dependency Override Remediation, and Quality Gates
- **Date:** 2026-12-14
- **Context:** Auditing the codebase against the OWASP API Security Top 10 (2023) and `npm audit` identified five actionable hardening items: (1) `/api/v1/logs/troubleshoot` checked DB chat message counts without incrementing daily quota usage (allowing log troubleshooting outside `DAILY_QUESTION_LIMIT`), (2) `fetchOfficialDocFromUrl` buffered full remote responses before enforcing `MAX_UPLOAD_MB`, (3) `listConversationMessages` and admin evaluation listing queries lacked `.limit(...)` caps, (4) Zod body schemas stripped unknown properties silently rather than rejecting mass-assignment attempts, and (5) `cheerio` pulled transitive `css-what@6.2.2` with 4 moderate parser/ReDoS advisories (`npm audit fix --force` proposed downgrading `cheerio` to `0.22.0`).
- **Decision:**
  1. Combine database `messages` counts with a bounded per-UTC-day in-memory log troubleshooting usage tracker (`recordEphemeralQuotaUse` in `server/src/services/quota.ts`) shared across `chat`, `logs`, and `/me` without writing any raw log content to Postgres.
  2. Stream HTTP response bodies chunk-by-chunk via `response.body.getReader()` in `fetchOfficialDocFromUrl` (`server/src/ingestion/extractors.ts`), aborting immediately when cumulative bytes exceed `maxBytes`.
  3. Apply explicit query `.limit(...)` bounds in `conversations.ts` and `adminEvaluation.ts`, add `Cache-Control: no-store` on authenticated `/api/v1/*` routes, scrub document upload buffers (`fill(0)`) in `adminDocuments.ts`, and apply `.strict()` on JSON mutation schemas in `server/src/schemas/api.ts`.
  4. Resolve all 4 moderate `css-what` advisories via `"overrides": { "css-what": "^8.1.0" }` in `server/package.json` cleanly (verified with `npm audit` `0 vulnerabilities` and passing HTML ingestion tests), enforce `npm audit --audit-level=moderate` and Git secret scanning in `.github/workflows/ci.yml`, and tighten `.gitleaks.toml` to exact synthetic-token regex allowlists.
- **Consequences:** All OWASP API1–API10 controls are verified in `server/tests/security.owasp.test.ts`, 10-concurrent-user load isolation is verified in `server/tests/concurrency.test.ts`, and both server E2E and Flutter `integration_test` pass cleanly.

## ADR-019: Phase 12 Test-Gated Deployment, Untracked Android Release Signing, and Free-Tier Operational Controls
- **Date:** 2026-12-14
- **Context:** Phase 12 prepares Supabase, Render, Firebase Hosting, and signed Android APK releases while respecting strict free-tier constraints (7-day Supabase DB pausing, 15-minute Render idle cold starts, 2-email/hour Supabase default SMTP limit, no automatic DB snapshots) and ensuring broken builds or leaked secrets can never deploy.
- **Decision:**
  1. Set `autoDeploy: false` in `render.yaml` and route automated deployments exclusively through `.github/workflows/deploy.yml` depending on reusable `verify` (`ci.yml`), so Render deploy hooks, Supabase migration pushes, Firebase Hosting SPA builds (`firebase.json` `** -> /index.html`), and signed APK artifact builds run **only after** Gitleaks, server tests/audits, and Flutter tests pass.
  2. Configure `app/android/app/build.gradle.kts` to load release signing credentials from untracked `android/key.properties` or `INFRAASSIST_KEYSTORE_*` CI variables, and fail release Gradle tasks explicitly when credentials are missing rather than silently falling back to debug keys.
  3. Ship a cold-start-aware deployment smoke test CLI (`server/src/utils/smoke.ts`, `npm run smoke`) alongside documented free-tier DB backup (`supabase db dump`), rollback (`firebase hosting:rollback`), and demo-day operational checklists (`docs/deployment.md`).
- **Consequences:** Release builds fail closed against insecure signing, production rollouts are strictly test-gated, and operators have concrete recovery procedures despite free-tier database snapshot limits.
