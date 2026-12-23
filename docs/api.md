# InfraAssist API Reference

- **Base URL Prefix:** `/api/v1`
- **Machine-Readable OpenAPI 3.1 Specification:** [docs/openapi.yaml](openapi.yaml) and public endpoint `GET /api/v1/openapi.json`
- **Authentication:** All routes below `/api/v1/me` and above require `Authorization: Bearer <Supabase Access JWT>`. Express validates the JWT with `auth.getUser(token)` and attaches a **user-scoped Supabase client** (`req.auth.userClient`) so PostgreSQL Row Level Security (`RLS`) enforces tenant boundaries automatically.
- **Mass Assignment Protection:** Mutation JSON schemas enforce Zod `.strict()`, rejecting unexpected keys (`400 VALIDATION_ERROR`).
- **Caching & Security Headers:** Helmet security headers apply globally, `x-powered-by` is disabled, authenticated `/api/v1/*` routes return `Cache-Control: no-store`, and disallowed browser origins return `403 CORS_ORIGIN_DENIED`.

---

## 1. Unified Error Envelope

Every error response includes `X-Request-Id` and a consistent JSON body (raw database internals are omitted when `expose: false`):

```json
{
  "error": {
    "code": "VALIDATION_ERROR",
    "message": "Validation failed",
    "requestId": "req-uuid-or-header-id",
    "details": [{ "path": "question", "message": "Too small" }]
  }
}
```

**Error Codes:** `VALIDATION_ERROR` (`400`), `UNAUTHORIZED` (`401`), `FORBIDDEN` (`403`), `CORS_ORIGIN_DENIED` (`403`), `NOT_FOUND` (`404`), `CONFLICT` (`409`), `RATE_LIMITED` (`429` + `Retry-After`), `QUOTA_EXCEEDED` (`429`), `FEATURE_NOT_ENABLED` (`501`), `DATABASE_ERROR` (`500`), `INTERNAL_ERROR` (`500`/`502`).

---

## 2. Rate Limits & Daily Quotas

- **General API Rate Limit:** `60` requests / `60s` keyed per authenticated `userId` (falling back to IPv6-safe client IP for unauthenticated paths).
- **AI / Log Rate Limit:** `15` requests / `60s` per `userId` across `POST /chat`, `POST /logs/upload`, `POST /logs/analyze`, and `POST /logs/troubleshoot`.
- **Shared Daily Question Quota:** Bounded by `DAILY_QUESTION_LIMIT` (`50` default per UTC day), tracking both saved user `chat` prompts and approved `POST /logs/troubleshoot` invocations without persisting raw log text.

---

## 3. Public Endpoints

| Method | Path | Description | Response |
| :--- | :--- | :--- | :--- |
| `GET` | `/api/v1/health` | Fast process readiness probe for Render & smoke checks | `200 { status: "ok", service: "infraassist-api", timestamp }` |
| `GET` | `/api/v1/openapi.json` | Machine-readable OpenAPI 3.1 JSON document | `200` OpenAPI spec |

---

## 4. Authenticated User Endpoints (`user` or `admin` role)

### Profile & Quota
- **`GET /api/v1/me`** -> Returns authenticated user metadata (`id`, `email`, `name`, `role`) and real-time shared quota (`dailyLimit`, `usedToday`, `remainingToday`).

### Grounded Conversational RAG
- **`POST /api/v1/chat`**
  - **Body (`.strict()`):** `{ question, conversationId?, productFilter?, versionFilter?, mode? }` (`mode: "rag" | "llm_only"`, where `"llm_only"` requires `role === "admin"` or returns `403 FORBIDDEN`).
  - **Response:** `text/event-stream; charset=utf-8` SSE sequence:
    1. `event: meta` -> `{ conversationId, userMessageId, mode }`
    2. `event: token` -> `{ text }` *(zero or more incremental deltas)*
    3. `event: citations` -> `{ messageId, citations[], citationsVerified, invalidCitationsRemoved[], inventedUrlsRemoved[], versionWarnings[], evidenceScore, correctedContent? }`
    4. `event: done` -> `{ messageId, conversationId, mode, status, model, latencyMs, citationsVerified, content, citations, versionWarnings }` *(where `status` is `answered | needs_more_info | insufficient_evidence`)*
    5. `event: error` *(on timeout/quota/safety interruption)* -> `{ code, message, retryable, messageId? }`

If the provider is unavailable before any answer text arrives, the RAG stream can emit a `citations` event with up to three distinct documents before the terminal `error`. These are related reading suggestions with `citationsVerified: false`. They never indicate a successful answer. No suggestions are attached to partial output or safety blocks.

Treat streamed text as a draft. A transient interruption can emit a `citations` event with `restarting: true`, an empty `correctedContent` and no labels. Replace the draft immediately, even when the replacement is empty. The next tokens start a new attempt on the same model. Only the terminal `done` frame contains a completed answer. For generated answers, `model` identifies the actual model and `attempts` counts provider calls for this turn. Cached replies preserve model attribution and require zero generation attempts.

### Conversation History, Feedback & Source Citations
- **`GET /api/v1/conversations`** — Lists caller's conversations (`limit <= 100`, `offset >= 0`).
- **`PATCH /api/v1/conversations/:id`** — Renames caller's conversation (`{ title }`).
- **`DELETE /api/v1/conversations/:id`** — Deletes caller's conversation and cascading messages/citations (`200 { deleted: true, id }`).
- **`GET /api/v1/conversations/:id/messages`** — Returns conversation metadata and ordered messages (capped at `500` rows) with joined `message_citations`.
- **`POST /api/v1/messages/:id/feedback`** — Upserts rating (`1 | -1`) and optional `comment` (`<= 1000` chars) on caller's message.
- **`GET /api/v1/chunks/:id`** — Returns passage content, `heading_path`, token count, and parent document attribution (`documents` status must be `ready` for standard users).

