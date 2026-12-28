# C06w — public diagnostic reporting and bounded delegation declaration

## Observed campaign 535

Source: Omnitest results, run `run-20261225T183049-93279d013c48c604`,
SDK b516dacb5675e258125f6097674aa9a0a62fcec5,
plan 11ba5a801540e6ff043c1ecd2c78f8de61cb7ac428bcb69d218ed097675c182f.
576 determined jobs and 576 complete trajectories, 136 strict passes,
6,750 physical requests, 12.312552 USD accounted.

| Model | Named Python (2 repairs) | Autonomous Python (4) | Autonomous JS (4) |
|---|---:|---:|---:|
| deepseek-v4.1-flash:1017 | 43/48 | 4/48 | 3/48 |
| gpt-oss:120b | 13/48 | 0/48 | 1/48 |
| glm-5.3-flash | 24/48 | 0/48 | 2/48 |
| mimo-v2.6-pro | 34/48 | 5/48 | 7/48 |
| Total | 114/192 | 9/192 | 13/192 |

327/384 autonomous four-target runs had no correct verified edit.
For these long tasks, paired review vs ReAct: 17 review-only successes,
3 ReAct-only, 1 both, 171 neither; budget hints vs standard: 9 and 9
exclusive successes, 2 both; declared vs hashline: 13 and 9 exclusive successes.
Across the full campaign 163 traces reached output truncation, 133 tool-budget
and 118 max-step terminations. These measures are not independent.
Earlier campaigns 533 (567/1152) and 534 (446/1024) used different panels;
their pooled rates cannot estimate the isolated effect of catalogue placement
or architecture. The short and long cases in 535 differ both in target count
and disclosure: their rates cannot isolate either factor.

## Next experiment

Compare the existing first-failure verifier with a report-all public
verifier using identical Python/JS repository bytes, tasks, hidden samples and
strict success criteria. The report lists each subject with a failed public
assertion once, in sorted order. No expected constants, paths, hidden samples
or answer are returned. Both modes execute native host-owned reconstructed
arithmetic in the target language; the existing candidate syntax restrictions
remain. No new write permission is granted by advertising host-approved
command identifiers and roles in the workCommand schema.

Use four models, both cognition architectures, both editing strategies,
omit vs recovery-only catalogue, both effort policies and two repetitions.
The 4096-token completion ceiling is uniform within this experiment, while the
previous default 2048 remains unchanged for existing plans. Therefore compare
matched arms within the new campaign, not as a pure before/after causal test
against 535. Budget ceiling 20 USD, 10 simultaneous campaign jobs and
10 shared inference slots (Omnitest separate controls). Budget exhaustion may
censor completion; do not score unsubmitted trials as failures.

The bounded subagent module is separately exercised by a scripted SDK fixture
with a real child session, scoped evidence, and shared limits. This campaign
does not measure live child delegation or general shell actions, and must not
be interpreted as doing so; they require child-level evidence capture and
a separate matched tool-capability panel.
