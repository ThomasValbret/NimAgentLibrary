# Context, memory and documentary evidence

Separate four concepts: conversation/session state; retrieved fragments; evidence of sources; durable memory entries. Do not equate any of these with the entire model context.

| Need | Compose |
|---|---|
| Bounded prompt and history | Core context builder, compaction, task assembler, context manifest |
| Scope project files and symbols | `nimagent/workspace/scopes`, `nimagent/discovery` |
| Retrieve passages | `nimagent/retrieval` lexical/hybrid; optional vector memory or embedding preparation |
| Admit selected content | `nimagent/context/selection`, host priorities and fragment budget |
| Keep editable memory | `nimagent/memory/editable` with scope, IDs and revision checks |
| Admit memory proposals | `nimagent/memory` candidate/write-gate/commit adapter; explicit host decision |
| Documentary evidence | `nimagent/context/corpus`, citable snapshots, ingestion and citation verification |

The current source is read again when required by revision checks; a citation is not merely generated text. Missing or withdrawn sources, budget clipping and unadmitted passages must be represented honestly. An embedding provider may incur costs; lexical retrieval can run offline. Persisted session state and separately scoped durable memory have different lifetimes; sharing is explicit.

Read [context selection](../context_selection.md), [targeted-context recipe](../targeted_context_recipe.md), [editable memory](../editable_memory.md), [memory candidate contract](../contracts/memory_candidates.md), [citable snapshots](../contracts/citable_snapshot.md), [document ingestion](../contracts/documentary_ingestion.md) and the [retrieval consumer](../../tests/consumers/retrieval/README.md).

## Addressable workspace catalogue (C05b–C05d)

With the optional `projectSearchModule`, the existing discovery index now renders
a bounded versioned architecture catalogue as a prepared source before each
inference. It groups references by file: one compact reference per file edition,
then symbol kind, local name and inclusive absolute line interval. No bodies,
absolute paths or repeated SHA-256 values in the compact projection. The full
`source:<absolute path>` identity, revision and scope remain in a bounded host map.
The report is passive untrusted data; a locator neither authorizes a read nor
proves a statement about its contents.

The existing `generateArchitectureReport` keeps its compact names-only default
for standalone callers; select `ArchitectureReportOptions(addressable: true)`
for the full-reference C05b view. Pass a bound `DiscoveryCatalogue` as a third
argument for compact references. Output is stable given identical verified coverage
and the same catalogue attachment,
bounded in UTF-8 bytes, and never cuts a row at report generation (the final
assembler may independently trim that contribution). It reports partial coverage rather
than claiming that omitted symbols do not exist. Source revisions and access
are rechecked through discovery; a denied or stale entry is not advertised as
current. This is not a complete language parser: the Nim adapter covers
explicit top-level routines and type sections. The latter include `object`,
`ref object`, `ptr object`, `enum`, `tuple`, `distinct`, `concept` and ordinary
aliases or other type declarations. Type ranges cover their explicit declaration;
routine ranges still cover signatures. Nested/conditional types, semicolon groups,
backtick type names and macro-generated declarations are not covered. The new
`nim-declarations-v3` adapter has a different persistent cache namespace;
`nimSymbolAdapter(false)` explicitly reproduces the v2 routine-only projection
for frozen comparisons. TypeScript also recognizes explicit `type`, `interface`,
`enum` and abstract/declared classes at declaration lines (`typescript-line-filter-v2`).
These are still line filters, not parsers: class bodies, scope resolution and
multiline TS signatures are not guaranteed. The heterogeneous registry reports
`language-registry-v3`; C and SQL adapters are additionally present; the earlier adapters are unchanged.

### Compact references (C05d)

The explicit workspace module sets up the compact renderer and registers its
read-through adapter with the **existing** `read_context_fragment` tool. For
manual composition, after binding and preparing an index:

```nim
let catalogue = newDiscoveryCatalogue(index)
agent.installDiscoveryCatalogue(catalogue)
let report = generateArchitectureReport(index,
  ArchitectureReportOptions(addressable: true), catalogue)
```

A catalogue row such as `ref="cat:…:1"` followed by `L12-18` is read by passing
the reference as `fragmentId`, `startLine=12` and `maxLines=7`. The handle is
bound to the entire file edition; the line range is a locator, not a new
restriction on an already authorized file. The tool retains its existing read
ceilings. Its successful receipt returns the canonical identity, full revision,
range and content. A supplied revision must match; omitting it never selects the
latest edition instead. Revocation, removal, scope change and stale revisions
are rejected by the current discovery reader; unknown handles fail closed.

