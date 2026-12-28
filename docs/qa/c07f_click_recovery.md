# C07f Click recovery pilot

## What happened in 544

The [Omnitest run](https://github.com/ThomasValbret/Omnitest/blob/250b10a0f3b7c349ebc8fa3e8f309570aefd6c18/runs/run-20261227T211730-7a78f625e5e7fbe0/report.md)
tested [0b507ca1](https://github.com/ThomasValbret/NimAgentLibrary/tree/0b507ca155029945ce8f6a76282be12473f68867).
The [evidence inventory](https://github.com/ThomasValbret/Omnitest/blob/250b10a0f3b7c349ebc8fa3e8f309570aefd6c18/runs/run-20261227T211730-7a78f625e5e7fbe0/evidence/manifest.json)
covers 51 admitted trials, 787 POSTs and 2.198759 USD accounted. Of 576
planned trials, 39 failed, one was invalid, 11 were indeterminate and
525 never ran. Two indeterminate trials had provider errors. Nine lacked
final diagnostics. No hidden pass was recorded among 42 observed verdicts.
Only three of 96 model and mission blocks met the six-editor matching rule.
None came from the largest replacement band. A cost per success and an
editor ranking are unavailable.

| Model | Trials with diagnostics | Terminal observations |
|---|---:|---|
| DeepSeek v4.1 Flash | 12 | 12 tool budgets exhausted at 24 calls, zero edit requests |
| MiMo v2.6 Pro | 6 | 6 truncated outputs at 8,192 tokens |
| GLM 5.3 Flash | 8 | 8 truncated outputs at 8,192 tokens |
| Gemma 4 31B | 16 | 12 step limits, 2 provider errors, 2 completions with failed hidden checks |

Across 40 complete journals, 79 edit requests yielded eight applied edits
in five trials. Two trials verified their final worktree. The GLM Hashline
trial on C07B86A applied an edit and had no public verification receipt.
Its hidden check triggered the prerequisite stop. The published trace
omitted the process exit and exception. The original cause remains open.

## What the verifier can distinguish

On C07B86A, breaking a module imported by the pytest configuration can
produce exit 4 before tests run. The old host mapped that to a failed
prerequisite. The [oracle](../../scripts/qa/click_oracle.py) now checks
for a changed checkout and a Click traceback while loading conftest. Only
that signature triggers a fresh isolated run of the same suite against the
pinned reference. A passing control makes the candidate a failed trial.
The public command can then guide a repair. No model request is replayed.
Unknown exit 4, failed controls and isolation failures still block scoring.
Timeout handling stays separate.

The [observer](../../scripts/qa/campaign_trace_evidence.py) exports bounded
exit codes, verdict category, counts of rejected settled edits and source
change counts. Contract denials remain separate journal events. The final
and reference diffs each have total lines removed and added, and the largest
old and new hunk lengths at zero context. These are net changes. Repeated
rewrites can cost tokens even when the final diff is empty. The projection
excludes source, paths, command output and arguments.

## Campaign 545

The [pilot](../../scripts/qa/click_panel.py) keeps the [six consumers](c07e_click_editors.md)
and four Cloud models. Each model sees the same six tasks with each editor
once, yielding 24 matched blocks and 144 planned trials. ReAct, disabled
catalogue, public smoke tests, hidden regression files and strict scoring
are shared. The size band is the largest contiguous removal in the reference
diff. The actual candidate size is an outcome.

| Mission | Topic | Largest historical removal |
|---|---|---:|
| C22D77D | Help option hint | 1 |
| C124DBA | Fish completion | 9 |
| C4626CA | Non-string choices and enums | 26 |
| C07B86A | ANSI paragraph wrapping | 2 |
| C5B60D2 | Path-like editor arguments | 5 |
| C262682 | Stream ownership | 12 |

The pilot allows 32 steps, 32 physical POSTs and 64 tool calls per trial.
The model context is 131,072 tokens with up to 16,384 tokens reserved per
output. The campaign caps are 4,608 POSTs and 15 USD. The project requests
ten concurrent workers using the shared Ollama inference pool. Operators
approve the exact prepared plan separately. The original 544 card remains
frozen.

Preparation includes the before and reference tests, public smoke checks,
two deliberately broken candidates and a stale revision followed by a
valid alternative solution through every consumer. These checks use no
cloud inference. Interpret the live pilot as a feasibility check. Several
limits changed together, and each size band contains only two tasks.
