# C06z — independent delegation qualification

## Observed evidence, 26 December 2026

* 537 (source `0e8a368be9dba5420c0ad1471dafdef1e35004ed`, plan
  `d06693d1c7cd4d0eb0d4eb4a9fc8e1be61dd0bbc58d043bf2255053211722ae8`):
  512 qualified trials, 104 strict successes, 132 hidden-oracle passes,
  6390 physical POSTs, 12,357,284 accounted USD micros. The 256 matched pairs
  differ only by the explicit shell profile: both passed 20, shell-only passed
  35, baseline-only passed 29, both failed 172. Budget-hints baseline 32/128,
  shell 48/128; standard baseline 17/128, shell 7/128. Baseline 6,673,929
  versus shell 5,683,355 accounted USD micros. Availability of a tool is
  not randomized actual tool use, and these two task families do not establish
  a universal effect.
* 538 (source `2fc8caca7daa1725dc058672ace90a5f2aad343d`, plan
  `68d9fd074fbccd93bcde7d3188a966b6a64f94d287eea561ff4cfa21571dc20a`):
  200 receipts for 512 planned trials: 190 qualified (42 strict passes),
  one invalid worker receipt, nine indeterminate, 312 not seen; 2436 physical
  POSTs and 4,996,476 accounted USD micros. No accepted child trajectory.
  Of the 62 fully qualified matched pairs, 7 both passed, 7 delegation-only
  passed, 8 baseline-only passed, 40 both failed. The published invalid
  trajectory shows a completed consultWorkspace action and delegation events.
  It lacked the original private receipt validation error; the exact exception
  is not recoverable from the published report.

The actual SDK's read-only child does not install its parent's catalogue module.
A deterministic child run on each language and both parent placements reproduces
the previous qualifier error, "Actual SDK catalogue placement differs from the
frozen arm", with a real private receipt. The corrected qualifier accepts all
four while still rejecting incorrect parent layouts, unknown/unverified stages,
and contradictory child authority. This is a demonstrated defect consistent
with the 538 interruption, not a reconstruction of its unavailable exception.

## Contract

* The parent is qualified against the frozen placement. A verified child stage
  is qualified against its own observed manifest shape, not the parent layout.
  Parent authority and independent repair verification remain mandatory.
* Child journals and context manifests remain separate for learning; parent
  catalogue exposure aggregates exclude child stages. Total physical cost
  and inference usage continue to include the child.
* An invalid receipt halts the campaign as before. A closed-vocabulary
  qualification detail is published in trace and summary, without raw
  exceptions, paths, prompts, keys, or responses.
* Before authorizing a delegation plan, the real deterministic SDK -> worker
  receipt -> host qualification -> independent workspace verification path
  is exercised for each selected delegation case and catalogue profile.
  CI also verifies that the accepted child journal and its two manifests
  survive the sanitized depth-three projection. No provider traffic.

## Next campaign

539 repeats the frozen 538 design (512 trials, four models, 20 USD maximum,
ten model slots). Preserve the two repetitions and the matched parent
configurations; do not combine this diagnosis with changes to the agent's
cognition, editor, or prompts. Compare use versus non-use descriptively,
and compare the matched availability arms for the actual experiment.
