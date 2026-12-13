# InfraAssist API Reference

- **Base prefix:** `/api/v1`
- **Machine-readable OpenAPI 3.1 spec:** [docs/openapi.yaml](openapi.yaml) and `GET /api/v1/openapi.json`
- **Authentication:** `Authorization: Bearer <Supabase JWT>` (verified server-side; user data queries run with a user-scoped Supabase client so PostgreSQL RLS applies).

## Unified Error Format
Every error response returns a consistent JSON envelope with `X-Request-Id`:
```json
{
  "error": {
    "code": "VALIDATION_ERROR",
    "message": "Request body validation failed",
    "requestId": "uuid-or-header-id",
    "details": []
  }
}
```

## Endpoints

### System & Auth
- `GET /api/v1/health` — Public health check (`200`).
- `GET /api/v1/openapi.json` — OpenAPI 3.1 specification (`200`).
- `GET /api/v1/me` — Authenticated user profile (`id`, `email`, `name`, `role`) and daily question quota (`dailyLimit`, `usedToday`, `remainingToday`).

### Chat, Conversations, Feedback & Citations (`user` / `admin`)
- `POST /api/v1/chat` — Validates query & daily quota, enforces `admin`-only guard on `mode: "llm_only"`, and streams SSE events (`meta`, `token`, `citations`, `done`, `error`). *(Returns `501 FEATURE_NOT_ENABLED` until Phase 6 attaches Gemini grounding.)*
- `GET /api/v1/conversations` — Lists authenticated user's conversations (`limit`, `offset`).
- `PATCH /api/v1/conversations/:id` — Renames a conversation owned by the user.
- `DELETE /api/v1/conversations/:id` — Deletes a conversation owned by the user.
- `GET /api/v1/conversations/:id/messages` — Lists ordered messages and citations for a user's conversation.
- `POST /api/v1/messages/:id/feedback` — Upserts thumbs up/down (`rating: 1 | -1`) and optional `comment`.
- `GET /api/v1/chunks/:id` — Retrieves cited chunk text and source document metadata (ready documents only for non-admins).
- `POST /api/v1/logs/analyze` — Validates `.log` / `.txt` upload payload (`501 FEATURE_NOT_ENABLED` until Phase 10 enables log redaction & signal extraction).

### Admin Knowledge Base & Evaluation (`admin` role required)
- `GET /api/v1/admin/documents` — Lists all documents (`status`, `product`, `limit` filters).
- `POST /api/v1/admin/documents` — Registers document metadata and queues an `ingestion_jobs` entry (`202 Accepted`).
- `POST /api/v1/admin/documents/upload` — Multipart upload (`file`, `product`, `version?`, `title?`) validating magic bytes, size, and extension; extracts, chunks, embeds, and indexes (`201 Created`, or `200 OK` if unchanged hash skipped).
- `POST /api/v1/admin/documents/import-url` — Fetches from an allow-listed official documentation HTTPS URL with SSRF DNS/redirect validation and runs ingestion.
- `PATCH /api/v1/admin/documents/:id` — Updates document metadata (`title`, `sourceUrl`, `product`, `version`).
- `DELETE /api/v1/admin/documents/:id` — Deletes a document and cascades its chunks/jobs.
- `POST /api/v1/admin/documents/:id/reindex` — Safely reindexes from raw storage or `source_url` (or queues job when no raw source is stored).
- `GET /api/v1/admin/documents/:id/chunks` — Lists ordered indexed chunks for admin inspection.
- `GET /api/v1/admin/ingestion-jobs` — Lists tracked ingestion jobs (`documentId`, `status`, `limit`).
- `POST /api/v1/admin/ingestion-jobs/:id/resume` — Resumes an incomplete/failed job from missing chunk embeddings.
- `GET /api/v1/admin/coverage` — Returns corpus counts by status, doc type, product/version, and demo scenario readiness.
- `GET /api/v1/admin/evaluation/questions` — Lists evaluation questions (`split`, `category`).
- `POST /api/v1/admin/evaluation/questions` — Adds a benchmark or tuning question (`201 Created`).
- `GET /api/v1/admin/evaluation/runs` — Lists evaluation runs with model & parameter metadata.
- `POST /api/v1/admin/evaluation/runs` — Registers a new evaluation run (`202 Accepted`).
- `GET /api/v1/admin/evaluation/runs/:id/results` — Lists per-question evaluation outcomes & scores.
- `POST /api/v1/admin/evaluation/results/:id/scores` — Records human reviewer scores (`correctness`, `clarity` in `0..2`, `is_ai_judge: false`).
- `GET /api/v1/admin/evaluation/runs/:id/export` — Exports run results and average human scores as formula-safe `text/csv`.