### Privacy-First Synthetic Log Analysis (Two-Stage Approval)
- **`POST /api/v1/logs/upload`** (`multipart/form-data`: `file` <= 256 KB `.log`/`.txt`, `productFilter?`, `versionFilter?`)
  - Stage 1 local processing only (`externalCallMade: false`, `rawDeleted: true`, `Buffer.fill(0)` in `finally`). Returns `analysis`: `{ filename, redactedText, extractedSignals, redactionCount, redactionBreakdown, suggestedQuery, rawDeleted, externalCallMade }`.
- **`POST /api/v1/logs/analyze`** (`{ filename, content, productFilter?, versionFilter? }`)
  - Stage 1 JSON text variant of local redaction & signal extraction (`externalCallMade: false`).
- **`POST /api/v1/logs/troubleshoot`** (`{ filename, approvedRedactedText, userQuestion?, productFilter?, versionFilter? }`)
  - Stage 2 approved RAG troubleshooting: defensively re-redacts edited text & optional `userQuestion`, enforces shared `DAILY_QUESTION_LIMIT`, runs prompt-injection guard & hybrid RAG, verifies `[S#]` citations, and returns `troubleshooting`: `{ filename, sanitizedLogUsed, status, answer, citations, citationsVerified, extractedSignals, additionalRedactionCount, rawDeleted, externalCallMade }`.

---

## 5. Administrator Endpoints (`admin` role required; returns `403` for regular users)

### Knowledge Base Ingestion & Review
- **`GET /api/v1/admin/documents`** — Lists all documents (`status?`, `product?`, `limit <= 100`).
- **`POST /api/v1/admin/documents`** — Registers document metadata (`contentHash` SHA-256) and queues an ingestion job (`202 Accepted`).
- **`POST /api/v1/admin/documents/upload`** (`multipart/form-data`: `file`, `product`, `version?`, `title?`, `sourceUrl?`, `forceReindex?`, `targetTokens?`, `overlapTokens?`) — Validates magic bytes, extracts PDF/HTML/Markdown, chunks section-aware, embeds via Gemini, stores in Supabase, scrubs upload buffer (`fill(0)`), and returns `201` (or `200` if unchanged hash skipped).
- **`POST /api/v1/admin/documents/import-url`** — SSRF-safe import from allow-listed HTTPS domains (`learn.microsoft.com`, `docs.citrix.com`, `datatracker.ietf.org`, `www.rfc-editor.org`, `kubernetes.io`) with manual redirect DNS checks & streaming byte limit (`201` or `200`).
- **`PATCH /api/v1/admin/documents/:id`** — Updates metadata (`title?`, `sourceUrl?`, `product?`, `version?`).
- **`DELETE /api/v1/admin/documents/:id`** — Deletes document and cascades its chunks & jobs.
- **`POST /api/v1/admin/documents/:id/reindex`** — Reindexes safely from Storage or `source_url` (or queues job when raw source is unavailable).
- **`GET /api/v1/admin/documents/:id/chunks`** — Paginated ordered chunk preview (`limit <= 200`, `offset >= 0`).
- **`GET /api/v1/admin/ingestion-jobs`** — Lists tracked jobs (`documentId?`, `status?`, `limit <= 100`).
- **`POST /api/v1/admin/ingestion-jobs/:id/resume`** — Resumes a partial/failed ingestion job from missing chunk embeddings.
- **`GET /api/v1/admin/coverage`** — Corpus totals by status, doc type, product/version, and 4-scenario coverage readiness.
- **`GET /api/v1/admin/feedback`** — Lists user feedback joined with assistant message excerpt, `mode`, `status`, `model`, and `citations_verified` (`rating?`, `limit <= 100`).

### Thesis Evaluation & CSV Export
- **`GET /api/v1/admin/evaluation/questions`** — Lists evaluation questions (`split?`, `category?`, capped at `500`).
- **`POST /api/v1/admin/evaluation/questions`** — Creates single evaluation question (`201`).
- **`POST /api/v1/admin/evaluation/questions/import`** — Bulk imports up to `100` deduplicated benchmark/tuning questions (`201`).
- **`GET /api/v1/admin/evaluation/runs`** — Lists evaluation runs (`limit <= 100`) enriched with aggregated `summary` (`humanScores` strictly separated from `aiJudgeScores`).
- **`GET /api/v1/admin/evaluation/runs/export-summary`** — Downloads cross-run comparison CSV (`text/csv`, formula-injection escaped).
- **`POST /api/v1/admin/evaluation/runs`** — Creates evaluation run (`keyword | semantic | hybrid | llm_only`, `202`).
- **`POST /api/v1/admin/evaluation/runs/:id/execute`** — Runs all split questions live, persists every outcome (including errors), computes Hit@k/MRR/citation support/refusal rate/median & p95 latency, and marks run complete (`200`).
- **`GET /api/v1/admin/evaluation/runs/:id/results`** — Returns run metadata, ordered results, human/AI scores, failure labels, and summary.
- **`PATCH /api/v1/admin/evaluation/results/:id`** — Updates failure label (`missing_source | irrelevant_retrieval | ambiguous_query | outdated_document | unsupported_inference | unclear_instructions | null`).
- **`POST /api/v1/admin/evaluation/results/:id/scores`** — Records authenticated human reviewer score (`correctness: 0..2`, `clarity: 0..2`, `notes?`, forced `is_ai_judge: false`).
- **`GET /api/v1/admin/evaluation/runs/:id/export`** — Exports per-question results & separate human/AI columns as `text/csv`.