The generic opt-in [reference map](../../src/nimagent/context/catalogue_refs.nim)
holds only identities and full digests, not payloads. Tokens use an attachment-local
96-bit random namespace and a monotonic ordinal. Unchanged editions retain their
handle; different paths with equal content never share one. Only emitted file rows
consume IDs. The cap defaults to 8192 editions, is configurable at construction
(1–65536), and never evicts or reassigns an ID. Saturation marks the report partial;
use ordinary discovery/search for the omitted files. Handles are session/attachment
local, not persisted; after restart, use fresh catalogue references. The `cat:`
prefix is reserved for catalogue aliases, not application fragment IDs. The generic
map requires a live, scope-checking source store; a historical store alone does not
provide freshness. [Runtime contract](../contracts/runtime.md).

C05d introduced the locator but not a message-layout change. C05f below
introduces a separate optional catalogue projection; neither increment
guarantees a provider cache hit.

### Documentary catalogue (C05e)

For an explicitly authorized corpus, the existing live documentary attachment
can maintain compact navigation alongside ranked passage admission:

```nim
import nimagent/context/live_documentary
# ingestion is the host's DocumentaryIngestion with a positive maxSourceBytes.
let live = newLiveDocumentaryStore(ingestion)
agent.attachLiveDocumentary(live, catalogue = true)
```

The report contains one row per current document, e.g.
`"policy.md" ref="cat:…:1" lines=42 tags=["evaluation","protocoles"]`.
Tags use bounded sparse lexical vectors with TF-IDF ranking, including accented
French words, and are computed locally from previously extracted passages.
Unchanged editions reuse their term vector and handle. The existing live store
validates each visible source; source modifications and removals invalidate the
previous handle before serving content. The same pager accepts the handle with
absolute line coordinates. No additional inference, OCR or embedding call is
made by the catalogue (a separately configured upstream decoder may already
have been used at admission).

The option defaults to false for compatibility and because tags can disclose
words from the authorized corpus. Defaults are 64 documents, 6 tags, 4000
report bytes and 64 KiB sampled per document. Pass `catalogueOptions =
DocumentaryCatalogueOptions(...)` to tune bounds. A partial marker signals
incomplete inventory; tags are navigation aids, not exhaustive keywords.
See the [documentary contract](../contracts/documentary_ingestion.md).
Embedding coordinates are not keywords and are not useful as model-visible
text; keep dense vectors in retrieval storage.

### On-demand documentary navigation

The ordinary declarative module automatically admits ranked source passages.
When the agent should choose its reads itself or the full prefill is too
costly, opt in to navigation without automatic retrieval:

```nim
import nimagent

let agent = newAgent(config = applicationConfig(workspaceTools = false,
  modules = [documentaryModule("./documents", "./document-state",
    automaticRetrieval = false)]))
```

The same module exposes bounded metadata-only `searchRelevantPassages`
and `read_context_fragment`; catalogue placement remains independently
configurable. Search returns current exact identifiers and line hints,
not source text. The agent must choose an actual read for the contents.
No embeddings, network or change to default admission. See the
[standalone CLI/TUI harness](../../examples/harnesses/document_navigation.nim).

### Dedicated catalogue placement (C05f)

The SDK now distinguishes a host-declared navigation catalogue from decision
evidence. The workspace recipe and optional documentary catalogue prepare their
current reports lazily at the actual assembler boundary, after any asynchronous
compaction. They reuse unchanged report snapshots and existing source readers;
no catalogue text is added to session history, summaries, role instructions or
the system message.

Use the existing host context budget configuration to choose the layout:

```nim
var config = baseConfig()
config.contextBudget.cataloguePlacement = catBeforeHistory
config.contextBudget.maxCatalogueTokens = 2048
# Pass config to the ordinary agent constructor / module composition.
```

