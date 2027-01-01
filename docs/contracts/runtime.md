# Runtime, authority and outcome contract

**Applies to the common agent dispatcher and native/host attachments.** This index consolidates existing behavior; it does not introduce a new protocol.

| Stage | Required meaning |
|---|---|
| Construction | Host selects provider/offline, storage, tools and optional modules; an unavailable requested feature is not permission to fall back |
| Tool dispatch | Arguments and policy are checked; confirmation where required; permission metadata is not isolation of native code |
| Effect admission | Durable effect policies and registered contracts govern intent, preparation and independent observation |
| Result | Typed run outcome is separate from individual tool action state, process result and business verification |
| Uncertain action | Reconcile against independently observed destination or other contract evidence before an operation requiring resolved effects |
| Cancellation | Request is not confirmed termination; unknown group/job cleanup remains unknown |
| Persistence | Durable recovery uses the owning session/backend and record identities; no automatic replay of ambiguous effects |
| Publication | Exact verified candidate and authorized destination ref are necessary; publication itself has independent durable recovery |

### Composed agents and live changes

`newAgent(modules = […])` uses `buildAgent`, an explicit provider or offline mode and a strict tool registry. Terminal adapters are independent grants. Display depth grants no authority. Changes to built-in settings require an authorized channel, validation, an idle session and no unresolved action. A `jekConfigUpdated` preparation precedes mutation. It records canonical operator choices, excluding raw input and custom preference values. This receipt describes intent. The current agent is authoritative for effective settings.

A pause removes a tool from the effective schema, blocks direct dispatch with a denial receipt and restricts child delegation. Reopening composed file storage recovers outstanding pauses by registered name from private session facts, without constructing missing tools or invoking control handlers. Context, strategy, steps and display preferences start from host defaults. Existing budget reservations, provider locks, action reconciliation, approval and durable effect checks still apply. [Offline replay](mission_trace.md) remains a separate read-only projection. [Operator manual](../guides/composition.fr.md).

### Application configuration and compiled tools

Omitting `config` on `newAgent` and passing `applicationConfig()` select the same
workspace defaults. Without an explicit tool list or registry, the default is
enabled only when both workspace and built-in tools are compiled. An explicit
`workspaceTools = true` on that path requires both features or raises
`ValueError`. An explicit tool list or registry still replaces the automatic
tools. `buildAgent` still starts with the registry built from `AgentOptions.tools`.

The legacy names `buildConfig` and `defaultConfig` delegate to `applicationConfig`
and `baseConfig` respectively. Stripped builds that relied on `buildConfig()`
raising at agent construction should request `workspaceTools = true` explicitly
if the tools are mandatory. `skills` and `vectorMemory` are exposed independently
by `newAgent` in line with `AgentOptions`. Existing positional calls retain their
argument order.

`nimagent/recipes` re-exports `nimagent/workspace/modules`. `workspaceModule`
delegates to `projectSearchModule` and `workModule` to `projectEditModule`.
These forwarding calls preserve the root, admission callbacks, symbol registry,
ranking, edit strategy and limits. Both paths use the same module kinds,
tool identifiers and runtime policies.

### Final schema admission (development branch)

The SDK checks the effective response schema before planning or inference in
Direct, ReAct and PlanAndExecute, including progressive transmission. The same
structural subset governs final presentation. Every schema node needs an
explicit type. Supported keywords are `type`, `enum`, `title`, `description`,
`properties`, `required`, boolean `additionalProperties` and schema-valued
`items`. Type alternatives, required names and enum members must be distinct.
A closed object cannot require undeclared properties. Root depth is zero,
maximum depth 48. This is a local subset check, not a provider compatibility
test or a general satisfiability proof.

For an unsupported contract, ordinary result APIs return `rsBlocked` with
`unsupported_final_schema` and no model reply. Explicit structured calls
reject an invalid schema with `ValueError`. No answer-only retry can repair a
schema. A valid contract with an invalid *answer* keeps the existing response
and retry semantics. This change does not apply to tool argument schemas.

