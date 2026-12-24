# InfraAssist reliability and answer review

## December 25 follow-up (India)

The [first hosted run after shared daily quotas](hosted-d2c4d2b.json) on commit `d2c4d2b` used 30 documents and two concurrent test users. All 25 in-scope answers included their expected reference, and the five unsupported requests were declined. Median first text was 2.53 s, median completion 5.33 s and p95 7.15 s. The automated judge gave 1.80/2 for correctness and 1.68/2 for citation support. It still flagged missing steps and evidence, including DNS forwarding and Azure network prerequisites. The earlier trials below retain their original labels and reviewer batches.

An earlier local trial against the real providers encountered two quota failures out of 30. The deployed version added a single bounded retry for explicit short rate-limit windows. This hosted run did not trigger that path. Local tests exercise short and long waits, user isolation and admission control. A 100-request synthetic burst admitted six immediately, queued twelve and rejected 82 before generation. A separate production check handled ten simultaneous authenticated profile reads. These tests do not establish the maximum number of simultaneous live model generations.

**Decision on 23 December 2026 UTC** — keep access limited to a monitored beta. The latest full trial completed all 30 requests. It delivered 24 in-scope answers, declined one in-scope question and correctly refused five unsupported requests. A separate six-question check encountered a terminal provider error. Two independent human assessments are pending.

## Hosted trials

Each row is one run of the [same 30 questions](../questions/benchmark_30.json) on Render using two concurrent test accounts. Five questions deliberately lack evidence. Raw failures stay in the linked records. Times include failures and use the nearest rank for p95.

| Trial | Documents | Completed | In-scope answers | Expected refusals | Terminal failures | Median / p95 total | Median first text |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| [Baseline](baseline.json) | 22 | 29/30 | 23/25 | 5/5 | 1 | 9.24 / 11.84 s | 3.74 s |
| [Expanded corpus](retest.json) | 28 | 26/30 | 21/25 | 5/5 | 4 | 5.60 / 13.70 s | 2.49 s |
| [With interrupted stream recovery](release.json) | 28 | 30/30 | 25/25 | 5/5 | 0 | 7.57 / 10.83 s | 2.73 s |
| [Current deployment](current.json) | 30 | 30/30 | 24/25 | 5/5 | 0 | 4.77 / 18.01 s | 2.72 s |

The earlier review batch `a3ed88f97312` used backend `2940529`. EQ-04, EQ-06 and EQ-10 recovered after discarding a partial draft. A first text timestamp may refer to a discarded draft. Before any output, a transient overload can trigger a backup model. The generation budget caps retries. The corpus, code and provider conditions varied between runs. These samples cannot establish an uptime guarantee or causal speed improvement.

In that earlier batch the expected source URL occurred in 24 of 25 in-scope citation lists. EQ-25 missed its reference. The server verified citation labels on 24 of 25 answers, with EQ-16 flagged. URL matches and valid labels alone cannot establish that the source supports each instruction.

### Current deployment

On backend `58e6683` the index grew to 30 documents and 434 chunks, including Windows ping and Citrix technical documentation. The server now strips prompt wrappers incorrectly presented as citations and asks the model to cover each part of a question.

- A targeted six-question check produced four answers (EQ-04, EQ-16, EQ-19 and EQ-24), one in-scope abstention (EQ-25) and one terminal provider overload after a partial restart (EQ-20). The latter succeeded on the next full run. These six selected cases are separate from the benchmark.
- The [current full trial](current.json), batch `ea5668b6ee22`, ran with two fresh accounts. All 24 delivered answers passed the label check. The expected URL appeared in 24 of the 25 in-scope source lists, including the abstention. EQ-25 still missed the reference. The first two requests took 21.80 and 18.01 seconds. Watch tail latency even when the median is low.
- EQ-16 retrieved a general introduction to ping without the relevant MTU options and declined to supply a procedure. EQ-04 omitted the Blob DNS value despite a matching string in passage S5. EQ-19 lacked direct Kerberos passages. EQ-25 retrieved WinRM guidance without the expected root CA document. Review retrieval coverage and multi-part answers on new examples before broad distribution.

## Automated review

