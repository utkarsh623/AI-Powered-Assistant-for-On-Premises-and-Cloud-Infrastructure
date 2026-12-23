# InfraAssist feature verification

This review checks behaviour against the Semester III progress report, independent of the proposed programming languages or libraries. The report describes a plan. The code, tests and recorded runs provide the evidence below.

## Objectives and checks

| Report objective | What the project does | Evidence and limits |
| --- | --- | --- |
| 1. Trusted documents, pages 4 and 7–8 | Admins can index approved URLs, HTML, Markdown and text PDFs. The pipeline stores source metadata, preserves headings and warnings, deduplicates documents and resumes indexing. | [Ingestion tests](../server/tests/ingestion.test.ts) and [admin UI tests](../app/test/admin_flow_widget_test.dart) exercise uploads, parsing, reindexing, permissions, metadata and coverage. The [manifest](../eval/corpus_manifest.json) contains 20 documents. Image-only PDFs require OCR outside the app. |
| 2. Semantic retrieval, pages 4 and 8 | Chunk embeddings, full-text search and exact technical terms contribute to ranking. Users can specify product and version. | [Retrieval tests](../server/tests/retrieval.test.ts), [embedding tests](../server/tests/embeddings.test.ts) and the [search function](../supabase/migrations/20261213151347_hybrid_search.sql) cover ranking and technical identifiers. The saved tuning runs compare 250, 450 and 750 tokens. |
| 3. Grounded troubleshooting, pages 4 and 8–9 | The assistant separates observed symptoms from possible causes, requests clarification, presents checks in order and cites supporting documents. | [Grounded chat tests](../server/tests/groundedChat.test.ts) exercise streaming, citation filtering, refusals and provider errors. Incomplete and empty model responses are flagged. The model can still make mistakes. |
| 4. Setup guidance, pages 3–4 and 8 | The prompt asks for prerequisites, checks, verification, cautions and escalation. The interface offers product and version filters, source passages and command copying. | [Prompts](../server/src/rag/prompts.ts), [chat UI tests](../app/test/app_flow_widget_test.dart) and ten setup questions in the saved comparison. A human must check that every suggested step is correct for the target environment. |
| 5. Optional log assistance, page 9 | The server validates synthetic logs, redacts sensitive fields and extracts timestamps, levels, codes, event identifiers and nearby lines. The user can edit and approve the preview before AI analysis. | [Server tests](../server/tests/logs.test.ts) and [log UI tests](../app/test/logs_flow_widget_test.dart) cover the two stages. Raw text reaches the InfraAssist server. Redaction is heuristic. Use synthetic data only. |
| 6. Traceability and safety, pages 4 and 9 | Users can inspect source passages, flag answers and get an insufficient-evidence response. The assistant is advisory. It does not execute commands. | [Chat tests](../server/tests/groundedChat.test.ts), [API tests](../server/tests/api.test.ts) and [role checks](../server/tests/security.owasp.test.ts) exercise these behaviours with test fixtures. Live multi-user isolation has a separate [integration suite](../server/tests/rls.integration.test.ts). |
| 7. Evaluation, pages 11–13 | The dashboard supports comparisons, human correctness and clarity scores, response times, six failure categories and CSV export. | [Evaluation tests](../server/tests/evaluation.test.ts) and [dashboard tests](../app/test/evaluation_flow_widget_test.dart) exercise the workflow. Human assessment is outstanding in the saved results. |

## Recorded experiment

The [question bank](../eval/questions/benchmark_30.json) contains 10 setup, 10 troubleshooting, 5 error-message and 5 unsupported questions. Every supported question lists expected checks and a source in the manifest. None of the 10 tuning questions exactly matches a test question. The [retrieval diagnostics](../eval/retrieval_benchmark.json) cover DNS failure, unreachable endpoints, certificate warnings and virtual desktop registration.

The saved [per-question export](../eval/exported_results/per_question_2026-12-21-03-30-16.csv) contains the same 30 distinct questions in each mode. The [summary](../eval/exported_results/comparison_summary_2026-12-21-03-30-16.csv) records the following results. These are prior runs using Gemini 3.5 Flash Lite. They have not been rerun against the revised application.

| Mode | Expected source in top 8 | Correct refusals | Median response time | Errors | Human reviews |
| --- | --- | --- | --- | --- | --- |
| Keyword | 20/25 | 5/5 | 3.45 s | 0 | 0 |
| Model only | N/A | 0/5 | 5.54 s | 1 | 0 |
| Hybrid | 24/25 | 5/5 | 6.73 s | 0 | 0 |

Hybrid search found the expected document for four more questions than keyword search. Median response time increased by 3.27 seconds. In EQ-03 the assistant answered a DNS forwarder and root-hints question without retrieving the expected article. Review that answer first.

The hybrid mean automated citation-support score was 0.794. The [scorer](../server/src/evaluation/metrics.ts) checks labels and word overlap and skips fenced commands. That score cannot establish factual accuracy. Complete the planned independent 0–2 ratings for correctness and clarity, inspect claim support and commands against the original passages, and retain failed cases. The benchmark does not measure support ticket reduction.

## Release checks

- Signup and resend return to the web origin or `io.infraassist.app://confirm-email`. Only a Supabase password recovery event may display the update form. Legacy signup URLs pointing to that form are guarded too.
- [Callback tests](../app/test/auth_callback_test.dart) use the Supabase client with simulated HTTP responses. They check the redirect sent for signup, resend and recovery, then process a return code and verify which session event reaches the app.
- [Flutter tests](../app/test/app_flow_widget_test.dart) simulate a confirmation, resend, expired link, password recovery, interrupted answer, account change, history search and feedback. The [end-to-end test](../app/integration_test/app_e2e_test.dart) uses fixture services.
- The public [smoke test](../server/scripts/smoke-test.ts) checks API health, anonymous access rejection, website routing and cross-origin access. It does not sign in unless given test credentials.
- For final acceptance, verify the hosted [redirect configuration](setup.md), open a fresh signup link in the browser or Android app used for registration, and verify that a separate reset email opens the new-password screen. Test all four scenarios on the deployed service and a physical Android device. No real password change or email delivery is inferred from automated tests.