Source: [registry](../../src/nimagent/tools/registry.nim), [execution](../../src/nimagent/core/execution.nim), [RunResult](../../src/nimagent/core/run_result.nim), [journal](../../src/nimagent/runtime/journal.nim), [storage](../../src/nimagent/storage/backend.nim). See [explicit execution](../explicit_execution.md), [candidate](candidate.md), [durable scheduler](durable_scheduler.md) and [security](../../SECURITY.md). Qualification: [QA index](../qa/README.md).

The host supplies truthful oracles, trusted executables and policies. Neither a model assertion nor a returned zero exit code proves the business effect. The SDK cannot protect against a hostile host process or a malicious provider beyond the explicit contract boundary.

The native Ollama adapter exposes an optional metadata observer and validates
response identity within each tool-call batch. Truncation still goes through
the ordinary run-outcome contract. [Native Ollama transport](ollama_native_transport.md)

### Optional compact context references

The attachment-local [reference map](../../src/nimagent/context/catalogue_refs.nim)
does not grant authority or store content. A handle is reserved once for its
canonical fragment identity, URI, scope, data subject, revision and digest;
a bounded map never reassigns or evicts issued handles. New attachments use a
fresh random namespace. A handle from a different attachment is not a valid
locator in the current one. The host must reserve the `cat:` namespace for these
references and serialize access to each reference map.

Only trusted host preparation issues references from verified metadata. Resolution
requires the allowed scope and permitted subject, fixes the exact stored revision,
and calls the bound live-reader contract with the existing line/byte bounds.
The source reader must check current authority and revision, not merely offer
historical retrieval. Successful receipt metadata is checked against the bound
identity, scope, subject, revision and digest; errors return no content. The
workspace composition extends the ordinary context pager and keeps the existing
dispatch, host reader and explicit-denial precedence. Omission, saturation and stale
handles are not evidence of source absence and cannot confer a read grant.

### Optional catalogue projection (C05f)

Only a host-declared `FragmentContribution.catalogue` is eligible. It must
describe one exact whole-source current versioned pin (no historical,
required-complete or ranked candidates), or a synchronous host preparation
callback returning that materialized contribution. The callback never defines
mandate or authority; it must not invoke inference, network tools or mutate
session history. Invalid combinations, nested callbacks and duplicate catalogue
ids are rejected. Direct materialized snapshots require host freshness; the
built-in workspace/documentary attachments defer live report preparation until
the final assembler, after any compaction. With disabled admission no deferred
report is generated. Source authority/revision and whole-range checks precede
projection; report reads are capped at 65536 bytes. Duplicate editions already
admitted are omitted. Only whole report blocks, with escaped metadata/body,
enter an untrusted catalogue section, never the system or durable dialogue.

`ContextBudgetConfig.cataloguePlacement` defaults to `catBeforeHistory`;
`catBeforeLatestUser`, `catBeforeDecision`, `catDecisionTail` and `catOmit`
are host-selectable. Prefix only an existing plain user message (no image,
structured parts or tool call fields); unavailable targets fall back to the
final decision user message. The number and roles of messages, original
ordered parts and tool-call/result adjacency remain unchanged. No catalogue
means the legacy message layout is retained.

`maxCatalogueTokens` is 0..32768 (2048 default, 0 disables) with an additional
one-quarter usable-input ceiling. Ordinary evidence admission and final
render trimming precede catalogue admission, which consumes only residual
space before opportunistic ranked reference expansion. A report that does
not fit is omitted in full with a catalogue-specific reason, not the normal
budget-exceeded reason that triggers old-history eviction. The actual
rendered request must fit the existing estimator's input budget at every
accepted addition. Ordinary required source/mandate failure stays fatal.

The additive metadata-only `ContextManifest.catalogueLayout` receipt
records requested and effective placement, fallback, section bytes, bounded
estimates, admitted reports, and section/prefix digests when admitted.
The prefix digest covers ordered SDK message digests up to the injected
section plus tool-schema digest, excluding usage and response-only metadata;
it is not a wire-token or cache-residency guarantee. The meaning of the
existing system/schema digests and historical manifests is unchanged.
The receipt marks failed projections not sent. Preparation duration includes
late catalogue generation/live checking. Provider serializers, actual
reported cache tokens, model quality and total inference/tool/preparation
cost remain separate qualifications.