| Placement | Actual SDK projection |
|---|---|
| `catBeforeHistory` (default) | System and tool schema; catalogue at the start of the first retained plain user message; retained dialogue; immediate decision/evidence. |
| `catBeforeLatestUser` | Catalogue immediately before the newest retained plain user message; rest of the dialogue and final decision unchanged. |
| `catBeforeDecision` | Catalogue at the start of the final decision-user envelope. |
| `catDecisionTail` | Same catalogue after the existing decision/evidence envelope, for placement ablation. |
| `catOmit` | No catalogue preparation or admission. |

If the target message is missing or structured/multimodal, use the final
decision-user envelope instead. The SDK never creates a synthetic conversation
turn, changes message count/role, reorders tool results, or alters ordered
message parts. It copies only the projection's plain user text. The catalogue
is escaped passive untrusted navigation, not a user request or authority.
Catalogue rows retain their source line coordinates; report-line numbers
would add noise and are not injected.

The catalogue token ceiling defaults to 2048, additionally capped to one
quarter of usable input, and is shared by all catalogue contributors. Ordinary
indispensables, required ranges, selected evidence and existing pointer
sections have precedence. Each complete report either fits the residual slot
or is omitted (including an oversized individual report); no partial alias is
sent. Optional additional ranked by-reference pointers can then use what
remains. A catalogue-only omission never obliges the ReAct runtime to evict a
whole older turn. Use a smaller report size or larger eligible input window
if a catalogue consistently does not fit. Set the ceiling to zero to disable
admission; no implicit reservation displaces decisive evidence.

For standalone SDK hosts use `prepareCatalogueSource` or an explicit
`FragmentContribution(catalogue: true, prepareCatalogue: ...)` bound to a
trusted current report producer. `prepareContext(..., budgetCfg = ...)` uses
the same policy. The manifest's `catalogueLayout` records requested/effective
placement, fallback, exact section byte count, token estimates, admitted
report count, section digest and SDK prefix digest through the catalogue.
The ordinary system and tool-schema digests keep their original meaning. The
prefix digest is a local comparison signal, **not** a provider cache counter.
Working memory, summaries, omitted-turn notices and other pre-existing system
content can still change; provider chat templates and cache behavior may also
differ. C05g must compare real reported cache tokens, task quality, tool reads,
preparation and cost rather than assuming savings from this order.

## Identifier-aware relevance and observed references

The ordinary `useContext` / `replaceContext` binding enables `relevanceAware = true`
and `referenceHops = 2` by default. The shared autonomous and SQLite candidate
ranking gives exact compound identifiers (e.g. PROJECT-001) priority over generic
overlap and weights lexical matches by their frequency among authorized hits.
Explicit host signals remain distinct from lexical matches.

The bounded reference pass starts with at most three strong current anchors,
follows explicit mentions of known source URIs or sufficiently specific fragment
IDs, and uses the existing link registry and traversal. It does not infer a
relationship from similarity alone. At most two hops, six linked targets, a
4 KiB/120-line read per visited source, and a bounded number of extra reads are
allowed; the original query candidate limit still applies. Unknown, ambiguous,
forbidden or stale sources must not become traversal intermediates. Links are
navigation evidence, not truth or authority. References outside the bounded read
may be missed; the policy does not guarantee complete recall.

Low-level `ContextSearchQuery` and `store.contextRequest` keep their previous
defaults. Set `request.searchQuery.relevanceAware = true` and
`request.searchQuery.referenceHops = 2` to opt in manually. Set
`relevanceAware = false, referenceHops = 0, recallReads = false` on the agent
binding to retain its historical behavior; set only `referenceHops = 0` to isolate the new ranking.
This change does not add a vector engine, grant rights, perform LLM calls,
or imply model-quality or cache improvements before an actual comparison.

## Documentary read feedback

The agent binding also enables `recallReads = true`. A successful
`read_context_fragment` result is not merely conversation text: the next
composition can recover the verified source identity, current revision and
observed range from the existing session and operational journal. There is no
second persisted memory, no model preparation and no redispatch of the tool.

The projection examines at most 96 recent session entries, 16 read receipts and
eight distinct sources, from the current and two preceding turns. It validates
the settled journal action, tool identity, session/run/call IDs, stored artifact
metadata when externalized, effective arguments and exact returned content/range
against the store. Normalized calls with omitted journal arguments may recover
the effective assistant call via its recorded message ID, index and hash within
512 recent journal events. Missing or mismatched evidence is ignored.

