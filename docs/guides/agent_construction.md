# Constructing an agent

The `newAgent(modules = […])` overload accepts `name`, `model`, `offline`, `tools`, `providers`, `providerName` and an optional `role`. It starts with embedded authority and an explicit registry. See [terminal composition](tui.md).

[SDK manual](sdk.md) · `buildConfig` and `defaultConfig` remain compatible names for `applicationConfig` and `baseConfig`. `workspaceModule` and `workModule` remain available for `projectSearchModule` and `projectEditModule`. The named `skills` and `vectorMemory` arguments each follow their own compile flag.

[Français](agent_construction.fr.md)

This guide describes the development SDK, not the 0.5.1 tag. The two
ordinary construction entry points are `newAgent` and `buildAgent`.
A role is configuration, not a new agent type. Deprecated constructors
live in the explicit, non-reexported `nimagent/compat/constructors` module.

## 1. Constructors and profiles

```nim
import nimagent
let agent = newAgent()
let receipt = agent.runSync("Explain the workspace contents.")
```

With no arguments, the standard application profile selects Ollama
(llama3.2, local endpoint configured by OLLAMA_HOST), ReAct, rtOneShot,
enabled security, a generalist/coding prompt, four workspace tools,
in-memory session memory and internal journal, without verbose console
tracing. No subagents, web search, shell, OCR, remote transfer or crypto
are attached. Construction does not call a model or write workspace
files. Actual inference requires Ollama and its model to be available.
The default directory is ./workspace; the host creates it if needed
(a read never creates it).

- `newAgent`: convenient general-purpose assembly. Named/unnamed
  overloads accept a registry or tool list. An explicit registry/list,
  even an empty one, replaces the default tools.
- `buildAgent(name, AgentOptions(...))`: explicit advanced assembly,
  session/memory/storage consistency checks, strict permission declarations,
  exact tool list and injected context contributors/extensions. Requires
  an explicit provider or offline=true; no implicit model selection or
  skill discovery.

`applicationConfig()` supplies the application profile when newAgent is
called without config. By default, local arguments are enabled and the
interactive terminal is disabled. Pass `interfaceEnabled = false` for an
embedded application. Set `interactive = true` to allow interaction and
interrupts when the interface is enabled.

`workspaceTools` defaults to `NimAgentWithWorkspace and NimAgentWithBuiltinTools`.
Without a tool list or registry, `newAgent` installs the four workspace tools
when both features are compiled. Explicitly requesting them in a build that
omits either feature raises `ValueError` on this path. Use `tools = []` to
start with an empty registry. Modules may still add tools.

The optional `modules` argument composes
capabilities even with all terminal channels disabled. `baseConfig()` retains the historical
low-level minimal configuration without automatic tools or explicit
control policy; it is not the application profile.

Provider and model selection are enabled by default on the local argument/CLI
and interactive channels that the host enables. Without a declared provider
list, choose an adapter compiled into the binary and a model identifier; this
does not discover, download or validate remote models. Credentials and endpoints
remain host attachments. Set `allowProviderChange = false` for model-only
selection, or `allowModelChange = false` to fix both (a provider transition
also changes model identity). An explicit provider list restricts choices to
its configured adapters; adapter locks, restored session locks and offline
construction still apply. The unrestricted local selection is not a remote
control grant.

```nim
let headless = newAgent(offline = true,
  config = applicationConfig(interfaceEnabled = false, workspaceTools = false))

var cfg = applicationConfig()
cfg.workspaceRoot = "/absolute/authorized/project"
cfg.maxSteps = 20
cfg.maxRepeatedReadTurns = 3
let worker = newAgent(newOpenAIProvider(), config = cfg)
```

Optional role profiles in `nimagent/roles/profiles`: assistant, coder,
researcher, documentalist. Example:

