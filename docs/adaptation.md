# Optional behavior policy

Existing `import nimagent` and `newAgent()` retain their defaults. Import
`nimagent/adaptation/behavior` to bind behavior to the existing non-streaming ReAct path.
A model identity includes the adapter, opaque endpoint/model selection ID,
snapshot, protocol, inference engine, quantization, adapter settings digest and
optional host configuration fingerprint. Supplying a profile never queries the
provider. Missing capability facts remain unknown; operational context budgets
are separate. Different tool-calling protocols require distinct qualifications.

```nim
import nimagent
import nimagent/adaptation/behavior

proc configureLookup(agent: Agent) =
  let task = TaskProfile(domain: "research", relevantTools: @["lookup"],
    requiredAction: "lookup")
  let choice = agent.configureBehavior(AdaptivePolicy(mode: pmReactive), task)
  echo choice.rule
```

Register the application tool first. Omitting requiredAction permits a normal
text answer. A required action denotes technical progress. An application
verifier or goal procedure determines business attainment. Host task facts may
describe required citations, risk, duration, files, regions, operation or
verification. The provenance of a heuristic stays visible. An editing consumer can bind the workspace directly.

```nim
import nimagent
import nimagent/adaptation/editing

proc configureEditor(agent: Agent, root: string, authorizedText: string) =
  let editor = agent.bindWorkTools(root, @["settings.ini"])
  var task = observeEditTask(authorizedText)
  task.relevantTools = @["workRead", "workEdit"]
  task.describeTarget(authorizedText, "version=")
  agent.configureEditing(editor, AdaptivePolicy(mode: pmReactive), task)
```

An empty relevance list preserves the host's tool selection. Declare every
needed search, read and artifact tool when narrowing the list. The SDK checks
the intersection with an existing context factory and preserves its evidence,
output reservation and lower context ceiling. Unknown provider caching behavior
receives no cache-specific rearrangement. Fixed instructions and schemas stay
apart from varying dialogue in the existing assembler. No cache benefit has
been measured.

## Selection

`selectBehavior` is pure. The host supplies admissible methods. A host override
must belong to that set. Without an override, a qualification needs the same
identity and domain, a provenance reference and matching observed or declared
task conditions. Multiple matches retain the fallback. The host attests to
independent validation with `validated`. An experimental qualification needs
explicit opt-in. No historical model-specific rule ships enabled. Use
`decisionJson` to inspect the rule, considered options, confirmed limits and
evidence. Model properties such as contextTokens and toolCalling have explicit
consumers; cache, pricing, schema support, observed latency and resource facts
can be retained for evaluation without changing execution. Use encodeProfile
and decodeProfile for the v1 host-owned representation.

Policy modes are fixed, model, model plus task and reactive. Setting
`overrideTechnique` fixes the format while allowing feedback to vary. A single
qualified rule may use observed task facts in the latter two modes. The
editing bridge activates the existing idle WorkEditor, including its schema,
description and revision checks. To reconsider after a repeated refusal, pass
`agent.observedTask(task, previousRunId)` to configureEditing at the next idle
boundary. A matching qualification on the observed repeatedRefusal fact can
select an alternative. Without such evidence the established fallback remains
Exact. Host instructions may be supplied in the initial context using `AdaptivePolicy.instructions`.

## Observation and recovery

An optional `DiagnosticHook` translates a tool result into a `Diagnosis` with
a family, backend code, effect knowledge, source and suggested correction.
The dispatch supplies its own denials. `decideCorrection` returns an action,
reason, suspension flag and remaining tool/send allowances (−1 means uncapped).
The original result, independent verifier and action journal retain their roles.
The v1 classifier is accepted for compatibility. Use the typed hook for new tools.

| Observed condition | Policy response |
| --- | --- |
| Wrong tool or malformed arguments | Use the registered interface or correct the schema violation |
| Invalid patch, anchor or ambiguous target | Correct the validated format, read exact anchors, or clarify the target |
| Stale revision | Read the current revision before proposing a change |
| No change | Verify the desired state independently |
| Applied write | Record technical progress and await the business verdict |
| Failed or partially successful verification | Revise under the goal revision ceiling |
| Denial or hard limit | Stop with the applicable condition |
| Unknown effect or failing result decoder | Keep the action pending in the existing journal for host reconciliation |

Reactive calls in a batch are dispatched sequentially. The decoder runs once
before a completion receipt commits. An unknown effect prevents the next
sibling from starting. The host must resolve the existing journal action
before another inference, reattachment or editor switch.

The policy counts equivalent refused proposals since the last observable
progress. Identity includes technique, tool, canonical arguments and failure
code. An applied change or previously unseen read evidence resets the failure
window. A changed proposal alone leaves the window open. The third equivalent
refusal, or sixth recoverable failure without progress, proposes an idle review.
These thresholds are bounded engineering defaults for the development corpus.
Each scope (goal or run) admits three optional short hints and one reminder for
an unperformed required action. Duplicate hints for the same code are withheld
until progress. `minimalFeedback` disables optional hints. A host context
factory still receives the full task request. With no extra instruction or tool
filter, the ordinary history builder honors the same context ceiling.