Same-turn reads retain the verified current page and can seed the existing
reference expansion, including references on a page beyond the first one.
An earlier turn must match an explicit source identifier or compound identifier
in the current query; it boosts the source rather than pinning an old page.
A revised source is revalidated and ranked as current without reusing its old
coordinates, with an explicit revision notice when admitted. Scope and subject
checks apply to both historical receipt verification and the current source.
The original search candidate and context limits remain authoritative.

If the host supplies an evidence ledger, the binding registers a verified
current source and reuses the ledger's dependency invalidation. An unrelated
conflicting ledger revision is not overwritten. Versioned session summaries
depending on superseded evidence are invalidated. The mechanism does not create
conclusions or infer contradictions from model prose. The existing immutable
conversation and tool messages are not erased or rewritten; deduplicating
historical payloads safely across inference messages and generalized feedback
from other tool types remain separate work.

Set `recallReads = false` to disable this behavior. To recover the pre-C01
agent binding, disable both relevance/links and read recall. The low-level
search can also take typed `ContextReadRecall` entries from a trusted host.
Public campaign reports expose counts of admitted recalled, refreshed and
linked fragments; these counts do not represent unique documents across calls,
and older reports without the counters remain unknown.

## Independent recall axes (C03)

Use `store.contextRequest(question, maxContextTokens, facets = @["first need", "second need"])`
when a trusted host knows the independent recall needs of a composite task.
The original question remains the goal. The optional `agent.useContext` binding
recognizes multiple explicit question marks by default; set
`decomposeQuestions = false` for literal single-query behavior. The deterministic
split is not semantic planning and makes no additional inference.

Each axis queries the existing store under the same allowed scopes, subject
exclusions and revision policy. At most six axes, eight hits per query, and
32 queued search candidates overall (or the lower explicit original query
limit). Round-robin candidate order gives distinct needs a chance before
more results from a dominant axis. Explicit primary exact signals are searched
first; otherwise the original full query is a supplementary last axis.
Different axes may retrieve distinct windows of the same source revision.
Existing pins, links, authority checks, range deduplication, and final budget
admission still apply; a search hit is not proof of coverage.

`ContextManifest.facetSearch` records per-axis returned, queued and finally
admitted counts, including zero-hit axes. It does not duplicate question text
or assert semantic coverage. Deduplicated shared ranges may satisfy more than
one axis but are counted only under the axis that supplied the admitted range.
No automatic embedding request, new index or new agent constructor is introduced.

## Optional generic cognition (G01/G02)

Import `nimagent/cognition` and compose `cognitionModule()` in
`applicationConfig(modules = [...])` or `roleConfig(..., modules = [...])`.
Pass that config to `newAgent` or `buildAgent` (via AgentOptions).
The module installs even in a headless agent; duplicate instances are rejected.
For an existing idle agent, `agent.attachCognition()` remains available. The same execution loop selects an advisory method at each decision:
direct, decomposition, deduction, abduction, induction, analogy, exploration,
research, critique, synthesis, or verification. The host can restrict the
catalogue and inject a trusted local `CognitiveClassifier`; direct is the
mandatory fallback. The default classifier is a bounded bilingual lexical
baseline, not a semantic intent model. Only one primary recipe and an optional
complementary verification after an observed tool response are admitted.
The method card exposes trigger, inputs, steps, result, fallback and stop;
none schedules a supplementary inference or grants tools.

The decision assembler counts the advisory instructions against the ordinary
context budget. The manifest and journal record method identifiers and reason,
not hidden reasoning or raw task text. Roles, retrieval, adaptation behavior
and procedural decisions remain independent. Explicit host attachment is
required on reopening; this is not a new durable workflow or a multi-model
debate engine. An observed tool reply is not necessarily independent evidence
of success. Actual goal/candidate verifiers and security checks retain their
existing authority. Use `agent.detachCognition()` only at an idle, reconciled
boundary. Deterministic fixtures qualify selection and integration, not
language-model performance improvements.


### Intent selection: deterministic baseline and optional local semantic vectors

The default selector uses bounded whole-token bilingual phrases and combinations
of premises, speech acts, comparison and requested actions. It is not a learned
semantic model. A host that needs actual semantic similarity can supply an
explicit local embedding function:

```nim
# localEmbed: host-owned proc(text: string): seq[float] {.closure.}
let classifier = semanticCognitiveClassifier(localEmbed)
let cfg = applicationConfig(modules = [cognitionModule(classifier = classifier)])
```