### Optional search handoff (C07d)

`crmSearchHandoff` extends the recovery-only projection at the search
stage. Before assembly, the binding inspects up to three preceding
inferences within the same open run and 512-event window. Only two
consecutive complete, successful search-only batches enable a compact
projection. The third saturates the count. Requests and terminal receipts
must agree on their parent, action and tool. An incomplete batch cannot
enable the projection. Rebuilding the same manifest has no side effects.
Host suppression, existing placement, fallback, evidence and budget rules
still apply. No text is copied to session history. The mode is opt-in.

### Optional reactive catalogue ranking (C05q)

For code reports in the reactive arm, the mission signal also orders
declarations within each selected file before the per-file symbol and byte
ceilings. Stable declaration order breaks ties; the bound canonical file
edition and authority checks are unchanged. This works even for a
single-source inventory. Search and read feedback remain source-level.

The existing catalogue ranker accepts explicit `crmReactive`; stable,
lexical and qualified learned scoring are unchanged. The feedback
extractor works synchronously before inference using only the open run's
journal and committed inline session replies. It scans at most 512 events
and 128 recent entries per result; only two results (latest ranked search
and latest paginated read) up to 65536 bytes each are considered. A
non-completed attempt, empty result, unknown edition, externalized or
projected payload, missing reply or mismatched run/action invalidates the
corresponding feedback. No extra reads, pins, tools, network or authority.
Run start mission text is used only for prompt-bearing execution modes.
A current authorized candidate must exactly match fragment ID, revision,
and source URI of an observed source. At most eight search-hit ordinals
and one read edition are kept transiently. The bounded score uses mission
overlap, search-hit rank and weak read recency; stable tie-breaks and the
existing catalogue admission budget still apply. These signals do not
establish source usefulness or correctness, and catalogue changes can
alter prefix/cache behavior. Public trajectory features are numeric
mission overlap/count, search rank and read boolean only. Legacy learned
feature and qualification contracts do not change.

### Optional progressive catalogue ranking (C05s)

Explicit `crmProgressive` keeps the same mission and search-hit signals,
but replaces the reactive recency bonus with a penalty for fully covered
sources. It also demotes fully covered code declarations inside a report.
Only the newest 16 completed pager actions in the open run are considered,
with the same event, session, raw inline reply and byte bounds as above.
The source URI, fragment ID, revision and total line count must agree; the
union of contiguous or overlapping verified pages must cover the entire
source or declaration range. A partially returned final line does not count
as read. Earlier verified coverage may survive a subsequent refusal;
recency does not. Coverage expires at run boundaries or edition changes.
For progressive workspace recipes, `workRead` also contributes complete
lines: a hash of the authorized source URI binds the relative path to that
workspace. Other worktrees with the same filename or revision cannot
supply this signal; only LF-only editions are included, and partial
previews are excluded using returnedLines. Work reads share the same
16-receipt bound, current run and committed-inline checks. An edit changes
the revision and invalidates prior coverage for the new edition.
No extra IO, pins, authority or hard exclusions. `fully_read` and
`range_read` are bounded diagnostic booleans, not evidence of comprehension.
The default and learned-policy feature contracts are unchanged.

### Optional cycle-conditioned catalogue projection (C05y)

Explicit `CatalogueRanking(mode: crmCycle)` uses the same progressive
inventory, edition checks and ordering. The existing journal supplies the
latest settled search/read/edit/approved-command batch of the current open
run (at most 512 events). A denied or failed tool observation takes priority
over its siblings. A completed command or edit is only an observed attempt,
not a proof of successful verification. No stage is inferred from assistant
prose. An unobservable run boundary falls back to the original full ceiling.
The older cumulative `CataloguePhase` and rank modes are unchanged.

The stage limits the **projection**, never discovery or authority:

| Observed stage | Source ceiling | Declarations per file / tags per document |
| --- | ---: | ---: |
| Explore or recovery | 16 | 6 |
| After search | 8 | 4 |
| After read | 6 | 3 |
| After edit or approved command | 4 | 2 |

