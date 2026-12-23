# InfraAssist feature verification

This review checks behaviour against the Semester III progress report, independent of the proposed programming languages or libraries. The report describes a plan. The code, tests and recorded runs provide the evidence below.

The [automated review and human scoring protocol](../eval/review/README.md) records the later reliability trials. Earlier benchmarks below retain their original corpus sizes. Human scores are pending.

## Objectives and checks

| Report objective | What the project does | Evidence and limits |
| --- | --- | --- |
| 1. Trusted documents, pages 4 and 7–8 | Admins can index approved URLs, HTML, Markdown and text PDFs. The pipeline stores source metadata, preserves headings and warnings, deduplicates documents and resumes indexing. | [Ingestion tests](../server/tests/ingestion.test.ts) and [admin UI tests](../app/test/admin_flow_widget_test.dart) exercise uploads, parsing, reindexing, permissions, metadata and coverage. The [manifest](../eval/corpus_manifest.json) contains 30 documents. Image-only PDFs require OCR outside the app. |
| 2. Semantic retrieval, pages 4 and 8 | Chunk embeddings, full-text search and exact technical terms contribute to ranking. Users can specify product and version. | [Retrieval tests](../server/tests/retrieval.test.ts), [embedding tests](../server/tests/embeddings.test.ts) and the [search function](../supabase/migrations/20261213151347_hybrid_search.sql) cover ranking and technical identifiers. The saved tuning runs compare 250, 450 and 750 tokens. |
| 3. Grounded troubleshooting, pages 4 and 8–9 | The assistant separates observed symptoms from possible causes, requests clarification, presents checks in order and cites supporting documents. | [Grounded chat tests](../server/tests/groundedChat.test.ts) exercise streaming, citation filtering, refusals and provider errors. Incomplete and empty model responses are flagged. The model can still make mistakes. |
| 4. Setup guidance, pages 3–4 and 8 | The prompt asks for prerequisites, checks, verification, cautions and escalation. The interface offers product and version filters, source passages and command copying. | [Prompts](../server/src/rag/prompts.ts), [chat UI tests](../app/test/app_flow_widget_test.dart) and ten setup questions in the saved comparison. A human must check that every suggested step is correct for the target environment. |
| 5. Optional log assistance, page 9 | The server validates synthetic logs, redacts sensitive fields and extracts timestamps, levels, codes, event identifiers and nearby lines. The user can edit and approve the preview before AI analysis. | [Server tests](../server/tests/logs.test.ts) and [log UI tests](../app/test/logs_flow_widget_test.dart) cover the two stages. Raw text reaches the InfraAssist server. Redaction is heuristic. Use synthetic data only. |
| 6. Traceability and safety, pages 4 and 9 | Users can inspect source passages, flag answers and get an insufficient-evidence response. The assistant is advisory. It does not execute commands. | [Chat tests](../server/tests/groundedChat.test.ts), [API tests](../server/tests/api.test.ts) and [role checks](../server/tests/security.owasp.test.ts) exercise these behaviours with test fixtures. Live multi-user isolation has a separate [integration suite](../server/tests/rls.integration.test.ts). |
| 7. Evaluation, pages 11–13 | The dashboard supports comparisons, human correctness and clarity scores, response times, six failure categories and CSV export. | [Evaluation tests](../server/tests/evaluation.test.ts) and [dashboard tests](../app/test/evaluation_flow_widget_test.dart) exercise the workflow. Human assessment is outstanding in the saved results. |

## 23 December 2026 release audit

**Release recommendation** — use the hosted website and signed Android build 1.0.1+3 for a supervised demo or limited beta. Keep real production logs and confidential configuration out of the app. The evaluation covers selected public documentation. It does not establish universal answer accuracy or performance under concurrent use.

### Current measurements

