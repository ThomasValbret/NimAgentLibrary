# Compose an agent and normalize its messages

> **Language.** This is the English translation. The French text in [`composition.fr.md`](composition.fr.md) is the reference if the two diverge.


The minimal path remains `import nimagent` and `newAgent()`. Importing an
extension makes its functions available. The host registers tools and
activates extensions on the agent of its choice. The executable consumer
[progressive.nim](../examples/composition/progressive.nim) configures a
single instance in stages, including an imposed Hashline strategy.

Work organization, progressive delivery, result shape, and observation are
separate dimensions: see
[runtime_composition.md](runtime_composition.md). `onChunk` and `observe` do
not replace `executionMode`.

## Architecture decision

Adapters decode the protocol into the existing `Message` type (N1).
Supported text, image, and tool blocks use ordered references to canonical
values when the protocol interleaves them.
New session fields are optional on read. An older session without provenance
or reported usage keeps those unknowns.

Non-streaming ReAct examines the finish reason before presenting structured
calls to the normalization registry. Each call keeps its name, position, and
identifier. Rules act on that call’s arguments only. Assistant text, images,
and tool results remain data. No text-to-tool conversion is provided.

* N2 accepts a single presentation envelope around a JSON object.
* N3 checks the strict JSON lexicon, duplicate keys, depth, and the presented
  schema.
  The only specialized change shipped is appending a trailing LF to the
  `patch` field of the Patch editor. The proposal then goes through dispatch,
  the lock, and A2 revision control. Diff inspection, its Git preview, and the
  final worktree check remain active.
  A repair requires a hunk whose preimage is unique and matches its declared
  position. An insertion without context requires an empty file.
  The reconstructed postimage must match the preview bytes.
  Multiple hunks, context shifts, wrong counters, and unattested end-of-line
  markers must still be reformulated.
* N4 forwards schema refusals to B2 dispatch diagnostics. The
  `unproven_patch_target` refusal lets B2 ask for clarification.
  Business success belongs to the host’s verifier.

On output, Chat Completions keeps string arguments. Protocols that require an
object refuse an older representation they cannot serialize faithfully. Their
outgoing envelopes respect the role and link of each tool result. SSE fragments
follow the adapters’ decoders. The optional binding refuses streaming, direct
mode, and Plan-and-Execute before send.

## Progressive settings

* `agent.enableNormalization()` attaches the default rules.
  `defaultNormalization()`, `putRule`, `removeRule`, and `maxBytes` let you
  change a value and reattach the registry. The default limit is 64 KiB with a
  host maximum of 1 MiB, 16 rules, and 48 JSON levels.
  One pass per layer runs in the configured order. An envelope must already
  contain an object that conforms to the schema. Unwrapping preserves the JSON
  content bytes, including its escapes. The optional module
  `nimagent/normalization/regex` captures between two escaped literal
  delimiters. Any custom capture must be identical to the allowed slice.
  A custom capture is trusted Nim code supplied by the host. The host bounds
  its computation and changes its version when it modifies it.
* `exposeTools` and `exposeSkills` reduce the view. An explicit empty list
  hides everything. Each description uses the `tool.<name>` slot, each skill
  `skill.<name>`. `customizePrompt(owner,id,PromptChange(...))` accepts
  `before`, `replacement`, `after`, and `omit`. Module instructions occupy
  `module.instruction`. B2 resolves its `adaptation.instruction` slot at each
  assembly. The global prompt remains the session’s.
  `presentationOptions` yields a mutable copy to reattach with
  `configurePresentation`. `excludedModules` hides the module’s tools and
  fragments. `disableBehavior` and `disableNormalization` detach the
  corresponding capabilities. Presentation changes go through the current
  context assembler and the usual call controls.
* `choosePreset` and `configurePreset` use B2 and its qualified facts.
  Conversation allows an ordinary reply. Structured uses the usual schemas.
  Guided adds a brief instruction and offers default normalization. An
  explicit refusal of normalization, a host instruction, a presentation
  filter, or an editor choice keep priority. B2’s confirmed context ceiling
  applies to all three profiles. The host may request a profile with
  `some(bpGuided)`, without qualifying the protocol.
  For a specialized binding already active, passing the result of
  `presetPolicy` to `configureEditing` keeps its domain diagnostics.
  `forceEditStrategy` freezes automatic selection until
  `releaseEditStrategy`. Permissions and mandates are evaluated at dispatch.

The active presentation view is read-only. Dispatch checks the effective
inference selection and permissions. Mutations happen between runs, after
reconciliation. A durable session with an active extension requires reattachment
by the host. Persisted facts identify contracts by fingerprint. Decisions use
the common journal and normal session entries. Normalization events contain
fingerprints, the validator, and the status.
An entry that exceeds the limit keeps its size and an unknown fingerprint.
The private proposal stays in the session needed for the conversation.
The edit receipt and the oracle concern the file actually obtained.

### Proposals and private history

