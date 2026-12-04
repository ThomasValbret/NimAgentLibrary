# Real capabilities and SDK imports

For a per-module composition reference, see [Agent module catalog (French)](agent_modules.fr.md).

> **Language.** This is the English translation. The French text in [`sdk_capabilities.fr.md`](sdk_capabilities.fr.md) is the reference if the two diverge.


Historical base `a5d98ac`, recovery integrated in `bf22665`, then first
wave F1/F2/F3 then wave M/X/D qualified on 17 November 2026 (see the receipts below). Git mandates, fingerprints, patch checks, and approved
commands are optional SDK primitives under `nimagent/workspace/`.
Illustrative applications under `examples/codezero/` and `examples/deep/` compose these bricks. Current imports are `nimagent/tools/work_tools` and `nimagent/context/corpus`. [Import migration](workspace_migration.md#import-migration)

The usual path remains a single import:

```nim
import nimagent
llmTool "Additionne deux entiers":
  proc add(a, b: int): int = a + b
let agent = newAgent(tools = [addTool()])
# Fournisseur local configuré selon getting_started.md ; aucun appel ici.
# let result = agent.runSync("Calcule 20 + 22 avec add")
```

## Compose preparation, hooks, and tools

Host configuration can pass an ordered list of `PreparationStep` to
`composePreparations`, then assign the result to `TaskExecutionOptions.prepare`.
Each capability keeps its limits. The observer receives its identifier and its
`PreparationReceipt`. An explicit suspension stops the list. A partial receipt
lets the next capability start.

`nimagent/runtime/hooks` exposes `attachTool` and `attachUtility` on the
`beforeTool` and `afterTool` events of a named tool. The list starts empty.
A utility is local host code, for example marking an index to refresh.
`installDiscovery` thus accepts `refreshAfter` and a `changed` predicate on the
mutation receipt. The next search performs a bounded preparation.
An attached tool goes through the usual dispatch with its own arguments,
controls, and journal events. In a task, the public invocation and
each child call consume the call budget. Local utilities
do not increment that counter.

`nimagent/tools/metatools` exposes `installMetatool`. The host names the
composition, designates the `owner` tool, and enumerates the `MetaStep`s in order.
The agent calls the owner’s public name with its usual description or the one
defined by the host. Use `fixedArgs` for constant parameters or
`arguments` to compute them from the initial target, the agent’s
response, and prior receipts. An `ask` schema on a step returns control to
the agent before that step. The response exposes a one-time token and the
expected schema to continue. The agent may also cancel or end its turn.

The [editsecur consumer](../tests/consumers/metatools/review_edit.nim) binds the
target to the preview revision, then verifies the revision after the edit.
The `ownerCompleted` receipt lets you recognize a successful write followed
by a refused reread. Configuration keeps an in-memory preview per
owner, tied to the session and run. A new request or restart
requires a new preview.

### Session open and close

`nimagent/runtime/hooks` accepts utilities and tools on four events.

| Event | Trigger |
|---|---|
| `sessionStart` | First open of a new session. |
| `sessionResume` | Reopen after confirmed close, or open of a history prior to these hooks. |
| `sessionRecover` | The journal contains an open or close that started without an end mark. |
| `sessionEnd` | Close requested by the host, while storage is still accessible. |

```nim
agent.attachUtility(sessionRecover, proc(event: HookInput) =
  echo event.previousOpeningId, " / actions à vérifier : ", event.indeterminateActions)
discard await agent.beginSession()
try:
  discard await agent.runResult("Première demande")
  discard await agent.runResult("Demande suivante")
finally:
  discard await agent.endSession()
```

The first turn or first task may open the session automatically.
A task checks its indeterminate actions before that implicit open.
The interactive terminal keeps it open between turns and closes it on exit
or at end of input. An embedded host chooses when to close,
then releases its storage. Hook lists are empty by default.

With file storage, the open marker precedes the callbacks and the
close marker follows their success. An interruption during an end
tool leaves its action in the journal with its last known state. On the next
open, the host can examine that state from `sessionRecover`. An incomplete
close may also come from an exception or a close omitted by
the host. In memory alone, observation stops with the process.

## Availability and proofs

“Public” means exported by the facade or an importable package namespace,
not merely present in a source file. “Installed” indicates exactly
the scope of the test, distinct from source tests. Reference commands are
the Nimble tasks, without a remote model call.

| Capability | Implemented | Public access / required imports | Documented | Test from installed package |
|---|---|---|---|---|
| Agent, sync/async tools, typed result | yes, `Agent`, `llmTool`, `ToolRegistry`, `dispatchToolCall`, `RunResult` | `import nimagent` | `sdk_simple_api.md`, `tools.md` | yes: sdk_acceptance, sdk_async_acceptance, sdk_cli_acceptance |
| A2 edit and comparison | a single workEdit, exact replacement, Git patch and Hashline | `nimagent/tools/work_tools`, isolated trials via `nimagent/lab/comparison` | [contract and examples](work_tools.md#choosing-and-changing-the-edit-format) | Docker recipe `bash scripts/qa/a2_ci.sh` |
| Composable F1 work tools | yes: bounded read/search, CAS edit, structured command, separate captures and artefacts | `nimagent` + `nimagent/tools/work_tools` ; no internal import | [work_tools.md](work_tools.md) | yes: wave1_acceptance offline/standard, real local processes, stale refusal, timeout and artefacts after resume; V3-R1 literal search without model maxResults; `examinedPaths` return after search |
| Local discovery (Linux) | Multi-language path and symbol inventory (adapter registry) with revision, range, and coverage. Search governed by `discover` and `readFile` on each query. | `nimagent/discovery` and `nimagent/workspace/scopes`. `installDiscovery` registers `searchDiscovery` and returns the hook for `TaskExecutionOptions(prepare: ...)`. Default: `defaultLanguageRegistry()` (Nim + line filters Python/TS/JS/Go/Rust). | Exact path, POSIX glob per segment, extended POSIX regex or qualified name. Modes `contentLiteral` and `contentRegex` search line by line in allowed UTF-8 text, with an optional `pathGlob` filter. Previews are bounded and the pinnable range identifies the whole line. Nim: explicit declarations in column 1 (`nim-routine-docs-v2`). Other languages: bounded line filtering (defs/imports/local calls). | [Offline consumer](../tests/consumers/discovery/scoped_search.nim) ; registry: [test_language_registry](../tests/test_language_registry.nim) ; [C1 receipt](qa/language_registry.md) |
| Hybrid passage search (Linux) | Independent lexical and vector rankings over the same allowed declarations, RRF fusion, revocation and revision check before restitution. | `nimagent/retrieval` · `newPassageRetriever`, `prepareEmbeddings` (optional), `installRetrieval`. The offline profile offers lexical search. With `admitPassages = true`, tool results keep references and the assembler rereads ranges before each inference. `maxAdmissionTokens` bounds their place. | The `searchRelevantPassages` tool returns ranges, ranks per path, effective mode, and coverage. | [Consumer and embedding reproduction](../tests/consumers/retrieval/README.md) |
| Generic F2 context | yes: `putContextSource`, `contextRequest`, `prepareContext`, `useContext`, `localCalibratedContextRequest` on the shared store/assembler | `nimagent` for agent and helpers ; `nimagent/context` alone for preparation without runtime | [targeted_context_recipe.md](targeted_context_recipe.md) | yes: wave1_acceptance, late proof, revisions/snapshots, budgets and schemas ; complementary source suites ; deterministic calibrated local context |
| Repository composition (C3) | yes: integrator recipe (scopes → C1 index → pins → `prepareContext` / manifest) ; no binary nor agent | documentation only ; existing `discovery` + assembler APIs | [repo_composition_recipe.md](repo_composition_recipe.md), [qa/repo_composition.md](qa/repo_composition.md) | run recorded on `language_registry` fixtures (no new test) |
| Coder mission + re-run oracle (F4) | yes: integrator recipe (file mandate / edit families → C3 → D2 → D1 opt-in → edit → `prepareCandidate` → `verifyCandidate` oracle after last edit → `publishCandidate` → `GoalVerifier` → `gaVerifiedSuccess`) ; no binary nor product agent | documentation only ; existing `work_tools` + `candidate` + goals APIs | [coder_mission_recipe.md](coder_mission_recipe.md), [qa/coder_mission_recipe.md](qa/coder_mission_recipe.md) | offline disposable fixture + real `nim c` oracle recorded (no new SDK test) |
| Token estimation (C2) | yes: `TokenEstimator` contract (string + message), over-conservative `content-class-v2` default (E4), opt-in external injection ; budget/compaction wired | `nimagent` (via `compaction` / `LLMProvider.tokenEstimator`) ; module `nimagent/utils/token_estimator` | [qa/token_estimator.md](qa/token_estimator.md), [qa/estimator_calibration.md](qa/estimator_calibration.md), context recipe | `test_token_estimator` ; `countTokens` in `test_providers` |
| Estimator calibration (E4) | yes: estimation↔usage gap on `jekInferenceCompleted` when usage is reported ; bounds adjusted once from D3 (`content-class-v2`) ; no auto loop | execution journal (scalar attributes) ; default via `TokenEstimator` | [qa/estimator_calibration.md](qa/estimator_calibration.md), [qa/d3_campaign_report.json](qa/d3_campaign_report.json) | no new test (gap in the receipt) |
| Short F3 procedures | existing API sufficient: conditions, deterministic/model steps, checkpoints and reconciliation | `nimagent` | [procedure_recipe.md](procedure_recipe.md) | yes: example and 5 offline/standard contracts, real process stop ; simulated model decisions |
| Files: list, read, write, search | yes, `core/workspace` + `tools/builtin/workspace_tools` adapters | `nimagent`, standard/cli profiles with builtins ; specialized import `nimagent/tools/builtin/workspace_tools` if wanted outside facade selection | `tools.md`, QA manual | measured facade compilation ; behaviours by source suites `test_builtin_tools`, `test_core_and_cli` |
| Code read, search in mandate, patch | yes: `workRead`, `workSearch`, `workEdit`, patch verification and reconciliation | `nimagent/tools/work_tools` and `nimagent/workspace/patch_guard` | QA manual, Code Zero examples | imports/types: sdk_capabilities_acceptance ; missions and protections tested from source |
| Commands/processes | yes, `executeApprovedCommand`, `runSubprocessArgv`, scrubbed environment, timeout/process group | `nimagent/workspace/runner` ; no implicit general shell tool | Code Zero manual, runner comments | compiled namespace ; execution, timeout, lock: Code Zero source suites |
| Context and pagination | yes, `ContextFragmentStore`, `AutonomousContextStore`, `assembleDecisionContext`, manifest and `registerContextPaginationTool` | `nimagent` ; pagination to register where required | `context_selection.md` | allowed/refused fragments: sdk_capabilities_acceptance ; pagination/assembly: source suites |
| Targeted passages | yes, `selectionPolicy`, `selectBestPassage` | policy via `nimagent` ; specialized function: `nimagent/context/passages` | `context_selection.md` | selection: sdk_capabilities_acceptance ; overlaps/truncation: test_context_selection_deep |
| Observed relations | yes, bounded registry, scope/subject/revision at each hop | `DecisionContextRequest` parameters via facade ; helpers: `nimagent/context/relations` | `context_selection.md` | persistence/reread: sdk_capabilities_acceptance ; traversal: test_context_relations |
| Artefacts, sources, proofs | yes, storage artefacts, `EvidenceLedger`, revisions, dependencies, contradictions | `nimagent` | `context_selection.md`, manual | budget/diagnostic by sdk_convergence_acceptance ; ledger/citations: source suites |
| Editable durable memory M | yes: cards on FileStorageBackend/fragments/ledger, CAS, explicit scopes, targeted removal and invalidation | `nimagent/memory` alone ; with agent: `nimagent` + that namespace | [editable_memory.md](editable_memory.md) | yes: wave2_acceptance, five source contracts in each profile and independent consumer, other process/two real writers |
| Memory candidates / gate / commit (DEM-5) | yes: proposal, motive, scope, revision, decision ; commit = real write (editable / personal / history) ; no fabricated id ; prospective (due/cancel) ; hub protocol without HTTP | `nimagent/memory` | [memory_candidates.md](memory_candidates.md), [contract](contracts/memory_candidates.md) | `test_memory_commit_adapter`, `test_personal_memory_store`, `test_prospective_memory`, `test_memory_store_gaps` |
| Background jobs (DEM-5) | yes: enqueue, session isolation, persistence, running→interrupted, explicit resume, one-shot approval ; plan/loop origin exclusive (replaced Goal/checkpoints) | `nimagent/jobs` | [background_jobs.md](background_jobs.md), [contract](contracts/background_jobs.md) | `test_background_job_resume_after_restart`, `test_background_jobs_session` |
| Editable memory/session | yes, `setGoal`, `setFact`, constraints/decisions/questions, `resolveOpenQuestion`, `MemoryHistory.replaceMessages`, history and summaries | `nimagent` ; not all mutations are exposed as tools to the model | getting_started, this map ; future user example to simplify | persisted/resumed facts and resolved questions: sdk_capabilities_acceptance ; budgets: sdk_convergence_acceptance |
| Experience cards | yes, fragment storage, rights, live applicability and bounded handoff | edit and serialization via `nimagent/context/experience` | `context_selection.md` | card serialization: sdk_capabilities_acceptance ; mandates/revalidation/handoff: test_code_zero_experience_cards |
| Methods/planning | yes, `Procedure`, dependent steps, `TaskState`, `DeterministicPolicy`, `LLMProcedurePolicy`, `HybridFallbackPolicy` and resume | `nimagent` ; no second planner needed | manual, procedure comments, deterministic examples | real local installed procedure: sdk_profile_acceptance ; resume/policies: source suites |
| Durable goals A1 | yes: `startGoal` / `advanceGoal` / `GoalAttainment`, revisable strategy, session resume | `nimagent` ; no mandatory GoalStore | [autonomy_goals.md](autonomy_goals.md) | source suites `test_autonomy_goals` ; external CI `scripts/qa/ci_external.sh` |
| Model-side mission tools (D1) | yes: `installMissionModelTools` registers `recordContradiction` / `reviseStrategy` / `supplyGoalInformation` ; activation by `GoalStartOptions.enableModelMissionTools` (default false) ; same bounds as host APIs | `import nimagent` ; never active by default | [autonomy_goals.md](autonomy_goals.md), [qa/mission_model_tools.md](qa/mission_model_tools.md) | `test_mission_model_tools` (3 dispatch + 1 rejection outside opt-in) |
| Mission briefing (D2) | yes: bounded `MissionBriefing` (immutable requested, strategy ≤ 8, constraints, budget, `host_information` inputs) rebuilt from `_nimagent.goals` ; size via `TokenEstimator` | `import nimagent` ; no new persistence | [autonomy_goals.md](autonomy_goals.md), [qa/mission_briefing.md](qa/mission_briefing.md) | `test_mission_briefing` (1 fixture reconstruction) |
| Offline qualification (D3) | yes: fixtures + scripted loop ; real campaign under envelope (`gpt-4o-mini`, 7 requests, ≈0.00048 EUR) recorded | `import nimagent` ; no version bump | [qa/offline_qualification.md](qa/offline_qualification.md), [qa/d3_campaign_report.json](qa/d3_campaign_report.json) | `test_d3_offline_qualification` (3 offline assertions) ; real campaign outside CI suite |
| Durable scheduler (0.4.0) | yes: `defineSchedule` / `runScheduled`, POSIX `O_EXCL` leases, release with identity check (T3), mission envelope, injectable clock ; outside POSIX → explicit refusal (`NimAgentCapSchedulerLeases`) ; no resident loop nor second journal | `nimagent/scheduler` alone (never the facade) | [durable_scheduler.md](durable_scheduler.md), [contract](contracts/durable_scheduler.md), [qa/leases_toctou_posix.md](qa/leases_toctou_posix.md) | source suite `test_durable_scheduler` (+ foreign owner rejection) ; example `example_durable_scheduler` |
| Emblematic resume-without-replay (F9) | yes: composition of goals + bounded policy + correlated approval + scheduler/leases + injectable clock + scripted provider + candidates ; crash after effect start before result → restart → no replay → independent-proof reconcile → resume → `gaVerifiedSuccess` → publish artefacts/journal/declared cost ; second deadline failure | existing primitives only (no new runtime) | [qa/emblematic_resume_proof.md](qa/emblematic_resume_proof.md) | `test_emblematic_resume` (2 offline vectors) |
| Scheduler cost envelope (E2) | yes: mandatory `costPerExecution` + `costCeiling` ; overrun → `seDone` / `cost_ceiling_exceeded` without silent relaunch | `nimagent/scheduler` alone (never the facade) | [durable_scheduler.md](durable_scheduler.md), [qa/scheduler_cost_envelope.md](qa/scheduler_cost_envelope.md) | `test_scheduler_cost_envelope` (1 stop at stubbed ceiling) |
| Code-oriented compaction (E3) | yes: keeps paths / signatures / citations ; summarizes prose ; thresholds via `TokenEstimator` (C2) ; anchors reinjected if the summary omits them | `import nimagent` (`context/compaction`) | [qa/code_oriented_compaction.md](qa/code_oriented_compaction.md) | `test_code_oriented_compaction` (1 code fixture, references kept) |
| Scheduled state projection (D4) | yes: `projectSchedules` / `renderScheduleProjection` from `_nimagent.schedules` + existing leases (missions, states, leases, age, next due) ; mandatory injectable clock ; stable / diffable text ; no second journal | `nimagent/scheduler` alone (never the facade) | [durable_scheduler.md](durable_scheduler.md), [qa/schedule_projection.md](qa/schedule_projection.md) | `test_schedule_projection` (1 projection on lease fixture) |
| Cache-aware layout (E1) | yes: invariant system prefix + D2 briefing + `toolsSchema` ; conversation and proofs in mutable suffix ; `missionBriefing` on `DecisionContextRequest` | `import nimagent` (existing assembler) | [qa/cache_aware_prompt_layout.md](qa/cache_aware_prompt_layout.md), [repo_composition_recipe.md](repo_composition_recipe.md) | `test_cache_aware_prompt_layout` (1 order over two turns) |
| Journal/decisions/hooks | yes, per-execution journal, projected diagnostic exports, traces, `RuntimeHooks` | `nimagent` ; opt-in SQL `nimagent/runtime/journal_sql` | `runtime_hooks.md`, manual | diagnostics: sdk_convergence_acceptance ; SQLite/resume: test_sql_resume_and_capture |
| Runtime composition (org / transmission / result / observation) | yes: `executionMode`, `onChunk` without replacing org, `observe`, `resolveRunDimensions`, SSE+JSON reservation | `import nimagent` | [runtime_composition.md](runtime_composition.md), [matrix](qa/runtime_composition_matrix.md) | suite `test_runtime_composition` ; consumers `tests/consumers/runtime_composition/` |
| Corpus, citations and freshness | bounded discovery and independent verification, resumes composed in the example; optional short composition | `nimagent/context/corpus` ; opt-in `nimagent/context/citation_compose` | manual, `context_selection.md`, [qa/citation_short_form.md](qa/citation_short_form.md), deep_cli | installed example_corpus_inquiry, test_corpus_evidence, test_citation_short_form and application resume tests |
| Citable snapshot (F6) | yes: register acquired URL/path body into existing fragment store with provenance, injected acquisition clock, computed revision, cited passage bounds; verify fresh / refuse after source change | opt-in `nimagent/context/citable_snapshot` (never façade) | [contract](contracts/citable_snapshot.md), [qa/citable_snapshot.md](qa/citable_snapshot.md), `context_selection.md` | `test_citable_snapshot` (1 stubbed acquire + stale after change) |
| Documentary ingestion (F7) | yes: replaceable text extractor (no OCR); bounded local admission via existing corpus discovery + `observeMemorySource`; extract-at-admission catalogue; sync modification→revalidation / deletion→withdraw; dedicated notice artifact | opt-in `nimagent/context/documentary_ingestion` (never façade) | [contract](contracts/documentary_ingestion.md), [qa/documentary_ingestion.md](qa/documentary_ingestion.md), `context_selection.md` | `test_documentary_ingestion` (4: admit / modify / delete / injected extractor) |
| SQLite/FTS5 context | yes, adapter on the same fragment contract and the same artefacts | `nimagent/context/sql_store`, never in the default facade | module comments, manual | import verified from installed package ; source behaviours: test_context_storage_profiles |
| CLI | yes, arguments, terminal confirmation, exit code, provider/model selection | `nimagent` + `-d:withCli` / `-d:nimagentProfile=cli` | [binary control](compiled_control.md) | yes, PTY and outputs/processes: sdk_cli_acceptance and sdk_convergence_acceptance |
| Comparison bench | yes, generic comparisons under `nimagent/lab`, application scenarios in the examples | specialized imports described in the recovery report | `context_selection.md`, report | outside facade ; source suite and runnable examples, no model campaign claim |
| Local MCP X | yes: 2025-06-18 protocol, bounded stdio, negotiation/list/call/close, unknown status preserved | `nimagent` + `nimagent/mcp`, never loaded by the facade | [mcp_local.md](mcp_local.md), [contract](contracts/mcp.md) | yes: seven contracts grouped offline/standard and official filesystem2025.8.21/Node22.21.1 server interop |
| Bounded delegation D | `newSubagent` constructor, host or secondary model, question by API or tool, bounded UTF-8 return. One level, distinct sessions, local read, durable quotas and conservative resume | `nimagent` + `nimagent/delegation` ; specialized handoff stays in `nimagent/context/experience` | [bounded_delegation.md](bounded_delegation.md), [contract](contracts/delegation.md) | yes: six contracts in each profile, real crashes, timeouts/request vs stop after drain, parent/children under same ceilings |
| Documentary workers A.1 | Two text/Markdown mini-executables (outline/stats), bounded NDJSON stdin/stdout protocol, separate stderr diagnostics, requested cancellation ≠ confirmed stop, result correlated to the child | `nimagent/docworkers` alone ; no pandoc ; distinct from `echo_tool` and from `nimagent/delegation` | [docworkers.md](docworkers.md), [contract](contracts/docworkers.md) | yes: `tests/test_docworkers.nim` compiles both binaries, interrupts one, keeps the other’s text |
| Provider router | yes: `RouterLLMProvider`, `addRole`, `getTargetProvider`, explicit selection by role, fallback with attribution of both attempts, no fallback after first chunk | `nimagent/providers/router` (outside facade) | [provider_setup.md](provider_setup.md), example `example_provider_router` | source suites `test_provider_router` |
| Text tool-call extraction | yes: JSON fences / Cogito tags → pure `ToolCall`s ; narrative citation stays text ; args via `normalization` | `nimagent/providers/tool_call_adapter` | module comments | `test_provider_tool_call_adapter` |
| Model suitability (preflight) | yes: fail-fast 0 token (`toolCalling`, context window, unsupervised jobs) ; typed error `ModelSuitabilityError` | `nimagent/adaptation/suitability` via `selection` | module comments | `accept_behavior_switch` assertions |
| Architecture report | yes: budgeted deterministic summary from the discovery index (no redundant disk walk) | `nimagent/discovery` → `arch_report` | [mission_trace contract](contracts/mission_trace.md) n/a ; guidance via `project_guidance` | `tests/consumers/discovery/scoped_search` |
| Skills/prompts/profiles config packs | yes: three distinct roots, without autonomous loop | `nimagent/skills/config_packs` (outside facade) | [optional_tools.md](optional_tools.md) | `test_optional_config_packs` |
| Offline mission trace | yes: redaction, compare (absent ≠ false), replay/journal validator ; unknown format → unverified | `nimagent/mission_trace` (outside facade) | [mission_trace.md](mission_trace.md), [contract](contracts/mission_trace.md) | `test_mission_trace_*`, `test_trace_export_redaction` |
| Optional tools A.5/A.10 (**frozen**) | yes: MD/text read, separate OCR/voice (injectable runners), Gmail ops + host bridge, authorized Obsidian vault, missions via Goal, distinct skills/prompts/profiles configs ; pandoc/SQL/gmail Google API suspended ; web_search scrape / browser / AutonomyEngine / MCP agent-spawned excluded. Future integrations via MCP client or external package | `nimagent/optional_tools` + `nimagent/skills/config_packs` (outside facade) | [optional_tools.md](optional_tools.md), [contract](contracts/optional_tools.md) | `test_optional_*` ; example `example_optional_tools` |

## First-wave measures and recipe

The [consumer recipe](qa/wave1_consumer.md) and its
[machine record](qa/wave1_consumer_evidence.json) qualify seven programs in
each of the offline and standard profiles, after install and source
relocation. The first agent keeps nine lines and one SDK import. The
tools/context/procedure composition uses two imports: `nimagent`, `nimagent/tools/work_tools`.

| Path | Explicit SDK imports | Transitive SDK modules offline / standard |
|---|---|---|
| Agent and bound context | `nimagent` | 37 / 56 (base before wave: 35 / 54) |
| Tools or full composition (former measured import) | `nimagent`, `nimagent/worktools` | 44 / 63 |
| Context preparation alone | `nimagent/context` | 25 / 25 |

These are analyzed modules, not binary weight. These paths load
no Code Zero/Deep application, lab, or SQL unit. Offline loads neither
a concrete provider, nor vector memory, nor HTTP/OpenSSL. Standard keeps
the facade’s preexisting providers and vector memory ; the helpers
do not add those dependencies. Pure context does not import those providers nor
vector memory, but in standard it still analyzes
`std/httpclient` via historical async compatibility: it is not presented
as free of HTTP units. No external service or mandatory third-party package
is added. F1 commands use Git and executables explicitly
approved by the host ; bounded/separate capture and group stop qualified on POSIX.

`useContext` recomputes selection before each inference ; the host reingests
modified sources. Full prior turns are optional when proofs
require budget ; the active turn and its tool pairs remain indivisible.
Prior preparations remain immutable. There is neither automatic file
watching nor a promised exact count of a real model’s tokenizer.

## Second-wave measures and recipe

The [M/X/D recipe](qa/wave2_consumer.md) and its
[installed record](qa/wave2_consumer_evidence.json) run twenty programs
(10 × offline/standard), with an independently provided MCP server.
The qualified source tree matches the integration candidate ; final shared
controls and their CI are recorded in #10 and the delivery receipt.

| Path | Public SDK imports | SDK modules offline / standard |
|---|---|---|
| First agent, nine lines | `nimagent` | 37 / 56 |
| Memory CRUD alone | `nimagent/memory` | 26 / 26 |
| Memory with agent | `nimagent`, `nimagent/memory` | 39 / 58 |
| MCP with agent | `nimagent`, `nimagent/mcp` | 40 / 59 |
| Delegation with agent | `nimagent`, `nimagent/delegation` | 39 / 58 |
| M/X/D composition | facade and the three namespaces | 44 / 63 |

The facade loads none of these extensions. Memory alone: no Agent/runtime,
concrete provider, vector, or SQL. Like pure context, it keeps
historical stdlib HTTP compatibility in standard ; offline excludes it. Standard
paths via the facade keep its preexisting providers and vector.
No mandatory third-party Nim package added. Numbers are analyzed modules,
not binary weight or a runtime-time promise.

M requires a durable directory and the existing backend’s locks ; its
session/mission/project grants are explicit host authority. D reserves before launch
the finite inference, POST, and tool-start ceilings of parent and children.
No unknown reservation is released. This is not a monetary ceiling or
an exact global tokenizer. Tools remain local read-only ;
`secCognitif` is refused in this first version. Cancellation closes
guards before a new effect ; stop is confirmed only after Futures end.
`awaitStopped` may wait for a host callback that ignores its timeout.

The MCP client compiles without Node and adds no Nim dependency ; a stdio
server needs its own executable. Fixtures require Python 3.
Qualified independent interop uses Node22.21.1, filesystem2025.8.21,
SDK1.17.0 and Zod3.25.76, locked in a development npm recipe.
CI explicitly installs that server outside the checkout and enables its tests ;
the default runner does no implicit npm install. No HTTP
transport, sampling, roots, or elicitation is implemented in this minimal client.
Decisions are simulated, processes/files/resumes actually observed.
See [the wave 2 report](qa/wave2_delivery.md) for guarantees and limits.

## Third-wave usage paths

The [guide examples](getting_started.md#compose-working-tools-memory-mcp-and-a-bounded-reader)
assemble the prior APIs, without a new runtime or global export.
`example_usage_repair.nim` uses two imports (`nimagent`, `nimagent/tools/work_tools`) ;
`example_usage_revision.nim` uses four (facade, memory, MCP, and delegation).
The first agent remains nine lines and one import. The [consumer receipt](qa/wave3_consumer.md)
distinguishes compilation of Ollama branches and execution of simulated providers,
after isolated install and source relocation. Real local effects
(diff, external verification, MCP, memory, and processes) are observed there.

Measure for this wave, analyzed modules offline/standard: facade 37/56,
repair 45/64, revision 44/63. This is neither binary weight nor model latency.
Repair does not load the editable memory/MCP/delegation extensions ;
no path loads SQL, Deep, lab, or a Code Zero application. Operational
dependencies are Nim2.4/C, Git/Python for the examples, and already-installed local
Ollama weights/server for their real branches. No mandatory third-party Nim
package added ; no implicit model download.

The [real qualification](qa/wave3_delivery.md) publishes attempts,
their SHAs, verifications, and limits separately. A successful fixture recipe or an
`rsCompleted` result does not establish a correct diagnosis. Cancellation remains cooperative,
delegation read-only, ceilings in operations, qualification Linux/stdio.
Neither a human pilot nor general reasoning quality is inferred from these trials.

## Platforms (compile-time)

Single point: `nimagent/utils/platform.nim` (`NimAgentPlatform*` constants and
`NimAgentCap*` capabilities). Concerned modules test these capabilities instead of
scattered `defined(linux|posix|…)`. CI `compile-platforms`: offline facade +
portable subset on Ubuntu, Windows, and macOS. Full POSIX suites
(sudo, web transport, confinement, MCP stdio, docworkers) remain qualified on
Linux only. JS outside the CI matrix. Detail: [qa/platform_matrix.md](qa/platform_matrix.md).

## Actually observed dependencies

Package: **Nim >= 2.4.0, no mandatory third-party Nim dependency**.
The standard dispatcher is supported. The Chronos 4.4.1 backend is excluded at compile time because of its callback effect contracts. JSONy keeps its explicit activation by `-d:useJsony`.

**Historical recovery** measure, before F1/F2/F3: `nim check --processing:filenames --listFullPaths:on` on
out-of-checkout consumers of a really installed package, without additional `-d:ssl`
(the source checkout’s `config.nims` is not inherited). Count of analyzed
modules, not binary size or runtime ; unused symbols may
be eliminated at link. The [full transitive list](qa/sdk_imports_20261117.json)
lets each SDK module be identified ; other observed modules are the stdlib,
no third-party Nim package.

| Import measured alone | SDK modules / total | Usage |
|---|---:|---|
| `nimagent` (standard) | 54 / 152 | current agent, workspace, memory, procedures |
| `nimagent` + withCli | 55 / 154 | explicit CLI |
| `nimagent/codezero` | 52 / 147 | specialized code bricks |
| `nimagent/deep` | 47 / 141 | specialized inquiry/synthesis |
| `nimagent/context/passages` | 16 / 106 | selection alone |
| `nimagent/context/experience` | 16 / 106 | cards alone |
| `nimagent/context/relations` | 9 / 98 | links alone |
| `nimagent/context/sql_store` | 16 / 106 | explicit SQLite adapter |
| `nimagent/runtime/journal_sql` | 8 / 97 | explicit SQL journal |

`nimble sdk_profile_acceptance` separately measures the standard, minimal,
offline, openai, ollama, anthropic, gemini, lmstudio, llamacpp, and cli profiles on the **same
program**, with modules, C units, libraries, and binary size. Targeted
profiles remove the other adapters, RAG, skills, and default builtin tools ;
`offline` excludes HTTP/OpenSSL from the facade. `nimagentMinimal` is a removal of
historical capabilities and keeps network adapters: it is not the synonym
of offline. Dependency captures are kept with the recipe logs.

Upcoming lots consume the existing registries, dispatch, fragments/manifests,
policies, task state, proofs, sessions, and journal. An already available
internal import justifies neither a new macro, nor parallel storage,
nor additional global exports.

The `nimagent/runtime/provider_usage` module respects `NimAgentWithUsageCosts`: the
offline/openai profiles that remove the provider field compile the specialized
namespace and attach no emitter, without creating a queue. The capabilities recipe
installs and runs that case as well as the active attachment under standard.

The [telemetry contract](qa/manuel_utilisateur_provisoire.md) describes the Q/R projection setting per emitter and the resume of persisted lots.

## V3-R1 follow-up

The [V3-R1 diagnosis](qa/v3r1_delivery.md) explains the two initial repair
failures, the targeted search-schema fix, and the reserved
60→45 memory-resume result. The deterministic memory recipe passes on package
`279034873c1db34783740b1d22574f876cbbe707`; the single real memory POST
stopped before any mutation because the model cited a wrong documentary
label. No reasoning success rate mixes package
revisions.

The optional selection and feedback policy is reachable from
`nimagent/adaptation/behavior`. The bridge to the editor is a distinct import.
[Contract, resume, and consumer example](adaptation.md)

Optional corrective behavior, offline protocol qualification, domain-neutral lookup and guarded goal revision are documented in [the adaptation contract](adaptation.md).

Presentation composition, structured-call normalization, and
B2 presets are optional imports. The contract, repair limits, and
an installed example are in [Composition and messages](composition.md).

The installed consumer runs a verified edit then reopens storage
in a second process with Patch and Hashline. The B3 fix is qualified
on `13111f8` above B2. [Executed consumer](../tests/accept_composed_editor.nim) · [Qualification](qa/composition-fidelity-ci.json) · [Stack integration](qa/b2_b3_integration.md)


### Optional common shell confinement

Explicit import `nimagent/tools/confinement`: `ConfinementPlan`, `attachConfinedShell`, optional standard `buildAgent` overload. Routes to existing Linux kernel, disposable namespace, persistent candidate, Windows profile or disposable workspace adapters without auto-selection or fallback. See [contract and examples](confinement.md) and `tests/test_confinement.nim`. Platform selection is not qualification.
