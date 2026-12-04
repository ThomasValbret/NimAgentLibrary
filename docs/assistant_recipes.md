# Start simple, expand deliberately (development branch)

These additive recipes are not in the immutable release v0.5.1. Install the
candidate/current development revision using the exact-commit recipe in the
README. They do not replace legacy constructors, AgentOptions, or specialized
modules.

## A bounded assistant

```nim
import nimagent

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

## Project assistant (Linux)

```nim
import nimagent
import nimagent/recipes

let a = newProjectAssistant("/absolute/path/to/project", newOllamaProvider())
let reply = a.runSync("What is the architecture of this project?")
echo reply.text
```

The constructor prepares the explicit read-only scope, discovery index and
lexical retrieval. It automatically contributes a bounded architecture report
as untrusted data and refreshes the index at a new run. Only read/list/search
tools are installed; no shell, edits, automatic embedding calls or implicit
AGENTS.md ingestion. The optional admit callback excludes sensitive subtrees.
Discovery may be partial; the manifest records admitted context. Use
newOfflineProjectAssistant for deterministic tool consumers. Advanced hosts can
attach hierarchical guidance, embeddings and memory via their existing
contracts. This recipe does not yet expose a durable project host or all these
options in one constructor.

## Coder assistant (Linux/Git)

```nim
import nimagent
import nimagent/recipes

let a = newCoderAssistant("/absolute/path/to/git-checkout", newOllamaProvider(),
  modifiableFiles = @["src/main.nim"], strategy = esHashline)
```

Choose exact files that may be edited. The recipe uses the existing WorkEditor
and worktree mandate; commands require explicit approvedCommand descriptors.
There is no general shell or implicit publication. Use the [verified coder
mission](coder_mission_recipe.md) to add an independent oracle and candidate
publication; do not treat a final answer as verified success. Default read scope
is the authorized repository, or narrow it using readableFiles/readablePrefixes.

See [the plan](qa/assistant_recipes_frontier_plan.md) for the design and further
qualification.

## Frontier assistant: declared capabilities, not guessed model names

```nim
import nimagent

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
