# NimAgent | DevOps & capability catalog

[Catalogue des modules de composition (FR)](agent_modules.fr.md): per-module reference, with import mode, LLM relationship and release provenance.

> Build native agents. Compose capabilities. Inspect every consequential step.
>
> Public engineering reference · 4 December 2026  
> Tagged release: **0.5.1**, `6d840e9838d1bd319f025e2a3ec00f06f9390648`  
> Development snapshot documented here: [`534917e9`](https://github.com/ThomasValbret/NimAgentLibrary/commit/534917e9165d95475f24330e6f761e618b44eebc)  
> License: Apache-2.0 · Nim 2.4+ · [Quickstart](../README.md)

## 1. What makes NimAgent different

NimAgent is a native-first SDK for writing agentic applications, not a hosted LLM service or a finished chatbot product. A user can begin with a model and a single typed function, then progressively choose the components needed for an assistant, a research system, a code worker or a durable automation.

The strongest engineering property is **composition with visible contracts**: one runtime, governed tool dispatch, scoped source material, typed outcomes, shared durable records, and verification where the host supplies an oracle. These mechanisms are useful for small personal utilities as well as controlled operational workflows. They do not make a language model infallible.

| Strength | Practical value |
|---|---|
| Native compilation and selective imports | Deliver a native CLI or embed the SDK; keep optional integrations out of a small executable. |
| First-class typed functions | Generate tool schemas from ordinary Nim functions; validate arguments and use standard dispatch. |
| Model and endpoint independence | Switch between supported local and remote adapters under a host policy. |
| Context as an explicit resource | Select sources under token and access budgets, track which passages were presented, preserve important anchors. |
| Three native editing strategies | Exact replacement, contextual unified diff and Hashline anchors use the same permission, revision and verification contract. |
| Database-free vector retrieval | Native vector memory, cosine similarity, overlapping chunks, JSON persistence and hybrid search; no mandatory vector database. |
| Runtime-driven workspace ingestion | Scoped repository indexing, hierarchical project guidance, task preparation and configurable refresh after changes reduce the model's exploratory work. |
| Memory that can be corrected | Scoped cards, revisions, compare-and-set updates, withdrawal and invalidation of dependent evidence. |
| Durable execution | Goals, procedures, checkpoints, schedules and records distinguish an observed result from a verified success. |
| Model-independent tracing and recovery | Runtime-owned event capture and state restoration do not require the LLM to write a log or reconstruct its mission. Durable state and independent reconciliation prevent blind replay. |
| Operator governance | Control channels, tool permissions, mandates, approval, quotas, cancellation and auditable receipts. |
| Testability | Model-free fixtures, isolated installed consumers, platform compilation, real local campaigns with receipts. |

### The model works; the runtime keeps the evidence and state

**Tracing is not a prompt. Recovery is not a conversation.** The runtime captures inference and tool lifecycle events, action identifiers, observed usage, outcomes and available diagnostics. The model does not need to generate its own audit trail.

With a durable storage backend and a correctly configured host, the SDK restores saved session state, goal checkpoints, budgets and interrupted actions. Restoration is a deterministic runtime operation, not an LLM request to infer what happened. When an external effect has started but its completion is unknown, the runtime preserves that uncertainty and blocks blind replay; the host can reconcile it using an independent receipt or oracle. An operator may still be needed if evidence or approval is missing.

The [F9 crash-and-recovery proof](qa/emblematic_resume_proof.md) demonstrates this distinction with a real process exit and a deterministic procedure using **zero provider calls**: the first process performs an approved effect and exits before recording its result; a second process restores the durable store, refuses to replay the effect, reconciles independent evidence, acknowledges the stale lease, resumes the schedule, verifies the goal and publishes the candidate. The effect counter remains one. This is a qualified composition, not a guarantee of automatic recovery from every failure.

Benefits: less reconstruction overhead and context pollution, no extra inference cost for journaling or state restoration, and a clear separation between observed completion and verified success. Model-dependent work, optional model-driven summarization and subsequent reasoning may still consume tokens.

### Accessible recipes (development)

The additive [assistant recipes](assistant_recipes.md) introduce a bounded
one-provider assistant, an offline constructor, a read-only project assistant
with discovery and lexical retrieval, a code assistant with explicitly
modifiable files, and a frontier assistant with a host-declared joint context
window and a full output reservation. These are development additions, not
features retroactively inserted into the immutable v0.5.1 tag. The new
constructors use existing dispatch, state, retrieval and editor primitives.
See the [implementation plan](qa/assistant_recipes_frontier_plan.md) for scope,
validation and unresolved provider-specific work.

## 2. Status vocabulary

- **Core**: shipped capability reachable through `import nimagent`, subject to compilation profile and runtime configuration.
- **Opt-in**: shipped module, tool or adapter requiring an explicit import, configuration or external component.
- **Main**: merged in the development snapshot above after the release tag; not included in the immutable 0.5.1 tag.
- **Legacy / frozen**: existing optional integration with restricted maintenance; not the default path for new capabilities.
- **Next**: useful future work or proposal, not a delivered feature or a dated commitment.

A shipped module is not a guarantee of success for every model, platform, configuration or workload. The [detailed source and import map](sdk_capabilities.md) remains the reference for original receipts and individual tests.

## 3. Complete capability catalog

### Agent construction, inference and interaction

| Capability | Status | Entry point / contract |
|---|---|---|
| Single-import agent, custom name, prompt, hooks and tools | Core | `newAgent`, `AgentOptions`, `buildAgent`; [simple API](sdk_simple_api.md) |
| Explicit deterministic/offline agents, no provider | Core | Explicit offline construction; [getting started](getting_started.md) |
| Conversation and session history | Core | `runResult`, `runSync`, `chat`, session/history |
| Direct, ReAct, plan-and-execute, procedure execution | Core | [Runtime composition](runtime_composition.md), [explicit execution](explicit_execution.md) |
| Streaming, async tool execution, structured JSON/typed answers | Core | `runAuto`, `runStream`, `runStructured[T]`, async `llmTool`; [tools](tools.md) |
| OpenAI-compatible, Anthropic, Gemini, Ollama, LM Studio, llama.cpp | Core / profile | [Provider setup](provider_setup.md); model-dependent tool, vision, streaming and usage support |
| Role-specific provider routing and fallback | Opt-in | `nimagent/providers/router`; no fallback after first streamed chunk |
| Text tool-call normalization and adapters | Opt-in | `nimagent/providers/tool_call_adapter` |
| Provider/model switches and locks | Core | Idle-boundary validation and persistent selection restrictions |
| Adaptive behavior and model-suitability checks | Opt-in | [Adaptation](adaptation.md); host-selected rules, feedback, correction and refusal; not unrestricted self-improvement |
| Reasoning-effort settings | Partial support | Adapter-specific transport; `reasoningEffort`; not one universal provider contract |
| Native argument CLI and interactive REPL | Opt-in | `nimagentProfile=cli`, `runCliMain`, `runInteractive`; [compiled control](compiled_control.md) |
| Typed operator commands, settings and channel declarations | Opt-in | [Local agent modules](local_agent_modules.md); same settings may be exposed by CLI/terminal/embedded host |
| Terminal queue, streaming, Ctrl-C and session switching | Opt-in / host policy | POSIX queue and interrupt behavior; custom providers must cooperate with cancellation |

### Tooling, code and controlled effects

| Capability | Status | Entry point / contract |
|---|---|---|
| Typed sync/async tools, schemas, registry and dispatch | Core | `llmTool`, `ToolRegistry`, tool permissions; [tools](tools.md) |
| File list/read/write/search, workspace roots | Core / opt-in tools | Standard/CLI builtins and workspace; explicit policies and host grants |
| Controlled grep/find, Git and shell modules | Opt-in | [Coder tools](coder_tools.md), [local modules](local_agent_modules.md); no automatic unrestricted shell |
| Mixed-language repository discovery | Opt-in | `nimagent/discovery`; Nim declarations; bounded line filters for Python, JS, TS, Go, Rust |
| Hybrid retrieval over allowed passages | Opt-in | `nimagent/retrieval`; lexical + optional embeddings, RRF, scoped revision checks; offline lexical mode |
| Architecture reports and observed relations | Opt-in | Discovery index, bounded graph traversal and budgeted report |
| Revision-checked edits, patch inspection and candidate trees | Opt-in | `nimagent/tools/work_tools`, workspace mandate, patch guards; [work tools](work_tools.md) |
| Exact replacement, unified diff and Hashline | Opt-in | `newWorkEditor`, `esExact`, `esPatch`, `esHashline`; hash-anchored reads, ordered nonoverlapping edits, insertion/replacement/deletion; [editing qualification](qa/a2_editing.md) |
| Host-selected or adaptive editing strategy | Opt-in | `forceEditStrategy` and `nimagent/adaptation/editing`; explicit permitted strategies and structured feedback, not an unrestricted model-controlled switch |
| Automatic scoped workspace preparation and refresh | Opt-in | `installDiscovery`, `TaskExecutionOptions.prepare`, configurable `refreshAfter` hook; path/symbol/passage index and bounded architecture projection |
| Hierarchical guidance ingestion | Opt-in | `attachProjectGuidance`, `guidanceTargets`; configured documents in target ancestors, revisioned admission before inference and before affected writes; [contract](coder_tools.md#hierarchical-documents) |
| Approved argv execution, output bounds, timeouts, process receipts | Opt-in | `nimagent/workspace/runner`; scrubbed environment and worktree integrity checks |
| Independent oracle and candidate publication | Opt-in composition | [Coder mission recipe](coder_mission_recipe.md); verify after last edit before publication |
| OS confinement and external effects | Opt-in / platform | [Confinement](confinement.md); application policy and OS isolation still required |
| Tool hooks, composed preparation and metatools | Opt-in | `nimagent/runtime/hooks`, `nimagent/tools/metatools`; preparation receipts and resumable intermediate questions |
| Skills, practices, prompts and profiles | Opt-in | Host catalogues and [local modules](local_agent_modules.md); explicit attachment rather than arbitrary prompt execution |
| Local MCP stdio discovery and invocation | Opt-in | `nimagent/mcp`; bounded negotiation, list/call/close; [MCP guide](mcp_local.md) |
| Legacy document/voice/OCR, Gmail bridge, Obsidian helpers | Legacy / frozen | [Optional tools](optional_tools.md); outside façade, not expanded for new integrations; external dependencies/host policies apply |

### Context, knowledge and documents

| Capability | Status | Entry point / contract |
|---|---|---|
| Context fragments, source identity, revisions, scoped access | Core | `ContextFragmentStore`, `AutonomousContextStore`; [context selection](context_selection.md) |
| Targeted selection, pins, pagination, manifest of presented context | Core | `prepareContext`, `useContext`, bounded passage reading; [targeted context](targeted_context_recipe.md) |
| Retrieval and reranking | Opt-in | Lexical and optional vector retrieval, reciprocal rank fusion (RRF), scope/revision admission |
| Native vector memory without a database | Core / profile | `nimagent/memory/vector_memory`, `newVectorMemory`, `ingestText`, `addPrecomputed`, cosine similarity, overlapping chunks, top-K, optional JSON save/load |
| Provider-backed or precomputed embeddings | Opt-in | `LLMProvider.getEmbedding`, `prepareEmbeddings(maxCalls)`, `cacheEmbedding`; configurable encoder and prefixes, explicit authorization to transmit passages |
| Token estimation, budgeted history, code-oriented compaction | Core | Injectable estimator; conservative estimates, important code anchors; not exact billing |
| Cache-aware layout | Core | Stable prompt prefix and tool schema, mutable conversation/evidence; does not guarantee vendor cache hits |
| Evidence dependencies, contradictions and derived conclusion status | Core | `EvidenceLedger`, revisions, dependency invalidation |
| Local text/Markdown corpus and quote verification | Opt-in | `nimagent/context/corpus`, `citation_compose`; verify present excerpt and live source |
| Citable snapshots of acquired text | Opt-in | `nimagent/context/citable_snapshot`; source, clock, provenance, range and revision |
| Document admission, custom text extraction, catalogue, revalidation | Opt-in | `nimagent/context/documentary_ingestion`; change/removal notices; [contract](contracts/documentary_ingestion.md) |
| SQLite/FTS5 context backend | Opt-in | `nimagent/context/sql_store`; SQLite requirements separate from default store |
| Local document worker executables | Opt-in | `nimagent/docworkers`; bounded NDJSON, outline and statistics, cancellation distinction |
| File-backed editable memory | Opt-in | `nimagent/memory`; session/mission/project scopes, CAS, invalidation; [editable memory](editable_memory.md) |
| Memory proposals, approval and commits | Opt-in | [Memory candidates](memory_candidates.md); personal/history/editable adapter, prospective memory, hub protocol without HTTP |
| Cross-session memory and explicit context attachment | Opt-in | Shared stores and authorized scopes selected by the host; not ambient global memory |
| Experience cards and bounded handoff | Opt-in | `nimagent/context/experience`; current applicability and provenance |
| Bounded PNG OCR with citable ingestion | **Main** | `nimagent/context/ocr_chain`; host engine or approved Tesseract, exact byte hash, text and scope; [receipt](qa/ocr_chain.md) |
| URL reading with SSRF protection and byte/time bounds | Opt-in / platform | `httpFetchTool` and supported web transport; configure endpoint restrictions |
| Query-to-web-results and snapshot acquisition | **Main** | `nimagent/tools/web_search`; SearXNG or host backend, explicit network permission, snippets are not evidence; [receipt](qa/web_search.md) |

### Missions, automation and specialists

| Capability | Status | Entry point / contract |
|---|---|---|
| Procedural steps, dependencies, deterministic/model/hybrid policies | Core | `Procedure`, `TaskState`; [procedure recipe](procedure_recipe.md) |
| Goals, revisable strategy and independent verification | Core | `startGoal`, `advanceGoal`, `GoalAttainment`; [goals](autonomy_goals.md) |
| Model-side mission tools and bounded briefing | Opt-in | `installMissionModelTools`, contradiction/revision/information tools, per-goal opt-in |
| File-backed checkpoints and effect reconciliation | Core / durable storage | Unknown effect is not replay permission; host reconciles evidence before retry |
| Background job queue, isolation, interrupted state and resume | Opt-in | `nimagent/jobs`; [background jobs](background_jobs.md) |
| Durable schedules, POSIX leases, due times, deadline and projections | Opt-in | `nimagent/scheduler`; host runs passes; [scheduler](durable_scheduler.md) |
| Active/dormant autonomy controller and advance-cost reservation | **Main** | `newAutonomousAgent`, `attachAutonomy`, `activateAutonomy`, `tickAutonomy`, `runAutonomy`; [receipt](qa/autonomy_mechanism.md) |
| Bounded delegation to a secondary/same model | Opt-in | `nimagent/delegation`; isolated child session, explicit scoped read tools, finite quotas, compact response |
| Child assignments initiated by the host or model tool | Opt-in | `newSubagent`, `installTool`; host defines authority and resources |
| Mission tracing, projection, redaction and offline replay analysis | Opt-in | `nimagent/mission_trace`; [mission trace](mission_trace.md) |
| Comparisons and experiments | Opt-in | `nimagent/lab`; no implicit live model campaign |

### Safety, lifecycle and telemetry

| Capability | Status | Entry point / contract |
|---|---|---|
| Tool permission levels and confirmation | Core / configured | Security policy, host approval callback, validated args |
| Mandates, authorized scope and pre-effect checks | Opt-in | Workspace and task policy; does not replace OS permissions |
| Step limits and durable inference/POST ceilings | Core | Set positive ceilings explicitly; zero means unlimited for these counters |
| Cancellation, interrupted state and indeterminate effects | Core / opt-in child | Requested cancellation ≠ confirmed stop; reconcile before retry |
| Typed terminal and execution outcomes | Core | Completed, partial, blocked, suspended, failed; [runtime composition](runtime_composition.md) |
| Journal, hooks, diagnostic traces, context manifests | Core | Run/action identities, receipts and observed usage; [runtime hooks](runtime_hooks.md) |
| JSONL export, trace redaction, optional SQL journal | Core / opt-in | Inspectable events and artifacts; protect full-content exports |
| Usage counters, retry attribution and optional cost telemetry | Core / profile | Provider-reported usage when available; distinguish missing counters from zero |
| Abstract schedule-cost envelope | Opt-in; preventive reservation on main | Host-defined units, not dollars or a vendor billing lock |
| Local storage and optional file/SQL backend | Core / opt-in | In-memory defaults; file-backed durable storage for restart, permissions and scopes |

### Three engineering advantages worth exploiting

**Precision editing.** Exact replacement refuses ambiguous occurrences; contextual unified diff and Hashline can distinguish the intended occurrence using context or anchors. Hashline read output identifies lines with numbered hash anchors; edits use an expected file revision, ordered nonoverlapping ranges and replace/before/after operations. Empty replacement text can delete a range. All three strategies share scope and revision checks, and use the governed publication path rather than trusting a model's description of an edit. The historical [A2 receipt](qa/a2_editing.md) records 33 file checks, refusal of stale revisions and concurrent locks, and no partial writes in that suite. This is not a universal ranking of editing formats or a guarantee against arbitrary external writers.

**Database-free semantic memory.** `VectorMemory` is a lightweight native in-memory store with overlapping text chunks, document revisions, exact cosine similarity, scope filtering and optional JSON persistence (`saveToDisk` / `loadVectorMemoryFromDisk`). Supply embeddings from a configured provider or import precomputed vectors; the SDK itself is not a bundled neural encoder. The distinct passage retriever combines lexical and vector rankings over the same authorized repository passages, using reciprocal rank fusion. Cached embeddings do not authorize stale text: live scope and revision checks precede restitution and context admission. Offline lexical retrieval remains available. The [retrieval consumer and reproducible E5 fixtures](../tests/consumers/retrieval/README.md) document these contracts. No vector database service is required; exact similarity search and JSON storage should not be marketed as a distributed ANN index.

**Automatic environment awareness after attachment.** The host declares eligible roots, discovery/read permissions, preparation limits and guidance document names. The discovery index prepares an authorized inventory of paths, symbols and passages; optional hooks mark it dirty after a configured mutation, so the next search refreshes it within its limits. Architecture summaries reuse the index rather than requiring a second disk walk. Project guidance follows the current target's ancestor chain and declared path arguments; the runtime rereads applicable sources, adds revisioned context and, where required, checks that guidance was fully presented before permitting an effect. A change of target or source revision can cause a new admission or refusal. This saves routine model tool calls and context space. It requires host configuration and does not imply unconditional whole-machine ingestion, an operating-system-wide monitor, or automatic vectorization of every file. See [repository composition](repo_composition_recipe.md), [composition](agent_composition.md) and [hierarchical guidance](coder_tools.md#hierarchical-documents).

## 4. Deployment patterns

| Target | Recommended composition | Operational responsibilities |
|---|---|---|
| Developer utility | One model + a few typed tools; script or native CLI | Model server/API key, narrow tools, exit statuses |
| CI reviewer | Offline deterministic checks + model adapter if needed; approved read tools | Pin commit, sanitize logs, keep write effects separately authorized |
| Code repair worker | Workspace mandate, work tools, candidate + independent oracle | Dedicated worktree/build cache, approved argv, publication gate |
| Research or document assistant | Scoped corpus/fragment store, citations, optional web/OCR | Corpus freshness, trusted network backend, Tesseract, citation verification |
| Persistent project assistant | File-backed session, editable project memory | Identity and scopes, file permissions, backup, retention, invalidation |
| Scheduled automation | Durable goals + scheduler/controller + host supervisor | POSIX leases, deadlines, request caps, recovery, explicit approvals |
| Embedded service | Core API and selected modules | Application server, authentication, rate limiting, tenancy and supervision supplied by your host |

### Compile only what you need

Profiles: `standard`, `offline`, `openai`, `ollama`, `anthropic`, `gemini`, `lmstudio`, `llamacpp`, `cli`. Optional imports determine extra modules. `nimagentMinimal` trims several default components but is not itself a network-denial policy. For explicit no-network compilation, use `-d:nimagentProfile=offline` or the supported no-network flag. Consult [compiled agents](compiled_agents.md).

Example native build of a consumer with the installed package:

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:nimagentProfile=ollama --nimcache:build/nimcache-ollama
# For an HTTPS provider, use its selected profile plus -d:ssl.
```

Source distribution requires Git or an identified archive; registry publication is not yet established. Keep the 40-character source revision and isolated Nimble directory in your build receipt. Avoid compiling unrelated adapters into a small single-purpose binary.

### Configure operational bounds

Defaults are intended for a first experiment, not production capacity planning: 10 steps per run, 2,048 output tokens, 60-second default request timeout, in-memory history and unlimited inference/POST ceilings unless set. Adapt the provider timeout and context to the workload. Use finite positive request/step budgets for autonomous missions. Persist the session when the work must survive restart.

The context window reported by an adapter may be a conservative fixed estimate or fallback rather than an authoritative model limit. Configure and test input/output budgets for the actual model. The estimator is not an exact tokenizer for every provider.

### CLI exit statuses

`runCliMain` propagates 0 completed, 1 failed, 2 partial, 3 blocked, 4 suspended, and 64 configuration refused. Treat an exit of 0 as the runtime completion state, not independent evidence that a code modification or external action met its goal. Inspect the returned action receipts and application-specific oracle.

### Deploy durable workers safely

Use an external supervisor (service manager, cron or application loop) to drive scheduled passes and restart the process. The scheduler is not a resident hosted service. A durable goal is not permission to run arbitrary commands: choose a dedicated storage identity, explicit mission, authorized tools, deadline, quotas and reconciliation policy. Do not silently repeat an indeterminate effect.

### Dependencies and platform support

| Environment | Supported qualification / requirement |
|---|---|
| Linux x86_64 | Full common CI and historical full POSIX qualification. |
| Windows x64, macOS | Façade and portable subset in CI; platform-specific support differs. |
| POSIX scheduler leases | POSIX capability required; non-POSIX execution explicitly refuses rather than emulating leases. |
| HTTPS providers | OpenSSL/runtime CA certificates and appropriate compiler flag. |
| Local Ollama, LM Studio, llama.cpp | Independently installed/served model; hardware and model determine latency. |
| MCP | Authorized local stdio server with its own dependencies. |
| OCR (main) | Tesseract installed and host-approved argv, or host-supplied engine; PNG pages only. |
| Web search (main) | Host-configured SearXNG JSON endpoint or network callback; acquisition through existing bounded reader. |
| SQLite / FTS5 | Optional backend, system SQLite availability as documented. |
| JS, browser target, cross-platform OS tooling parity | Not currently qualified. |

## 5. CI/CD and qualification

The documented development snapshot passed [CI run 47253899590](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/47253899590): **18 of 18 jobs succeeded**. This includes Linux/macOS/Windows compilation, four test shards, two example shards, seven installed-consumer acceptance groups, push checks and the Nim 2.4.0 test job.

From the SDK source checkout, use the existing commands:

```bash
nimble test -Y
nimble examples -Y
nimble sdk_installation_acceptance
nimble sdk_profile_acceptance
nimble sdk_capabilities_acceptance
```

For deeper integration tests, the package defines `sdk_acceptance`, `sdk_async_acceptance`, `sdk_convergence_acceptance`, `sdk_cli_acceptance`, and `wave1_acceptance`, `wave2_acceptance`, `wave3_acceptance`. See [nimagent.nimble](../nimagent.nimble) and the [CI workflow](../.github/workflows/ci.yml). The installed consumer harnesses use Python 3 and POSIX process/PTY support where indicated; Python is not a mandatory dependency of the SDK itself.

| Evidence level | How to interpret it |
|---|---|
| Compile-only | Type and linking checks on specified platform/profile; not a runtime guarantee. |
| Offline fixture tests | Deterministic contract verification and controlled failures; not a live LLM campaign. |
| Installed consumer | Clean installed package, no checkout import required; validates public API path. |
| Real model receipts | Specific model, task, hardware, provider and cost; results are not universal benchmarks. |
| Independent oracle | Checks concrete outcome/artifact; only applicable to its explicit success criteria. |

Historical [0.5.1 consolidation](qa/corrections_post_audit_0_5_0.md) recorded 1,053 OK, 0 failed and 1 skipped (optional independent MCP fixture absent) on the F9 merge. [Real local CLI receipt](qa/sdk_cli_real_delivery.md) records actual tool calls, not just compilation. [F9 resume proof](qa/emblematic_resume_proof.md) exercises interrupted-effect recovery with a scripted provider; [D3 receipt](qa/offline_qualification.md) distinguishes real and simulated inference. The current snapshot is not qualified merely by reusing that historical count.

For the three newer lots see their individual receipts and merged PRs [#105](https://github.com/ThomasValbret/NimAgentLibrary/pull/105), [#106](https://github.com/ThomasValbret/NimAgentLibrary/pull/106), [#107](https://github.com/ThomasValbret/NimAgentLibrary/pull/107). Fixture tests are not a live SearXNG search or an end-to-end Tesseract quality benchmark. The SDK audit documents known limitations in [the detailed report](qa/audit_gpt_corrections_ergonomie.md).

## 6. What NimAgent does not do *yet*

These are extension opportunities and engineering priorities, not delivery dates. The project already exposes the corresponding building blocks where indicated.

| Not yet covered / complete | What exists now | Direction |
|---|---|---|
| Turnkey named agent profiles for all common roles | Explicit constructors, opt-in composition | Simpler recipes without implicit privilege grants |
| A hosted API, control plane or fleet management product | Native SDK, CLI, jobs, schedules, runtime traces | Host-service and deployment integration recipes |
| Fully autonomous team of code-writing workers | Bounded one-level delegation and verified workspace operations | Isolated worktrees, sub-mandates, evidence-aware merge |
| General browser automation and deep research service | MCP local tools, bounded fetch, web search on main, snapshots | Richer search orchestration and authorized connectors |
| Native OCR for all formats, PDF page rendering, layout extraction and quality metrics | PNG OCR adapter on main; local text catalogue and citable passages | Format-aware document extraction, provenance and richer benchmarks |
| Unified audio/voice stack | Legacy optional voice integration and provider-specific modality support | First-class opt-in multimodal adapters and tests |
| Universal reasoning-effort and model capability negotiation | Partial provider fields and adaptive behavior | Validated provider capabilities, context/output contracts and bounded reflection policies |
| Exact token accounting before inference for every model | Injectable estimator and provider-reported usage where available | More reconstructible, multimodel calibration and explicit uncertainty |
| Provider-independent monetary hard cap | Durable request ceilings, cost telemetry, abstract cost envelope | Conservative monetary reservation where reliable price/usage evidence permits |
| Native TUI/IDE or graphical workflow authoring product | Interactive CLI and composable APIs | Richer frontends and host applications |
| Global memory automatically spanning every user's conversation | Explicit shared memory stores, scopes and dependency validation | Host-level memory services and improved retrieval without weakening isolation |
| Complete Windows/macOS parity, JS target, universal sandbox | Portable compilation and qualified platform capabilities | Platform-specific adapters, stronger isolation and clear refusal |
| Public Nimble-index installation by package name | Pinned source/ZIP installation and prepared metadata | Authorized registry publication and release automation |
| Guaranteed success on arbitrary open-ended tasks | Typed results, configurable policy, tools, evidence and independent verification | Broader realistic qualification campaigns, not a promise of infallibility |

NimAgent deliberately leaves model hosting, user authentication, tenant isolation, billing and external effect authority to the application or its infrastructure today. That separation is a strength of a reusable SDK. Some of these responsibilities may gain optional integrations later; none is silently enabled by a convenience constructor.

## 7. Operational checklist

Before deploying a new agent:

1. Record SDK commit, compiler version, compilation profile and dependency versions.
2. Select the model and endpoint; validate tool support, context, timeout and output limits.
3. Define allowed tools, resources, network, OS boundary and operator approvals.
4. Set finite request/step budgets; define mission deadline, cancellation and reconciliation.
5. Choose session and memory scope, storage protection, backup and retention.
6. Establish objective success criteria and an independent checker for consequential work.
7. Exercise negative cases: refused access, stale revisions, model errors, partial outputs, interruption and unknown effects.
8. Keep diagnostic logs and receipts protected; redact before exporting.
9. Run relevant offline tests and installed-consumer acceptance; record real-model evidence separately.
10. Deploy with an explicit host supervisor, monitoring and rollback procedure where needed.

## 8. Reference map

[Getting started](getting_started.md) · [Detailed capabilities](sdk_capabilities.md) · [Composition](agent_composition.md) · [Tools](tools.md) · [Provider setup](provider_setup.md) · [Work tools](work_tools.md) · [Context](context_selection.md) · [Memory](editable_memory.md) · [MCP](mcp_local.md) · [Delegation](bounded_delegation.md) · [Goals](autonomy_goals.md) · [Scheduler](durable_scheduler.md) · [Contracts](contracts/) · [Qualification receipts](qa/) · [Roadmap](../ROADMAP.md).

The release tag remains immutable; this catalog is dated and tied to a specific main snapshot. Update the inventory and qualification links when capabilities or supported profiles change.
