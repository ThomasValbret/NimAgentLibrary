# Historical editing evidence

Source revision 7f697025fa2a1d4211f68031e262c4f9baf57ca4. The companion CSV joins the accepted report by session and SHA-256 to the private raw journal and actual final file. All 120 reports matched and all final file verdicts were reproduced against the independent byte oracle. One additional journal belongs to a superseded attempt. The 120 fresh sessions account for 454 POSTs. Reproduce the audit from the repository root.

```sh
python3 examples/comparison/audit_editions.py /tmp/nimagent-ten-run --output /tmp/trials.jsonl --matrix /tmp/matrix.csv
cmp /tmp/matrix.csv docs/qa/adaptation-audit.csv
```

The detailed export links assistant message IDs, canonical argument hashes, tool call IDs, dispatch event IDs, logical result codes, context manifests, schema sizes and prompt fingerprints. The private records retain the original arguments, projected and raw tool results and assistant text. Initial history is empty in every report. Worker source and run settings identify generation parameters and tool definitions. The manifests and inference starts establish SDK-side schema accounting. Exact wire payloads, template execution on the server and a historical model digest for every trial cannot be independently reconstructed. Local-model catalog quantizations describe the catalog observation. A timeout leaves the remote outcome unknown.

|Model|Patch exact / POSTs|Hashline exact / POSTs|Median elapsed seconds Patch / Hashline|
|---|---:|---:|---:|
|Qwen2.5-Coder 7B|0 / 10|0 / 10|22.2 / 65.5|
|GPT-4.1|4 / 47|6 / 38|6.0 / 4.1|
|Luna|8 / 40|7 / 29|7.3 / 3.9|
|Gemma 4 E2B|1 / 52|0 / 49|128.5 / 91.3|
|Qwen3.5 4B|0 / 52|2 / 39|47.6 / 48.7|
|Ministral 3B|0 / 50|0 / 38|28.1 / 24.9|

Elapsed medians include failures. Consult each CSV row for per-task latency, ordered tool observations and verdict. On GPT-4.1, only Hashline succeeded on middle insertion, repeated sections and moving a block. Only Patch succeeded on separated ends. Neither solved appending, Unicode or twelve replacements. On Luna, both solved insertion and twelve replacements. Only Patch solved repeated sections, Unicode and separated ends. Only Hashline solved appending and moving a block. These are single paired observations.

## Mechanisms

* Qwen2.5-Coder returned a JSON object naming an action in assistant content on 18 first replies. Two other requests timed out after 900 seconds. There were zero structured requests. The offline Ollama protocol fixture distinguishes text and native calls and checks the outgoing tools field. The records cannot distinguish a model preference from server template behavior. A bounded reminder is testable. Executing assistant prose would bypass the tool protocol.
* Qwen3.5 received 36 missing-final-LF, two hunk-count and one missing-header refusals in 39 Patch attempts. With Hashline, 11 anchors were refused and eight edits applied. Six sessions applied edits and still missed the exact target. Strict refusal, explicit format feedback and stopping identical failed proposals are separable interventions.
* Gemma trial-3RhXKtyZ performed search, read, two header refusals, one hunk-count refusal and an applied edit. The exact file passed while the run suspended. Six Gemma arms truncated. Four Hashline calls were refused by schema validation before execution. Treating every completed dispatch or final answer as business success would mislabel these cases.
* Ministral applied eight Hashline edits and achieved zero exact files. Two command requests across the corpus encountered command policy refusals. Evidence does not justify expanding either permissions or limits.

GPT-4.1's footer tasks both took three POSTs. Patch rejected unknown diff
metadata (4.238 s); Hashline applied an edit that failed the oracle (3.435 s).
On the block move, GPT-4.1 spent six POSTs and 10.364 s in the failing Patch
arm, versus four POSTs and 4.034 s in the passing Hashline arm. Luna's
separated-ends Patch arm recovered from a stale revision with another read
and edit (five POSTs, 7.921 s). Its Hashline edit applied after one read but
failed the oracle (three POSTs, 3.766 s). These trajectories distinguish a tool
contract failure, a successful repair and a technically accepted wrong answer.

## Event definitions and prevalence

Labels may overlap. A dispatch completion with an editor refusal is still a failed edit. Counts below are trials, not requests.

