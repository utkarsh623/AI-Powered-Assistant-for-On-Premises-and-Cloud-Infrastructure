# InfraAssist Architecture Reference

InfraAssist separates client authentication, REST/SSE orchestration, database isolation, vector/lexical retrieval, grounded answer generation, privacy-first log redaction, and reproducible thesis evaluation into modular layers.

---

## 1. End-to-End System Architecture

```mermaid
flowchart TD
  subgraph Clients["Client Layer (Flutter 3.38)"]
    WebApp["Flutter Web SPA (Firebase Hosting)"]
    AndroidApp["Flutter Android App (Signed Release APK)"]
  end

  subgraph AuthLayer["Identity Layer"]
    SupaAuth["Supabase Auth (Email, Password Recovery, JWT)"]
  end

  subgraph APIServer["Backend API (Node.js 24 LTS + Express 5 + TypeScript)"]
    Middleware["Helmet, CORS, Pino Redaction, Request ID, JWT Auth, Rate Limiter, Shared Quota"]
    Ingestion["Ingestion Pipeline (unpdf, LinkeDOM, Readability, Turndown, Section Chunker)"]
    Retriever["Hybrid Retriever (Query Analyzer, RRF Postprocessor, Version Checks)"]
    Grounded["Grounded Chat Responder (System Prompt, Guards, SSE Stream, Citation Verifier)"]
    LogSanitizer["Log Analyzer (Memory Buffer Scrub, Secret Redactor, Signal Extractor)"]
    EvalRunner["Evaluation Engine (Metrics, Isolated Corpus Tuning, Formula-Safe CSV Export)"]
  end

  subgraph DataLayer["Data & Vector Store (Supabase Managed)"]
    Postgres["PostgreSQL 17 + RLS + pgvector (768-dim HNSW) + FTS (GIN) + pg_trgm"]
    Storage["Private Storage Bucket (knowledge-docs)"]
  end

  subgraph AIModels["Swappable AI Interfaces (Gemini API)"]
    EmbedModel["EmbeddingProvider (gemini-embedding-2, 768 dims normalized)"]
    ChatModel["AnswerProvider (gemini-3.8-flash)"]
  end

  WebApp -->|"Auth Only"| SupaAuth
  AndroidApp -->|"Auth & Deep Link"| SupaAuth
  WebApp -->|"HTTPS REST + Fetch ReadableStream SSE + Bearer JWT"| Middleware
  AndroidApp -->|"HTTPS REST + IO Stream SSE + Bearer JWT"| Middleware

  Middleware --> Ingestion
  Middleware --> Retriever
  Middleware --> Grounded
  Middleware --> LogSanitizer
  Middleware --> EvalRunner

  Ingestion -->|"Service Role Admin Write"| Postgres
  Ingestion -->|"Raw Docs"| Storage
  Ingestion --> EmbedModel

  Retriever -->|"User-Scoped RLS hybrid_search RPC"| Postgres
  Retriever --> EmbedModel

  Grounded --> Retriever
  Grounded --> ChatModel
  Grounded -->|"Verified Messages & Citations (RLS)"| Postgres

  LogSanitizer -->|"Stage 2 Only After Approval"| Grounded
  EvalRunner -->|"Admin Benchmark & Scores"| Postgres
  EvalRunner --> ChatModel
  EvalRunner --> EmbedModel
```

---

## 2. Database Entity-Relationship Diagram (PostgreSQL 17 + `pgvector`)

All twelve public tables enable PostgreSQL Row Level Security (`ENABLE ROW LEVEL SECURITY`), enforce explicit least-privilege `GRANT`s, and isolate admin checks inside `private.is_admin()`.

