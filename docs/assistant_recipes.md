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
