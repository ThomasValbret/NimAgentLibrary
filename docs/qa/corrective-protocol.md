# Corrective behavior evaluation

The historical development corpus and its byte oracles are frozen at PR #29.
Both winning traces contain two identical refusals followed by a changed proposal.
Gemma trial-3RhXKtyZ then changes error class and applies a patch. Qwen
trial-RbF6KbHY tries a different invalid anchor and reads the same revision
before applying a different edit. Neither a changed proposal nor re-reading the
same bytes establishes business progress.

Freeze these additional acceptance cases before implementing the policy:

* A lookup tool returns an ambiguous observation. A clarified lookup obtains
  a value. Only an independent, reference-bearing verifier can attest success.
* A stale read followed by a new revision and then the original proposal must
  preserve the new bytes. Changing the order of JSON keys provides no evidence.
* A command refusal and a confirmed read in the same turn must still suspend.
* An unmodified file can already meet the oracle, fail it, or lack an oracle.
* A JSON-shaped text response with a tool schema must produce zero tool effects.

P0 is the unmodified fixed path. P1 is the PR #29 reactive implementation.
P2 and P3 share corrective decisions, with optional explanatory feedback on
or off. Score actual resulting bytes independently. Recorded continuations
following altered model inputs are mechanical playback. A new response is
unknown. Do not attribute unconsumed historical replies to API savings.

## Recorded outcomes

Replaying the parent worker reproduces the two historical false stops.
Gemma/Patch first searched and read, then repeated a patch missing its Git
header. Its third proposal passed that check but failed the hunk counts. The
fourth applied. Qwen/Hashline repeated an invalid anchor, changed the proposal
without resolving the anchor, then reread the same revision and submitted a
working edit. Both used all six turns and reached the step ceiling with exact
final bytes. File verification and runtime completion are separate outcomes.

| Arm (120 independent checkouts each) | Exact | Recorded answers consumed | Requested edits | Optional + required hint entries | Estimated input tokens |
| --- | ---: | ---: | ---: | ---: | ---: |
| P0 fixed | 28 | 449 | 214 | 0 | 445,776 |
| P1 parent reactive | 26 | 408 | 180 | 24 | 491,083 |
| P2 corrective | 28 | 435 | 200 | 106 | 447,518 |
| P3 corrective, minimal feedback | 28 | 435 | 200 | 24 | 444,426 |

P2 and P3 each reproduced all 120 historical final-file digests. The corpus
contains 28 externally verified successes. Seven corrected runs stopped for
stagnation, two for an unapproved command. Four stale revisions were diagnosed
separately from invalid format. Fourteen historical edit requests were not
consumed, including twelve with the same canonical proposal and refusal since
the previous successful edit result. This counts omitted recorded proposals.
The behavior of a model receiving different inputs remains unknown.

Compared at the same 440 request positions as P0, P3 adds zero message bytes
and zero estimated input tokens. P2 adds 9,413 bytes and 3,069 estimated
tokens at those positions. Over the complete replay P2 adds 3,092 estimated
tokens versus P3. P2 appends 5,528 bytes of hints and P3 appends 1,656.
P2 has 25 hints without a subsequent recorded answer, including one on the
last allowed step. In 24 trials the transport has no recorded continuation for
the missing-action reminder. Five additional boundaries have a historical
inference failure. An attempted fixture inference at an exhausted recording
is counted separately from a consumed reply. Billed tokens, model latency and
the response to changed feedback remain unknown.

The result JSON includes terminal codes, the two trial/journal identities,
per-arm aggregate SDK estimates, measured worker CPU and RSS, and private
replay output hashes. The reporter checks all 480 resulting workspaces for the
base commit, scope, tracked mode and bytes. Aggregate timing includes successful
and refused operations as part of each entire 120-trial worker. It does not
measure the latency of an individual editor.

## Reproduction

Use the retained private corpus and Nim 2.4.0. Keep the four output directories
fresh. In a checkout of the parent implementation at
`08f656205e0fa1ca74b8e6a425714bc3b9806dd0`, build the original worker.

```sh
nim c -d:nimagentProfile=offline --path:src -o:/tmp/b2-parent examples/comparison/replay_behavior.nim
```

From the B2 checkout build the corrective worker and run the four independent
arms. The left-out real model continuation cannot be recovered by this command.

```sh
umask 077
out=$(mktemp -d)
corpus=/tmp/nimagent-ten-run
python3 examples/comparison/audit_editions.py "$corpus" --output "$out/audit.jsonl"
nim c -d:nimagentProfile=offline --path:src -o:"$out/corrective" examples/comparison/replay_behavior.nim
run_arm() {
  arm=$1
  worker=$2
  shift 2
  /usr/bin/time -f '%e %U %S %M %x' -o "$out/$arm.time" \
    "$worker" "$corpus" "$out/audit.jsonl" "$out/$arm" "$@"
}
run_arm P0 /tmp/b2-parent pmFixed
run_arm P1 /tmp/b2-parent pmReactive
run_arm P2 "$out/corrective" pmReactive
run_arm P3 "$out/corrective" pmReactive --minimal-feedback
python3 examples/comparison/report_corrective.py "$out" 123fb91e1e27cc5d56d91bb197929f8eca72fd81 "$out/report.json"
bash scripts/qa/integration_ci.sh
```

The thresholds were developed on these traces. The separate non-coding
catalogue fixture, controlled revision-checked writes, mixed denials and
pending-effect tests evaluate deterministic mechanics. A held-out live model
comparison would be required to evaluate whether targeted feedback improves
business success or lowers provider spend.

For the installed-consumer no-op test, copy
`tests/accept_edit_verdict.nim` and `examples/composition/corrective_editor.nim`
outside the SDK checkout. Supply a disposable Git repository with a committed
`sample.txt` containing `ready` followed by LF. Run with the installed package.

```sh
nim c -r -d:nimagentProfile=offline "--nimblePath:$NIMBLE_DIR/pkgs2" accept_edit_verdict.nim "$seed"
```

Three independent agents submit the same exact replacement. The external
verifier confirms the desired state, clears the reviewed no-op for a new
proposal, or reports an unverifiable objective, depending on the host criterion.