```nim
import nimagent/roles/profiles
let cfg = roleConfig(RoleProfile(id: "documentalist",
  instructions: "Verify provenance before concluding."),
  config = applicationConfig(workspaceTools = false))
let worker = newAgent(config = cfg)
```

Roles grant no authority. Explicitly assembled modules contribute their
own context instructions and tool descriptions through existing slots.
Do not duplicate these descriptions in the global system prompt.
For research, OCR or coding, import and configure the required module/tool
and assemble the same agent.

### Optional budget-aware ReAct effort

Set `cfg.budgetAwareEffort = true` on the ordinary configuration to use the
effort controller without installing a cognition module. Its default is false.

```nim
var cfg = baseConfig()
cfg.maxSteps = 8
cfg.maxProviderSends = 12
cfg.maxProviderPosts = 12
cfg.budgetAwareEffort = true
let worker = newAgent(newOpenAIProvider(), config = cfg)
```

To use only advisory components, instead of the full shorthand:

```nim
import nimagent
var cfg = baseConfig()
cfg.effortComponents = {ecBudgetHints, ecReadHints}
let worker = newAgent(config = cfg)
```

Other components are `ecReserveReport`, `ecAuthorityStop`, and
`ecStagnationReport`. An explicit set does not automatically force an
answer-only report or stop on a settled refusal unless the corresponding
component is selected. Hard budgets and authority checks remain in force.
The legacy boolean enables all five, overriding the explicit set; leave
it false for granular experiments.