Existing caller limits and the assembler's residual token/byte ceilings
still take precedence. No new read, call, pin, tool permission or allowed
command is created. The stage is recomputed before each inference; an
unobserved stage is not a failure label or a claim that the model is planning.
A deliberately partial display is not a depleted inventory.

The configured placement is independent of stage and remains fixed for the
run, subject to the existing plain-message availability fallback. The
catalogue is a transient projection into the outgoing request, not an
entry added to retained conversation, summaries or cumulative history.
The host can reuse the latest prepared snapshot to avoid recomputation;
only typed per-row stage plus existing layout receipts enter the manifest.
No learned policy or network dependency is enabled by this mode.

### Optional objective-conditioned catalogue projection (C05z)

`projectSearchModule(root, catalogueRanking = CatalogueRanking(mode: crmObjective))`
and `documentaryModule(...)` expose an additional opt-in ranking. The global
mission and its existing features remain unchanged; an independent advisory
objective is derived only from the most recent settled decision batch of
the current open run. The same 512-event boundary and bounded inline
session receipts apply. A search uses the effective request's query; if
normalization removed raw arguments from the journal, the persisted call
must match its message ID, turn, call index, name, call ID and argument
hash. For work search, at least one current location digest must bind to
the contributor's root. Reads supply exact source edition membership
(never a path or guessed revision); a previous search intent can carry
into a read only if that exact edition occurs in its latest hit set.
For an active advancing goal, the immutable requested objective comes
from its bound working memory; its already accepted, bounded strategy may
seed the first inference. A successful `reviseStrategy` receipt in that
goal may then supply the bounded `nextAction`. A refusal or oversized/unobservable batch falls
back to global ranking; no historical strategy or assistant prose is
interpreted as a new directive. These local signals are observations,
not a complete semantic plan or proof that the next action is correct.

The objective-only mode keeps progressive projection ceilings. A distinct
`crmObjectiveAdaptive` arm adds stage-dependent display and verification
candidate ranking. It uses existing authorized declaration inventory only;
file-name conventions identify potential test/spec resources, not actual
executed tests. The projection preserves room for additional targets after
an edit or command. Neither an edit nor any command completion proves that
verification succeeded.

| Observed stage | Adaptive source/detail ceiling | Display specialization |
| --- | ---: | --- |
| Explore or recovery | 16 / 6 | Discovery, global or local intent |
| After search | 8 / 4 | Focused source and declaration/tag matches |
| After read | 8 / 4 | Working set, bounded prepared signature line where it fits |
| After edit or approved command | 12 / 4 | Verification candidates and bounded signatures where they fit |
| Unobserved | Caller limits | No inferred stage |

Existing byte/token budgets, edition checks, and scope remain controlling.
No new reads, pins, tool requests, execution rights, provider calls or
retained history. The logical placement does not change. Objective terms
are transient; public proof includes only closed-vocabulary origin,
stage and resource kind, bounded numeric overlap/counts and exact-edition
focus booleans. Missing evidence is not retroactively reconstructed.
The prior ranking modes and learned feature width are unchanged. The two
new modes are candidates for live comparison, not a trained policy.

### Optional relational code catalogue (C06a)

`projectSearchModule(root, catalogueRanking = CatalogueRanking(mode: crmRelational))`
is an opt-in extension of objective-adaptive selection, with identical
placement, authorization, projection ceilings and no new provider calls.
From the exact current authorized discovery snapshot it selects at most
eight direct non-verification declaration anchors: current-edition focus,
local declaration-name overlap, observed search hit or at least two global
mission-name terms (when no local objective exists). Recovery disables
relations. It then considers a single hop in either direction from those
anchors using lexical identifier mentions in prepared language-specific signatures (at
most 2,048 complete bytes per signature), or exact check/test name
conventions in verification paths. Documentation is excluded from signature
scanning. The authorized snapshot is capped by the existing discovery
limit. Style/case-equivalent duplicate names in that snapshot are ambiguous
and suppressed. No inference of actual call graphs, imports, resolved types
or correctness is made; incomplete inventories can hide ambiguity.

