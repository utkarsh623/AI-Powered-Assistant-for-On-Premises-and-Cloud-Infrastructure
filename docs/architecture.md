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
3. **Responsive UI & Features (`chat/`, `history/`, `sources/`, `admin/`, `evaluation/`, `responsive_shell.dart`):** Adapts `NavigationRail` vs. `NavigationBar` via `LayoutBuilder`, renders light/dark Material 3 themes, demo prompts, product/version filters, copyable fenced-code blocks, expandable source cards, thumbs up/down feedback with comments, history rename/delete dialogs, admin knowledge-source screens (multipart file upload via `file_picker` with live progress, allow-listed URL import, product/status filters, metadata editing, in-app delete confirmation, reindexing, paginated chunk preview, ingestion job error/resume controls, scenario coverage metrics, and feedback review), and the Thesis Evaluation Dashboard (`fl_chart` multi-run quality & latency bar charts, model/settings comparison cards, human `0–2` scoring separated from AI-judge scores, 6-class failure labelling, question bank filters, and CSV export).

## Evaluation Architecture (Phase 9)
1. **Benchmarks (`/eval/questions/`):** Curated `benchmark_30.json` (`test` split: `10 setup`, `10 troubleshooting`, `5 error_message`, `5 unsupported`), `tuning_questions.json` (`tuning` split: `10` non-overlapping queries), and human review table `REVIEW.md`.
2. **Metrics & Execution (`/server/src/evaluation/`):** `metrics.ts` computes Hit@k, MRR, claim-by-claim citation support, refusal correctness, empirical median/p95 latency, separated human vs. AI-judge averages, and failure label counts. `runner.ts` and `suite.ts` execute runs against live `Retriever`/`AnswerProvider` or isolated chunk-size corpora without mutating production chunks, preserving all error cases.
3. **API & CLI (`adminEvaluation.ts`, `scripts/run-eval.ts`):** Supports question import (`POST /admin/evaluation/questions/import`), run execution (`POST /admin/evaluation/runs/:id/execute`), failure taxonomy patching (`PATCH /admin/evaluation/results/:id`), human scoring, cross-run/per-run formula-safe CSV export (`export.ts`), and single-command reproduction via `npm run eval`.

*(Full architecture, data-flow, use-case, and ER Mermaid diagrams will be expanded alongside Phase 2–3 schema and endpoint details.)*