The semantic selector embeds eleven fixed bilingual method prototypes during
composition, compares one bounded task vector by cosine similarity, and abstains
on a weak/ambiguous/invalid match (falls back to the compositional rules).
No embedding provider or model is selected implicitly. The callback must be
trusted, local, bounded and side-effect-free; any host cost is outside SDK
inference accounting. Do not wrap paid/unaccounted provider calls in it.
Policy restrictions and structured blockers/contradictions still take precedence.
The manifest records selector, primary method, optional similarity/margin and
verification flag; similarity is not a calibrated probability. The vector
contract tests use synthetic vectors, not proof of quality of a real embedder.


### Executable cognitive procedures (first structured methods)

The catalogue and optional intent selector remain advisory for ordinary ReAct.
An agent assembled with the cognition module can also execute a structured
host-supplied method explicitly:

```nim
import nimagent
import nimagent/cognition

let agent = newAgent(offline = true,
  config = applicationConfig(workspaceTools = false, modules = [cognitionModule()]))
let spec = deductionProcedure(["approved"], [
  DeductionRule(id: "r1", premises: @["approved"], conclusion: "blue")], "blue")
let execution = waitFor agent.runCognitiveProcedure(spec)
echo cognitiveResult(spec, execution)
```

Nine structured method-specific computations use the existing Procedure/TaskState runtime:

| Method | Structured input | Result and boundary |
|---|---|---|
| Deduction | Finite positive facts and Horn rules | Closure and rule witnesses; not entailed does not mean false |
| Decomposition | Named deliverables and dependencies | Topological waves or blocked nodes; does not execute the deliverables |
| Abduction | Observations with host evidence references and hypotheses with predicted values | Matched, contradicted, unobserved, unexplained; leading hypotheses or unresolved; no probabilities or confirmed cause |
| Verification | Criteria and observed values with host evidence references | Supported, contradicted, unverified; compares supplied observations, does not independently acquire or authenticate them |
| Induction | Named cases, groups and optional Boolean observations | Counts, counterexamples and descriptive patterns; no population inference |
| Analogy | Source/target features, criticality and evidence references | Matches, differences, critical blockers; no automatic transfer |
| Exploration | Common higher-is-better integer criteria, thresholds and option scores | Feasibility and Pareto frontier; missing scores prevent definitive selection |
| Critique | Criteria, observations and optional host-proposed repairs | Defects, unknowns, passed checks; never applies repairs |
| Synthesis | Required topics and source-linked findings | Exact-value grouping, disagreements and gaps; no fabricated resolution |

The common three verified stages bind a fingerprint of the structured input,
compute the result and audit consistency by recomputing it. Completion is
distinct from a positive domain conclusion. The ordinary task runtime controls
the budget, journal, checkpoints and session ownership; default four decision
turns (three stages plus completion). The procedure proposes no tool action
or provider inference. Explicit host session hooks may still run within the
ordinary budget. The input is bounded (64 items per collection, 256 bytes per
atom, 128 KiB total serialized input); structured premises, predictions and evidence references are supplied by
the trusted host, not inferred from arbitrary prose.

`stopAfterStep = "evaluate"` returns a resumable state; use
`runCognitiveProcedure(spec, state = execution.state)` to continue.
For existing checkpoint recovery, obtain the canonical recipe with
`cognitiveProcedureDefinition(spec)`, reconstruct the same typed input and
use the ordinary procedure registry. The fingerprint and exact stage/result
invariants reject changed input or inconsistent state. `cognitiveResult` returns
null until a consistent completed computation exists. This is not a new
runtime, automatic ReAct strategy takeover, deep research, or a claim that research acquisition is executable here. Direct retains the
ordinary agent path rather than creating a redundant procedure. Use
`executableCognitiveMethods()` to inspect the nine structured methods.
Natural-language extraction,
independent evidence acquisition and live integration are later qualification.


### Observation-driven metacognition