Associations cannot admit a new source, change the scope or grant a tool
capability. They are rebuilt on every eligible projection, not cached in
conversation or persisted between revisions. Each declaration gets two
counts saturated at four; file scores use the maximum per declaration, not
the number of declarations in the file. The test-name signal has greater
weight after edit or approved-command attempts. Budgeted rows may show
`related signature` / `matching test name` hints; the existing reference
and revision checks remain authoritative. Manifests and exported proofs
carry only the bounded counts, not raw association text or identifier names.
The default workspace registry supports prepared Nim, Python, TypeScript,
JavaScript, Go, Rust, C and SQL declarations. Relations stay within a language
family (TypeScript/JavaScript share one family); definitions only, not call,
import or impl rows. Nim-style and SQL identifiers are normalized for their
language; other signature identifiers retain case. Test-name conventions
use case/underscore normalization with ambiguity suppression. Quoted
non-Nim signatures are conservatively omitted from relation scanning.
C/SQL adapters are bounded single-line filters, not parsers. A host may
supply `symbolRegistry` to `projectSearchModule` for alternative adapters.
The documentary catalogue retains its objective-adaptive behavior, and neither
existing document link traversal nor a learned policy is changed.

### Optional advisory cognition at construction

`nimagent/cognition.cognitionModule` uses the ordinary module assembly contract.
The host explicitly supplies the module to `applicationConfig` or `roleConfig`; both
canonical agent constructors consume the same configuration. A role identifier
alone never enables cognition or grants authority. An invalid policy is rejected
when declared, and duplicate cognition modules fail assembly rather than silently
replacing one another. The module adds no tools, controls, provider calls or
permissions. A host-supplied classifier is trusted code, not persisted; the host
must supply it again on reopen and manage any shared closure state. Runtime
attach/detach remains restricted to an idle reconciled session. Cognitive advice
is budgeted in the existing context and never replaces an independent verifier.


### Cognitive intent selection and ablation

The default compositional rules use only bounded host/user task text and
structured observations; they do not consume retrieved source text as an
instruction. Optional `semanticCognitiveClassifier` accepts a trusted local
embedding callback, fixed method prototypes, finite vector dimensions and
explicit similarity/margin thresholds. Invalid prototype vectors fail assembly;
weak, ambiguous, malformed or failed task embeddings fall back to the rules.
No implicit network or additional SDK inference. Host-owned callback cost
and latency remain the host's responsibility. Structured blockers and
contradictions and the allowed-method policy remain authoritative. Manifests
retain method, selector, optional cosine score/margin, reason and review
flag. Similarity is not calibrated confidence. Review-only ablation uses a
neutral classifier and `allowed = {cgmDirect, cgmVerification}`; it does not
grant authority or change budgets.


### Explicit executable cognitive methods

`nimagent/cognition/procedures` builds nine finite, structured computations
(deduction, dependency decomposition, abduction, verification, induction,
analogy, exploration, critique and synthesis) as ordinary
`Procedure` objects. `runCognitiveProcedure` requires the attached cognitive
policy to permit the method; it uses the existing task runtime and a positive
finite budget. It rejects changed procedure identity/input, out-of-order or
inconsistent verified stages and expanded step ceilings. The bound input is
copied at construction, fingerprinted and rechecked on controlled resume.
It proposes no tool or inference; explicitly configured session hooks remain
under ordinary dispatch and task budgets. A trusted host can obtain the
underlying procedure for the standard checkpoint registry; direct use of generic
runTask is a separate host operation, not a model-facing capability grant.
No nested task is started during ReAct. No new tool or interface is installed.
Method results distinguish non-entailment, ambiguity, missing observation,
contradiction and computation completion. Recomputing consistency does not
authenticate host evidence or prove arbitrary real-world claims. No generic
LLM reasoning is represented as verified by these methods. Induction reports
sample descriptions only; analogy never proves transfer; exploration computes
nondominance only among complete feasible options, retaining incomplete ones;
critique never applies repairs; synthesis retains distinct values and evidence
references without asserting semantic equivalence. Direct remains the ordinary
agent path; research requires actual acquisition and is outside this contract.