```mermaid
erDiagram
  profiles {
    uuid id PK
    text name
    text role
    timestamptz created_at
    timestamptz updated_at
  }

  documents {
    uuid id PK
    text title
    text source_url
    text product
    text version
    text doc_type
    timestamptz retrieved_at
    text content_hash UK
    text storage_path
    text status
    uuid created_by FK
  }

  chunks {
    uuid id PK
    uuid document_id FK
    integer position
    text heading_path
    text content
    integer token_count
    vector_768 embedding
    tsvector fts
  }

  ingestion_jobs {
    uuid id PK
    uuid document_id FK
    text status
    text stage
    integer processed_chunks
    integer total_chunks
    text error_message
    uuid started_by FK
  }

  conversations {
    uuid id PK
    uuid user_id FK
    text title
    text product_filter
    text version_filter
    timestamptz updated_at
  }

  messages {
    uuid id PK
    uuid conversation_id FK
    text role
    text mode
    text status
    text content
    integer latency_ms
    text model
    boolean citations_verified
  }

  message_citations {
    uuid id PK
    uuid message_id FK
    uuid chunk_id FK
    text citation_label
    integer rank
    double_precision score
  }

  feedback {
    uuid id PK
    uuid message_id FK
    uuid user_id FK
    smallint rating
    text comment
  }

  eval_questions {
    uuid id PK
    text category
    text product
    text version
    text symptom
    text question_text
    text expected_checks
    text expected_source
    boolean is_unsupported
    text split
    uuid created_by FK
  }

  eval_runs {
    uuid id PK
    text name
    text mode
    text chat_model
    text embed_model
    jsonb settings_json
    text status
    uuid created_by FK
  }

  eval_results {
    uuid id PK
    uuid run_id FK
    uuid question_id FK
    text answer
    text status
    uuid[] retrieved_chunk_ids
    integer latency_ms
    boolean hit_at_k
    double_precision mrr
    double_precision citation_support_rate
    boolean refusal_correct
    text failure_label
  }

  eval_scores {
    uuid id PK
    uuid result_id FK
    uuid reviewer_id FK
    smallint correctness
    smallint clarity
    text notes
    boolean is_ai_judge
  }

  profiles ||--o{ documents : "creates"
  profiles ||--o{ ingestion_jobs : "starts"
  profiles ||--o{ conversations : "owns"
  profiles ||--o{ feedback : "submits"
  profiles ||--o{ eval_questions : "authors"
  profiles ||--o{ eval_runs : "runs"
  profiles ||--o{ eval_scores : "scores"
  documents ||--o{ chunks : "contains"
  documents ||--o{ ingestion_jobs : "tracked_by"
  conversations ||--o{ messages : "contains"
  messages ||--o{ message_citations : "cites"
  chunks ||--o{ message_citations : "referenced_in"
  messages ||--o{ feedback : "rated_by"
  eval_runs ||--o{ eval_results : "produces"
  eval_questions ||--o{ eval_results : "evaluated_in"
  eval_results ||--o{ eval_scores : "scored_by"
```

---

## 3. Runtime Sequence Diagrams

### 3.1 Grounded Question-Answering SSE Flow (`POST /api/v1/chat`)

```mermaid
sequenceDiagram
  actor User
  participant App as Flutter App
  participant API as Express 5 API
  participant DB as Supabase Postgres (User RLS)
  participant Embed as Gemini Embedding
  participant LLM as Gemini 3.8 Flash

  User->>App: Submit question + filters
  App->>API: POST /api/v1/chat (Bearer JWT)
  API->>DB: auth.getUser(JWT) & profiles lookup
  API->>API: Check rate limit + shared daily quota
  API->>API: detectPromptInjection() & assessQueryClarity()
  alt Pure injection or vague query
    API-->>App: SSE meta -> citations -> done (deterministic refusal / clarification)
  else Valid troubleshooting or setup query
    API->>API: Extract product, version, error codes & ports (analyzeQuery)
    API->>Embed: embedOne(normalizedQuery, task='query', 768 dims)
    API->>DB: RPC hybrid_search(semantic + FTS GIN + trigram exact via RRF)
    API->>API: Deduplicate, enforce token budget & check MIN_EVIDENCE_SCORE
    alt Evidence below threshold
      API-->>App: SSE deterministic insufficient_evidence refusal
    else Sufficient grounded chunks [S1..Sk]
      API->>LLM: Stream prompt with untrusted-input XML delimiters
      loop Incremental chunks
        LLM-->>API: Text delta
        API-->>App: SSE token delta
      end
      API->>API: verifyCitationsAndAnswer() strips invalid [S#] & unverified URLs
      API->>DB: Persist assistant message + message_citations (RLS)
      API-->>App: SSE citations + done
    end
  end
```

