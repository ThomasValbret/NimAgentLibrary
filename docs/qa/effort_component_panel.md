# C06t — catalogue, effort-component ablation and historical evidence

## Retrospective (published results, not a pooled A/B test)

Source: Omnitest results tree
[abbcc35f384e7097c815df588609ee1e2d371fca](https://github.com/ThomasValbret/Omnitest/tree/abbcc35f384e7097c815df588609ee1e2d371fca/runs).
Twenty detailed comparison reports (cards 505–531, excluding runs without
a comparison) were recovered. Card 531 proof: the ten manifest files
checked by length and SHA-256, source 1f037438e0ec8f04e2006e47ae8defeedf0ebf45.
Earlier 501–503 and some interrupted/blocked or non-catalogue runs lack
comparable cells in that published tree. Use the existing historical
notebook for those investigations; do not impute missing trials.

| Panel | Strict | Interpretation |
|---|---:|---|
| 505 directed code/documents | 493/900 | Gemma 0/300 strict but 287/300 recoverable; format is not reasoning quality. |
| 510 long directed | 121/360 | DeepSeek 87/120, GPT-OSS 34/120; task length matters. |
| 514 autonomous mission | 11/360 | Autonomy creates another failure regime. |
| 516 autonomous document navigation | 35/270 | Gemma 0/90 strict, 90/90 recoverable. |
| 517 repair | 185/600 | DeepSeek history/progressive 19/40 versus omit 14/40; Gemma decision/progressive 30/40 versus omit 16/40; GPT-OSS omit 21/40 versus history/progressive 12/40. |
| 518 multilingual repair | 196/594 | DeepSeek history/objective 39/66 vs omit 32/66; GPT-OSS objective 10/66 vs omit 58/66. |
| 522 relational | 132/396 | DeepSeek relational 29/44 vs omit 28/44; GPT-OSS 3/44 vs omit 26/44. |
| 523 coverage | 136/396 | DeepSeek coverage 34/44 vs omit 18/44; GPT-OSS 5/44 vs omit 31/44. |
| 524 handoff | 138/396 | DeepSeek handoff 32/44 vs omit 21/44; GPT-OSS 1/44 vs omit 43/44. |
| 526 phase-aware repair | 225/440 | DeepSeek handoff 34/44 vs omit 19/44; GPT-OSS recovery 37/44 vs omit 35/44. |
| 527 mixed regimes | 497/1200 | Repair: DeepSeek progressive/history 20/24 vs omit 11/24; GPT-OSS recovery 17/24 vs omit 20/24. Directed and autonomous navigation must be analyzed separately. |
| 529 MiMo editors | 55/144 | Declared 27/36, exact 17/36, patch 11/36, hashline 0/36 before LF correction. |
| 530 editor panel | 281/900 | Hashline MiMo 17/36 versus 0/36 historical matched conditions; no LF-only postimage discrepancy. |
| 531 effort panel | 363/864 | 423 determined pairs: 160 → 200 strict, inputs 29.08M → 22.28M, costs USD 7.430308 → 5.849993. |

Reported strict successes across panels have unlike denominators, corpus
and revisions; they are descriptive. No raw strict rate is a causal trend.
On 141 cells common to 530 and both 531 modes with all three outcomes
resolved: 51 → 59 (standard) → 62 (full effort); DeepSeek 14→25→24/36;
GPT-OSS 5→5→18/36; MiMo 30→26→19/36, Gemma 2→3→1/33. This explicitly
limits the conclusion of an overall MiMo gain; even repeat observations of
the same frozen conditions may vary across execution dates.

531 confirms the long-running result: DeepSeek handoff helps in autonomous
repair (33/36 standard, 28/36 full effort, omit 13/36 and 22/36);
GPT-OSS full effort favors recovery/omit (20/36 and 19/36, handoff 6/36).
The first empirical family-transfer evaluation scored 228 blocks:
137 selected versus 118 omit (+19), concentrated in DeepSeek
(60 vs 35 of 72). MiMo transfer lost six successes. This is not a
trained NimML policy and it is not authorization for global deployment.

### Closure/telemetry

531 full policy removes 110 observed post-final-verification requests,
but produces 111 refused calls during finalization (none already verified
final; 4 hidden-oracle successes) and 64 authority suspensions. Completion
failures remain predominant. In the 146 tool-withholding policy decisions,
the public mode was null because the publisher allowed enum identifiers
rather than the actual runtime values. The new publisher canonicalizes
`none`, `answer`, `budget_report` and recognized historical enum aliases;
unavailable or unknown mode remains null. Replaying all 864 historical
trajectories reproduces the old comparison exactly and counts all 146
historically missing modes as unknown, not retroactively reconstructed.
Objective/cycle exposure reports now keep editor and effort separate;
the historical 531 objective report reaggregates to 1180 strata.

## Controlled next panel (card 532)

The SDK now permits explicit `effortComponents` (empty by default).
Legacy `budgetAwareEffort=true` is the unchanged full policy; no default,
permission, hard budget, host readiness or verification oracle is changed.
All nonempty policies check known depleted inference/POST and unresolved
effects; guidance-only does not withhold the last tool schema. The SDK
authority dispatcher is always active. Without the optional extra stop,
ordinary ReAct can move to other authorized actions after a denial;
this is not authority escalation. The explicit read-recovery routing
policy still needs its own qualification and is not implied by this panel.

Six cumulative declared configurations, giving five adjacent comparisons
plus four additional comparisons against standard (nine total):

1. standard;
2. budget_hints: ecBudgetHints;
3. read_guidance: plus ecReadHints;
4. reserve_report: plus ecReserveReport;
5. guarded_report: plus ecAuthorityStop;
6. budget_aware: plus ecStagnationReport (legacy full policy).

Adjacent contrasts estimate the incremental contribution conditional on
preceding components, not every possible factorial interaction.
Comparison v2 reports planned, resolved and settled-usage support,
strict/hidden/verified outcomes per pair, model, and configuration.
The previous two-mode report remains byte-equivalent in data.

Four models (DeepSeek, GPT-OSS, Gemma, MiMo; no Beam), ReAct only for
this causal panel (largest signal in 531), Hashline and declared, catalogue
omit/handoff/recovery_only, six effort modes, four distinct semantic
families (Python clamp, threshold, floor; TypeScript affine), two
repetitions: 1152 trials, 36 exact SDK-only harness sources (24 new),
192 complete scheduled six-mode blocks; 384 catalogue matched blocks.
Each held-out family can receive up to six training blocks from the
other three families. This still does not satisfy five same-family
training blocks. Same 16-step/request limit, 18432 physical POST ceiling,
USD 20 accounted cap, ten test slots and independent named model-request
capacity ten. Actual completion is not guaranteed under the cost cap;
unresolved pairs remain unknown. No source fixture, mission or oracle
is in an agent harness. The full preflight tests all twelve editor/effort
combinations using real SDK with scripted provider.

This lot isolates the factors before introducing a different context
policy, including a separate long-mission shell/subagent experiment.
The panel is still small autonomous code repairs; not a claim of
qualification for full project engineering, documentary agents,
subagent coordination, or deployment of learned runtime policies.
