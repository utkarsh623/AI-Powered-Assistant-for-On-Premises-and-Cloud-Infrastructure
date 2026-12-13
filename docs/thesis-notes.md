# Thesis Notes (IIT Patna M.Tech. Dissertation)

- **Candidate:** Upkar Chaudhary (`PA2503MTH416`)
- **Programme:** M.Tech. in Artificial Intelligence and Data Science, IIT Patna
- **Supervisor:** Prashant Singh (Senior Solution Architect, HCL Technologies)
- **Session:** 2026–2027 (Semester III Proposal -> Semester IV Implementation & Evaluation)

## Alignment with Semester III Progress Report
1. **Demo Scenarios (Section 2.7):** DNS resolution failure, unreachable service endpoint, certificate warning, virtual desktop registration failure.
2. **Initial Corpus Domains (Section 10):** Windows Server (`learn.microsoft.com/en-us/windows-server/`), Azure (`learn.microsoft.com/en-us/azure/`), Citrix (`docs.citrix.com/`), networking, and virtualization.
3. **Evaluation Design (Section 7.3–7.5):**
   - 30-question benchmark: 10 setup, 10 troubleshooting, 5 error message, 5 deliberately unsupported (separate from tuning questions).
   - Comparative modes: keyword search, `llm_only` (without retrieval), semantic retrieval, and hybrid RAG.
   - Human scoring: 0 (incorrect), 1 (partly correct), 2 (correct) for technical correctness and clarity, reported separately from automated metrics.
   - Failure taxonomy: `missing_source`, `irrelevant_retrieval`, `ambiguous_query`, `outdated_document`, `unsupported_inference`, `unclear_instructions`.
4. **Supervisor Review Checkpoints (Section 9.3):**
   - Checkpoint 1: Initial document scope (Phase 4)
   - Checkpoint 2: First retrieval results (Phase 5)
   - Checkpoint 3: Confirmed 30-question test set (Phase 9)
   - Checkpoint 4: Evaluation findings before final dissertation (Phase 9 / Phase 13)
