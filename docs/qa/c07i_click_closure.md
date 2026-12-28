# C07i — Click closure ablation and diagnostic coverage

## Observed card 547

[Published Omnitest evidence](https://github.com/ThomasValbret/Omnitest/tree/edd984f603f756587f3b3b19bca5e694a349f5af/runs/run-20261228T142924-eb206b7895f78460), SDK 0dc23c0b551b6d9ed67cb4e72728816244189c16. All 48 scheduled rows exist: 2 strict passes, 45 failures, 1 indeterminate. Five hidden checks passed, six final agent verifications observed; 25 output truncations, 13 step ceilings, one provider error. 887 physical POSTs, USD 7.260202 accounted (not invoice), 47 complete usage rows. Reporting code execution_unqualified; not a preparation failure. One missing priced pair must remain excluded.

| Mode | Strict | Hidden | Truncated | Observed retries | No edit request | Accounted USD |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Exact | 1/12 | 3 | 7 | 0 | 6 | 1.476189 |
| Exact + retry | 0/12 | 1 | 6 | 7 | 7 | 2.226855 |
| Compact inline | 0/12 | 0 | 7 | 0 | 8 | 1.517997 |
| Compact inline + retry | 1/12 | 1 | 5 | 5 | 4 | 2.039161 |

23 of 24 retry pairs are eligible; one original-only and one variant-only strict pass, no joint strict pass. The variant-only successful run did not use a retry. The no-edit counts describe reported requests; indeterminate usage is not a classified failure. The single repetition is exploratory. One DeepSeek Exact run achieved a hidden pass without final verification and exhausted 32 decisions; its reported per-inference prompt grew from 921 to 50,212 tokens. Do not equate this example with all failures.

## Card 548

Reuse two public SDK consumers, with a single additional component ecReserveReport in each candidate. No truncation retries in any arm; no change to default SDK behavior or editor semantics. The reserve policy can withhold tools during the last admissible report opportunity; it does not certify completion, add budget or waive hidden/public verification. Keep catalogue omitted, ecBudgetHints and ecReadHints in all arms, identical host permissions and public smoke/hidden checks. Same three historical Click tasks spanning the three edit-size strata, four models, two repetitions, four modes, 96 jobs; 32 steps/POSTs and 64 tool calls per job, 16,384 output and 131,072 context tokens, USD 20 shared ceiling, 10 concurrent model calls. Adjacent pairs counterbalanced. More jobs than card 547 can be censored by the shared budget; report coverage rather than imputing results.

Pair comparisons are restricted to resolved fully priced trials. The added marginal funnel reports observed denominators and positive counts for edit request, changed files, hidden pass, final verification, completion and strict success; unknown observations are not false. The historical comparison schemas and controls remain unchanged. No raw arguments/source contents added to public evidence. Compare cost and successes separately and cost per strict success including failures, not just tokens among joint successes. Preserve all earlier receipts.

Preflight: run Python Click tests, compile the exact worker and exercise every consumer through the existing alternative repair, stale revision, invalid anchor and independent verifier controls before authorization. Verify the frozen plan and card generation on the server. No cloud run is authorized by this change.

Next independent factors: bounded/redundancy-aware read projection, stagnation policy, explicitly authorized shell inspection, and Ollama reasoning suppression. The gateway currently validates reasoning effort per lane; do not silently override it in the consumer. Do not infer the remote model honors think=false without a separate verified experiment. No new shell or projection behavior in this lot.
