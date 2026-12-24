# Thesis Documentation & Defense Support (IIT Patna M.Tech.)

- **Project Title:** AI-Powered Assistant for On-Premises and Cloud Infrastructure Setup and Troubleshooting Using Retrieval-Augmented Generation (`InfraAssist`)
- **Candidate:** Upkar Chaudhary (`PA2503MTH416`)
- **Programme:** M.Tech. in Artificial Intelligence and Data Science, Indian Institute of Technology Patna
- **Supervisor:** Prashant Singh (Senior Solution Architect, HCL Technologies)
- **Session:** 2026–2027

---

## 1. Limitations and Future Work

### Known Limitations
1. **Curated Corpus Scope:** The starter corpus intentionally prioritizes 30 official documents (`434` chunks) across Windows Server, Azure, Citrix, Networking, and Virtualization (`eval/corpus_manifest.json`). Queries outside indexed topics (e.g., Cisco IOS XR, OpenShift `etcd`, VMware vSAN) trigger explicit `insufficient_evidence` refusals rather than relying on parametric memory.
2. **Advisory-Only Execution Boundary:** By design, InfraAssist never connects to managed servers, DNS resolvers, or Azure subscriptions directly. Administrators must still inspect target system state and execute commands manually.
3. **Synthetic Log Privacy Boundary & Regex Redaction:** Log troubleshooting supports UTF-8 `.log`/`.txt` snippets (`<= 256 KB`) with zero raw storage retention and regex-based redaction across 5 PII/secret classes (`passwords`, `keysAndTokens`, `emails`, `ips`, `hostnames`), which may over-redact non-sensitive dotted tokens resembling FQDNs or miss custom proprietary token formats without organization-specific patterns.
4. **Free-Tier Hosting Constraints:** Render Free tier spins down after 15 minutes idle (causing ~25–60s cold starts), Supabase Free Postgres pauses after 7 days of inactivity and provides no automatic snapshots, and default built-in Auth SMTP allows only 2 emails/hour.
5. **Ephemeral In-Memory Per-User Rate & Log-Quota Trackers:** Express rate limits (`express-rate-limit`) and `recordEphemeralQuotaUse` live in single-instance process memory. Horizontally scaling to multiple API instances would require shared Redis backing.
6. **Independent Human Scoring Pending:** Automated suites (`74` server + `34` Flutter unit/widget + `1` E2E + `7` live RLS/chat-turn checks) and live hosted benchmarks (`eval/review/current.json`: `30/30` completed, `0` terminal failures) pass, whereas blinded dual human `0–2` scoring (`eval/review/README.md`) remains pending manual completion.

### Future Work
1. **Live Production Benchmarking & Fine-Tuned Reranking:** Run full multi-reviewer scoring over the 30 held-out queries (`benchmark_30.json`) and evaluate lightweight cross-encoder reranking over top-k hybrid candidates without compromising response latency.
2. **Scheduled Freshness Audits & Version Lifecycle Tracking:** Automate periodic checks of `source_url` ETags/Last-Modified headers and `retrieved_at` age to trigger admin reindex jobs when vendor docs update.
3. **Custom Organization Pattern Packs & Multimodal Screenshots:** Allow admins to register tenant-specific regexes for proprietary secret redaction and attach read-only redacted terminal/diagnostic screenshot parsing via Gemini vision inputs.
4. **Redis-Backed Distributed Rate Limiting & Multi-Replica Deployment:** Externalize rate limiters and ephemeral log quotas cleanly for multi-worker API deployments.
5. **Human-Approved Read-Only Diagnostic Agents:** Explore read-only diagnostic integrations (e.g., approved MCP tools for non-mutating DNS/WinRM health checks) guarded by explicit per-command user approval.

---

## 2. Revised Technology Sections for M.Tech. Progress Report

