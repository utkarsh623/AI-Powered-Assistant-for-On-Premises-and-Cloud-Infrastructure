# InfraAssist User and Administrator Guide

InfraAssist is a strictly advisory RAG assistant for Windows Server, Azure, Citrix, networking, and virtualization infrastructure setup and troubleshooting. It cites approved documents inline (`[S1]`, `[S2]`) and **never executes commands or alters infrastructure automatically**.

---

## 1. Getting Started (All Users)

### Sign Up, Sign In & Password Reset
1. Open the hosted **Firebase Web URL** (or launch the signed **InfraAssist Android APK**).
2. Choose **Create account**, enter your name, email and a password of at least 8 characters. If prompted, open the latest confirmation link in the same browser or app. Use **Resend confirmation email** or **Change email address** if needed. A confirmed session opens the assistant.
3. Existing users enter email and password -> click **Sign in**.
4. **Password Recovery:** Click **Forgot password?**, submit your email, and open the reset link:
   - On Web: opens `/auth/update-password` to set a new password.
   - On Android: deep-links via `io.infraassist.app://reset-password` directly into the app's **Set New Password** screen.
   *(Note: Hosted Supabase free tier allows 2 transactional auth emails/hour when custom SMTP is not configured.)*

---

## 2. Standard User Workflows

### Asking Setup & Troubleshooting Questions (**Ask Assistant**)
1. Optionally select **Product** (`Windows Server`, `Azure`, `Citrix`, `Networking`, `Virtualization`) and **Version** (`2022`, `2402 LTSR`, `current`, etc.), or leave both on **All / Auto** so InfraAssist detects context automatically.
2. Click one of the starter **Demo Scenario** chips (DNS Resolution Failure, Unreachable Endpoint, Certificate Warning, VDA Registration Failure) or type your plain-language question and press **Ask** (`Enter` or Send).
3. Watch tokens stream live in **8 structured sections**: *Summary*, *Possible causes* (distinguishing observed vs. suspected facts), *Prerequisites*, *Checks in order*, *Verification*, *Cautions* (disruptive actions marked *"review with a qualified engineer"*), *When to escalate*, and *Sources*.
4. Use **Stop** to interrupt an answer. After completion, **Copy answer** copies the whole response and **Copy command** copies a single command. Check the source and review any operational changes with a qualified engineer.
5. **Quota & Reliability Notices:** Your remaining shared daily allowance (`used/limit left today`) appears in the top bar. If free-tier API hosting is waking up from idle sleep, InfraAssist displays a *"Server is waking up"* banner with **Retry**.

### Understanding Answer Status Badges
- **`Answered`** means generation finished. Check the citation status separately and inspect the linked passages before acting.
- **`Needs more info`:** Your question omitted product, version, error code, or symptom details — follow the clarifying prompts shown.
- **`Insufficient evidence`:** No curated documentation supports the query (or a prompt-injection attempt was rejected) — InfraAssist refuses rather than guessing commands, and recommends escalation.

### Inspecting Cited Passages & Submitting Feedback
- Click any source card below an answer (e.g., `[S1] DNS Client Resolution Timeouts`) to view the exact **title**, **product**, **version**, **retrieval date**, **retrieved chunk passage**, and clickable **Official link**.
- Click the **thumbs up / thumbs down** icon below an assistant message to submit an accuracy rating and optional comment.

### Managing Conversation History (**History**)
- Search loaded conversations by title, product or version. Choose **Load older conversations** to expand the search.
- Open **History** from the left rail (desktop/tablet) or bottom bar (mobile) to reload past threads, rename titles (**Edit** icon), or delete threads (**Trash** icon with confirmation).

### Privacy-First Log Troubleshooting (**Logs**)
Use synthetic/non-production logs only. Never upload real passwords or unapproved customer data.
1. Upload a `.log` or `.txt` file up to 256 KB, or paste text or load a synthetic sample and click **Redact and preview**. The raw input goes to the InfraAssist server for redaction.
   - InfraAssist validates the file type/UTF-8 content and strips passwords, private keys, API keys/tokens, JWTs, SAS keys, emails, IPs, and hostnames on-server in memory, discarding the raw buffer immediately (`Raw upload deleted`, `0 external AI calls made`).
2. **Step 2 (Inspect & Approve):** Review the extracted timestamps, log levels, error codes (`0x80090322`), Event IDs (`1014`, `1022`), and `[REDACTED_*]` placeholders. Edit lines or add an optional question if needed.
3. **Step 3 (Approve & Troubleshoot with RAG):** Click **Approve & Troubleshoot with RAG** to run defensive re-redaction + hybrid search and view cited troubleshooting guidance.

---

## 3. Administrator Workflows (`admin` role)

### Managing Knowledge Sources (**Sources (Admin)**)
1. **Upload File:** Click **Upload file**, pick a `.pdf`, `.html`, `.htm`, `.md`, or `.markdown` file, specify Product/Version (optional custom title, URL, chunk size/overlap, force reindex), and monitor real-time upload progress.
2. **Import Official URL:** Click **Import URL** and paste an HTTPS URL from the allow-listed domains (`learn.microsoft.com`, `docs.citrix.com`, `datatracker.ietf.org`, `www.rfc-editor.org`, `kubernetes.io`). Unchanged documents are deduplicated automatically by SHA-256 hash.
3. **Inspect, Edit Metadata, Reindex, or Delete:** Filter by product or status; click **Preview chunks** to browse ordered chunk headings, text, and token counts; **Edit metadata**; **Reindex** from stored raw sources; or **Delete** with confirmation dialog.
4. **Jobs, Coverage & Feedback Tabs:**
   - **Jobs:** Inspect chunk/embed progress, read error messages, and click **Resume failed job** to retry missing chunk embeddings without duplicating chunks.
   - **Coverage:** Verify document counts across products/doc types and check **Scenario Coverage** badges for all 4 thesis demo scenarios.
   - **Feedback:** Filter positive vs. negative user ratings alongside the underlying assistant model, `mode`, and `citations_verified` status.

### Running Thesis Evaluations (**Evaluation**)
1. **Overview Tab:** View grouped `fl_chart` comparisons of retrieval/grounding quality (`Hit@k`, `MRR`, `Citation Support`, `Correct Refusal`) and response latency (`Median` vs. `p95 ms`), plus run cards showing **Human Reviewer Scores (0–2)** strictly separated from **AI-Judged Scores**. Click **New eval run** to run `keyword`, `semantic`, `hybrid`, or `llm_only` benchmarks, or **Export summary CSV**.
2. **Results & Scoring Tab:** Select a run, filter failures, inspect retrieved chunk IDs and answers, click **Score (0–2)** as a human reviewer (`correctness` and `clarity` + notes), assign one of the 6 taxonomy failure labels (`missing_source`, `irrelevant_retrieval`, `ambiguous_query`, `outdated_document`, `unsupported_inference`, `unclear_instructions`), or export run CSV.
3. **Questions Tab:** Filter by `test` vs. `tuning` split or category (`setup`, `troubleshooting`, `error_message`, `unsupported`), and add reviewed benchmark questions.
4. **Chat Mode Baseline Toggle:** On **Ask Assistant**, administrators can toggle **LLM-only** vs. **Grounded RAG** to observe ungrounded vs. cited answers side by side.
