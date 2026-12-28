# C06x — native inspection shell panel

## Evidence from 536

Source: Omnitest results run `run-20261225T194922-2fd8cd4296ee92c5`,
SDK dcadd10623022bca11f5373d685e9ea158925ecc, plan
1b70780d111771b722a23ab680401dbd7c73231bb0222cc9c422590d6856284d.
512 determined trials and 512 complete symbolic trajectories; 65 strict
passes, 6,539 physical requests, 13.036089 USD accounted.

| Model | First failure (64) | All failing subjects (64) |
|---|---:|---:|
| DeepSeek | 9 | 9 |
| GPT-OSS | 0 | 0 |
| GLM | 3 | 4 |
| MiMo | 17 | 23 |
| Total | 29 | 36 |

256 matched diagnostic pairs: 9 both pass, 27 report-only, 20
first-failure-only, 200 neither. Review vs ReAct: 29 review-only,
20 ReAct-only; declared vs hashline: 31 declared-only, 20 hashline-only;
budget hints vs standard: 35 hints-only, 16 standard-only;
recovery-only catalogue vs omit: 24 recovery-only-only, 19 omit-only.
These are conditional experimental contrasts, not universal policies.

On the shared first-failure configuration support (two languages, same four
models, two cognition architectures, two editors, two effort policies,
omit/recovery catalogue, repetitions 1–2), 535 passed 16/256 and 536
passed 29/256. Truncations fell from 86 to 35; tool budget terminations
rose from 84 to 117. Both the output limit and command schema changed,
so this cannot identify the separate effect of either.
Across 536, 336/512 had zero correct verified edits; 97 achieved all four
hidden repairs, 65 strict passes. 231 tool-budget and 127 step-limit
terminations, 68 output truncations. GPT-OSS reached the step limit
in 127/128 trials. These categories use the recorded run code.

## SDK and pilot

The explicit `inspectionShellModule(root)` declaration installs the existing
`workShell` native process tool with a narrow whole-tracked-worktree read grant.
Only literal Git grep and tracked-file listing are accepted. Git grep uses
one thread, no submodule recursion or text conversion. There is no model
permission to add flags, pathspecs, revisions, other executables or scripts.
The standard backend has bounded output, timeout, sanitized environment,
closed inherited descriptors and no-new-privileges. This is **not a sandbox**;
use only for a trusted repository whose tracked content may be read in full.
A separate explicitly confined shell is needed for general arbitrary commands.
No per-UID process cap is requested, because the native backend cannot enforce
it under root; the fixed Git search itself is single-threaded.

The two `mission-report-shell` case IDs have the same seed bytes, prompt,
public all-failures verifier, hidden oracle and strict editing criteria as the
existing report-only cases. They exist solely to select independently declared
SDK harnesses. The shell is optional for the model; verification still uses
the approved verifier, and workEdit still requires correct revision receipts.

512 trials, 4 models, 2 languages, 2 shell profiles, 2 cognition profiles,
2 editors, 2 catalogue arms, 2 effort profiles, 2 repetitions.
The 4096-token output ceiling, 24 steps, 10 jobs and 10 shared inference slots
remain unchanged. The new shell harnesses use just `import nimagent`.
Public diagnostics distinguish requested workShell events and completed
native-executor receipts, successful exit codes and denials; no command text,
argv or output is published. Harness graphs record the actual shell attachment.

This is a live shell-capability pilot, not a live delegation test. Child-level
evidence and live subagent evaluation remain a separate next task.