### Agent-callable deep research

Optional `researchModule(..., agentCallable = true)` installs a model-facing
composition with an explicit native approval gate. Only a journaled active
ordinary ReAct run can invoke it; it does not start a nested agent run, bypass
the session lock or reset a TaskBudget. Children dispatch through the existing
governed composition path and keep parent action correlation. An attached
generic cognitive policy may exclude research. No implicit provider is
selected. Research limits and session reservations both apply; a finite
session ceiling preserves one available reservation before each nested
research decision. The parent RunResult aggregates reported nested inference
usage once from correlated journal events. No automatic replay of ambiguous
effects; one started investigation per run, operator-only checkpoint resume.
A completed composition is not proof of semantic completeness or source truth.


### Bounded ReAct metacognition

The standard cognition policy opts into observation-driven strategy review.
`metacognition = false` preserves the consultative-only policy. The controller
uses dispatch classifications and exact read-only observation digests, not
untrusted textual interpretations. Authority denial, explicit tool-budget exhaustion and unknown effects
suspend; typed failures or repeated reads select a bounded corrective method
only within the allowed set, then suspend at the finite repetition ceiling.
The next existing inference carries the method and host-generated hint, with
no added authority or autonomous retry. Explicit adaptation and read-stagnation
policies remain in force. Decisions are correlated with run, manifest and action
IDs. Counters are run-local; durable cross-run progress and dynamic structured
procedure execution remain separate contracts.


### Optional budget-aware ReAct effort

`AgentConfig.budgetAwareEffort` is false by default. It affects ordinary
ReAct (including the existing plan-to-ReAct continuation), not direct
inference or the procedure engine. Explicit adaptation owns its completion
contract; the new controller is inactive when it is attached. The existing
cognitive readiness decision, explicit consecutive-read stop, metacognitive
stops, hooks, cancellation and reconciliation still take precedence.

The same opt-in policy can be decomposed with
`AgentConfig.effortComponents: set[EffortComponent]` (empty by default).
The compatibility shorthand `budgetAwareEffort=true` takes precedence and
means all five components; set it false for granular compositions.

| Selected component | Effect |
|---|---|
| `ecBudgetHints` | Numeric remaining allowances in ordinary tool-bearing decisions. |
| `ecReadHints` | Bounded exact-read progress tracking and a change-of-strategy hint. No forced report by itself. |
| `ecReserveReport` | Reserved answer-only budget report; bounded retry/auxiliary spend and whole-batch precheck. |
| `ecAuthorityStop` | Additional suspension after a settled security refusal. With it off, ordinary dispatch refusals remain enforced and are not bypassed. |
| `ecStagnationReport` | Track read progress and force a suspended report after two non-progressing sets; preserves response capacity, even without read hints. |

Any nonempty policy checks known exhausted inference/POST limits and
unresolved effects before proceeding. No component grants authority or
changes the dispatcher, registry caps or trusted readiness contract.
The remainder of this section describes the full shorthand; features
are gated by their components for granular compositions. With reserve
off, ordinary per-call quota rejection remains authoritative (no claim
of whole-batch atomicity). Without the additional authority stop, a model
can continue with other authorized actions after a settled denial, as in
standard ReAct, never execute the denied action. Explicit adaptation,
metacognition and trusted readiness retain their independent contracts.

Before each ReAct decision, finite step, session inference, session/provider
POST (including ancestors), and tool-call limits are observed. A tool-bearing
run with one remaining response turn, exhausted tool allowance, oversized
batch or sustained read stagnation can use the existing answer-only phase.
No known remaining inference or POST means suspension without a provider
call. A forced report remains `rsSuspended`, with the existing step,
provider, tool-budget or read-stagnation code, not a goal success. A normal
answer before the limit remains `rsCompleted`. A tool call returned during
the answer-only phase is withheld. A direct tool batch that exceeds the
known remaining quota is withheld in its entirety before dispatch: no
partial batch, intent, fabricated tool result or replay. It yields to the
next answer-only report if one is still possible.

