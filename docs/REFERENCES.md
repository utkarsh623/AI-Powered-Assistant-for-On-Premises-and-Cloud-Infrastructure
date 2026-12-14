# References and Open-Source Attribution

All reference repositories used for structure, patterns, and tooling are recorded below with star counts checked on **13 December 2026** and verified repository licenses. Code is never copied from repositories lacking a permissive license.

## Phase 0 & Phase 1 Repositories

| Repository | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [mermaid-js/mermaid](https://github.com/mermaid-js/mermaid) | ~91k | MIT | Flowchart, data-flow, use-case, and ER diagram syntax conventions. |
| [Mintplex-Labs/anything-llm](https://github.com/Mintplex-Labs/anything-llm) | ~69k | MIT | Conceptual RAG workspace and document-management layout patterns. |
| [flutter/samples](https://github.com/flutter/samples) | ~19.3k | BSD-3-Clause (code) / CC-BY-4.0 (docs) | Flutter project organization and clean feature/core separation patterns. |
| [edwinhern/express-typescript](https://github.com/edwinhern/express-typescript) | ~1.2k | MIT | Express + TypeScript strict starter configuration and test structure. |
| [goldbergyoni/nodebestpractices](https://github.com/goldbergyoni/nodebestpractices) | ~106k | CC-BY-SA-4.0 | Monorepo layout, fail-fast startup environment validation, error handling structure, and CI checks. |
| [subosito/flutter-action](https://github.com/subosito/flutter-action) | ~2.6k | MIT | GitHub Actions Flutter SDK setup (`subosito/flutter-action@v2`). |
| [gitleaks/gitleaks](https://github.com/gitleaks/gitleaks) | ~31.8k | MIT | Secret scanning rules (`.gitleaks.toml`) and CI secret-detection binary workflow (`v8.30.1`). |

## Phase 2 Repositories

| Repository | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [supabase/supabase](https://github.com/supabase/supabase) | ~116k | Apache-2.0 | RLS performance patterns (`(select auth.uid())`), private schema helper isolation, Storage RLS rules, and `supabase-js` client isolation. |
| [pgvector/pgvector](https://github.com/pgvector/pgvector) | ~23k | PostgreSQL License | `vector(768)` column definition and HNSW cosine index (`vector_cosine_ops`). |
| [supabase/cli](https://github.com/supabase/cli) | ~2.5k | MIT | `supabase init`, `supabase migration new`, and `supabase db push` migration workflow. |
| [supabase-community/chatgpt-your-files](https://github.com/supabase-community/chatgpt-your-files) | ~900+ | Read-only reference (license unverified in prompt; no code copied) | Conceptual inspiration only for document/chunk storage structure; zero code copied. |

## Phase 3 Repositories

| Repository | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [expressjs/express](https://github.com/expressjs/express) | ~65k+ | MIT | Express 5 router separation, async error propagation, and graceful HTTP shutdown patterns. |
| [colinhacks/zod](https://github.com/colinhacks/zod) | ~44k+ | MIT | Zod v4 request body/params/query validation and startup environment schemas. |
| [helmetjs/helmet](https://github.com/helmetjs/helmet) | ~11k+ | MIT | Security response header hardening middleware. |
| [express-rate-limit/express-rate-limit](https://github.com/express-rate-limit/express-rate-limit) | ~3.3k+ | MIT | Per-user `keyGenerator`, IPv6-safe `ipKeyGenerator`, `draft-8` headers, and unified 429 handler. |
| [pinojs/pino](https://github.com/pinojs/pino) | ~18k+ | MIT | Structured JSON logging with strict credential/header `redact` paths. |
| [supabase/supabase-js](https://github.com/supabase/supabase-js) | ~4.6k+ | MIT | JWT verification via `auth.getUser(token)`, per-request user-scoped RLS client (`global.headers.Authorization`), and isolated admin service client. |

## Phase 4 Repositories

| Repository | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [unjs/unpdf](https://github.com/unjs/unpdf) | ~1.3k | MIT | `getDocumentProxy` and per-page `extractText` for server-side PDF extraction. |
| [cheeriojs/cheerio](https://github.com/cheeriojs/cheerio) | ~30.6k | MIT | Removal of navigation, headers, footers, scripts, and conversion of callout boxes before Readability. |
| [mozilla/readability](https://github.com/mozilla/readability) | ~11.5k | Apache-2.0 | Main-article DOM extraction paired with lightweight `linkedom`. |
| [mixmark-io/turndown](https://github.com/mixmark-io/turndown) | ~11.5k | MIT | HTML-to-Markdown conversion with custom fenced-code and GFM table rules. |
| [expressjs/multer](https://github.com/expressjs/multer) | ~12.1k | MIT | `multipart/form-data` memory-buffered upload middleware bounded by `MAX_UPLOAD_MB`. |
| [langchain-ai/langchainjs](https://github.com/langchain-ai/langchainjs) | ~18.4k | MIT | Section-heading and recursive overlap splitting concepts. |
| [infiniflow/ragflow](https://github.com/infiniflow/ragflow) | ~94.4k | Apache-2.0 | Structure-aware chunking ideas preserving tables, code blocks, and warning/prerequisite adjacency. |
| [googleapis/js-genai](https://github.com/googleapis/js-genai) | ~1.7k | Apache-2.0 | Official `@google/genai` SDK (`embedContent`, `outputDimensionality: 768` for `gemini-embedding-2`). |

## Phase 5 Repositories

| Repository | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [pgvector/pgvector](https://github.com/pgvector/pgvector) | ~23k | PostgreSQL License | Cosine similarity `<=>` ranking inside hybrid RRF retrieval. |
| [supabase-community/nextjs-openai-doc-search](https://github.com/supabase-community/nextjs-openai-doc-search) | ~1.7k | Apache-2.0 | Postgres RPC retrieval and token-budgeted context assembly pattern. |
| [onyx-dot-app/onyx](https://github.com/onyx-dot-app/onyx) | ~33.8k | MIT (Community Edition) | Hybrid lexical+semantic search weighting and near-duplicate filtering concepts. |
| [google-gemini/cookbook](https://github.com/google-gemini/cookbook) | ~18k | Apache-2.0 | Gemini query-embedding usage patterns and RAG retrieval guidance. |

## Phase 6 Repositories

| Repository | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [googleapis/js-genai](https://github.com/googleapis/js-genai) | ~1.7k | Apache-2.0 | Official `@google/genai` `models.generateContentStream`, `systemInstruction`, `abortSignal`, `promptFeedback`, and `FinishReason` safety handling. |
| [google-gemini/cookbook](https://github.com/google-gemini/cookbook) | ~18k | Apache-2.0 | Grounded generation system-instruction structure and streaming answer patterns. |
| [Mintplex-Labs/anything-llm](https://github.com/Mintplex-Labs/anything-llm) | ~69k | MIT | Workspace chat orchestration and admin LLM-only baseline comparison separation. |
| [onyx-dot-app/onyx](https://github.com/onyx-dot-app/onyx) | ~33.8k | MIT (Community Edition) | Inline `[S1]`, `[S2]` source citation binding and post-stream citation verification pattern. |
| [OWASP/CheatSheetSeries](https://github.com/OWASP/CheatSheetSeries) | ~34k | CC-BY-SA-4.0 (conceptual guidance only; zero code copied) | LLM Prompt Injection Prevention guidance (`LLM01`): strict data/instruction delimiter isolation, anti-hijack detection, and output filtering. |

## Phase 7 Repositories & Packages

| Repository / Package | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [flutter/flutter](https://github.com/flutter/flutter) | ~181k | BSD-3-Clause | Material 3 theming, `LayoutBuilder` responsive shell, `Semantics`, keyboard shortcuts, and text scaling support. |
| [flutter/packages](https://github.com/flutter/packages) | ~5.3k | BSD-3-Clause | `go_router` (`17.5.0`) declarative auth guards/deep linking and `url_launcher` (`6.3.2`) external doc navigation. |
| [rrousselGit/riverpod](https://github.com/rrousselGit/riverpod) | ~7.4k | MIT | `flutter_riverpod` (`3.3.2`) `NotifierProvider` state management and provider overrides for widget tests. |
| [supabase/supabase-flutter](https://github.com/supabase/supabase-flutter) | ~1.0k | MIT | `supabase_flutter` (`2.18.5`) auth-only client (`signUp`, `signInWithPassword`, `resetPasswordForEmail`, `passwordRecovery`). |
| [cfug/dio](https://github.com/cfug/dio) | ~12k | MIT | `dio` (`5.11.1`) REST client, Bearer interceptor, `CancelToken`, and IO `ResponseType.stream` SSE reading. |
| [Zekfad/fetch_client](https://github.com/Zekfad/fetch_client) | Pub package (`1.2.1`) | ISC | Browser `fetch` `ReadableStream` adapter (`WebFetchHttpClientAdapter`) enabling incremental SSE streaming on Flutter Web. |
| [foresightmobile/flutter_markdown_plus](https://github.com/foresightmobile/flutter_markdown_plus) | ~78 | BSD-3-Clause | `flutter_markdown_plus` (`1.1.0`) Markdown rendering with custom `MarkdownElementBuilder` for copyable command blocks. |
| Evaluated UI references (`flyerhq/flutter_chat_ui`, `flutter/ai`, `useval/gpt_markdown`) | ~2.3k / ~300 / ~193 | MIT / BSD-3-Clause | Reviewed UX patterns cleanly; chose direct Material 3 chat + `flutter_markdown_plus` for custom citation cards and copy controls. |

## Phase 8 Repositories & Packages

| Repository / Package | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [vicajilau/flutter_file_picker](https://github.com/vicajilau/flutter_file_picker) | ~1.5k | MIT | `file_picker` (`13.6.0`) cross-platform `FilePicker.pickFile` + `PlatformFile.readAsBytes()` upload selection for Web and Android. |
| [Mintplex-Labs/anything-llm](https://github.com/Mintplex-Labs/anything-llm) | ~69k | MIT | Document library management workflows (upload, metadata editing, reindex, deletion confirmation). |
| [infiniflow/ragflow](https://github.com/infiniflow/ragflow) | ~94.4k | Apache-2.0 | Chunk preview inspector and ingestion job error/retry status UX patterns. |

## Phase 9 Repositories & Packages

| Repository / Package | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [imaNNeo/fl_chart](https://github.com/imaNNeo/fl_chart) | ~7.5k | MIT | `fl_chart` (`1.3.2`) grouped `BarChart` visualizations for multi-run retrieval quality (%) and median/p95 response latency (ms). |
| [promptfoo/promptfoo](https://github.com/promptfoo/promptfoo) | ~28k | MIT | Multi-mode benchmark matrix design, reproducible CSV/JSON export layout, and failure preservation concepts. |
| [vibrantlabsai/ragas](https://github.com/vibrantlabsai/ragas) | ~16k | Apache-2.0 | Reference RAG metric taxonomy (retrieval precision/hit rate, MRR, and claim-level faithfulness / citation support verification; optional Python cross-check reference). |

## Phase 10 Repositories & Packages

| Repository / Package | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [gitleaks/gitleaks](https://github.com/gitleaks/gitleaks) | ~31.8k | MIT | Secret scanning rules (Gemini/AWS/GitHub/JWT/PEM/Bearer/SAS key patterns) referenced for local server-side secret detection and test-vector coverage before external calls. |
| [OWASP/CheatSheetSeries](https://github.com/OWASP/CheatSheetSeries) | ~34k | CC-BY-SA-4.0 (conceptual guidance only; zero code copied) | File Upload Security guidance: strict `.log`/`.txt` extension & size bounds, binary magic-signature rejection, UTF-8 decoding validation, memory-only buffering, and immediate buffer scrubbing. |

## Phase 11 Repositories & Packages

| Repository / Package | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [vitest-dev/vitest](https://github.com/vitest-dev/vitest) | ~17k | MIT | `vitest` (`4.1.12`) unit, OWASP regression, 10-concurrent-user load, SQL migration audit, and stateful E2E lifecycle test runner. |
| [forwardemail/supertest](https://github.com/forwardemail/supertest) | ~14k | MIT | `supertest` (`7.1.0`) Express 5 HTTP integration, SSE response verification, rate-limit header assertions, and concurrent request verification. |
| [flutter/samples](https://github.com/flutter/samples) | ~19.3k | BSD-3-Clause (code) / CC-BY-4.0 (docs) | `integration_test` end-to-end operator journey patterns alongside Riverpod provider overrides. |
| [OWASP/CheatSheetSeries](https://github.com/OWASP/CheatSheetSeries) | ~34k | CC-BY-SA-4.0 (conceptual guidance only; zero code copied) | OWASP API Security Top 10 (2023) checklist covering BOLA, broken auth, strict property schema validation (`.strict()`), shared resource quotas, streaming fetch byte bounds, SSRF redirects, and error/cache hardening. |

## Phase 12 Repositories & Tooling

| Repository / Tool | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [firebase/firebase-tools](https://github.com/firebase/firebase-tools) | ~4.5k | MIT | `firebase.json` Hosting SPA rewrite (`** -> /index.html`), cache-control headers, `firebase deploy --only hosting`, and `firebase hosting:rollback`. |
| [supabase/cli](https://github.com/supabase/cli) | ~2.5k | MIT | `supabase/config.jsonc` auth redirect URLs/rate limits (`email_sent`), `supabase db push` migration rollout, and logical `supabase db dump` backup procedure. |
| [subosito/flutter-action](https://github.com/subosito/flutter-action) | ~2.6k | MIT | `subosito/flutter-action@v2` (`3.38.3`) in `.github/workflows/deploy.yml` for release Web and signed Android APK builds. |

## Phase 13 Documentation & Thesis Tooling

| Repository / Standard | Approx. Stars (Checked 13 Dec 2026) | License | What Was Referenced / Used |
| :--- | :--- | :--- | :--- |
| [mermaid-js/mermaid](https://github.com/mermaid-js/mermaid) | ~91k | MIT | GitHub-rendered Mermaid `flowchart`, `erDiagram` (12 tables), and `sequenceDiagram` architecture documentation in `docs/architecture.md`. |
| `docs.github.com` conventions | Official Docs | CC-BY-4.0 / GitHub Docs | Fresh-clone README hierarchy, screenshot embedding, reproducible CLI blocks, and cross-linked `/docs` handbook structure. |

## Academic & Official Documentation Baseline (From Semester III Progress Report)
- Vaswani et al. (2017), *Attention Is All You Need* (`arXiv:1706.03762`)
- Reimers & Gurevych (2019), *Sentence-BERT* (`arXiv:1908.10084`)
- Karpukhin et al. (2020), *Dense Passage Retrieval* (`arXiv:2004.04906`)
- Lewis et al. (2020), *Retrieval-Augmented Generation for Knowledge-Intensive NLP Tasks* (`arXiv:2005.11401`)
- Official vendor hubs: Windows Server (`learn.microsoft.com/en-us/windows-server/`), Azure (`learn.microsoft.com/en-us/azure/`), Citrix (`docs.citrix.com/`)
