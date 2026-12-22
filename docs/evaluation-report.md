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
| Live Corpus Indexing & Deduplication (`npm run ingest`, `npm run coverage`) | **Passed** (`tests/ingestion.test.ts`, 8 tests) | **Completed** (`20/20` ready docs, `234` chunks, `48,571` tokens; second pass `20` skipped; `4/4` scenarios covered) |
| Retrieval ranking diagnostics (`npm run benchmark:retrieval -- --live`) | **Passed** (`tests/retrieval.test.ts`, 4 tests) | **Completed** (`12/12` Hit@1, `HitRate@5 = 1.0`, `MRR = 1.0` across all 3 modes; `hybrid` evidence `0.801–0.988`) |
| Flutter Evaluation Dashboard (`fl_chart`, run launcher, CSV export modal, human/AI separation) | **Passed** (`test/evaluation_flow_widget_test.dart` including `2.0x` textScaleFactor mobile accessibility) | Verified (widget + E2E) |
| Live 30-Question Benchmark Matrix (`npm run eval -- --suite test`) | CLI, schema, runner & CSV exporters verified | **Completed** (`gemini-3.5-flash-lite` + `gemini-embedding-2`; initial `gemini-3.8-flash` quota cap preserved alongside) |
| Live 10-Question Tuning Suite (`semantic` vs. `hybrid`, `250`/`450`/`750` chunks) | Isolated chunk retriever tested offline | **Completed** (`semantic@450`, `semantic@750`, `hybrid@250`, `hybrid@450`, `hybrid@750` saved to Supabase & CSV) |
| Dual Human Scoring (`0–2`, `is_ai_judge = false`) | Database unique constraints & UI dialogs tested | **Pending** (`reviewCount = 0` — awaiting reviewer scoring in `/evaluation`) |

---

## 5. Observed Live Empirical Results (21 December 2026)

### 5.1 Live Retrieval Ranking (`eval/retrieval_benchmark.json`, `12` Queries via `benchmark:retrieval -- --live`)

| Mode | Hit@1 | Hit@3 | HitRate@5 | MRR | Evidence Score Range |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `keyword` | `12 / 12` | `12 / 12` | `1.000` | `1.000` | `0.480 – 0.985` |
| `semantic` (`gemini-embedding-2`) | `12 / 12` | `12 / 12` | `1.000` | `1.000` | `0.694 – 0.758` |
| `hybrid` (RRF fused) | `12 / 12` | `12 / 12` | `1.000` | `1.000` | **`0.801 – 0.988`** |

### 5.2 Held-Out `30`-Question Benchmark (`benchmark_30.json`, `split = 'test'`, `topK = 8`, `minEvidenceScore = 0.35`)

> **Free-Tier Quota Observation (`gemini-3.8-flash`):** The initial live test run (`eval_suite_2026-12-21-03-16-29.json`, `gemini-3.8-flash`) confirmed retrieval (`hybrid` Hit@K `0.96`, MRR `0.802` vs. `keyword` `0.80` / `0.720`) before exhausting Google AI Studio Free Tier's `20` requests/day cap (`429 RESOURCE_EXHAUSTED`, leaving `22`/`30`/`30` errors). Both that failed artifact and the full comparison completed via the swappable `GEMINI_CHAT_MODEL` configuration (`gemini-3.5-flash-lite`, `500` RPD free tier, `--delay-ms 4500`) are preserved below:

| Run (`eval_suite_2026-12-21-03-30-16.json`) | Chat Model | Errors | Hit@K (`25` supp.) | MRR | Mean Citation Support | Correct Refusal (`5` unsupp.) | Median Latency | p95 Latency | Failure Breakdown |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `test-keyword` | `gemini-3.5-flash-lite` | `0` | `20/25` (`0.800`) | `0.720` | `0.782` | `5/5` (`1.000`) | `3,453 ms` | `5,725 ms` | `missing_source: 2`, `irrelevant_retrieval: 4`, `unsupported_inference: 1` |
| `test-llm_only` | `gemini-3.5-flash-lite` | `1` | — | — | — | `0/5` (`0.000`) | `5,537 ms` | `8,458 ms` | `unsupported_inference: 6` |
| **`test-hybrid` (RAG)** | **`gemini-3.5-flash-lite`** | **`0`** | **`24/25` (`0.960`)** | **`0.802`** | **`0.794`** | **`5/5` (`1.000`)** | `6,726 ms` | `9,091 ms` | `irrelevant_retrieval: 1` only (`0` `missing_source`, `0` `unsupported_inference`) |

*CSV exports:* [comparison_summary_2026-12-21-03-30-16.csv](../eval/exported_results/comparison_summary_2026-12-21-03-30-16.csv) and [per_question_2026-12-21-03-30-16.csv](../eval/exported_results/per_question_2026-12-21-03-30-16.csv). *(Human reviewer scores remain `0` pending reviewer scoring in the dashboard.)*

### 5.3 Pre-Test Tuning Split (`tuning_questions.json`, `10` Supportable Questions, `split = 'tuning'`)

| Run | Mode & Chunk Config | Errors | Hit@K | MRR | Mean Citation Support | Median Latency | p95 Latency | Failures |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `tuning-semantic-c450` | `semantic`, `450` tok (`68` overlap) | `0` | `10/10` (`1.000`) | `1.000` | `0.783` | `5,378 ms` | `6,878 ms` | `unsupported_inference: 1` |
| `tuning-semantic-c750` | `semantic`, `750` tok (`113` overlap) | `2` | `10/10` (`1.000`) | `1.000` | `0.660` | `4,341 ms` | `7,632 ms` | `irrelevant_retrieval: 1`, `unsupported_inference: 2` |
| `tuning-hybrid-c250` | `hybrid`, `250` tok (`38` overlap) | `0` | `10/10` (`1.000`) | `0.950` | **`0.800`** | `5,326 ms` | `7,172 ms` | `0` |
| **`tuning-hybrid-c450`** | **`hybrid`, `450` tok (`68` overlap)** | **`0`** | **`10/10` (`1.000`)** | `0.950` | `0.791` | `5,230 ms` | `5,990 ms` | **`0`** |
| `tuning-hybrid-c750` | `hybrid`, `750` tok (`113` overlap) | `1` | `10/10` (`1.000`) | `0.950` | `0.787` | **`3,575 ms`** | **`4,220 ms`** | `unsupported_inference: 1` |

*CSV exports:* [comparison_summary_tuning-2026-12-21-03-47-22.csv](../eval/exported_results/comparison_summary_tuning-2026-12-21-03-47-22.csv) and [comparison_summary_2026-12-22-11-12-00.csv](../eval/exported_results/comparison_summary_2026-12-22-11-12-00.csv). Both `hybrid@250` and `hybrid@450` achieved zero failures and errors, validating **`450`-token chunks** as the production configuration balancing citation support (`0.791`), zero errors, and indexing chunk count.

---

## 6. Reproducing Live Thesis Results (Single Command)

Once `server/.env` is configured and starter documents are indexed (`cd server; npm run ingest`):

```powershell
cd server
npm run benchmark:retrieval -- --live
npm run eval -- --delay-ms 4500
# Optional (after daily embedding reset to append 750-token tuning comparison):
# npm run eval -- --suite tuning --chunk-sizes 750 --delay-ms 4500
```

`npm run eval` imports `eval/questions/benchmark_30.json` and `eval/questions/tuning_questions.json` cleanly, executes the comparative suite across `keyword`, `llm_only`, `semantic`, and `hybrid` (plus isolated `250`/`450`/`750`-token chunk comparisons on the tuning split), writes reproducible run JSON/CSV tables under `/eval/runs/` and `/eval/exported_results/`, and persists all rows in Supabase so both reviewers can complete `0–2` scoring inside the **Evaluation** dashboard (`app/lib/features/evaluation/`).