The assistant entry contains a single call sequence. Its arguments are those
presented to dispatch. For each transformed call, the optional field
`SessionEntry.originalToolArguments` keeps the index and the string received at
the runtime boundary. Both representations are persisted in the same private
entry before the turn’s first effect. An unchanged or refused call keeps its
string in the message. Older entries remain readable.
The journal links each validation and each action to the
`sessionMessageId`, `callIndex` pair, and to the inference via `parentActionId`.
The provider projection reads only `entry.message`. Chat Completions transmits
the effective string. Anthropic, Ollama, and Gemini require a strict JSON object.
An ambiguous history, for example two identical keys, ends the run in a
provider error during body construction, before the POST.

Gemini passes the candidate’s finish reason to the runtime, in JSON response and
in SSE. With `MAX_TOKENS`, the runtime returns a partial result and keeps the
turn’s text. Tool calls from that turn remain without effect.

After a truncation in Direct or ReAct, the session also keeps the ordered
content blocks supplied by the adapter. For example, after reopen, Anthropic
Messages in JSON receives the text, the image, and the final text at their
original positions. Truncated calls and their references are removed before
save. Historical sessions lacking ordered blocks continue to use their
provider’s historical representation.

### Gemini counters

In JSON and in SSE, `result.usage.hasCounter(ucInput)` indicates for example
whether the input token count is known. A total alone remains accessible via
`ucTotal`. Integers of absent fields keep their default value.
`tokenUsageToCostsJson(result.usage)` exports only the available counters,
including explicit zeros. Without a measurement, it returns `null`.

SSE events for a request are cumulative readings. The last reading that
contains at least one valid counter is authoritative, including when it is
limited to the total. An event without a counter leaves the previous reading
intact. Between inferences, the runtime sums the received measurements; for
detailed readings, it exposes in the export the common breakdown of the summed
measurements. An inference without a measurement does not contribute to the
observed cost. Older sessions and adapters with a global indicator keep their
historical convention.

### Extension point scope

`putRule` adds or replaces a literal envelope by its identifier.
`removeRule` removes it. The optional regex module provides the same operation
with escaped delimiters. The capture must restore exactly the inner slice. The
registry also ships the specialized rule `git.terminal-lf` for the guarded Patch
path. The Git, mandate, revision, and postimage validators remain responsible
for application.

To replace this processing entirely, a host may call
`agent.attachNormalizer(callback, digest)` at rest. The callback receives an
already-decoded structured call, its presented schema, and the availability of
the guarded Patch path. The SDK keeps call identity and order, the
transformation preimage, projection, dispatch, and its controls. Host Nim code
is responsible for its bounds, determinism, strict validation, meaning
preservation, and receipts without private content in
`CallAdjustment.receipts`. It must version its contract and reattach the same
implementation on resume. The SDK logs these receipts and adds their session
references. Assistant text remains text.

### Effective presentation and host choice

The automatic session reader uses the `artifacts` owner and the
`tool.artifactRead` slot. The four `PromptChange` operations apply.
`omit` empties the description. The tool filter can hide the reader.
An explicitly registered reader keeps its own owner.
A tools module’s common instruction depends on the tools selected for
inference. For `skills`, it participates when at least one selected skill
provides content. If all its skills are hidden, omitted, or empty, the common
fragment is omitted. A change to the common fragment keeps the selection of
individual skills.

When an editor is already bound to B2, an incompatible strategy request fails
at rest before any mutation. To impose a new choice, call
`agent.configureEditing(editor, AdaptivePolicy(mode: pmFixed,
overrideTechnique: "hashline"), task)` then
`editor.forceEditStrategy(agent, esHashline)`. First release an older
explicitly pinned preference with `releaseEditStrategy`.
The binding keeps the edit diagnostics and the session counters.
The [installed consumer](../tests/accept_composed_editor.nim) runs this
sequence with Patch and Hashline, checks the file, then reopens each store in
a second process.

## Qualification

`bash scripts/qa/integration_ci.sh` runs the independent CI on a clean commit.
The deterministic bench compares the same recorded call on two checkouts. The
fixture file and its oracle are independent of the SDK. The worker has no
provider transport.

```sh
nim c -d:nimagentProfile=offline --path:src -o:/tmp/b3-replay examples/comparison/replay_normalization.nim
python3 examples/comparison/test_normalization_replay.py /tmp/b3-replay
python3 examples/comparison/test_normalization_controls.py /tmp/b3-replay /tmp/b3-controls.json
python3 examples/comparison/replay_normalization.py /tmp/nimagent-ten-run docs/qa/adaptation-audit.csv /tmp/b3-replay /tmp/b3-private-results
```

The last directory must be new. The controller checks the published journal
fingerprints, the base commit, the historical results, and the byte oracle.
Each proposal is replayed in isolation on a fresh checkout. Provider costs,
model quality, and its response to different feedback remain unknown.

The fix qualification on `13111f8` covers request bodies, refusals, and Patch
and Hashline edits from the installed package. The first B3 qualification
remains archived. [Fix receipt](qa/composition-fidelity-ci.json) · [Review of the eight requests](qa/b2_b3_integration.md#cloture-b3)
