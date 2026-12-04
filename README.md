<div align="center">

<img src="docs/assets/nimagent-mascot.webp" width="192" alt="NimAgent mascot: a crowned lynx with a violet cape" />

# NimAgent

### Give your model tools. Give your agent a mission. Keep control.

**The native Nim SDK for building AI agents that do real work.**

[![CI](https://github.com/ThomasValbret/NimAgentLibrary/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/ThomasValbret/NimAgentLibrary/actions/workflows/ci.yml)
[![Release](https://img.shields.io/badge/release-0.5.1-7857c5)](CHANGELOG.md)
[![Nim](https://img.shields.io/badge/Nim-2.4%2B-ffca28?logo=nim&logoColor=black)](https://nim-lang.org/)
[![License](https://img.shields.io/badge/license-Apache--2.0-263238)](LICENSE)

[Start building](#start-here) · [What you can build](#what-can-you-build) · [Examples](#explore-the-sdk) · [DevOps & capabilities](docs/DEVOPS.md) · [Guides en français](docs/agent_composition.fr.md)

</div>

NimAgent is a library, not another hosted assistant. Turn ordinary functions into LLM tools, connect a local or remote model, and compile the result into your own application. Start with a few lines. Add memory, retrieval, procedures, delegation and durable goals only when your project needs them.

> **Your agent does the work. NimAgent handles the execution, tracing, persistence and recovery.** No extra LLM calls are needed for runtime journaling or restoring persisted execution state. With durable storage configured, recovery is driven by the host and runtime, not by asking the model to reconstruct its own mission.

**New to Nim?** You only need to understand three things to start: `import` loads a library, `let` creates a value, and `proc` defines a function. If you have written Python, the examples will look familiar.

## A tool is just a function

```nim
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

let agent = newAgent(tools = [addTool()])
let reply = agent.runSync("Use add to calculate 20 + 22.")
echo reply.text
```

That's a model, a typed tool and an execution loop in one small program. `llmTool` turns the function's signature into a tool schema; the runtime handles the request, dispatch and tool result. The full checked version below also inspects the run status and records the tool output.

By default, this example uses local Ollama and `llama3.2`, not a paid hosted fallback. The model still needs to be installed and able to call tools.

## Start here

### 1 · Get the SDK

Install [Nim 2.4.0 or later](https://nim-lang.org/install.html), its Nimble package manager, Git and a native compiler. For the local-model example, install [Ollama](https://ollama.com/) too. No previous Nim project is required.

The published reference release is **0.5.1**. Install from an identified Git commit (or the documented ZIP route); public Nimble-index availability is not established yet. The default Nim package has no mandatory third-party Nim dependencies. HTTPS builds need OpenSSL, CA certificates and `-d:ssl`.

```bash
# Release 0.5.1 — an immutable source pin
export SDK_REV=6d840e9838d1bd319f025e2a3ec00f06f9390648

# Or explore the independently qualified development snapshot:
# export SDK_REV=534917e9165d95475f24330e6f761e618b44eebc
```

<!-- sdk-revision-select -->
```bash
: "${SDK_REV:?Set SDK_REV to the full 40-character commit SHA of the selected source}"
[[ "$SDK_REV" =~ ^[0-9a-f]{40}$ ]] || { printf '%s\n' 'SDK_REV must be a full lowercase commit SHA' >&2; exit 1; }
```

```bash
mkdir nimagent-evaluation
cd nimagent-evaluation
git clone --no-checkout https://github.com/ThomasValbret/NimAgentLibrary.git sdk-source
git -C sdk-source checkout --detach "$SDK_REV"
printf '%s\n' "$SDK_REV" > sdk-source/SOURCE_REVISION
SDK_SOURCE="$PWD/sdk-source"
NIMBLE_ROOT="$PWD/nimble-local"
(cd "$SDK_SOURCE" && nimble --nimbleDir:"$NIMBLE_ROOT" -y install)
mkdir first-agent
cd first-agent
```

Use a fresh isolated Nimble directory for each SDK revision. Never embed credentials in a clone URL or source file. See [the full installation guide](docs/getting_started.md) for alternatives, including verified archives.

### 2 · Make your first agent

Save the following as `first_agent.nimble` in your new directory.

```nim
version = "0.1.0"
bin = @["agent"]
requires "nim >= 2.4.0"
requires "nimagent == 0.5.1"
```

Save the complete checked example as `agent.nim`:

```nim
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

let agent = newAgent(tools = [addTool()])
agent.provider.options.timeoutMs = 180_000 # Tested CPU cold start
let reply = agent.runSync("Use add to calculate 20 + 22. Call the tool, then give its actual result.")
case reply.status
of rsCompleted:
  echo reply.text
else:
  quit($reply.status & ": " & reply.code & " " & reply.message, QuitFailure)

for message in agent.memory.messages:
  if message.role == Role.Tool:
    echo "Tool result: ", message.content
```

### 3 · Build and talk to it

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:nimagentProfile=ollama --nimcache:build/nimcache-ollama

# Start ollama serve in another terminal if it is not already running.
ollama pull llama3.2
./agent
```

The expected tool result is **42**. The surrounding natural-language reply varies by model. The real local Ollama tool-call path has been exercised; cold CPU startup can exceed a minute, so this checked example allows 180 seconds. No checkout import or private helper is needed. See [the real-model delivery](docs/qa/sdk_cli_real_delivery.md).

> An agent's final answer is not proof that its tools succeeded. Check the typed result and action receipts. This distinction is central to NimAgent.

## What can you build?

| Build | Start with | What you get |
|---|---|---|
| **Your own assistant** | `import nimagent` | Multi-turn conversation, streaming, typed tools and structured results. |
| **A coding agent** | [Work tools](docs/work_tools.md) + [coder recipe](docs/coder_mission_recipe.md) | Automatic scoped discovery, exact replacement, unified diff or Hashline editing, approved commands, candidate verification and publication. |
| **A document researcher** | [Context selection](docs/context_selection.md) + [citation recipe](docs/qa/citation_short_form.md) | Built-in local vector memory, hybrid retrieval, budgeted passages and independently checked quotations. |
| **A personal or project knowledge agent** | [Editable memory](docs/editable_memory.md) | Durable, scoped memory, update and withdrawal, dependency invalidation, candidate approval. |
| **An automation agent** | [Goals](docs/autonomy_goals.md) + [scheduler](docs/durable_scheduler.md) | Durable objectives, bounded advances, checkpoints, reconciliation and observable stops. |
| **A team of specialists** | [Delegation](docs/bounded_delegation.md) + [provider routing](docs/provider_setup.md) | Bounded child assignments with selected models, private context and compact replies. |
| **An agent with external integrations** | [MCP](docs/mcp_local.md) | Discover and invoke tools from an authorized local MCP server. |

### On the current development branch

The [qualified development snapshot](https://github.com/ThomasValbret/NimAgentLibrary/commit/534917e9165d95475f24330e6f761e618b44eebc) extends the tagged release with:

- **Web discovery + acquisition:** configurable SearXNG or host backend, bounded retrieval and revisioned source snapshots. [Receipt](docs/qa/web_search.md)
- **PNG OCR ingestion:** optional approved Tesseract command, source-byte integrity and citable extracted passages. [Receipt](docs/qa/ocr_chain.md)
- **An autonomy controller:** explicit armed/dormant construction, host-driven advancement and abstract cost reservation before effects. [Receipt](docs/qa/autonomy_mechanism.md)

These additions are merged on main, not retroactively included in tag `v0.5.1`. See [DevOps & capabilities](docs/DEVOPS.md) for platform, qualification and integration boundaries.

## Why NimAgent?

**Native by design.** Compile an agent into a binary or embed it in an application. Select adapters at compile time. No Python runtime is required by the core SDK.

**Models are interchangeable, not your architecture.** Ollama, OpenAI-compatible endpoints, Anthropic, Gemini, LM Studio and llama.cpp have built-in adapters. Route by role or lock the choice; use fixtures and deterministic procedures without a model.

**Control is part of the runtime.** Typed arguments, host-defined permissions, confirmations, scoped workspaces, request limits, journals and explicit outcomes help make actions inspectable. Permissions and OS isolation still depend on the policy and deployment you choose.

**Edit code with precision.** Choose exact search-and-replace, unified Git patches or **Hashline** (numbered, hashed line anchors). The editing strategy can be adapted or explicitly selected by the host. Revision checks, scope restrictions and post-write verification are shared across strategies. [Editing qualification](docs/qa/a2_editing.md).

**Semantic search without a vector database.** Native in-memory vector storage, text chunking, cosine similarity, optional JSON persistence and hybrid lexical/vector retrieval. Use a configured local or remote embedding provider, or supply precomputed vectors. No dedicated vector database or Python runtime is necessary for the SDK's retrieval engine. [Retrieval example](tests/consumers/retrieval/README.md).

**Give your agent a workspace, not a pile of prompts.** Enable scoped discovery and project guidance to automatically prepare a repository inventory, index symbols and relevant passages, and read applicable hierarchical instructions as the agent changes targets. The runtime can refresh discovery after configured tool effects and rereads admitted sources before inference. Access rules and token budgets remain in force; it does not indiscriminately ingest the filesystem. [Repository composition](docs/repo_composition_recipe.md) · [Project guidance](docs/coder_tools.md#hierarchical-documents).

**Context is assembled, not blindly accumulated.** Budget the input, select relevant fragments, keep source revisions and compact history. Use the same evidence mechanisms to check citations and invalidate outdated conclusions.

**Trace and recover without asking the model.** The runtime records inference and tool events, action identities, observed usage and execution outcomes. With durable storage, it restores goals, checkpoints and budget state without spending an inference on reconstructing the mission. An interrupted effect is reconciled against independent evidence before proceeding; it is not blindly repeated. The [crash-and-recovery proof](docs/qa/emblematic_resume_proof.md) demonstrates an end-to-end deterministic recovery with zero provider calls. Further model-dependent work may still require inference, and unresolved effects may require host or operator input.

## Take your agent to the terminal

To turn the same first project into an interactive terminal, replace `agent.nim` with the following code (keep `first_agent.nimble` and the isolated `NIMBLE_ROOT` from the quickstart). The interactive adapter is opt-in.

```nim
import nimagent
import nimagent/cli/interactive

let agent = newAgent()
waitFor agent.runInteractive()
```
```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:nimagentProfile=cli --nimcache:build/nimcache-cli
./agent
```

The terminal supports streamed ReAct and commands such as `/help`, `/goal`, `/plan`, `/auto` and `/model`. Additional controls and tools depend on host configuration. A bare terminal example does not grant filesystem or shell privileges. Read [compiled controls](docs/compiled_control.md) to create a command-line executable with meaningful exit codes, durable sessions and explicit operator permissions.

## Explore the SDK

| I want to… | Read or run |
|---|---|
| Get started, configure models, add functions | [Getting started](docs/getting_started.md) · [Providers](docs/provider_setup.md) · [Tools](docs/tools.md) |
| Compose my own application | [Composition](docs/agent_composition.md) · [Native builds](docs/compiled_agents.md) |
| Understand execution, policies and adaptation | [Runtime composition](docs/runtime_composition.md) · [Adaptation](docs/adaptation.md) · [Procedures](docs/procedure_recipe.md) |
| Build a coding assistant | [Coder tools](docs/coder_tools.md) · [Repository context](docs/repo_composition_recipe.md) · [Verified coder mission](docs/coder_mission_recipe.md) |
| Remember and cite things | [Targeted context](docs/targeted_context_recipe.md) · [Editable memory](docs/editable_memory.md) · [Corpus example](examples/example_corpus_inquiry.nim) |
| Deploy and validate | **[DevOps & capability catalog](docs/DEVOPS.md)** · [Detailed SDK capability map](docs/sdk_capabilities.md) · [CI](https://github.com/ThomasValbret/NimAgentLibrary/actions) |
| See executable examples | [examples/](examples/) · [Consumer acceptance programs](tests/consumers/) |

## What's next?

The SDK is in API stabilization. We are working toward easier named agent recipes, richer document formats and research workflows, better model-capability negotiation, a more complete reasoning-effort interface, and safely isolated parallel coding teams. Native desktop UI, hosted orchestration and universal model reliability are not current deliverables.

The [capability catalog](docs/DEVOPS.md) distinguishes available primitives, opt-in integrations and proposed extensions. This is a toolkit for developers, not a promise that every model will complete every task.

## Contributing & license

Try an example, report a reproducible failure, or contribute a small improvement. See [CONTRIBUTING.md](CONTRIBUTING.md), [CHANGELOG.md](CHANGELOG.md) and [ROADMAP.md](ROADMAP.md).

Licensed under **Apache-2.0** ([LICENSE](LICENSE), [NOTICE](NOTICE)). The current tree terms supersede the historical interim private-source notice period. Where paired English and French guides exist, the French reference governs any divergence.

<div align="center">

**Build something your agent can actually do.**

</div>