A separate Gemini call received the question, coverage checklist, answer and evidence passages without the generator's name or verdict. Flash Lite 3.1 evaluated 3.5 responses and rule-based refusals. The script selects 3.5 for a 3.1 fallback answer. Both models share a provider and may share errors. The checklist itself can be incomplete. Preserve the grades for comparison and inspect disagreements manually.

| Trial | Correctness / 2 | Clarity / 2 | Citation support / 2 |
| --- | ---: | ---: | ---: |
| Baseline | 1.724 (29) | 1.966 (29) | 1.667 (24) |
| Expanded corpus | 1.846 (26) | 2.000 (26) | 1.818 (22) |
| Stream recovery | 1.833 (30) | 2.000 (30) | 1.760 (25) |
| Current deployment | 1.833 (30) | 2.000 (30) | 1.692 (26) |

In the current trial, the second model gave partial citation support to EQ-04, EQ-06, EQ-09, EQ-16, EQ-18, EQ-19, EQ-20, EQ-25. Five of these also received partial correctness scores. The grader timed out once each on EQ-08 and EQ-25 and completed both on retry. These two grading delays are outside the chat timings.

The judge gave EQ-27 a support score of 2 for a refusal without cited sources, while four comparable refusals received N/A. The table retains raw grades, including that inconsistency and the EQ-16 abstention. Restricting the calculation to the 24 delivered answers gives 41/48 points, or 1.708/2 for support.

Numbers in parentheses count ratings. The scale awards 0 for incorrect, unclear or unsupported content, 1 for partial quality and 2 for full credit. Terminal failures have no ratings. A refusal without technical guidance can receive N/A for support. Means are ordinal summaries. They are unsuitable as accuracy percentages.

In the earlier stream recovery batch, reviewers should check EQ-04 for Azure Blob DNS details, EQ-16 for MTU diagnostics, EQ-19 and EQ-24 for Citrix identity and connectivity checks, EQ-20 for certificate binding commands and EQ-25 for root CA validation. The baseline EQ-05 judgement also warrants comparison with the [Azure CLI command reference](https://learn.microsoft.com/en-us/cli/azure/network/private-endpoint/dns-zone-group?view=azure-cli-latest).

## Two independent human reviews

1. Give each reviewer only their own offline HTML file from `private/current/`. Keep the automated results and the other reviewer's ratings hidden until submission. Each form uses a different question order. The answers and cited passages are identical across forms.
2. Open locally in a browser. Score correctness, clarity and citation support for every response. Record the problematic claim, passage and correction for any score below 2. Flag unsafe commands explicitly. Do not run the commands. Use **Save draft** and **Load draft** to resume, then **Export scores** when complete.
3. Keep both original JSON exports private. From the repository root run `python eval/review/build.py current --compare A.json B.json`. The tool checks the batch, distinct reviewer slots, item coverage, scores and explanations. It prints paired means, exact agreement and IDs to discuss. N/A pairs are excluded from that dimension. Resolve disagreements separately and preserve both initial scores.

## Repeat the checks

Use Node 24 with the server dependencies installed and Python 3.11+. The local concurrency check uses simulated streams, retrieval and storage. It exercises 40 simultaneous cases including five overloads and five interrupted drafts. It does not measure public peak capacity.

```powershell
Set-Location server
npm.cmd run build
node.exe ../eval/review/concurrency.mjs
```

The following commands use live quotas, synthetic questions, privileged test-account management and the configured Gemini key. Use an authorized server environment and a fresh folder for each run. The collector removes temporary accounts in a finally block and verifies removal. Confirm both cleanup messages, especially after an interruption. The grader submits only benchmark material and passages from approved URLs. Keep captures and credentials private.

```powershell
# From server/
$env:REVIEW_DIR = '../app/build/independent-review-new'
node.exe --env-file=.env ../eval/review/collect.mjs --live
node.exe --env-file=.env ../eval/review/grade.mjs --grade
Set-Location ..
python eval/review/build.py new --folder app/build/independent-review-new
```

The builder writes the named summary and private forms. Use a unique label to preserve the published records. Run `node.exe eval/review/check-forms.mjs` against the current forms to test rendering, blind scoring, notes and draft restoration. Only the scripts and score summaries are tracked. A new live run can produce different answers. For final evaluation use unseen questions and separate reviewers, then measure sustained traffic at the intended concurrency in staging.
