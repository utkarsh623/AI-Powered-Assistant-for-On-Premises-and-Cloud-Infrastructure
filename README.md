# InfraAssist

**AI-Powered Assistant for On-Premises and Cloud Infrastructure Setup and Troubleshooting Using Retrieval-Augmented Generation**

> **Academic Context:** M.Tech. (Artificial Intelligence and Data Science) Thesis Project, IIT Patna  
> **Candidate:** Upkar Chaudhary (`PA2503MTH416`)  
> **Supervisor:** Prashant Singh (Senior Solution Architect, HCL Technologies)  
> **Session:** 2026–2027  
> **Live Web App:** `https://infraassist-5fa92.web.app`  
> **Live API:** `https://infraassist-api.onrender.com` (`/api/v1/health`)

InfraAssist helps IT administrators, cloud operators, application support engineers, and new technical users answer plain-language setup and troubleshooting questions across **Windows Server, Azure, Citrix, Networking, and Virtualization**. Every answer is grounded strictly in approved documentation indexed in PostgreSQL/`pgvector`, streams step-by-step checks with verified `[S#]` inline citations and clickable source cards, marks disruptive steps for engineer review, and refuses cleanly when retrieved evidence falls below threshold.

InfraAssist is strictly **advisory** — it never executes infrastructure commands, alters target systems, or fabricates unsupported procedures.

---

## Interface Previews

> *UI screenshots below were rasterized directly from the compiled Flutter widget tree (`app/test/screenshot_capture_test.dart`) using deterministic offline fixtures. The Evaluation chart preview displays sample placeholder run series (`Sample UI Preview`); real thesis evaluation metrics populate exclusively after executing `cd server; npm run eval` against a live knowledge base.*

### Sign-In & Guarded Auth
![InfraAssist Sign-In Screen](docs/screenshots/01-login.png)

### Grounded Chat Streaming, Copyable Commands & Citations
![InfraAssist Grounded Chat Screen](docs/screenshots/02-chat-cited-answer.png)

### Admin Knowledge Base Management (`Sources (Admin)`)
![InfraAssist Admin Knowledge Sources](docs/screenshots/03-admin-knowledge-base.png)

### Thesis Evaluation Dashboard (`fl_chart` Multi-Run Comparison)
![InfraAssist Evaluation Dashboard UI Preview](docs/screenshots/04-evaluation-dashboard.png)

### Synthetic Log Two-Stage Redaction & Approval Workflow (`/logs`)
![InfraAssist Log Redaction and Approval Screen](docs/screenshots/05-log-redaction-approval.png)

---

## Key Capabilities

1. **Hybrid Retrieval (`hybrid_search` + RRF):** Preserves error codes (`0x80090322`, `0xA8B`), Event IDs (`1014`, `1022`), ports, and host roles without rewriting them away; combines 768-dimensional `gemini-embedding-2` cosine similarity (`HNSW`), PostgreSQL full-text search (`GIN`), and exact trigram matching (`pg_trgm`) via Reciprocal Rank Fusion, followed by near-duplicate pruning and stale/conflicting version warnings.
2. **Grounded Streaming & Citation Verification:** Streams structured 8-section Markdown answers (`Summary`, `Possible causes`, `Prerequisites`, `Checks in order`, `Verification`, `Cautions`, `When to escalate`, `Sources`), isolates observed facts from suspected causes, strips hallucinated `[S#]` citations or invented URLs post-stream, and supports admin-only `llm_only` baseline comparisons.
3. **Section-Aware Ingestion Pipeline:** Validates `.pdf`, `.html`, and `.md` uploads by extension, MIME, UTF-8 decoding, and binary magic bytes (plus SSRF-hardened allow-listed HTTPS URL imports with streaming byte-cap enforcement); keeps commands bound to prerequisites/warnings and deduplicates unchanged documents via SHA-256 content hashes.
4. **Privacy-First Synthetic Log Troubleshooting:** Redacts passwords, PEM keys, Gemini/AWS/GitHub/Bearer/JWT/SAS keys, emails, IPv4/IPv6 addresses, and hostnames *locally in server RAM*, scrubs raw upload buffers to zero immediately (`rawDeleted: true`), and requires explicit user review and approval (`approvedRedactedText`) before any retrieval or Gemini call.
5. **Reproducible Thesis Evaluation:** 30 held-out test questions (`10 setup`, `10 troubleshooting`, `5 error_message`, `5 unsupported`) + 10 non-overlapping tuning questions measuring Hit@k, MRR, claim-level citation support, refusal accuracy, median/p95 latency, separated `0–2` human reviewer scores vs. AI-judge scores, 6-class failure labels, and formula-safe CSV export.
6. **Security & Isolation:** User-scoped Supabase JWT verification & PostgreSQL RLS across all 12 tables + private storage bucket (`knowledge-docs`), Helmet headers, strict CORS allow-list, Zod `.strict()` schema validation, per-user rate limiting, unified `chat + logs` daily quotas, and full Git-history secret scanning.