The existing session and provider registries remain authoritative. The
controller uses their remaining counts and the step limit to reserve an
answer-only report, limits optional compaction/embedding and retries near a
finite ceiling, and refuses an oversized direct tool batch before dispatch.
It detects repeated exact read-only observations, including alternating
results, and offers a bounded change-of-strategy hint before reporting.
Reports remain suspended unless the existing trusted readiness policy
authorizes an answer. Ordinary completion before the limit is unchanged.
There is no new LLM call just to decide the strategy. See the
[runtime contract](../contracts/runtime.md#optional-budget-aware-react-effort)
for bounds, precedence and shared-budget limitations.

### Optional cognition at construction

```nim
import nimagent
import nimagent/cognition
import nimagent/roles/profiles

let cfg = applicationConfig(interfaceEnabled = false,
  modules = [cognitionModule()])
let general = newAgent(config = cfg)
let documentary = newAgent(config =
  roleConfig(documentalist, modules = [cognitionModule()]))
```

The same config can be passed to `buildAgent` through AgentOptions.
Cognition is opt-in and does not add tools, permissions or model calls.
The role alone does not enable it. Research backends, OCR and other
capabilities must still be assembled explicitly. See
[context and memory](context-memory.md#optional-generic-cognition-g01g02).

### Named capability compositions and providers

Declare existing provider adapters once in `applicationConfig(providers = ...)`.
The sole named provider becomes the agent provider automatically; multiple
providers require `providerName` in the configuration or an explicit declared
adapter. Names alias the existing host selection list and do not enable
provider switching permissions.

```nim
import nimagent
import nimagent/discovery/web_research

let mainProvider = newOllamaProvider(model = "llama3.2")
let cfg = applicationConfig(providers = [("main", LLMProvider(mainProvider))],
  workspaceTools = false, modules = [deepResearchModule()])
let agent = newAgent(config = cfg)
```

With a second declared adapter, set `providerName = "main"` in applicationConfig
and `deepResearchModule(providerName = "research")` if research should use
that named adapter. Without the module override it uses the active provider.
The same configuration works with buildAgent and roleConfig(profile, config).
No global provider registry. The local search service must actually be
running; set NIMAGENT_SEARCH_ENDPOINT or supply a backend if needed.
See [web research](../architecture/web-research.md).

### Arguments

| newAgent argument | Purpose |
|---|---|
| name | Agent name, defaults to NimAgent |
| provider | LLM adapter; omitted selects Ollama in standard profile |
| config | AgentConfig, application profile by default |
| tools | ToolRegistry or openArray[Tool], explicit store replaces defaults |
| memory, session, storage | Injection/recovery, in-memory storage by default |
| journal, sinks | Explicit journal and observation destinations |
| hooks, confirmationHandler | Trusted host callbacks; no implicit grant |
| security | true by default |
| executionMode, runtimeMode | emReAct, rtOneShot; direct/plan and lifecycle variants |
| forceJson, autoSave, systemPrompt | Historical compatibility; prefer configuration and result contracts |
| offline | true instantiates no provider; authorized procedures/tools remain available |
| skills, vectorMemory | Optional when compiled; no subagents |

AgentOptions for buildAgent: provider/offline, config, tools,
requireExplicitPermissions (true), hooks, confirmationHandler, security,
executionMode, runtimeMode, storage, session, memory, sinks, contributors,
and skills/vectorMemory when compiled. This entry assembles the journal
from session/storage, rather than accepting an arbitrary journal.
Its tool list is exact; declare workspace tools/modules explicitly if
wanted. No role-specific constructor is needed.

## 2. Tool store

```nim
let registry = newToolRegistry(requireExplicitPermissions = true)
for tool in newWorkspaceTools(defaultWorkspaceConfig("/absolute/project")):
  registry.register(tool)
let a = newAgent(tools = registry)
```

A Tool carries name, description, JSON schema, permissions, security
level, native action and optionally an effect contract. llmTool macros,
native tools and optional adapters feed the same registry. Agent dispatch
checks authority and journals execution. invokeToolRaw is a trusted host
primitive, not a replacement for dispatch. Default workspace tools are
workspaceList, workspaceRead, workspaceSearch, workspaceWrite with a
dedicated root and symbolic-link refusal in the application profile.
For revision-checked edits, shell or confinement, explicitly assemble
work_tools/shell and corresponding workspace policies. A missing
confirmation does not grant write authority.

## 3. Memory

The core has Session (messages, working memory, facts, summaries),
MemoryHistory (history view), memory/durable storage, journal and
context assembly. To reopen a session:

```nim
let store = newFileStorageBackend("/absolute/private/state", "session-a")
let a = newAgent(storage = store)
# Close the host-owned backend at the end of the session.
```

VectorMemory is optional and injected. ContextFragmentStore and
EvidenceLedger manage fragments and evidence. Editable memory
(`nimagent/memory/editable`, openMemory), documentary ingestion and
prospective consolidation are optional services. Build their stores
outside the agent and attach contributions via useContext or the
existing assembler. Do not create a second conversation history.
Persistent stores require scope, retention and ownership; information
does not automatically cross projects or sessions.

## 4. Interface

```nim
import nimagent
import "nimagent/interface/terminal"

let a = newAgent()
quit(waitFor a.runCliMain())
```

Compile with `nim c app.nim`; pass `--prompt="..."` or a declared
command. Importing does not run anything automatically. For TUI, use
newAgent(config = applicationConfig(interactive = true)) then waitFor a.runTui().
Modules declare commands and arguments in config.control; sessionModule
provides ask, verbose, effort, compact and others. Core commands and
installed modules determine the surface, not a role name.
interfaceEnabled=false refuses local terminal channels; no remote
authority is granted. A local interface may supply confirmation only
during explicit execution when policy permits; non-TTY input is refused.
OperatorLink, TraceFeed, experimental browser and cryptography are
independently assembled with separate rights.

The interface/terminal namespace works without -d:withCli. The cli/
implementation directory and legacy imports remain transitional.
Historical compile profiles are code exclusions, not agent roles:
offline, noWorkspace, noBuiltinTools, noRag, noSkills, noSecurity, etc.
Runtime settings in a standard binary can leave corresponding
capabilities unattached; they do not remove compiled code or provide
OS network isolation. HTTPS builds may still require -d:ssl.
Full conditional-variant removal and the physical cli/ relocation
remain separate migration work. Runtime cannot restore code removed
from a stripped binary.

## 5. Nimble

The .nimble file declares version 0.5.1, srcDir=src, Nim >=2.4.0,
Apache-2.0 and excludes docs/tests/examples/scripts/build from the
installed package. It does not publish a universal agent executable.

| Task | Purpose |
|---|---|
| nimble install | Install library source, then compile your own Nim program |
| nimble test | Compile/run suites including Linux extras |
| nimble examples | Compile examples into build/examples without running them |
| nimble sdk_capabilities_acceptance | Test installed consumers, context/memory/extensions |
| nimble sdk_acceptance, sdk_async_acceptance, sdk_installation_acceptance | Installation, tool metadata, terminal journeys |
| nimble sdk_convergence_acceptance, sdk_profile_acceptance, sdk_cli_acceptance | Budgets, provider transitions, compiled profiles, exit codes and PTY |
| nimble wave1_acceptance, wave2_acceptance, wave3_acceptance | Historical integration suites, separate from minimal usage |
| nimble decision_bench | Compile and run R42 decision bench |
| nimble code_zero | Compile historical Code Zero example; not an SDK constructor |
| nimble namespace_lock, native_namespace | Separately compile Linux native helpers |
| nimble windows_job_guardian | Separately compile Win32 recovery witness |

Historical QA tasks use Python for testing/PTY, not a Nim runtime
dependency. NIMAGENT_QA_SHARD_COUNT, NIMAGENT_QA_SHARD_INDEX and
NIMAGENT_QA_LIST control CI, not agent roles. Tag and development main
installation are different; pin the actual source revision.

## 6. Components external to the agent instance

| Component | Status |
|---|---|
| Builder | buildAgent is an in-process assembler. No generic external agent-builder executable is shipped. Composition examples and consumer hosts are separate Nim programs. |
| Memory/context | StorageBackend, EditableMemory, ContextFragmentStore, EvidenceLedger, ingestion and contributors can be built outside Agent and injected; host owns storage/lifecycle. |
| Interface | Terminal compiled into the application by import; independent OperatorLink and TraceFeed; static browser client embedded in optional server. No universal remote controller binary required. |
| Workspaces/verifiers | CandidateWorkspace, mandates, executors, candidate oracles and GoalVerifier are host services. No automatic publication authority. |
| Native processes | namespace_lock, native_namespace and windows_job_guardian are optional separate binaries. |
| Providers/connectors | Injected adapters; Ollama, API services, MCP stdio, OCR/voice engines are external processes/services only if selected. |
| Orchestration | scheduler, jobs, bounded delegation and documentary workers are optional; no active scheduler/subagent by default. |
| Secrets/transfers | Broker, envelopes, scoped transport, trace export and asymmetric protection are independent opt-ins. |

This is the canonical construction guide. Historical recipe guides may
mention names now isolated in the compatibility module. Constructor and
candidate tests qualify contracts, not actual language model autonomy.

## 7. Optional acceptance for a long Markdown draft

Use the same generic agent, existing goal/revision loop and an authorized
candidate workspace. The draft must be an actual file, not just a final chat
answer. The host declares the acceptance contract before starting the goal:

```nim
import nimagent
import nimagent/workspace/[candidate, markdown_goal]

# candidateWorkspace is a host-prepared CandidateWorkspace, with report.md
# included in its explicit modifiable/addable file mandate.
var options = defaultGoalStartOptions()
options.successCriteria = "Deliver report.md with findings and conclusion."
options.maxStrategyRevisions = 3
options.verifier = markdownGoalVerifier(candidateWorkspace,
  MarkdownDraftSpec(path: "report.md", maxBytes: 512 * 1024, minWords: 1200,
    sections: @[DraftSection(heading: "## Findings", minWords: 700),
                DraftSection(heading: "## Conclusion", minWords: 250)],
    forbiddenLiterals: @["TODO"]))
let result = agent.runTowardGoalSync("Complete report.md.", options)
```

The optional verifier checks the actual private tree: ordered unique required
ATX headings, minimum whitespace-delimited narrative counts, file size,
placeholder absence and optional trusted host review. Fenced code cannot satisfy
section coverage. Negative evidence on an unchanged tree permits bounded
revision. Integrity failure is unavailable, not success. The verifier never
writes, grants shell access or publishes a candidate. The semantic review
callback is optional; without it, verified success means **only the declared
structural contract**, not factual accuracy, source quality or literary merit.
A host can attach a separately implemented independent semantic evaluator. This
is a first acceptance primitive for long writing, not a full chapter scheduler
or a validated real-model long-document campaign.


A permanent role selected by `roleConfig` can be combined with `cognitionModule()` without additional constructor arguments. The optional cognitive policy changes only bounded run-local working postures, not the role profile, provider, module set or authority. See [context and memory](context-memory.md).

## Independent executable harnesses (standard application profile)

The standard and CLI profiles now expose the high-level cognition, roles,
workspace and documentary declarations through `import nimagent`. Importing
does not activate them. Smaller offline/provider-only/minimal profiles keep
their existing explicit imports. Compile a terminal application with
`-d:withCli` (or the CLI profile); the runtime authority remains independent
of the compiled interface.

For a TUI-only application, with no predefined task and no argument channel:

```nim
import nimagent

let agent = newAgent(config = applicationConfig(interactive = true,
  argumentsEnabled = false))
waitFor agent.runTui()
```

Compile and run the [complete example](../../examples/harnesses/tui_only.nim):

```sh
nim c -d:ssl -d:withCli --path:src -o:myagent examples/harnesses/tui_only.nim
./myagent
```

The operator supplies the task after the prompt. No CLI parser is called.
Type `/model MODEL_ID` or `/provider KIND MODEL_ID` before a task to change
the active selection; `/help` shows compiled adapter choices. For an
argument-enabled binary use `--provider=KIND --model=MODEL_ID --prompt=TEXT`.
The chosen service needs its own usable credentials, endpoint and model.
The generic application system prompt remains unchanged. The control policy
admits interactive/embedded controls, not arguments or remote controls.
With `argumentsEnabled = true` (default), `runCliMain` also accepts one-shot
task arguments; its optional `tui = TuiOptions(enabled: true)` selects TUI
presentation when launched interactively.

For a read-only code catalogue and review cognition:

```nim
import nimagent
let agent = newAgent(config = applicationConfig(interactive = true,
  workspaceTools = false, modules = [
    projectSearchModule("./workspace"), cognitionModule(amReview)]))
quit(waitFor agent.runCliMain(tui = TuiOptions(enabled: true)))
```

The [documentary example](../../examples/harnesses/document_meta.nim)
uses `documentaryModule("./documents", "./document-state")` and
`cognitionModule(amMeta)`. The source and state paths are explicit authority
choices, must be disjoint, and the state parent must exist. The corpus is
read-only and uses bounded text ingestion; no OCR or embedding service is
implicitly selected. This single-corpus composition refuses a conflicting
context pager instead of replacing its authority. Advanced hosts may supply
an already opened live view. A cognition preset is configuration, not a
second constructor or a model-provider selection: plain ReAct needs no
cognition module, and the other seven profiles share the campaign presets.

The developer-only `nimagent/diagnostics` module (also accessible through
the façade with `-d:withDiagnostics`) contains bounded journal replay and
typed metacognitive diagnostics. It remains optional and does not change
the run. Active context ranking and metacognition remain in
`nimagent/context` and `nimagent/cognition`, respectively. The offline Python
campaign learner is still a qualification tool, not yet a public Nim
training API.

See [independent harness qualification](../qa/declarative_harnesses.md).
