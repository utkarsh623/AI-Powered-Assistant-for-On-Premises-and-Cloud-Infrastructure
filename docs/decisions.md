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
