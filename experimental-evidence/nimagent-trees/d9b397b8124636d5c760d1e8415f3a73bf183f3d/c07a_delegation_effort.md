# C07a — bounded child effort and honest reports

## 539 observations

Source 1dd5de5639630270f919dd512fba88e234e5af11, plan
5f991a47c771563a50550995a7670fd2dc97c0b9c74af10ccfbef1f5f8437ce7,
Omnitest run run-20261226T040801-501209f0667f6727, proof depth 3.

All 512 trials qualified (69 strict successes, 96 hidden-oracle passes,
71 agent-verified final snapshots, 6542 physical POSTs, 12,927,408 accounted
USD micros). In the 256 pairs, 9 both passed, 28 delegation-only passed,
23 baseline-only passed, and 196 both failed. Baseline 32/256 versus
delegation available 37/256; accounted costs 6,283,490 vs 6,643,918 USD micros.
Model-specific baseline/available counts (64 per arm): MiMo 22/23,
DeepSeek 8/10, GLM 2/1, GPT-OSS 0/3. Review 17/25 of 128, ReAct 15/12 of
128. Parent budget-hints 24/28 of 128; standard 8/9 of 128.

Only 19 of 256 offered missions produced a child trajectory; 21 children
total, all stopped-confirmed, authority-valid and fully observed, all
rsSuspended. Every child completed one read/search action and requested a
second. Twenty had one inference, one had two. None produced a normally
completed reply. Among actual-use missions 1/19 passed; 36/237 of the unused
offered missions passed. This is selection-biased, not an estimate of the
effect of using a subagent. The old 538 refused valid receipts; 539 fixes
measurement, but says little about productive delegation. Across the 539
parent missions, tool allowance exhaustion 235, step limit 125 and truncated
output 66 remain dominant terminal reasons.

## SDK contract

The existing advanced DelegationChildSpec and convenience subagentModule
can explicitly select ordinary SDK effort components for the child, without
changing the default parent or child. Guided profiles use ecBudgetHints
and ecReserveReport. The parent tool description communicates the actual
bounded allocation. Oversized tool batches are refused before any action;
the child can use a remaining turn for a tool-free evidence report.
A typed RunResult.budgetReport distinguishes an explicit suspended report
from arbitrary incomplete text; preserve it in the delegation state and
return it only after stopped-confirmed, under the existing UTF-8 reply bound.
The status remains rsSuspended, not verified or completed. No automatic
retry, new tool permission, extra allocation, or parent history inheritance.
Legacy profile retains its original tool description and response shape.

The public child proof reports terminal code, budget-report bit, observed
reply delivery/byte count (nullable when not correlated with the completed
parent action), separate journal/context and actual reserved/consumed
counters. No reply prose, private paths or provider credentials are exported.

## 540 experiment

512 trials = four cloud models × two programming languages × four profiles
× two cognitive architectures × two editors × two catalogue profiles × two
repetitions. Parent budget-hints fixed (prior panels favored it); parent
24-step/POST/tool ceilings, mission, files, oracle, and provider are unchanged.
All four variants share identical corpus editions.

1. No child tool.
2. Legacy child: two inference/POST slots, one tool, no effort guidance.
3. Guided child: same allocation, explicit budget hints and reserved report.
4. Roomier guided child: four inference/POST slots, three tools; identical
   guidance and report contract. Slots are reserved within the same parent
   ceilings, never added or refunded.

4 models, 10 concurrent model calls, USD 20 hard maximum. Each profile has 128
trials. Compare 2 vs 3 for guidance/report contract at equal allocation,
3 vs 4 for resource allocation given guidance, and 1 vs others for availability.
Do not score a suspended report as a complete child or parent mission. Study
actual utilization, delivered observations, denial/terminal reasons, cost,
hidden verification, and strict parent success. Do not select a universal
winner from two task families alone.