The standard cognition policy now enables a bounded ReAct controller. To
reproduce consultative-only or verification-only ablations, set
`policy.metacognition = false` before constructing cognitionModule.
No new model call or tool is scheduled by the controller. It observes settled
dispatch results: repeated equal read-only output sets, typed contract failures,
known failures, authorization denials and unresolved effects. After two equal
read sets it requests exploration on the next ordinary inference (if allowed);
after three it suspends. Contract/known failures request critique on the first
failure and suspend on the third equivalent signature. Typed security denials, explicit tool-budget exhaustion and unresolved effects
suspend without a substitute prompt.
The existing adaptation policy has first refusal and the existing explicit read
stagnation ceiling remains authoritative. No method is selected outside the
host's allowed set. The manifest records the applied metacognitive reason and
count and base method (selector similarity still describes that base), and the
journal records the proposed decision with observed action IDs.
The original prompt remains the cognitive fallback task rather than a corrective
hint. State is local to one ReAct invocation; a new run resets counters. No
semantic equivalence, arbitrary write-effect comparison, autonomous structured
procedure dispatch or durable cross-run metacognition is claimed yet.


### Executable computations in ReAct

The standard cognitionModule() exposes one bounded `cognitiveCompute` tool
on an online tool-capable agent when at least one of the nine structured
methods is permitted. It is installed in an agent-local registry snapshot,
not the caller's shared registry. Set `policy.executableProcedures = false`
for advisory-only cognition. Offline/no-tool providers retain the original
host procedure interface. Direct attachCognition is advisory; detach removes
the owned computation tool. The ordinary dispatcher enforces the active
policy, presentation, mandate, security, tool budget and journal.

The model supplies `{"method":"deduction","input":{"facts":["a"],"rules":[{"id":"r","premises":["a"],"conclusion":"b"}],"query":"b"}}`.
The tool validates the exact shape and scalar types, invokes the same typed
builder and sealed evaluator as the host procedure, recomputes for consistency
and returns a structured result (or invalid_input/result_limit). It is one
atomic read-only, no-network action, not a nested runTask; no additional
inference is imposed. All evidence references and observations are supplied
by the caller and marked unverified; even verification means consistency
with those inputs, not independent evidence acquisition or proof of a real
effect. No automatic promotion into the evidence ledger. A model must use
actual authorized observation tools or host verifiers for business proof.
Input limits are the existing 128 KiB/64 items/256 bytes; returned JSON is
bounded to 256 KiB and follows ordinary artifact projection.


### Adaptive computation admission after the live v2 campaign

A registered computation is no longer presented on every ReAct turn. The
standard policy hides it for direct requests, complementary verification,
short tasks and research. A task explicitly requesting cognitiveCompute or
a selected structured method on a longer task can admit it; the latter
narrows the method enum and built-in description to the selected method.
This is a deliberately conservative heuristic, not a semantic complexity
guarantee. An explicit host override `alwaysExposeComputations = true`
retains the broad tool surface. Both paths use a run-local attempt ceiling
(default two; configure `maxComputeCallsPerRun` from 1 to 32).
Unsolicited, non-presented or over-ceiling computation calls cannot execute.
The manifest records the admission reason. The registered tool remains
available to the trusted host via ordinary governed dispatch. The policy
snapshot is readable for zero-call experiment preflight. The controller does
not change tool authority or promise a final response within every budget.


### Finishing rather than accumulating checks

The standard cognitive policy enables budget-aware finalization. After a
fully settled tool turn, the next existing inference receives a short
instruction to answer once sufficient and preserve the original output
format. This is advisory, not a proof of sufficiency. At the last available
ReAct step, inference reservation or POST reservation, if the preceding
tool batch settled without error or failed follow-up, the next inference
uses an answer-only schema. It produces a budget report, retaining the
suspended outcome and the existing ceiling code even if the answer appears
correct. A model's final text is not proof that the mandate is complete.
Known last reservations are not spent on optional provider compaction;
indispensable context may still exceed the available window and stop the run.

For a host with an independently established readiness condition, set
`policy.readinessCheck` to a trusted bounded callback accepting
`CognitiveFinalizationInput` (original task, run ID and settled preceding
action IDs). True permits an earlier answer-only phase and ordinary
protocol completion, not verified business attainment. The existing
GoalVerifier remains the business proof contract. No new tool is installed.
The standard constructor remains `cognitionModule()`; set
`policy.finalization = false` for consultative-only or legacy experiments.
The callback must not perform effects, extra inference, or alter the agent;
a caught callback error does not authorize completion.