Read progress uses exact digests of completed, read-only outputs, not
semantic similarity or model assertions. The run-local set contains at
most 512 distinct observations, at most 128 actions per turn and 1 MiB per
output. A new observation resets the no-progress streak; mixed, failed or
unclassified turns reset the comparison. Two successive all-known sets
cause a report, with one strategy hint after the first. Saturation disables
the heuristic rather than evicting history and claiming progress. The
existing explicitly configured consecutive-read stop is independent.
No persisted progress counter, additional model call or new authority.

Optional compaction and embedding are skipped near finite limits (two
or fewer slots); otherwise retry caps preserve two known POST slots.
Primary tool-bearing decisions cap retries to preserve one known POST
slot for the report. These are conservative snapshots, not reservations
of future work: the existing atomic registries still govern every actual
dispatch and request. Concurrent consumers, nested tools, host callbacks,
provider behavior or a context failure may prevent the last report.
The direct batch size check is not an atomic preallocation for nested
actions. No future user-turn quota is inferred, and no existing ceiling
is raised or reset. Journal policy events describe withheld batches,
read stagnation and finalization without exposing raw observations.
Qualification is deterministic and does not establish improved real-model
quality, cost or cache reuse.

### Model-callable structured cognition

`cognitiveCompute` is an optional agent-local native read-only/no-network
tool installed by the standard cognition module on tool-capable providers.
No nested task/session lock, network, tool recursion or provider invocation.
One ordinary dispatch action, validated by method and exact JSON structure
before the same typed procedure builders and bounded pure evaluators are used.
The active host method policy is checked in dispatch as well as by the tool's
allowed set. Explicit policy opt-out and detachment remove exposure.
Input digest, computation result and unverified-premise marker are returned
through normal tool output/journal/artifact handling; neither computation
completion nor a supported criterion attests source identity, actual effects,
goal attainment or independent verification. Invalid inputs return a typed
non-success computation envelope. Host-driven runCognitiveProcedure retains
its separate staged checkpoint and business-verification semantics.

The public call additionally rejects an oversized raw argument envelope before
JSON decoding; typed input builders check the canonical input size before
creating the evaluator. Malformed method names are contract failures;
recognized methods excluded by the current policy are authority denials.


Cognitive computation admission in ordinary ReAct is distinct from tool
registration and method authority. A conservative task/plan heuristic
filters the actual per-turn schema before context budgeting; the dispatcher
rejects hidden or over-ceiling calls as contract failures and still rejects
host-forbidden methods as security failures. A host may explicitly choose
broad exposure, but the same run-local attempt ceiling applies. Direct host
dispatch and the host procedural engine retain their separate contracts.


### Answer-only cognitive finalization

Optional standard cognition can reserve the last available ordinary ReAct
response for a report instead of another tool batch, after a clean settled
preceding batch. No extra inference reservation, no automatic budget
extension, no extra provider compaction on a known last reservation.
The context builder accounts for the phase instruction and absent tool
schema; journal decisions and cognitive manifests retain the reason.
Budget reports stay suspended, preserving resumability and never
promoting an unfinished goal to verified success. A trusted host readiness
callback may authorize normal final-answer completion earlier, still not
independent verification. Explicit adaptation owns its own completion
contract; earlier authority/unknown-effect/stop guards remain authoritative.
A tool proposal during finalization is withheld and returns
`finalization_tool_call_refused`; truncation and incomplete-stream rules
remain in force. Disabled finalization preserves the historical loop.


### Bounded polymorphic cognition

The permanent host-selected role is invariant during a ReAct invocation.
The optional standard cognitive policy can add a finite, advisory
working posture, selected from the effective cognitive method, settled
observations, typed strategy revision and finalization. It is not a role
selection command and cannot change providers, tools, scopes, mandate,
budgets, or persistent role preferences. The host may disable or restrict
postures and limit transitions. The controller freezes the lens at its
ceiling; normal method selection, dispatch and safety/finalization rules
continue. The existing cognitive context budget includes the lens; the
manifest records the effective decision and the journal correlates
transitions with the unchanged role revision and preceding clean actions.
Explicit adaptation takes precedence. Run-local state is never restored
as a persistent host role.