---

## Architecture at a Glance

```text
Flutter (Web / Android) ──Supabase Auth (JWT)──► Supabase Auth
         │
         ├── HTTPS JSON / SSE ──► Express 5 API (Node 24 + TypeScript)
                                       ├── User-scoped SQL & hybrid_search (RLS enforced)
                                       ├── Admin Ingestion & Evaluation (Service key)
                                       ├── Local Log Redactor (Zero raw retention)
                                       └── Embedding & Answer Interfaces ──► Gemini API
```

For full **System Architecture, Entity-Relationship (ER), Sequence, and Deployment Mermaid Diagrams**, see [docs/architecture.md](docs/architecture.md).

---

## Repository Structure

```text
/app                Flutter Web & Android client (lib/core, lib/features/*, test, integration_test)
/server             Node.js 24 LTS / Express 5 / TypeScript backend (src, tests, scripts, Dockerfile)
/supabase           PostgreSQL + pgvector migrations, RLS/GRANT policies, hybrid_search, seed.sql
/eval               Curated benchmark_30.json, tuning_questions.json, corpus_manifest.json, exports
/docs               Architecture, API reference, setup, user guide, reports, deployment, thesis notes
/.github/workflows  CI verification (Gitleaks, Server CI, Flutter CI) & test-gated deployment
render.yaml         Render Web Service Blueprint (Node runtime, health check, env vars)
firebase.json       Firebase Hosting SPA config (** -> /index.html, no-cache bootstrap headers)
```

---

## Fresh-Clone Setup Guide

Follow these steps to run InfraAssist cleanly from a fresh `git clone`.