### 3.2 Two-Stage Privacy-Preserving Log Analysis (`POST /api/v1/logs/*`)

```mermaid
sequenceDiagram
  actor Admin as Operator / Admin
  participant App as Flutter /logs Screen
  participant API as Express Logs Service
  participant RAM as Local Memory Redactor
  participant RAG as Grounded RAG Pipeline

  Admin->>App: Select synthetic .log/.txt file (<= 256 KB) or paste text
  App->>API: POST /api/v1/logs/upload or /logs/analyze
  API->>RAM: Validate UTF-8 / binary magic & redact secrets, emails, IPs, hosts
  API->>RAM: Buffer.fill(0) in finally block (zero raw disk/DB write)
  API-->>App: Return redactedText, signals, counts (externalCallMade: false)
  Admin->>App: Inspect/edit redacted preview & click Approve & Troubleshoot
  App->>API: POST /api/v1/logs/troubleshoot (approvedRedactedText)
  API->>RAM: Defensively re-redact user edits & userQuestion + check quota
  API->>RAG: Retrieve official docs via extracted error codes & generate cited checks
  RAG-->>App: Grounded answer + verified [S#] source cards
```

---

## 4. Production Deployment Topology

```mermaid
flowchart LR
  Browser["User Browser (Chrome / Desktop / Mobile Web)"] -->|"HTTPS GET"| FB["Firebase Hosting (app/build/web SPA + /** -> /index.html)"]
  Phone["Android Phone (Signed Release APK)"] -->|"Auth & io.infraassist.app://"| SupaAuth["Supabase Auth"]
  Browser -->|"Auth Only (JWT)"| SupaAuth
  Browser -->|"HTTPS REST / SSE (CORS Allow-List)"| Render["Render Free Web Service (Node 24 + Express 5 on 0.0.0.0:PORT)"]
  Phone -->|"HTTPS REST / SSE (Bearer JWT)"| Render
  Render -->|"RLS Queries + Service Ingestion"| SupaDB["Supabase PostgreSQL 17 + pgvector + Storage"]
  Render -->|"HTTPS API"| Gemini["Google Gemini API (Embeddings + Flash Chat)"]
  GitHub["GitHub Actions (ci.yml verify -> deploy.yml)"] -->|"gitleaks + 57 Server + 22 Flutter Tests"| Render
  GitHub -->|"Test-Gated Deploy"| FB
  GitHub -->|"supabase db push --remote"| SupaDB
```

---

## 5. Implemented Subsystem Details

- **Authentication & Role Separation:** Flutter communicates with Supabase directly *only* for authentication (sign up, login, logout, password recovery redirects on Web and Android custom URI scheme `io.infraassist.app://reset-password`). All application queries and AI workflows route through Express 5 under `/api/v1`.
- **Database Schema & RLS Security:** Core 12-table schema, `pgvector` HNSW cosine index, FTS GIN index, trigram exact-code index, `hybrid_search` Reciprocal Rank Fusion function, private `knowledge-docs` Storage bucket, and least-privilege RLS policies (`private.is_admin()`). See [decisions.md](decisions.md) (`ADR-002`, `ADR-004`).
- **Express 5 API & Ingestion:** Fail-fast Zod `.strict()` schema validation, Helmet headers, strict CORS allow-lists, per-user rate limits, shared `chat + logs` UTC-day quota enforcement, Pino credential redaction, bounded remote URL SSRF checks (manual redirects + public DNS checks on every hop + streaming byte cap), HTML DOM cleaning (`LinkeDOM` + `Readability` + `Turndown`), PDF extraction (`unpdf`), and section-aware chunking with resumable tracked jobs (`ADR-006`, `ADR-017`, `ADR-018`).
- **Evaluation & Quality Gates:** Automated 30-question test split + 10-question tuning split evaluation runner (`server/src/evaluation/`), isolated chunk-size corpus testing, separated human `0–2` vs. AI-judge scores, formula-safe CSV export, OWASP API Top 10 regression suite, 10-concurrent-user free-tier verification, Git-history secret scanner, and CI-gated deployment (`deploy.yml` requiring passing `ci.yml`).
