# C07d — one compact catalogue after two search decisions

## Evidence from 542

The [Omnitest run](https://github.com/ThomasValbret/Omnitest/tree/a408ae3eafb4d25a430f91a35b7fd4ae7602a4f4/runs/run-20261227T060006-1ec3eeba2722b8f7)
tested SDK `dc9a378c2cc38b2f583a47764e0a0385991e5dae`. All 10 evidence
files matched the manifest. The comparison and trajectories agree on all
96 trials. All 96 parent state machines have complete traces.

| Model | Strict passes / 24 | Hidden passes | Physical requests | Median requests | Accounted USD |
| --- | ---: | ---: | ---: | ---: | ---: |
| DeepSeek v4.1 Flash 1017 | 23 | 23 | 296 | 12 | 1.092759 |
| MiMo v2.6 Pro | 23 | 23 | 217 | 9 | 1.087807 |
| GLM 5.3 Flash | 19 | 20 | 322 | 13 | 0.580956 |
| GPT-OSS 120B | 12 | 13 | 1354 | 64 | 2.647462 |
| Total | 77 / 96 | 79 | 2189 | | 5.408984 |

All physical requests returned HTTP 200. Two repairs passed the hidden
oracle without final agent verification. One GLM run completed and one
GPT-OSS run hit the step limit. Among all 19 strict failures, 12 hit the
step limit (all GPT-OSS), four exhausted tool calls, two outputs were
truncated and one lacked final verification despite completion. Python
clamp had 40/48 strict passes and JavaScript affine had 37/48.

The [540 panel recovered via 541](https://github.com/ThomasValbret/Omnitest/tree/a408ae3eafb4d25a430f91a35b7fd4ae7602a4f4/runs/run-20261226T071919-3ca055585eb22398)
shares 64 cells with 542. Match model, case including delegation, Review,
declared editor, budget hints, placement and repetition. Strict passes
rose from 18 to 52, with 35 gains, one loss, 17 shared successes and 11
shared failures. Requests rose from 839 to 1466 and accounted USD from
1.837873 to 3.681242. Cost per strict pass fell from 0.1021 to 0.0708 USD.
The limits for steps, tools and requests changed together from 24 to 64.
Output rose from 4096 to 8192 tokens and SDK revisions differ. In the
full 542 panel, 63 of 77 successes executed more than 24 tool calls.
This comparison cannot attribute gains to one setting.

Recovery-only scored 39/48 versus 38/48 for omission. The paired counts
were 32 shared successes, seven recovery-only wins, six omission wins
and three shared failures. Solo, roomy and extended profiles scored
24, 28 and 25 out of 32 respectively. Only one of the 64 trials offering
delegation used it. That GLM roomy trial received two child replies and
passed. There is too little exposure to compare child policies.

## Testable observation

Replay `decision_observations` from `catalogue_decision_diagnostics.py`
over the published trajectories. Select `prior_search_decisions == 2`
and count the first requested tool in the continuation. GPT-OSS started
with another search on 77 of 118 occasions across 23 missions. The other
three models combined did so on zero of ten occasions. The older 540
panel showed 210 of 291 for GPT-OSS. Repeated decisions in one mission
are correlated. Some searches can be useful.

Replaying the credit observer with the declared 64-step limit recovers
six successful GPT-OSS missions. The projection now contains 247 reads
from 36 missions, up from 229 from 30. All 22 profiles still abstain for
lack of comparable training evidence. No learned ranking is deployed.

## 543 protocol

Cross the same four models with Python clamp, JavaScript affine and
Python threshold. Each mission requires four repairs and a verified
report. Six repetitions give 72 matched groups of three, 216 trials.
Each group holds the initial corpus and harness settings fixed.

| Arm | Placement | Normal search stage |
| --- | --- | --- |
| stable | omit | Absent |
| recovery_only | before history | Suppressed |
| search_handoff | before history | Eligible once after exactly two successful search-only decisions |

Review, declared editing, budget hints and the solo tool set stay fixed.
The model chooses the editor strategy and next tool. Limit each mission
to 64 steps, 64 tool calls and 64 physical requests. Use 8192 output,
131072 context and 2048 catalogue tokens. Ten model slots are shared.
The campaign stops at its shared 15 USD limit or the plan limits, with
at most 13824 physical requests. No paid calls are needed for preparation.

Compare strict success first, then hidden success, verification,
requests, tool use, truncation and cost per strict pass. Compare both
catalogue arms directly within complete groups and each against omission.
Report incomplete groups separately. Check actual admissions, search
continuation and transitions to reading or editing by model. Treat
exposure counts as descriptive because earlier interventions can change
later opportunities. Evaluate transfer with one family held out and
the two remaining families for selection. Language and family are
partly confounded. Leave SDK defaults unchanged.