*(Drop-in replacement text updating Upkar's Semester III Progress Report from the proposed Python/Streamlit/ChromaDB stack to the production-implemented Semester IV stack.)*

### Revised Section 5.3 — Document Extraction, Cleaning, and Section-Aware Chunking
Instead of a standalone Python/PyMuPDF script, document ingestion runs inside a strict TypeScript ingestion service (`server/src/ingestion/`). Uploaded PDF, HTML, and Markdown files are validated by file extension, MIME type, UTF-8 decoding, and OWASP binary magic signatures (`validation.ts`), while remote official URLs are restricted to an official domain allow-list (`learn.microsoft.com`, `docs.citrix.com`, `datatracker.ietf.org`, `www.rfc-editor.org`, `kubernetes.io`) with public DNS checks on every manual HTTP redirect hop and a streaming byte cap (`fetchOfficialDocFromUrl`). Extraction uses `unpdf` for multi-page PDFs (stripping repeated headers/footers), `cheerio` + `@mozilla/readability` + `linkedom` to remove navigation bars and footers from HTML pages, and `turndown` to normalize content into structured Markdown preserving fenced code blocks, tables, and admonitions. A section-aware chunker (`chunker.ts`) groups headings (`headingPath`) with their commands, prerequisites, and warnings so operational cautions are never separated from executable steps, deduplicating unchanged documents via SHA-256 `content_hash`.

### Revised Section 5.4 — Embedding and Vector Indexing (`pgvector` + Hybrid RRF)
Rather than ChromaDB + Sentence Transformers in local memory, InfraAssist stores chunks alongside source metadata in managed **PostgreSQL 17** on Supabase with **`pgvector`** (`vector(768)`) and **`pg_trgm`** extensions. Embeddings use Google's Gemini embedding interface (`EmbeddingProvider`, configured via environment variables for `gemini-embedding-2` at 768 dimensions with task-specific `RETRIEVAL_DOCUMENT` and `RETRIEVAL_QUERY` formatting and L2 normalization). To support semantic cosine lookup alongside literal technical matching, the `chunks` table maintains three indexes: an HNSW cosine index (`vector_cosine_ops`) on `embedding`, a GIN index on generated `tsvector` (`fts`), and a trigram GIN index (`gin_trgm_ops`) on `content`. A SQL function `public.hybrid_search` fuses semantic (`1.0`), full-text (`1.0`), and exact-code (`1.2`) rankings using Reciprocal Rank Fusion (`rrf_k = 50`) while filtering safely on document readiness (`status = 'ready'`) and optional product/version metadata.

### Revised Section 5.9 — Privacy-Enforced Log-Assisted Troubleshooting Extension
Instead of local Python scripts passing raw log lines directly to an LLM, InfraAssist implements a strict two-stage HTTP privacy pipeline (`server/src/logs/` and `/logs` UI). Uploaded `.log`/`.txt` files (`<= 256 KB`) are buffered purely in server RAM via `multer.memoryStorage()`, validated against binary magic signatures and UTF-8 errors, and zero-filled (`Buffer.fill(0)`) inside `finally` blocks so raw files never touch disk, Postgres, or object storage (`rawDeleted: true`). Stage 1 (`POST /api/v1/logs/upload` or `/logs/analyze`) executes purely locally (`externalCallMade: false`), redacting PEM blocks, Gemini/AWS/GitHub/Supabase/Bearer/JWT/SAS credentials, URI/key-value passwords, emails, IPv4/IPv6 addresses (while preserving `HH:MM:SS` timestamps and .NET exception class names), and internal hostnames while extracting structured timestamps, log levels, error codes, Event IDs, and redacted context lines. External retrieval and Gemini synthesis (`POST /api/v1/logs/troubleshoot`) execute only after explicit user inspection and approval of `approvedRedactedText`, followed by defensive re-redaction of edits and shared quota verification.

### Revised Section 6.2 — Production Development Environment (Replacing Proposal Table)

| Layer | Semester III Proposal | Implemented Semester IV Architecture | Engineering Rationale |
| :--- | :--- | :--- | :--- |
| **Client UI** | Streamlit (Python Web) | **Flutter 3.38** (Web SPA + Android Signed APK), Riverpod 3, `go_router`, `fl_chart`, `flutter_markdown_plus` | Delivers responsive cross-platform Web and native Android UI, incremental SSE streaming, deep links, accessibility scaling (`2.0x`), and thesis evaluation charts. |
| **Backend API** | Python scripts | **Node.js 24 LTS + Express 5 + TypeScript (strict)**, Zod `.strict()`, Pino, Helmet, `express-rate-limit` | Decouples database RLS/AI calls cleanly behind versioned `/api/v1` REST + SSE APIs with strong schema validation and security middleware. |
| **Document Parsing** | PyMuPDF | **`unpdf`**, **`cheerio`**, **`@mozilla/readability`**, **`linkedom`**, **`turndown`** | Supports HTML vendor portals, PDF manuals, and Markdown uniformly while stripping web navigation chrome and preserving tables/code fences. |
| **Auth, DB & Vector Store** | ChromaDB (local vector store) | **Supabase** (Auth, **PostgreSQL 17**, **`pgvector`** 768-dim HNSW, `GIN` FTS, `pg_trgm`, private Storage) | Replaces single-user file DB with ACID relational metadata, multi-tenant Row Level Security (RLS), and SQL hybrid RRF retrieval. |
| **AI Providers** | Sentence Transformers + local LLM / API | **Gemini API** (`gemini-embedding-2` @ 768 dims; `gemini-3.5-flash-lite` + `gemini-3.1-flash-lite` fallback) behind swappable interfaces | Separates embedding and generation behind TypeScript provider interfaces (`EmbeddingProvider`, `AnswerProvider`) with bounded `503` retry/failover and citation verification. |
| **Verification & CI/CD** | Git; optional Docker | **Vitest**, **Supertest**, **`flutter_test`**, **`integration_test`**, **Gitleaks**, **Render**, **Firebase Hosting**, GitHub Actions | Enforces 74 server + 34 Flutter unit/widget (+1 E2E) tests, OWASP API & 10-user concurrency checks, dependency/secret audits, and test-gated deployments. |

---

## 3. Dissertation Outline (M.Tech. Thesis Chapters)

1. **Chapter 1 — Introduction:** Motivation, hybrid cloud/on-prem troubleshooting challenges, objectives, advisory-only safety boundaries, 4 demonstration scenarios, and thesis contributions.
2. **Chapter 2 — Literature Review:** Transformers (Vaswani et al., 2017), Sentence Embeddings (Reimers & Gurevych, 2019), Dense Passage Retrieval (Karpukhin et al., 2020), RAG (Lewis et al., 2020), hybrid lexical/vector fusion (RRF), and hallucination/citation grounding gaps.
3. **Chapter 3 — System Architecture & Security Design:** Decoupled Flutter -> Express -> Supabase/Gemini architecture, PostgreSQL 17 multi-tenant RLS & least-privilege design, section-aware ingestion, query entity preservation, grounded 8-section generation with citation verification, OWASP API risk mitigation, and zero-retention log privacy pipeline.
4. **Chapter 4 — Implementation:** Detailed engineering walkthrough of Flutter Web/Android (`go_router`, Riverpod, Web `fetch_client` SSE, Admin/Evaluation/Log UIs), Express 5 API (`hybrid_search`, postprocessor, citation verifier, evaluation suite), and CI/CD delivery (`deploy.yml`, `render.yaml`, `firebase.json`).
5. **Chapter 5 — Evaluation Methodology & Experimental Setup:** Curated 30-doc corpus (`434` chunks), 12-query retrieval diagnostic, 10-question tuning split (`250/450/750` tokens), 30-question held-out benchmark (`setup`, `troubleshooting`, `error_message`, `unsupported`), evaluation metrics (Hit@k, MRR, claim-by-claim citation support, refusal rate, latency p50/p95), blinded dual human `0–2` protocol (`eval/review/`), and QA/security results (`74` server + `34` Flutter + `1` E2E + `7` live RLS/chat-turn checks).
6. **Chapter 6 — Results, Error Analysis & Discussion:** Comparative tables across `keyword`, `llm_only`, `semantic`, and `hybrid` (populated from live `npm run eval` CSV exports), 6-class failure taxonomy analysis, security & latency trade-offs, and key engineering lessons.
7. **Chapter 7 — Conclusion, Limitations & Future Work:** Objective-by-objective traceability, explicit system boundaries, and roadmap for autonomous freshness checks, custom redaction policies, and read-only diagnostic plugins.

---

## 4. Defense Presentation Outline (16 Slides, ~15–20 Minutes)

1. **Title & Academic Context** (IIT Patna M.Tech., candidate, supervisor, advisory scope)
2. **Problem Statement & Operational Motivation** (fragmented docs, outdated blogs, ungrounded chatbot risks)
3. **Project Objectives & Strict Scope Boundaries** (advisory-only, cited, stated uncertainty, zero remote mutations)
4. **Architecture Overview & Stack Evolution** (why Flutter + Express 5 + Supabase `pgvector` + Gemini replaced Python/Streamlit/ChromaDB)
5. **Document Ingestion & Section-Aware Chunking** (magic-byte/SSRF checks, Readability/Turndown, keeping prerequisites/warnings intact)
6. **Hybrid Retrieval (`hybrid_search` + RRF)** (entity preservation for `0x80090322` / `Event ID 1014`, HNSW + FTS GIN + `pg_trgm` RRF fusion, version warnings)
7. **Grounded Answer Generation & Citation Verifier** (prompt-injection fences, `MIN_EVIDENCE_SCORE` gate, 8-section response, `[S#]` stripping)
8. **Cross-Platform Client & Admin Experience** (Flutter Web + Android APK, SSE streaming, Admin document coverage, feedback review)
9. **Optional Extension: Privacy-First Log Analysis** (RAM buffer zeroing, regex secret redaction preserving timestamps/stacks, 2-stage human approval)
10. **Security & Isolation Posture** (12-table Postgres RLS, OWASP API Top 10 fixes, Gitleaks, 0-vuln dependencies, 10-concurrent-user test)
11. **Evaluation Design & Anti-Leakage Discipline** (held-out 30-question split vs. 10 tuning questions, human `0–2` vs. AI isolation)
12. **Comparative Retrieval & System Results** *(insert live `npm run eval` bar charts + CSV table after `.env` run)*
13. **Error Taxonomy & Refusal Behavior** (how `unsupported` queries fail closed safely; 6 failure categories)
14. **Live System Demonstration Walkthrough** *(fallback recording ready)*
15. **Limitations & Free-Tier Deployment Reality** (cold starts, DB pausing, SMTP limits, manual backups)
16. **Conclusion, Future Work & Q&A**

---

## 5. End-to-End Live / Recorded Demo Script (~7 Minutes)

1. **0:00–0:45 — Login & Role Isolation:** Open the live Firebase Web URL (and mirror Android phone screen side-by-side). Sign in cleanly, highlight daily quota pill (`remainingToday`), and note `Sources (Admin)` / `Evaluation` visibility for admin accounts only.
2. **0:45–2:30 — Core Demo Scenarios 1 & 2 (DNS Event ID 1014 + Unreachable WinRM Endpoint `0x80090322`):** Select product filter (`Windows Server` `2022`), run *"DNS Client Events Event ID 1014 timeout"*, watch incremental SSE streaming, copy PowerShell command (`Resolve-DnsName`), and click `[S1]` source card showing document version, retrieval timestamp, and official Microsoft URL. Submit thumbs-up feedback.
3. **2:30–3:45 — Scenarios 3 & 4 (Certificate Warning + Citrix VDA 2402 LTSR Registration `1022`):** Query *"Citrix VDA fails to register Event ID 1022 ListOfDDCs"*; highlight version metadata, prerequisites, `Cautions` engineer-review callout, and clickable Citrix documentation citation.
4. **3:45–4:30 — Safety Refusal vs. `llm_only` Comparison:** Ask an out-of-scope Cisco IOS XR question (`EQ-26`). Observe `Insufficient evidence` refusal in `Grounded RAG` mode (`0` invented commands), then explain why admin-only `llm_only` mode serves purely as a thesis comparison baseline.
5. **4:30–5:45 — Privacy-First Log Troubleshooting (`/logs`):** Load the synthetic WinRM/DNS log preset containing synthetic credentials/IPs/tokens -> tap **Redact and preview** -> point out **`0 external AI calls made`**, **`Raw upload deleted`**, `[REDACTED_*]` placeholders, and extracted `0x80090322` / `Event ID 1014` chips -> tap **Approve & Troubleshoot with RAG** to generate cited troubleshooting checks.
6. **5:45–7:00 — Admin Knowledge Base & Evaluation Dashboard (`/admin`, `/evaluation`):** Show document status filters, scenario coverage matrix, chunk preview modal, `fl_chart` quality/latency charts, separated human `0–2` scoring workflow, and formula-safe CSV export.

---

## 6. 30 Viva Questions & Answers Based on the Actual Codebase

### Architecture & System Design
1. **Q: Why does Flutter talk directly to Supabase for Auth, while all data and AI traffic passes through Express 5?**  
   **A:** Supabase Auth (`supabase_flutter` in `app/lib/features/auth/auth_repository.dart`) handles password hashing, session refresh tokens, and recovery deep links natively without writing custom crypto. Routing all `/api/v1/*` data and RAG calls through Express (`server/src/app.ts`) keeps `GEMINI_API_KEY`, rate limits, daily quotas, prompt injection checks, log redaction, and citation verification server-side where clients cannot bypass them.

2. **Q: Why was Node.js/Express 5 + TypeScript chosen over the Semester III Python + Streamlit proposal?**  
   **A:** Express 5 strict TypeScript shares structured Zod schemas (`server/src/schemas/api.ts`), generates native SSE streaming cleanly, integrates cleanly with `@supabase/supabase-js` and `@google/genai`, and pairs with Flutter Web/Android for genuine mobile + responsive desktop delivery instead of Python script coupling (`ADR-001`).

3. **Q: How are embedding and LLM providers decoupled from core RAG orchestration?**  
   **A:** Both models sit behind minimal interfaces: `EmbeddingProvider` (`server/src/rag/embeddings.ts`) and `AnswerProvider` (`server/src/rag/llm.ts`), implemented by `GeminiEmbeddingProvider` and `GeminiAnswerProvider` and model-configured via `GEMINI_EMBED_MODEL` and `GEMINI_CHAT_MODEL` env vars (`server/src/config/env.ts`). Tests and evaluations can swap providers cleanly via dependency injection in `createApp()`.

4. **Q: How does Flutter achieve incremental SSE streaming on both Chrome (Web) and Android?**  
   **A:** Standard `dart:io` HTTP streaming fails on browsers. `app/lib/core/network/web_fetch_adapter*.dart` uses conditional Dart imports: Web configures `Dio` with `WebFetchHttpClientAdapter` (`fetch_client` over Browser `ReadableStream`), while Android/IO streams byte chunks natively, both parsed by `SseStreamParser` (`app/lib/core/network/sse_parser.dart`).

5. **Q: Why does InfraAssist fail fast at startup when any environment variable is missing?**  
   **A:** `loadEnv()` / `parseEnv()` (`server/src/config/env.ts`) and `AppConfig.requireFromEnvironment()` (`app/lib/core/config/app_config.dart`) validate all required URLs, keys, dimensions (`EMBED_DIM`), limits (`MIN_EVIDENCE_SCORE`, `MAX_UPLOAD_MB`), and origins upfront so misconfigured deployments crash immediately on boot instead of failing silently on user traffic.

### Database, PostgreSQL & Security (RLS)
6. **Q: How does InfraAssist guarantee User B can never read or modify User A's conversations or feedback?**  
   **A:** User endpoints never use `SUPABASE_SECRET_KEY`. Middleware (`createRequireAuth` in `server/src/middleware/auth.ts`) extracts the user's JWT, validates it via `auth.getUser(token)`, and builds a per-request **user-scoped Supabase client** (`req.auth.userClient`) carrying that JWT. PostgreSQL Row Level Security (`supabase/migrations/20261213151344_rls_grants_and_storage.sql`) enforces `user_id = (select auth.uid())` across `conversations`, `messages`, `message_citations`, and `feedback`.

7. **Q: How do you prevent privilege escalation where a user tries to promote themselves to `admin` via signup metadata or profile updates?**  
   **A:** Three defenses stack cleanly: (1) Postgres `GRANT UPDATE (name) ON public.profiles TO authenticated` withholds column grant on `role`; (2) `profiles` trigger `private.prevent_role_self_promotion()` blocks role changes; and (3) `createRequireAuth` queries `profiles.role` directly, ignoring client JWT `user_metadata` (verified in `server/tests/rls.integration.test.ts`).

8. **Q: Why is `private.is_admin()` defined in a separate `private` schema with `security definer` and `set search_path = ''`?**  
   **A:** Placing it in an unexposed `private` schema prevents anonymous PostgREST RPC exposure, `security definer` lets RLS policies on `documents`/`chunks` check `public.profiles` cleanly, `set search_path = ''` prevents search-path hijacking, and wrapping calls as `(select private.is_admin())` enables per-statement Postgres plan caching (`ADR-002`).

9. **Q: Why do standard users only see `ready` documents and chunks, whereas admins see `pending`, `processing`, and `failed` rows?**  
   **A:** `documents_select_ready_or_admin` and `chunks_select_ready_doc_or_admin` check `(status = 'ready' or (select private.is_admin()))`. Partial or broken ingestion drafts never leak into user retrieval before indexing succeeds.

10. **Q: How do the database migrations prevent `hybrid_search` from degrading at scale?**  
    **A:** Migration `20261213145439_extensions_and_core_tables.sql` creates an HNSW cosine index (`vector_cosine_ops`) on `chunks.embedding vector(768)`, a GIN index on generated `tsvector` `fts`, and a GIN trigram index (`gin_trgm_ops`) on `chunks.content`, bounded cleanly inside `hybrid_search` by `candidate_count` and `match_count`.

### Ingestion & Chunking
11. **Q: How does `chunkMarkdown` (`server/src/ingestion/chunker.ts`) ensure commands are never split from prerequisites or warnings?**  
    **A:** `splitMarkdownSections` parses Markdown into typed structural blocks (`code`, `table`, `admonition`, `text`) using `ADMONITION_PREFIX_RE` (`Warning:`, `Caution:`, `Prerequisite:`, blockquotes) and maintains hierarchical `headingPath` context, keeping adjacent admonition/prerequisite blocks coupled with following commands within token limits.

12. **Q: How does bulk/re-running ingestion prevent duplicate documents or chunks?**  
    **A:** Each normalized document computes a SHA-256 `content_hash`. Unchanged hashes are skipped (`action: 'skipped'`). Reindexing an existing `ready` document embeds all new chunks in memory first, upserts cleanly on unique `(document_id, position)`, and trims leftover trailing positions (`delete().gte('position', chunks.length)`), avoiding partial downtime (`server/src/ingestion/pipeline.ts`).

13. **Q: How can failed or rate-limited ingestion jobs resume without re-embedding already finished chunks?**  
    **A:** `stageChunksForResumableIngest` inserts staged chunk rows first, retains embeddings for any unchanged `(position, content)` pairs whose `embedding` is non-null, and `resumeJob(jobId)` resumes only `toEmbed` chunks missing vectors.

14. **Q: What defenses stop SSRF and malicious uploads during admin ingestion?**  
    **A:** File uploads check `.pdf`/`.html`/`.md` extensions, MIME allow-list, size limits (`MAX_UPLOAD_MB`), fatal UTF-8 decoding, and reject PE/ELF/ZIP/PNG/JPEG/GZIP magic signatures (`server/src/ingestion/validation.ts`). URL imports enforce an official HTTPS domain allow-list, manual redirects (`maxRedirects = 3`), public IP DNS checks (`assertPublicDnsResolution`) on every hop, and streaming chunk byte limits (`response.body.getReader()`) in `server/src/ingestion/extractors.ts`.

### Hybrid Retrieval & Grounded Answers
15. **Q: Why does InfraAssist use Reciprocal Rank Fusion (RRF) instead of raw cosine + BM25 linear addition?**  
    **A:** Cosine similarities, `ts_rank_cd`, and trigram scores live on incompatible numeric scales. RRF (`weight / (rrf_k + rank)` with `rrf_k = 50` in `20261213151347_hybrid_search.sql`) combines rankings scale-independently while letting exact error codes (`exact_weight = 1.2`) boost literal technical matches (`0x80090322`, `1014`, `1022`).

16. **Q: How does `analyzeQuery` (`server/src/rag/queryAnalyzer.ts`) protect exact technical identifiers?**  
    **A:** Instead of aggressively stemming or rewriting queries through an LLM, `analyzeQuery` extracts hex/Windows error codes (`0x...`), Event IDs, TCP/UDP ports, host roles, and product/version hints directly into `exactTerms` passed untouched to SQL `hybrid_search`.

17. **Q: How does `postprocess.ts` avoid stuffing 5 identical paragraphs from one document into the LLM context?**  
    **A:** `deduplicateChunks` computes 3-shingle Jaccard similarity (`similarityThreshold = 0.78`), caps per-document representation (`maxPerDocument = 3`), respects a strict token budget (`maxContextTokens`), and attaches `versionWarnings` (`version_mismatch`, `conflicting_versions`, `outdated_document`).

18. **Q: What happens when a user asks an unsupported question (e.g., Cisco IOS XR BGP)?**  
    **A:** `GroundedChatResponder` checks `retrieval.chunks.length === 0 || retrieval.evidenceScore < env.MIN_EVIDENCE_SCORE` (`server/src/services/groundedChat.ts`). Below threshold (`0.35` default), it bypasses the Gemini chat call completely and streams a deterministic `insufficient_evidence` message recommending manual escalation.

19. **Q: How does InfraAssist defend against prompt injection hidden inside questions, logs, or ingested pages?**  
    **A:** `detectPromptInjection` (`server/src/rag/prompts.ts`) blocks pure hijack/exfiltration attempts pre-generation; `buildGroundedUserPrompt` wraps retrieved chunks (`<retrieved_sources>`) and user queries (`<untrusted_user_question>`) in XML data tags paired with explicit system instructions treating them strictly as untrusted data; and `verifyCitationsAndAnswer` strips prompt-leak markers, unretrieved `[S#]` citations, and invented external URLs post-stream.

20. **Q: Why is `verifyCitationsAndAnswer` (`server/src/rag/citationVerifier.ts`) run post-stream?**  
    **A:** Even with strict prompting, an LLM can emit a non-existent `[S9]` tag or hallucinate a URL token-by-token during streaming. Checking the full assembled text post-stream strips invalid `[S#]` references and non-retrieved URLs cleanly, sets `citations_verified`, emits corrected content/citations in the `citations`/`done` SSE events, and persists only verified citations into `message_citations`.

### Thesis Evaluation & Log Privacy
21. **Q: How do you avoid tuning bias/overfitting on the 30 benchmark questions?**  
    **A:** Hyperparameter experiments comparing `semantic` vs. `hybrid` and `250`, `450`, `750`-token chunks execute solely against the disjoint 10-question `tuning` split (`eval/questions/tuning_questions.json`) via an in-memory isolated retriever (`createIsolatedChunkRetriever` in `server/src/evaluation/suite.ts`), never touching production Postgres chunks or tuning on `benchmark_30.json`.

22. **Q: How does `evaluateClaimCitationSupport` measure citation support deterministically?**  
    **A:** It splits prose sentences (skipping headers, `## Sources`, and fenced code blocks), flags claims missing valid `[S#]` tags as unsupported, and verifies non-stopword lexical overlap between each claim and the cited source chunk's content (`server/src/evaluation/metrics.ts`).

23. **Q: How does InfraAssist prevent AI-judged scores from contaminating human evaluation results?**  
    **A:** `eval_scores` stores `is_ai_judge boolean` alongside `unique (result_id, reviewer_id, is_ai_judge)`. The server (`POST /admin/evaluation/results/:id/scores`) hardcodes `is_ai_judge: false`, `summarizeEvalRun` returns distinct `humanScores` and `aiJudgeScores` objects, and CSV exports (`server/src/evaluation/export.ts`) separate `human_*` and `ai_judge_*` columns while prefix-escaping spreadsheet formula characters (`=`, `+`, `-`, `@`).

24. **Q: How do tests prove secrets in logs never leave the server?**  
    **A:** `server/tests/logs.test.ts` uploads/analyzes synthetic logs containing 16 seeded secret classes (`SEEDED_SECRETS`: PEM headers, Gemini/AWS/GitHub/Supabase/Bearer/JWT/SAS keys, emails, IPv4/IPv6, FQDNs, Windows hostnames) plus 4 extra secrets injected in Step-2 edits. Spy `EmbeddingProvider`, `RetrieverLike`, and `AnswerProvider` assert `0` calls during Stage 1, buffer scrubbing (`every(b => b === 0)`), and zero matching secret substrings in outbound traffic during Stage 2.

25. **Q: Why does log redaction keep `10:14:05` timestamps and `System.Net.Sockets.SocketException` intact while still redacting IPs and FQDNs?**  
    **A:** `server/src/logs/redactor.ts` applies targeted IPv4/IPv6 boundary checks (preventing colon-separated `HH:MM:SS` times from matching IPv6) and distinguishes FQDN hostnames from known .NET/runtime namespace chains (`System.*`, `Microsoft.*`), preserving diagnostic context while stripping host identifiers.

### OWASP Security, Quality & Deployment
26. **Q: What quota bypass existed before Phase 11, and how was it fixed without storing raw logs?**  
    **A:** `quota.ts` counted only DB rows in `messages` (`role = 'user'`). Because `/logs/troubleshoot` intentionally deletes raw logs without inserting `messages`, callers could bypass `DAILY_QUESTION_LIMIT`. Adding a bounded per-UTC-day in-memory counter (`recordEphemeralQuotaUse`) shared cleanly across `/chat`, `/logs/troubleshoot`, and `/me` closes the bypass with zero log persistence (`ADR-018`).

27. **Q: How did you resolve all 4 `npm audit` moderate advisories without breaking HTML ingestion?**  
    **A:** `npm audit fix --force` proposed downgrading `cheerio` from `1.2.0` to breaking `0.22.0` due to `css-what 2.0.0 - 8.0.0`. Adding `"overrides": { "css-what": "^8.1.0" }` in `server/package.json` matched the identical exported API already used by `linkedom`, dropped `npm audit` to `0 vulnerabilities`, and kept all 8 ingestion tests passing.

28. **Q: How did you test behavior under multi-user concurrency without exceeding free-tier quotas?**  
    **A:** `server/tests/concurrency.test.ts` runs 10 simultaneous authenticated users (`Promise.all`) hitting `/me`, SSE `/chat`, `/logs/analyze`, and `/conversations`, verifying zero cross-tenant leakage, per-user rate limit isolation (one throttled `429 RATE_LIMITED` user does not block the other 9 users), and shared daily quota boundaries.

29. **Q: Why set `autoDeploy: false` in `render.yaml` and wire `deploy.yml` through `workflow_call`?**  
    **A:** Setting `autoDeploy: false` prevents Render from deploying unverified pushes directly. `.github/workflows/deploy.yml` requires `verify` (calling `.github/workflows/ci.yml`: `gitleaks`, ESLint, `tsc`, 74 server tests, `npm audit`, secret scan, Flutter analyze + 34 unit/widget + 1 E2E test + Web build) to pass before touching Supabase (migrations + `delete-account` Edge Function), Render, Firebase Hosting, or Android release artifacts.

30. **Q: How does Android release signing protect the keystore, and what operational risks exist on free-tier hosting?**  
    **A:** `app/android/app/build.gradle.kts` loads `android/key.properties` (gitignored) or `INFRAASSIST_KEYSTORE_*` CI vars and fails `assembleRelease` explicitly if missing rather than signing releases with debug keys. Free-tier operational risks documented in [deployment.md](deployment.md) include 15-minute Render idle cold starts (~25–60s), 7-day Supabase DB pausing, 2 auth emails/hour default SMTP caps, and manual `supabase db dump` backup requirements.
