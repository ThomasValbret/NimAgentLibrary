# C07g Click anchor presentation

## What 545 established

[Omnitest run](https://github.com/ThomasValbret/Omnitest/blob/eb26e7338ceff0dcd8603ccfffa9f788a6eeb1a4/runs/run-20261228T050117-038b6c269202edd0/report.md)
on [9ae3e9f3](https://github.com/ThomasValbret/NimAgentLibrary/tree/9ae3e9f3a9c6f39397f207cd77171cb75de449b5)
stopped at 46 of 144 admissions. The [public evidence](https://github.com/ThomasValbret/Omnitest/blob/eb26e7338ceff0dcd8603ccfffa9f788a6eeb1a4/runs/run-20261228T050117-038b6c269202edd0/evidence/manifest.json)
covers 1,124 POSTs and 4.298345 USD accounted. Of 46 admissions, 30 were
scored, six had HTTP 500 responses, nine had no final diagnostics and one
triggered a prerequisite stop. Only one six-editor block was fully priced
and scored. It contained no successful repair.

The following observations use the 37 available worker diagnostics. They
include six transport errors. The 31 complete journals are a smaller sample.

| Interface | Diagnostics | Edit requests | Applied edits | Final worktree verified | Strict passes |
|---|---:|---:|---:|---:|---:|
| Exact | 6 | 6 | 0 | 0 | 0 |
| Hashline | 6 | 23 | 0 | 0 | 0 |
| Patch | 7 | 34 | 0 | 0 | 0 |
| Compact Hashline | 6 | 36 | 7 | 0 | 0 |
| Declared | 6 | 17 | 1 | 1 | 0 |
| Separate | 6 | 20 | 4 | 3 | 1 |

Gemma applied all 12 edits. Seven compact edits came from a single trial
on C07B86A. The one strict success was Gemma using Exact through separate
tools on C22D77D. Of 124 rejected edits, 52 reported an invalid anchor,
45 an unclassified error, 13 a stale revision, seven an inapplicable patch,
six an ambiguous exact match and one incompatible strategy fields.
All 23 explicit Hashline attempts reported invalid anchors. Their finer
failure reasons were unavailable.

DeepSeek used all 64 tool calls four times and reached the step limit twice,
without an edit request. MiMo and GLM had three truncated responses across
six trials with diagnostics. Differences in coverage and task order prevent
attributing the change from [544](c07f_click_recovery.md) to output limits.

## Handling verifier exits

Gemma's separate-tool trial on C07B86A passed public verification after
adding eight lines via Patch. The hidden process returned 137. The
published trace cannot establish why it was killed. A loop under the old
equal CPU limits reproduced that status locally.

The [oracle](../../scripts/qa/click_oracle.py) now sets a 34-second soft CPU
limit and keeps the 35-second hard limit. The child status, elapsed wall
time and independent reference outcome are recorded separately. A modified
candidate receiving 152 near the soft limit is scored as a failed trial
only when the reference passes the same suite. Status 137 or an early
152 with a passing reference leaves the trial blocked and unscored. Other
jobs can continue. A failing reference, sandbox failure or unexpected host
exit retains the infrastructure stop. The existing timeout path still
requires reconciliation. Preparation checks a real loop with shortened
limits and a separate explicit 137 exit.

## Experiment 546

Four models each run [four missions](../../tests/campaigns/click/missions.json)
with eight [SDK consumers](../../tests/campaigns/click/). C22D77D, C124DBA,
C4626CA and C07B86A cover largest removed blocks of 1, 9, 26 and 2 lines.
The last reference adds 145 lines. The panel retains the six editor
interfaces and adds one paired read variant for each Hashline format.
Each pair is adjacent in its model queue with alternating presentation
order. Physical completion order remains unconstrained.

All eight use the existing SDK budget and read hints, enriched edit feedback,
a 16 KiB tool projection threshold, ReAct and no catalogue. The two
within-format comparisons change only the [read presentation](../work_tools.md).
The same full revision and verified numbered anchors are required. No
guessed correction is applied. These shared changes prevent attributing
cross-campaign differences to one setting.

The [comparison](../../scripts/qa/click_panel.py) keeps eight-way complete
blocks separate from within-format pairs. A pair needs settled usage and
two scored outcomes for the same model, task and repetition. Compare
one-sided successes, charged costs including losses, rejected anchor counts
and token differences on joint successes. Read traces distinguish paired
and externalized pages. There are 32 planned pairs and 16 complete blocks
at most. A single repetition is exploratory.

The card requests 128 trials, 32 steps and up to 64 tool calls per trial,
4,096 physical POSTs in total, a shared pool of ten concurrent requests
and a 15 USD ceiling. Preparation uses scripted SDK calls. The operator
authorizes paid execution separately.