### Prerequisites
- **Node.js:** `22.x` or newer (tested on Node `v24.18.0`) & `npm`
- **Flutter SDK:** `3.38.3` (`stable` channel, Dart `3.10.1`)
- **Cloud Accounts / Keys:**
  - Free [Supabase](https://supabase.com) project (Auth + PostgreSQL 17 with `pgvector` + Storage)
  - [Google AI Studio / Gemini API](https://ai.google.dev) key (`gemini-embedding-2`, `gemini-3.5-flash-lite`, optional `gemini-3.1-flash-lite` fallback)
  - Optional for deployment: [Render](https://render.com) + [Firebase Hosting](https://firebase.google.com) CLI (`firebase-tools`) + JDK 17/21 (`keytool` & Android SDK)

### Step 1: Clone & Install Dependencies
```powershell
git clone <your-repo-url> infraassist
cd infraassist

# Backend dependencies
cd server
npm ci
cd ..

# Flutter client dependencies
cd app
flutter pub get
cd ..
```

### Step 2: Configure Environment Files (Never Commit Real Secrets)
1. **Backend (`server/.env`):**
   ```powershell
   Copy-Item server/.env.example server/.env
   ```
   Fill in every required variable (`PORT`, `NODE_ENV`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_SECRET_KEY`, `GEMINI_API_KEY`, `GEMINI_EMBED_MODEL=gemini-embedding-2`, `GEMINI_CHAT_MODEL=gemini-3.5-flash-lite`, optional `GEMINI_FALLBACK_MODEL=gemini-3.1-flash-lite`, `EMBED_DIM=768`, `ALLOWED_ORIGINS=http://localhost:8080,http://localhost:3000`, `RETRIEVAL_TOP_K=8`, `MIN_EVIDENCE_SCORE=0.35`, `MAX_UPLOAD_MB=10`, `DAILY_QUESTION_LIMIT=50`). Express fails fast at startup if any variable is missing or malformed.

2. **Flutter Client (`app/env.json`):**
   ```powershell
   Copy-Item app/env.example.json app/env.json
   ```
   Set `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, and `API_BASE_URL` (`http://localhost:8080` for Chrome/Web; `http://10.0.2.2:8080` for an Android emulator talking to your local PC).

### Step 3: Push Database Schema & Promote First Admin
```powershell
# Authenticate once with Supabase CLI
.\server\node_modules\.bin\supabase.cmd login
.\server\node_modules\.bin\supabase.cmd --workdir . link --project-ref <your-project-ref>
.\server\node_modules\.bin\supabase.cmd --workdir . db push --remote
```
*(If your hosted Postgres project restricts automated DDL on `storage.objects` policies, copy lines 431–482 from [supabase/migrations/20261213151344_rls_grants_and_storage.sql](supabase/migrations/20261213151344_rls_grants_and_storage.sql) into the Supabase SQL Editor and run once.)*

Configure **Supabase Dashboard -> Authentication -> URL Configuration**:
- Set the Site URL to the web app root. Allow `http://localhost:3000/` and `https://<firebase-site>.web.app/` for signup and resend.
- Add Web password reset redirect: `http://localhost:3000/auth/update-password` (and production `https://<firebase-site>.web.app/auth/update-password`)
- Allow both Android callbacks, `io.infraassist.app://confirm-email` for signup and `io.infraassist.app://reset-password` for recovery.

Sign up your administrator email in the app or Supabase Auth Dashboard, then run [supabase/seed.sql](supabase/seed.sql) in the SQL Editor to promote that user to `role = 'admin'`.

### Step 4: Index Starter Corpus & Run Express API
```powershell
cd server

# Preview curated 30-document corpus manifest offline
npm run coverage -- --manifest

# Bulk-ingest the curated official docs into Supabase + Gemini embeddings
npm run ingest

# Verify coverage & start API server on http://localhost:8080
npm run coverage
npm run dev
```

### Step 5: Launch Flutter Client (Web or Android)
```powershell
cd app

# Chrome Web
flutter run -d chrome --web-port=3000 --dart-define-from-file=env.json

# Or Android phone / emulator (with matching API_BASE_URL in env.json)
flutter run --dart-define-from-file=env.json
```

---

## Running Tests, Security Checks & Thesis Evaluation

### Backend Suite (Offline + Security + Concurrency + Live RLS)
```powershell
cd server
npm run format:check
npm run lint
npm run typecheck
npm test                           # 14 Vitest files / 74 tests (unit, API, OWASP, 10-user concurrency, E2E)
npm audit --audit-level=moderate   # Verify 0 vulnerable dependencies
npm run audit:secrets              # Scan full Git history for leaked credentials
npm run build                      # Compile strict TypeScript to dist/

# Live database & evaluation benchmarks (requires server/.env):
npm run test:rls                   # Live Supabase multi-tenant RLS & hybrid_search verification
npm run benchmark:retrieval -- --live
npm run eval                       # Reproduces benchmark_30 runs & exports CSV/JSON to /eval
```

### Flutter Client Suite
```powershell
cd app
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test                       # 34 unit/widget tests (including 2.0x textScaleFactor a11y & auth callback checks)
flutter test integration_test/app_e2e_test.dart -d flutter-tester
flutter build web --release --no-pub --dart-define-from-file=env.json
```

*(To regenerate the screenshots in `docs/screenshots/`, run `cd app; flutter test test/screenshot_capture_test.dart --dart-define=CAPTURE_SCREENSHOTS=true`.)*

---

## Documentation Index

| Document | Purpose |
| :--- | :--- |
| [docs/architecture.md](docs/architecture.md) | System architecture, ER, sequence, and deployment Mermaid diagrams |
| [docs/api.md](docs/api.md) & [docs/openapi.yaml](docs/openapi.yaml) | Complete Express `/api/v1` REST + SSE reference and OpenAPI 3.1 schema |
| [docs/setup.md](docs/setup.md) | Detailed local development commands and CLI scripts |
| [docs/user-guide.md](docs/user-guide.md) | Standard user and administrator workflows |
| [docs/corpus-catalog.md](docs/corpus-catalog.md) | Curated 30-document official starter corpus across all 4 demo scenarios |
| [docs/test-report.md](docs/test-report.md) | Phase 11 QA matrix, OWASP API Top 10 audit, dependency & secret scans |
| [docs/feature-verification.md](docs/feature-verification.md) | Semester III objectives, implementation evidence and remaining checks |
| [docs/evaluation-report.md](docs/evaluation-report.md) | Thesis evaluation design, metrics, tuning protocol, and failure taxonomy |
| [docs/deployment.md](docs/deployment.md) | Production Render, Firebase, Supabase & Android APK guide, backups, rollbacks, demo checklist |
| [docs/decisions.md](docs/decisions.md) | Architecture Decision Records (`ADR-001` through `ADR-019`) |
| [docs/REFERENCES.md](docs/REFERENCES.md) | Verified open-source attribution (stars, licenses) & literature links |
| [docs/thesis-notes.md](docs/thesis-notes.md) | Revised progress report tech sections, dissertation outline, slides, demo script, 30 viva Q&As |
| [docs/PROGRESS.md](docs/PROGRESS.md) | Phase-by-phase build log and final acceptance checklist |
