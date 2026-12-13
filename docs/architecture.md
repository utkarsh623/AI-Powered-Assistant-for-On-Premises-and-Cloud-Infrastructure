# System Architecture

InfraAssist separates client presentation, authentication, API orchestration/RAG, and storage so that no client directly executes AI calls or bypasses Row Level Security (RLS).

## Components
1. **Flutter Client (`/app`):** Targets Web (Firebase Hosting) and Android (signed APK). Communicates directly with Supabase **only for authentication** (`signUp`, `signIn`, password reset, session refresh). All application data, chat streaming, ingestion, and evaluation calls go exclusively to the Express 5 API with the user's Supabase JWT.
2. **Express 5 API (`/server`):** Strict TypeScript backend exposing `/api/v1` endpoints. Validates configuration at startup, enforces Helmet security headers, CORS, rate limits, daily quotas, Zod request schemas, Pino redaction, and JWT verification. Creates user-scoped Supabase clients for user endpoints so Postgres RLS applies end-to-end.
3. **AI Provider Layer (`/server/src/rag`, `/server/src/ingestion`):** Wraps `gemini-embedding-2` (768 dimensions) and `gemini-3.8-flash` behind TypeScript interfaces for testability and model swappability.
4. **Supabase Data Layer (`/supabase`):** PostgreSQL with `pgvector` (768-dim HNSW cosine), `tsvector` GIN full-text index, `pg_trgm` trigram index, RLS policies, and private Storage buckets.

*(Full architecture, data-flow, use-case, and ER Mermaid diagrams will be expanded alongside Phase 2–3 schema and endpoint details.)*