A failed verifier can explicitly clear completed revision-checked writes for
a *new proposal* using `GoalCheckOutcome.reviewedActions` and current
`proofRefs`. It must inspect the actual effect and name every effectful action
in the run. Missing clearance, stale proof, failed calls and ordinary writes
retain the reconciliation gate. `workEdit` implements the revision-checked
contract. Other hosts may mark a tool `revisionCheckedWrite` only when the
implementation enforces the full preimage and verifies its resulting bytes.
`partial` records a verifier's partial verdict. A no-op can pass, fail, or
remain unverifiable according to this same independent verifier.

Use `suggestEditSwitch` after the latest completed run and `applyEditSwitch`
for a separate host decision. Both check idle state, session reconciliation,
the recorded reason and the permitted techniques. The application revalidates
the suggestion against the current selection and existing WorkEditor. On restart,
reattach the host's editor, policy and profile to the restored session.

Import `nimagent/adaptation/protocol` for offline tool-calling qualification.
Pass a prepared request, the expected schema and the assistant message decoded
by the corresponding adapter. Inspect `ToolQualification.outcome` and record
its evidence reference with `recordQualification`. Text containing JSON remains
text. Qualification describes one supplied exchange and never invokes a tool
or contacts a provider. An absent historical wire body cannot establish what
schema the remote model actually received.

Policy events in the existing journal retain digests and action references.
Reopening a session with an attached behavior requires explicitly reattaching
the host configuration before inference. Host callbacks are never serialized.
To opt out, call disableBehavior at a reconciled idle boundary. Existing
sessions have no attachment requirement. Old journal usage records without a
reporting bit retain unknown usage after reload. The experience projection
includes null for unknown prices and unavailable cache accounting. Full
transport capture remains a separate explicit adapter facility.

## Offline comparison

The historical dataset is for diagnosis. The four-mode replay uses fixed
recorded responses, fresh checkouts, the original argument contract and the
external byte oracle. The fixed mode reproduces old final bytes. After a policy
intervention the next real model response is unknown; replay measures only
dispatch and controller behavior. Keep the campaign holdout separate. Future
calibration should use disjoint tasks covering repeated non-ASCII blocks,
multi-file discovery and unverifiable requests, with frozen seed, oracle,
permissions and budgets. Run one variable per pair and keep the independent
verdict, elapsed time, refusals, tool requests, context and unknown monetary
cost as separate measures. No real model superiority follows from replay.

```sh
python3 examples/comparison/audit_editions.py /tmp/nimagent-ten-run --output /tmp/trials.jsonl
nim c -d:nimagentProfile=offline --path:src -o:/tmp/replay examples/comparison/replay_behavior.nim
for mode in pmFixed pmModel pmModelTask pmReactive; do
  /tmp/replay /tmp/nimagent-ten-run /tmp/trials.jsonl "/tmp/replay-$mode" "$mode"
done
bash scripts/qa/integration_ci.sh
```

Install via Nimble and compile the external consumer in
`examples/composition/adaptive.nim` without a source path. The ordinary consumer
does not import worktools, comparison or confinement.

The existing campaign controller accepts a behavior dimension in each variant.
The zero-budget behavior.example.json compares fixed and reactive at constant
Patch and enriched feedback. The existing six reserved tasks in holdout.json
retain their independent oracles. Populate the ordinary preparation paths
then run `python3 examples/comparison/campaign.py prepare CONFIG PAIR_WORKER`.
Preparation creates independent sessions and repositories for both arms and
does not use a key. The controller rejects configurations changing both format
and behavior in the same comparison.

For a focused external acceptance test, install this checkout with Nimble into
an isolated package directory. Copy tests/accept_behavior_switch.nim outside
the source tree and run it there with the installed package on Nimble's path.

```sh
git init -q seed
printf 'repeated\nrepeated\n' >seed/sample.txt
git -C seed add sample.txt
git -C seed -c user.name=Fixture -c user.email=fixture@invalid commit -qm fixture
nim c -r -d:nimagentProfile=offline "--nimblePath:$NIMBLE_DIR/pkgs2" accept_behavior_switch.nim seed
```

The fixture checks both file revisions, the new contract seen by the scripted
provider and the cumulative send ceiling across two runs. The host supplies an
explicitly experimental qualification. Its synthetic evidence does not
qualify Hashline for a real model.

The separate-process fixture tests goal-scoped corrections with the same
installed package. Copy tests/accept_behavior_resume.nim to the consumer
directory and use a fresh storage directory.

```sh
nim c -d:nimagentProfile=offline "--nimblePath:$NIMBLE_DIR/pkgs2" accept_behavior_resume.nim
./accept_behavior_resume start store
./accept_behavior_resume resume store
```

The second process requires reattachment before inference. Goal A retains
its used reminder. Goal B reaches the shared send ceiling before a new reminder. All three sends remain
charged to the same durable session allowance.
