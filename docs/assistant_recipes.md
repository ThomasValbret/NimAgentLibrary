# Start simple, expand deliberately (development branch)

> Historical compatibility recipes. New applications should use [the construction guide](guides/agent_construction.md). Old constructor examples require `import nimagent/compat/constructors` in addition to `import nimagent`.

These additive recipes are not in the immutable release v0.5.1. Install the
candidate/current development revision using the exact-commit recipe in the
README. They do not replace legacy constructors, AgentOptions, or specialized
modules.

## A bounded assistant

```nim
import nimagent
import nimagent/compat/constructors

let a = newAssistant(newOllamaProvider())
let reply = a.runSync("Explain this idea.")
echo reply.text
```

Defaults: 12 steps per run, 40 session inferences, 80 session POSTs, embedded
control, strict explicit tool permissions. No model or extra tools are silently
selected. Supply `assistantConfig(instructions = "...", maxInferences = 100,
maxPosts = 200)` to change the bounds. Use the existing agentTool API for
explicit permissions; legacy inferred permissions remain available through
newAgent. Supply a FileStorageBackend for durable session history and runtime
recovery. A persistent session is not an implicit grant to repeat an interrupted
effect.

```nim
let deterministic = newOfflineAssistant()
```

Offline means no model provider; for a network-free build select the offline
profile and attach only non-network tools.

## Configure a role, not a specialized constructor

```nim
import nimagent
import nimagent/compat/constructors
import nimagent/recipes

let config = roleConfig(role = coder)
let agent = newAgent(config = config)
```

The predefined roles (assistant, coder, researcher, documentalist) read embedded
YAML sheets from `src/nimagent/roles/presets/`. They set instructions and bounded
defaults, not tool grants. Customize the returned AgentConfig normally, or use
`roleConfigFromYaml` for explicitly supplied, trusted profile text. The supported
YAML subset is a strict flat mapping with JSON-quoted strings and positive
decimal integers; unknown and duplicate keys fail closed. No general YAML parser,
automatic filesystem loading, or implicit permission inheritance. Existing JSON
profile packs and `roleConfig(RoleProfile(...))` remain available.

Use the same general constructor for every role. `roleConfig` composes the
existing `RoleProfile` and `ControlModule` contracts with an ordinary
`AgentConfig`; `defaultConfig()` remains available, and `assistantConfig()`
is the bounded alternative. The role name/instructions never grant a permission.

```nim
import nimagent
import nimagent/compat/constructors
import nimagent/recipes

let config = roleConfig(
  RoleProfile(id: "researcher", instructions: "Inspect the project and cite evidence."),
  config = assistantConfig(),
  modules = [workspaceModule("/absolute/path/to/project")])
let a = newAgent(provider = newOllamaProvider(), config = config)
echo a.runSync("What is the architecture of this project?").text
```

The workspace module grants explicit read-only scope and assembles discovery,
lexical retrieval and a bounded architecture contribution. It performs a
bounded incremental preparation before public searches and architecture
contributions (including within a run). An unfinished pass remains partial;
stale references are rejected by live revision checks. Linux inotify events trigger bounded preparation, with a periodic fallback.
No background thread or unbounded scan is implied. Reopening/reconstructing the module prepares
from the actual authorized filesystem, not the old architecture report. It does not grant
writes, shell, embeddings or implicit AGENTS.md ingestion. The optional admit
callback excludes sensitive subtrees. Use the same config with
`newOfflineAssistant(config = config)` or `buildAgent(..., AgentOptions(...))`
as appropriate. Role composition is fixed at creation: for a selectable
instruction-only catalog, use the existing `attachRoles` API instead.

## Add editing capabilities (Linux/Git)

```nim
let config = roleConfig(
  RoleProfile(id: "coder", instructions: "Make small verified edits."),
  config = assistantConfig(),
  modules = [workModule("/absolute/path/to/git-checkout",
    modifiableFiles = @["src/main.nim"], strategy = esHashline)])
let a = newAgent(provider = provider, config = config)
```

Choose exact files that may be edited. The work module uses the existing
WorkEditor and worktree mandate; commands require explicit approvedCommand
descriptors. There is no general shell or implicit publication. Use the
[verified coder mission](coder_mission_recipe.md) to add an independent oracle
and candidate publication. Default work-tool read scope is the authorized Git
repository, or narrow it using readableFiles/readablePrefixes. The independent
workspaceModule may be added when the host explicitly grants directory-level
read discovery (which can include untracked files); do not add it blindly to a
narrow Git mandate.

## Frontier assistant: declared capabilities, not guessed model names

```nim
import nimagent
import nimagent/compat/constructors

# Supply an explicitly configured provider for a model whose limits you checked.
let a = newFrontierAssistant(provider, contextTokens = 128000,
  outputTokens = 32768, capacityEvidence = "Model/endpoint documentation reference")
```

The numbers are an illustrative host declaration, not a catalog of any specific
frontier model. contextTokens is a conservative joint input/output window.
If the provider publishes separate input and output limits, choose a safe
joint window or reduce the input accordingly. outputTokens must be accepted
by the exact endpoint/model and include hidden reasoning when the provider
charges it to that cap. For OpenAI-compatible APIs accepting
max_completion_tokens, set completionTokens to true. Explicit reasoningEffort
must be exposed by the adapter and supported by the actual model. No implicit
paid fallback or automatic effort escalation. Anthropic and Gemini native
reasoning protocols are not added by this lot.

The constructor copies the adapter, locks provider/model identity and records
the host's capacity evidence in the inspectable configuration. It sets an opt-in
full reserve: 128,000 joint tokens and 32,768 output leaves 95,232 estimated
input tokens, not the legacy 25% clamp. Per-request uncapped or larger output
is refused; a context that cannot fit is suspended. Runtime manifests report
the effective budget; actual usage still depends on the provider and estimator.
The SDK cannot remotely certify a host declaration or guarantee billing or an
uninterrupted full answer. Compaction uses a smaller summary cap under this
opt-in policy.

See [the plan and follow-on work](qa/assistant_recipes_frontier_plan.md) for
protocol-specific reasoning, capability qualification, reflection and
real-model evaluation. No new runtime or dependency has been introduced.
