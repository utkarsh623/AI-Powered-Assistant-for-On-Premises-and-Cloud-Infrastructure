# InfraAssist Thesis Evaluation Report & Reproducibility Protocol

> **Strict Integrity Note:** In accordance with thesis rules, this report strictly separates **implemented, verified evaluation infrastructure** from **live empirical benchmark outputs**. Zero benchmark accuracy, MRR, latency, or human score numbers are fabricated or extrapolated here. Actual numerical results are produced exclusively by executing `cd server; npm run eval` against a provisioned Supabase + Gemini environment (`server/.env`) and recording human reviewer ratings.

---

## 1. Evaluation Benchmarks & Corpus Isolation

| Dataset File | Purpose | Composition | Overlap Rule |
| :--- | :--- | :--- | :--- |
| [corpus_manifest.json](../eval/corpus_manifest.json) | Curated official knowledge base | `20` official HTML URLs (`Windows Server`, `Azure`, `Citrix`, `Networking`, `Virtualization`) | Covers all 4 demo scenarios (`DOC-01`–`DOC-20`) |
| [retrieval_benchmark.json](../eval/retrieval_benchmark.json) | Retrieval ranking diagnostics | `12` labelled retrieval queries (`RQ-01`–`RQ-12`) | Compares `keyword`, `semantic`, and `hybrid` |
| [tuning_questions.json](../eval/questions/tuning_questions.json) | Pre-test hyperparameter tuning | `10` tuning questions (`split = 'tuning'`) | Strictly disjoint from `benchmark_30.json` |
| [benchmark_30.json](../eval/questions/benchmark_30.json) | Held-out formal thesis benchmark | `30` questions (`split = 'test'`): `10 setup`, `10 troubleshooting`, `5 error_message`, `5 unsupported` | Reviewed by candidate & supervisor in [REVIEW.md](../eval/questions/REVIEW.md) |

---

## 2. Compared Systems & Hyperparameter Dimensions

1. **Keyword Baseline (`mode: "keyword"`):** Runs PostgreSQL full-text (`GIN` `ts_rank_cd`) + exact trigram/substring code matching (`exact_weight = 1.2`, `semantic_weight = 0.0`) paired with `gemini-3.8-flash` answer synthesis.
2. **LLM Without Retrieval Baseline (`mode: "llm_only"`):** Sends identical benchmark questions directly to `gemini-3.8-flash` *without* retrieved documentation context (`admin`-only comparison mode).
3. **Dense Semantic Mode (`mode: "semantic"`):** Uses normalized 768-dimensional `gemini-embedding-2` vectors (`HNSW` cosine distance `<=>`, `semantic_weight = 1.0`, `full_text_weight = 0.0`, `exact_weight = 0.0`) on the tuning split.
4. **Hybrid RRF RAG System (`mode: "hybrid"`):** Fuses semantic cosine similarity (`1.0`), English full-text ranking (`1.0`), and exact technical token matching (`1.2`) using Reciprocal Rank Fusion (`rrf_k = 50`), deduplicates overlapping context (`similarityThreshold = 0.78`, `maxPerDocument = 3`), enforces `MIN_EVIDENCE_SCORE = 0.35`, and verifies citations post-stream.
5. **Isolated Chunk-Size Tuning (`server/src/evaluation/suite.ts`):** Compares `250`, `450`, and `750`-token chunk configurations over `tuning_questions.json` using an isolated in-memory vector corpus (`createIsolatedChunkRetriever`) so production `chunks` tables remain untouched.

---

## 3. Quantitative & Qualitative Metrics Implemented (`server/src/evaluation/metrics.ts`)

- **Hit Rate@k & Mean Reciprocal Rank (MRR):** Evaluates whether top-k retrieved chunks contain expected source documents/checks cleanly across supportable queries (`EQ-01`–`EQ-25`).
- **Claim-by-Claim Citation Support (`evaluateClaimCitationSupport`):** Splits prose claims (outside `## Sources` and fenced code blocks), checks `[S#]` citation presence, and verifies meaningful token overlap against the cited chunk text.
- **Correct Refusal Rate:** Measures accuracy on deliberately unsupported questions (`EQ-26`–`EQ-30`: Cisco IOS XR, OpenShift `etcd`, PAN-OS, VMware vSAN, Oracle RAC), verifying `status === 'insufficient_evidence'` without hallucinated commands.
- **Latency Distribution:** Empirical **median (`p50`)** and **`p95`** latency in milliseconds across all non-skipped evaluations, retaining failed/error results transparently (`errorCount`).
- **Human Evaluation (`0–2` Scale, `is_ai_judge = false`):** Supports independent dual human scoring (`0 = incorrect`, `1 = partly correct`, `2 = correct`) for *Technical Correctness* and *Clarity*, stored per `(result_id, reviewer_id, is_ai_judge)` and strictly separated from any `is_ai_judge = true` metrics in summaries, CSV exports (`server/src/evaluation/export.ts`), and Flutter UI cards.
- **6-Class Failure Taxonomy (`EvalFailureLabel`):** Every imperfect result can be tagged as `missing_source`, `irrelevant_retrieval`, `ambiguous_query`, `outdated_document`, `unsupported_inference`, or `unclear_instructions`.

---

## 4. Current Verification & Live Execution Status

| Component | Verified Locally | Live Execution Status |
| :--- | :--- | :--- |
| Metric computations, claim verification, failure retention, AI/human score separation & CSV escaping | **Passed** (`tests/evaluation.test.ts`, 4 tests; `tests/api.test.ts`; `tests/e2e.lifecycle.test.ts`) | Completed |
| Retrieval ranking diagnostics (`keyword` vs. `semantic` vs. `hybrid`) | **Passed** (`tests/retrieval.test.ts`, 4 tests; offline `npm run benchmark:retrieval` CLI tested on curated corpus structure) | `--live` run against Postgres + Gemini awaits `server/.env` |
| Flutter Evaluation Dashboard (`fl_chart`, run launcher, CSV export modal, human/AI separation) | **Passed** (`test/evaluation_flow_widget_test.dart` including `2.0x` textScaleFactor mobile accessibility) | Verified |
| Live 30-Question Benchmark Matrix + `250/450/750` Tuning Suite (`npm run eval`) | CLI, schema, runner & CSV exporters verified | **Pending `server/.env` (live Supabase + Gemini API) and dual-human scoring review** |

---

## 5. Reproducing Live Thesis Results (Single Command)

Once `server/.env` is configured and starter documents are indexed (`cd server; npm run ingest`):

```powershell
cd server
npm run benchmark:retrieval -- --live
npm run eval
```

`npm run eval` imports `eval/questions/benchmark_30.json` and `eval/questions/tuning_questions.json` cleanly, executes the comparative suite across `keyword`, `llm_only`, `semantic`, and `hybrid` (plus isolated `250`/`450`/`750`-token chunk comparisons on the tuning split), writes reproducible run JSON/CSV tables under `/eval/runs/` and `/eval/exported_results/`, and persists all rows in Supabase so both reviewers can complete `0–2` scoring inside the **Evaluation** dashboard (`app/lib/features/evaluation/`).