Explicit adaptation, earlier safety suspensions, cancellation, unresolved
effects and configured repeated-read ceilings retain precedence. This
controller is run-local and does not claim semantic completeness or detect
all possible cycles. A provider returning a tool call during an answer-only
phase is suspended without dispatching the call; no dangling tool-call
pair is added to history.


### Polymorphic working postures

The standard cognitive module includes a bounded run-local posture controller
(responder, planner, investigator, solver, reviewer, synthesizer). The
permanent host RoleProfile remains the same. A posture is a short advisory
working lens in the existing cognitive decision envelope, not another agent,
a role-control command, a different model, or a permission grant.

The initial lens follows the selected method; relevant method changes and
typed metacognitive revisions can change it. After a clean settled tool
batch, planning/investigation/solving may move to review when complementary
verification is permitted. This checks coverage and gaps, not proof of
sufficiency. Finalization takes priority: it may record a synthesizer posture
but the answer-only directive overrides posture guidance. The transition
ceiling defaults to four; after it is reached the lens stays unchanged.
The selected method, dispatcher and finalization still operate independently.
Set `policy.polymorphism = false` for consultative ablations, or restrict
`policy.allowedPostures` (nonempty sets must contain cpRespond) and
`policy.maxPostureTransitions` (1..16).

The controller applies only inside ordinary ReAct, without explicit
adaptation. State is local to the current invocation. No role preference
or durable role selection is changed, no extra inference or tool is
introduced. The existing manifest records each effective posture and
the journal records initial/changed/ceiling decisions with the unchanged
base role ID/revision, action IDs of clean preceding observations,
step and context readiness. A new run starts from its own selected
method; a durable autonomous transition graph or role-specific capability
reassembly is not implemented.

### Optional neural catalogue diagnostics (shadow only)

The normal context policy and catalogue renderer do not depend on NimML.
Developers who want to study a neural reference-ranking policy explicitly
import [`nimagent/diagnostics/neural_catalogue`](../../src/nimagent/diagnostics/neural_catalogue.nim).
This module is an offline observer/trainer, deliberately not an agent module
yet. It does not install a ranker, change prompts, select a provider, learn
in the running agent, or persist weights for automatic deployment.

```nim
import nimagent/diagnostics/neural_catalogue
# rawDataset and exactProfileId are supplied by the independent observer.
let data = loadNeuralCatalogueDataset(rawDataset, exactProfileId)
let comparison = evaluateNeuralCatalogue(data)
```

With a separately installed NimML checkout (qualified CI dependency:
[`78487fc`](https://github.com/ThomasValbret/nimML/commit/78487fc4e094bfe5b796f10e952a62099a96d3a4)),
Nim 2.4.0 and a caller-verified depth-3 observation artifact:

```sh
python3 scripts/qa/catalogue_neural_dataset.py observations.jsonl.gz
python3 scripts/qa/catalogue_neural_dataset.py observations.jsonl.gz --profile "$PROFILE" > dataset.json
nim c -d:release --threads:on --mm:atomicArc --path:src --path:"$NIMML/src" \
  -o:neural-shadow tools/neural_catalogue_shadow.nim
./neural-shadow dataset.json "$PROFILE"
```

`PROFILE` is one exact hash from the first command; the extractor keeps the
same provider, model edition (or frozen plan), case, architecture, SDK/harness
identity and placement boundaries as the existing frequency forecast.
The artifact must be verified by the operator against the published evidence
manifest. It contains only grouped four-part prefix features, the family fold,
and the index of the verified observed choice. It does **not** export candidate
identities, text, paths or query terms. Stable-ranking observations with
unambiguous verified reads are required; a read is not proof of relevance
or successful task completion.

The MLP is 8 → 8 (tanh) → 1, trained using NimML dense layers, backpropagation
and SGD with group-normalized softmax cross-entropy. Whole-family folds are
held out before fitting; stable, lexical, frequency and neural top-1 scores
use identical supported held-out choices. At least five training observations
per candidate feature key are required. The report includes abstentions.
Review eligibility requires at least ten scored choices, 80% coverage,
three predicted folds and strictly better top-1 than **all three** baselines.
The ceiling is 4096 groups, 65536 candidate rows, and 300 epochs (80 default).
Eligibility is not deployment authorization or evidence of lower actual
token cost. The dedicated optional CI checks only synthetic controls; actual
cloud results are needed to assess utility and transfer. No settings,
dependencies or changes for standard SDK consumers or existing campaigns.