| Run | Sources in top 8 | Unsupported queries refused | Generation errors | Median / p95 | Mean automated citation score |
| --- | --- | --- | --- | --- | --- |
| [Original 20 documents](../eval/exported_results/per_question_2026-12-23-18-05-39.csv) | 24/25 | 5/5 | 1/30 | 6.46 / 11.43 s | 0.794 |
| [Revised 22 documents](../eval/exported_results/per_question_2026-12-23-18-13-05.csv) | 25/25 | 5/5 | 6/30 | 7.50 / 11.73 s | 0.634 |

The first run failed on EQ-03. Its original reference [DOC-03](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-name-queries-not-success) covers EDNS0 and firewall packet size. It does not teach forwarder setup. The second run used the same question text and a corrected reference to [DOC-21](https://learn.microsoft.com/en-us/windows-server/networking/dns/quickstart-install-configure-dns-server), with [DOC-22](https://learn.microsoft.com/en-us/windows-server/networking/dns/configure-dns-forwarding) also indexed. EQ-03 retrieved the corrected guide and produced an answer. The original results are preserved. Changing the reference and corpus after inspecting the miss makes this a diagnostic retest. Use fresh unseen questions for an independent comparison.

Both runs used the local evaluation runner with the live index and Gemini, without inserting new dashboard scores. All seven errors were high-demand responses from the provider. The automatic failure label for these is misleading. They are service failures, and failed rows score zero for citation support. After adding bounded exponential retry delays with jitter, [five of six failed cases](../eval/exported_results/targeted_retest_2026-12-23.csv) generated answers. EQ-25 still encountered overload. The targeted results must not replace the original failures or be interpreted as a controlled trial of retry performance.

### Live and device checks

The final spot check reproduced intermittent overload on EQ-17 even after an earlier successful answer. If the provider fails before emitting text, the chat API now offers up to three documents from the current authorized search alongside the retryable error. The error remains visible in history. The [stream tests](../server/tests/groundedChat.test.ts) exercise this path and prevent attaching sources to incomplete instructions and safety blocks.

After the retry update was deployed, six out of seven selected Render API requests completed on the first client attempt. EQ-25, EQ-03, EQ-01, EQ-02, EQ-11 and EQ-15 included their expected source. EQ-17 returned an upstream error in the stream, then answered with its expected source on a separate request in 8.69 seconds. This is a targeted verification, not a clean 30-question run. The approved synthetic log returned an answer with eight citations. New evaluation runs now count provider errors separately without automatically labelling them as unsupported inferences. Archived data has not been rewritten.

The final local checks included 68 server tests, 7 live access-control tests, 34 Flutter tests and one fixture-based Flutter integration test. The web assets were checked against the local release build. The APK passed Android signature verification. The AAB has a self-signed Android upload signature and no timestamp. Play has not validated the upload key.

- Supabase returned 20 ready documents with 234 chunks before the correction. Two additional Microsoft guides added 20 chunks. Live isolation tests used disposable identities. The dashboard had 230 stored results and zero independent human ratings at inspection.
- Live Render chat answered DNS resolution, TCP handshake, root certificate and Citrix registration questions with verified citation identifiers. Durations ranged from 5.72 to 14.61 seconds. A deliberately unrelated question returned insufficient evidence. Source identifiers alone cannot establish that all claims are supported.
- A synthetic log preview redacted three values, including a dummy password. The response reported no external call before approval. Chat history and an in-app safety report returned HTTP 200. A report uses the existing negative feedback record and can be replaced by subsequent feedback on that message. Review flagged items in the admin feedback list.
- An earlier Android release used a fresh signup with Gmail SMTP. Opening the actual Gmail confirmation URL in Android Chrome returned directly to chat on the emulator. The test used a link opened from a local test page. The native Gmail app and physical phones were not tested.
- The signed 1.0.1+3 APK was installed on an Android API 36.1 emulator. Login, stop, retry, cited DNS response and account deletion were exercised. A blank screen after account deletion was fixed by removing only the active dialog. Retest with another disposable user returned to sign-in and the account lookup returned 404.
- The deployed Supabase function requires a verified session with recent password authentication, confirmation bound to the caller and a standard user profile. Anonymous and mismatched requests were rejected. Test accounts, chats and linked messages were removed and subsequent API access was rejected. Deploy [delete-account](../supabase/functions/delete-account/index.ts) with JWT verification enabled when provisioning another environment.
- [Public privacy and account deletion page](https://infraassist-5fa92.web.app/privacy.html#delete-account). The website and Android app use the same controls. The personal sender address is visible on delivered mail. Use a dedicated transactional mailbox and a monitored privacy contact for wider distribution.

### Before broad release

1. Complete independent correctness, clarity and claim-level citation review, retaining failures. Check sources and commands against the [review sheet](../eval/questions/REVIEW.md). A human reviewer should mark unsupported instructions and risky commands separately.
2. Test on physical Android devices, including Gmail, expired links and password recovery. Check production load and provider limits before inviting a large group.
3. Review sender capacity, abuse monitoring, privacy and provider retention terms. Supabase flagged leaked-password protection as disabled during the audit. Review and enable it where available.
4. For Play distribution, complete store declarations and testing for the actual developer account. The signed archive has not been submitted to Play. Academic submission, supervisor review and viva remain separate.

## Recorded experiment

The [question bank](../eval/questions/benchmark_30.json) contains 10 setup, 10 troubleshooting, 5 error-message and 5 unsupported questions. Every supported question lists expected checks and a source in the manifest. None of the 10 tuning questions exactly matches a test question. The [retrieval diagnostics](../eval/retrieval_benchmark.json) cover DNS failure, unreachable endpoints, certificate warnings and virtual desktop registration.

The saved [per-question export](../eval/exported_results/per_question_2026-12-21-03-30-16.csv) contains the same 30 distinct questions in each mode. The [summary](../eval/exported_results/comparison_summary_2026-12-21-03-30-16.csv) records the following results. These are prior runs using Gemini 3.5 Flash Lite. The later audit reran hybrid mode only.

| Mode | Expected source in top 8 | Correct refusals | Median response time | Errors | Human reviews |
| --- | --- | --- | --- | --- | --- |
| Keyword | 20/25 | 5/5 | 3.45 s | 0 | 0 |
| Model only | N/A | 0/5 | 5.54 s | 1 | 0 |
| Hybrid | 24/25 | 5/5 | 6.73 s | 0 | 0 |

Hybrid search found the expected document for four more questions than keyword search. Median response time increased by 3.27 seconds. In EQ-03 the assistant answered a DNS forwarder and root-hints question without retrieving the expected article. The later audit documents the correction.

The hybrid mean automated citation-support score was 0.794. The [scorer](../server/src/evaluation/metrics.ts) checks labels and word overlap and skips fenced commands. That score cannot establish factual accuracy. Complete the planned independent 0–2 ratings for correctness and clarity, inspect claim support and commands against the original passages, and retain failed cases. The benchmark does not measure support ticket reduction.

## Release checks

- Signup and resend return to the web origin or `io.infraassist.app://confirm-email`. Only a Supabase password recovery event may display the update form. Legacy signup URLs pointing to that form are guarded too.
- [Callback tests](../app/test/auth_callback_test.dart) use the Supabase client with simulated HTTP responses. They check the redirect sent for signup, resend and recovery, then process a return code and verify which session event reaches the app.
- [Flutter tests](../app/test/app_flow_widget_test.dart) simulate a confirmation, resend, expired link, password recovery, interrupted answer, account change, history search and feedback. The [end-to-end test](../app/integration_test/app_e2e_test.dart) uses fixture services.
- The public [smoke test](../server/scripts/smoke-test.ts) checks API health, anonymous access rejection, website routing and cross-origin access. It does not sign in unless given test credentials.
- For final acceptance, verify the hosted [redirect configuration](setup.md), open a fresh signup link in the browser or Android app used for registration, and verify that a separate reset email opens the new-password screen. Test all four scenarios on the deployed service and a physical Android device. No real password change or email delivery is inferred from automated tests.