|Label|Observable predicate|Count|
|---|---|---:|
|no_tool_call|Assistant reply present, no structured action in any turn|18|
|premature_final_answer|Completed text response and independent oracle false|46|
|invalid_arguments|Schema refusal from dispatch|3|
|invalid_patch|Patch parser refusal|36|
|patch_unapplicable|A proposed patch could not apply|5|
|invalid_anchor|Exact anchor check failed|14|
|stale_revision|File revision check failed|4|
|mandate_denied|Unapproved command refused|2|
|repeated_failure|Same argument digest and refusal since preceding confirmed write|24|
|edit_applied_wrong_result|At least one confirmed edit and final bytes unequal|22|
|incomplete_edit|Nonempty strict subset of expected line changes, with no extra line change|0|
|budget_exhausted|Recorded step ceiling|35|
|output_truncated|Provider length stop recorded|9|
|provider_error|Inference failed at provider boundary|5|
|accounting_refusal|Controller refused reservation or settlement|2|
|timeout|Explicit transport timeout|2|
|verified_success|Oracle passed, run completed|25|
|verified_but_run_suspended|Oracle passed, run suspended|3|

Reserve wrong_tool for a demonstrable conflict with a declared required capability, ambiguous_target for an explicit ambiguity refusal and unknown_outcome for missing evidence of an effect. A plausible but unhelpful action alone cannot establish intent. No raw tool arguments or file contents are included in the CSV. These tasks are development evidence. They cannot qualify a model-wide preference.

## Request evidence

The accepted population contains 454 inference starts, 449 inference completions,
373 tool requests, four dispatch denials, 369 completed dispatches and 120
independent verification events. The first measured schema size was 1,612 or
2,032 bytes. Later calls could expose the standard artifact reader. The detailed
export includes inference action and manifest IDs, prepared schema byte counts,
controller-settings fingerprints, read and edit result fingerprints and
observed revisions. Fields labelled controller settings describe preparation;
some older worker binaries predate the six-thread setting. The native Ollama
worker used a configured 4,096-token input context and a 768-token output cap.
The hosted worker used Chat Completions function schemas and a 768-token output
cap. A controller pricing/context bound is not an observed model window.
The historical model catalog identifies Q4_K_M copies of Gemma, Qwen3.5 and
Ministral. The supplied name for Luna is an alias. Exact resolved weights,
server templates and effective sampling defaults remain unconfirmed where the
server response or a contemporaneous digest is absent.

## Policy replay

All four arms ran against new Git candidates on the same 120 historical
sessions. They used the recorded assistant messages with a transport that
cannot make a network request. A byte oracle checked the actual file on disk.
The format was pinned to its historical value because replaying a Patch
proposal under a Hashline schema changes the experiment.

|Policy|Recorded replies consumed|Edit requests|Final files identical to history|Exact files|
|---|---:|---:|---:|---:|
|Fixed|449|214|120|28|
|Model|449|214|120|28|
|Model and task|449|214|120|28|
|Reactive|408|180|115|26|

The 41 fewer consumed replies are not a forecast of API savings. In 24 reactive
arms there was no recorded answer to the reminder; five additional arms ended
at a historical inference failure. The reactive cutoff lost the successful
Gemma last-value/Patch and Qwen3.5 unicode-middle/Hashline trajectories. It
also changed three final files that already failed the oracle. The model-only
and model/task replays use the same pinned format and ship no qualified
model-specific preference. The synthetic installed-consumer test separately
exercises a real change from Exact to Hashline after repeated refusals.

Across all arms, estimated prompt tokens totalled 445,776 for fixed, 532,490
for each initial-selection variant, and 491,083 for reactive. The existing
decision-context assembler adds instructions and mandate context. These are
estimator totals in replay, including prepared contexts at missing-response
boundaries. They are not metered inference tokens. The JSON receipt separates
CPU and elapsed medians for accepted and rejected final files. All processing
times are local replay measurements. The full replay was repeated under GNU time. Both passes agreed on the final
file verdicts, turn counts, edit counts and event counts for every arm.
wholeWorkerResources in the receipt covers 120 fresh candidates per worker.
GNU time's maximum RSS is a process high-water mark; per-trial and simultaneous
aggregate RSS remain unknown. Model latency and model responses to interventions
were not measured. No paid POST occurred.

Reproduce the summary after running the four modes in docs/adaptation.md.

```sh
python3 examples/comparison/report_behavior.py /tmp/trials.jsonl REPLAY_ROOT TESTED_SHA
```

Place each mode's replay.jsonl under REPLAY_ROOT/pmFixed, pmModel, pmModelTask
or pmReactive. The six reserved tasks have SHA-256
f16e95f352d9c3ebbf020132fefd7f2d20887f5fab7a4837d5a23923a1183577.
Their campaign preflight uses fresh pairs and sends zero requests.


To reproduce the Linux process measurements, wrap each invocation of the replay
binary with GNU time and deliver its JSON alongside the mode directory:

```sh
/usr/bin/time -o "$REPLAY_ROOT/$mode.resources.json" \
  -f '{"elapsedSeconds":%e,"userSeconds":%U,"systemSeconds":%S,"maxRssKiB":%M,"exit":%x}' \
  /tmp/replay "$HISTORICAL_ROOT" /tmp/trials.jsonl "$REPLAY_ROOT/$mode" "$mode"
```
