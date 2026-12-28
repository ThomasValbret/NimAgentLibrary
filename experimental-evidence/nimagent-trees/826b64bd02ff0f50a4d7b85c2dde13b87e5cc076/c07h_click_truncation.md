# C07h — Bounded recovery of a truncated decision

## Evidence from campaign 546

[Run 546](https://github.com/ThomasValbret/Omnitest/tree/13d4e4c5c8bfd19d0f21eb5f8d91f81b8aaf482c/runs/run-20261228T071306-e6a6094a349aefa6) on SDK 42e1b762 ended with 104 scored trials (7 passed, 97 failed) and 24 blocked out of 128. Of 105 available diagnostics, 49 terminated with output_truncated, 35 with max_steps_reached and 52 never requested an edit. All 7 strict passes occurred on C22D77D. Thirteen hidden checks passed, five without a final agent verification. The ledger records 2,034 physical requests and USD 12.234879 accounted under a USD 15 cap; the remaining budget did not admit all reservations. These are not invoice amounts.

| Matched contrast | Pairs | Strict passes base / variant | Invalid anchors base / variant | Accounted USD base / variant |
| --- | ---: | ---: | ---: | ---: |
| Hashline: separate / paired read | 13 | 1 / 1 | 33 / 28 | 1.410947 / 1.140735 |
| Compact: separate / paired read | 14 | 1 / 0 | 33 / 15 | 1.866519 / 1.768817 |

No pair has two strict successes, so conditional token savings on joint success cannot be estimated. 12 of 16 eight-editor blocks are complete. Across all observed diagnostics, 122 anchor refusals include 99 syntax, 17 digest, 3 ordering and 3 insertion-range errors. There were 106 malformed hunk line counts. These counts are not independent trials. Full-prompt input exceeded 45 million tokens across the campaign. MiMo ended 25 of its 28 scored runs in output truncation. No editor default is justified.

## SDK contract

The optional AgentConfig.truncatedResponseRetries (0 by default; 0..2 supported) enables fresh turns only for ordinary non-streaming, non-structured ReAct without explicit adaptation, not during answer-only finalization or a structured retry. A truncated response never executes a tool. Previous committed effects are retained; only a bounded SDK notice replaces the incomplete answer in the next model history. The private inference trace retains the received decision. The new inference consumes the same step, send, POST and monetary allowances; no transport retry on that recovery turn, no extra budget, no bypass of cancellation or uncertain effects. No change to the default path. A second truncation with the one-retry setting remains partial. Do not equate retries with verified progress.

## Campaign 547

Three pinned Click maintenance missions (C22D77D, C124DBA, C4626CA), four models (DeepSeek, MiMo, GLM and Gemma), two editors (Exact and compact Hashline with paired reads) each with recovery disabled or enabled once. 48 jobs, 32 steps, 64 tool calls, max 16,384 output tokens, 131,072 context tokens, USD 15 shared maximum, ten concurrent model calls. All other settings are held fixed within each pair; use adjacent, counterbalanced pairs. The new opt-in consumers are separate source files. Scripted controls deliberately truncate a call, then exercise the ordinary edit and verification path. Compare scored, fully priced pairs; report unscored coverage, retry counts, output truncations, hidden and strict passes and costs. The two more substantial missions remain present. One repetition is a pilot; conclusions cannot be generalized to all coding work. This lot does not solve context growth, anchor syntax or provider rate limits.
