# nimagent

A lightweight Nim SDK for building small, inspectable AI agents that compile to native binaries.

## Key features

- **Native binaries**: compile agents to native executables (Nim >= 2.4.0); build with a C toolchain, run with platform C libraries and optionally OpenSSL for HTTPS.
- **ReAct loop + SSE streaming + typed outcomes**: run scripts via `agent.runSync(...)` (`RunResult`), inspect structured run outcomes without parsing model text via `agent.runResult(...)` (`RunResult`: `rsCompleted | rsPartial | rsBlocked | rsSuspended | rsFailed`), or stream live tokens via `agent.runStream(...)` with full tool-calling loops and optional `parallelToolCalls`.
- **Typed structured outputs**: generate strict JSON Schemas at compile time and deserialize directly into Nim objects via `agent.runStructured(MyType, ...)` (or `runStructured[MyType](agent, ...)`).
- **Multiple providers**: OpenAI & OpenAI-compatible APIs, Anthropic (`/v1/messages`), Google Gemini (`v1beta`), Ollama, LM Studio, and `llama.cpp` — with per-request `GenerationOptions` isolation, timeouts, exponential backoff retries, durable `ProviderSendRegistry` ceilings, and cumulative `TokenUsage` + optional `usage_costs` batch telemetry.
- **Session store, context view & durable storage**: separates retained `Session` history + structured `WorkingMemory` (`agent.session`) from the budgeted turn-coherent LLM prompt view (`ContextBuilder` + `ContextManifest`), non-destructive compaction (`80%` trigger -> `60%` target), dual-representation tool artifacts (`> 4 KiB` externalized with auto session-scoped `artifactRead`), `ExecutionJournal` recovery (`MemoryStorageBackend` by default or `fsync`-durable `FileStorageBackend`), and metadata-only diagnostic exports by default (`demMetadata`).
- **Local Vector Memory (RAG) & Skills**: zero-dependency chunking, cosine similarity retrieval, JSON disk persistence (`VectorMemory`), and Markdown skill injection (`SkillManager`).
- **Tool registry & `llmTool` / `agentTool` macros**: define sync or async tools with automatic JSON Schema argument validation and explicit `ToolPermissions`.
- **Built-in safe tools**: `echoTool`, recursive-descent `calculatorTool`, UTC-accurate `timeNowTool`, symlink-safe sandboxed workspace tools (`workspaceListTool`, `workspaceReadTool`, `workspaceWriteTool`, `workspaceSearchTool`), SSRF-protected `httpFetchTool`, and Linux X11 `computer_control` tools.
- **Active security & HITL**: context-aware technical validation (`secStandard`), Cognitive LLM Supervisor (`secCognitif`), per-tool overrides (`toolSecurity`), and async `confirmationHandler` callbacks.
- **Runtime hooks & dynamic config**: instrument inference, tool calls, errors, and cycle ends; selectively unlock runtime updates via `allowedRuntimeConfigs`.

## Status

Development SDK for an access-controlled pilot. The manifest version is **0.2.0**;
identify the code by its full commit as well. The repository is private, there is
no published GitHub release, and installation by name from the official Nimble
index was not available when checked on 2026-11-16. The older `v0.2.1` tag does
not contain the simple SDK APIs shown here.

## Prerequisites and source installation

Verified: Linux x86_64, Nim **2.4.0**, Nimble **0.26.2**, GCC **13.3.0**. Put the
supported Nim toolchain on PATH first; an older system Nim is insufficient.
A C compiler/runtime is needed; HTTPS additionally needs OpenSSL and CA certificates.
Windows, ARM64, JS and Chronos are not validated by this installation recipe.

With Git repository read access already configured, obtain the exact revision
and install a copy in an isolated Nimble directory:

```bash
mkdir nimagent-evaluation
cd nimagent-evaluation
SDK_REV=383cf59ed52a183d5cfc6269f7be34392a918bf5
git clone --no-checkout https://github.com/ThomasValbret/NimAgentLibrary.git sdk-source
git -C sdk-source checkout --detach "$SDK_REV"
test "$(git -C sdk-source rev-parse HEAD)" = "$SDK_REV"
printf '%s\n' "$SDK_REV" > sdk-source/SOURCE_REVISION
SDK_SOURCE="$PWD/sdk-source"
NIMBLE_ROOT="$PWD/nimble-local"
(cd "$SDK_SOURCE" && nimble --nimbleDir:"$NIMBLE_ROOT" -y install)
```

[Getting started](docs/getting_started.md) also gives an authenticated ZIP channel
(or an identified maintainer ZIP), version/provenance checks and the exact local
dependency declaration. Do not embed a token in these commands or project files.
The `.nimble` requirement resolves a package you have installed locally; it does
not make this private development SDK available through an index.

## First consumer and compilation

Create your project outside `sdk-source`:

```bash
mkdir first-agent
cd first-agent
cp "$SDK_SOURCE/SOURCE_REVISION" SDK_SOURCE_REVISION
```

Save this manifest as `first_agent.nimble` (it uses the locally installed copy):

```nim
version = "0.1.0"
bin = @["agent"]
requires "nim >= 2.4.0"
requires "nimagent == 0.2.0"
```

Save this complete program as `agent.nim`:

```nim
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

let agent = newAgent(tools = [addTool()])
let reply = agent.runSync("Use add to calculate 20 + 22.")
case reply.status
of rsCompleted:
  echo reply.text
else:
  quit($reply.status & ": " & reply.code & " " & reply.message, QuitFailure)

for message in agent.memory.messages:
  if message.role == Role.Tool:
    echo "Tool result: ", message.content
```

From your consumer directory:

```bash
nimble --nimbleDir:"$NIMBLE_ROOT" -y build --nimcache:build/nimcache-standard
```

Compilation does not contact a model and needs no `--path:src` or internal import.
For HTTPS, add `-d:ssl` in the consumer build; it does not inherit the checkout's
`config.nims`. `runSync` is for a script's top level; async applications retain
`await agent.runResult(...)`. `rsCompleted` means a completed final answer, not
the success of every tool. Inspect the tool messages too.

## Local provider and execution

`newAgent()` uses Ollama `llama3.2` at `OLLAMA_HOST` or
`http://localhost:11434`; no paid provider is selected automatically. After
installing Ollama separately, start `ollama serve` in another terminal, then:

```bash
ollama pull llama3.2
./agent
```

These real-model commands were **not run** for this delivery. The verified
[fixture recipe](docs/getting_started.md#5-prepare-the-local-provider-then-run)
executes an actual tool and inspects `42` through a localhost HTTP fixture; it
does not validate Ollama or a hosted provider. Durable-budget defects remain a
separate required workstream before paid model campaigns.

## Optional CLI & Minimal Native Binaries

By default, CLI code (`nimagent/cli/agentcli`) is **excluded at compile time** so standalone binaries stay small and fast:

From the **consumer directory**, with the same `NIMBLE_ROOT`:

```bash
# Default build (CLI excluded)
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:release --nimcache:build/nimcache-release

# Opt-in native CLI (--workspace, --model, --security, --mode, -i, --help)
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:withCli --nimcache:build/nimcache-cli

# Minimal profile; combine with -d:ssl when using HTTPS
nimble --nimbleDir:"$NIMBLE_ROOT" -y build -d:nimagentMinimal --nimcache:build/nimcache-minimal
```

## Streaming & Structured Outputs

```nim
type SummaryCard = object
  headline*: string
  keyPoints*: seq[string]

# 1. Real-time SSE token streaming
discard await agent.runStream("Explain Nim compilation briefly.",
  onChunk = proc(delta: string): Future[void] {.async.} =
    stdout.write(delta)
    stdout.flushFile()
)

# 2. Compile-time JSON Schema generation + validation + typed deserialization
let card = await agent.runStructured(SummaryCard, "Summarize Nim benefits.")
```

## Advanced: Vector Memory (RAG) and explicit registries

```nim
import std/asyncdispatch
import nimagent

llmTool "Adds two numbers":
  proc add*(a, b: int): int = a + b

let provider = newOllamaProvider()
let tools = newToolRegistry([addTool(), calculatorTool(), httpFetchTool()])

let vm = newVectorMemory()
discard await vm.ingestText(provider, "Internal runbook content...", sourceId = "runbook")

let agent = newAgent("OpsBot", provider, tools = tools, vectorMemory = vm)
```

See [`examples/example_tool_calling.nim`](examples/example_tool_calling.nim),
[`examples/example_async_tool.nim`](examples/example_async_tool.nim) (`async = true`
with a business return type and explicit `await`), and
[`examples/example_advanced_rag_stream.nim`](examples/example_advanced_rag_stream.nim)
for complete examples.

## Security & Human-in-the-Loop (HITL)

Each `Tool` declares its own `SecurityLevel` (`secNone` by default in `llmTool`), which is registered in `ToolRegistry` and passed automatically to `Agent` (`security = true` by default):

| Tool Level | Behavior when `agent.security == true` |
|------------|----------------------------------------|
| `secNone` | Default when omitted in `llmTool`. No active security gate (JSON Schema validation still applies). |
| `secStandard` | Context-aware path/shell validation + HITL confirmation on write/dangerous tools. |
| `secCognitif` | Technical validation + isolated LLM Security Supervisor check + HITL on dangerous tools. |
| `secAlways` | Human confirmation required before **every** invocation of that tool. |

Compile with `-d:withCli` to use the existing terminal confirmation automatically;
no custom callback is required. This example asks for approval before running the tool:

```nim
import nimagent

llmTool("Deploys to production", secAlways):
  proc deployProd(envName: string): string =
    "Deployment placeholder for " & envName

let agent = newAgent("SecureBot", tools = [deployProdTool()])
discard waitFor agent.runCli()
```

Run with `--prompt="Use deployProd for staging"`. Confirmation accepts `y`, `yes`,
`o` or `oui`; any other response or EOF refuses. With redirected/non-terminal
stdin, confirmation refuses immediately without reading. The interactive REPL
requires a terminal; use `--prompt` for a pipeline. The SDK without CLI support
keeps refusing gated tools when no handler is supplied. Custom async confirmation
handlers remain available for GUI/server integrations.

A refused tool call is returned to the model as a tool error; the model can still
produce a final answer. It is not a resumable approval request and does not imply
`rsSuspended`. Inspect tool messages when the action's execution matters.
Resumable human approval is outside this delivery.

## Session Memory, Durable Storage & Recovery

`agent.session` holds the non-destructive conversation store, structured `WorkingMemory`, and artifact references (`agent.memory` remains a compatible delegating facade). For crash-recoverable local sessions, attach a `FileStorageBackend`:

```nim
let store = newFileStorageBackend("./agent_state", sessionId = "build_session_01", syncPolicy = sspFsync)
defer: store.close()

let agent = newAgent("BuildBot", provider, storage = store)
agent.session.setGoal("Fix compilation errors without altering public signatures")
agent.session.setFact("target_binary", "build/app")

# After an interrupted run, inspect any external tool action whose outcome was indeterminate:
for act in agent.journal.indeterminateActions():
  echo "Needs manual verification before retry: ", act.toolName, " (", act.actionId, ")"
```

## Local models

```nim
let ollama = newOllamaProvider(baseUrl = "http://localhost:11434", model = "llama3.2")
let llamaCpp = newLlamaCppProvider(baseUrl = "http://localhost:8080", model = "local-model")
```

## Documentation

- [Getting Started](docs/getting_started.md)
- [Compiled Agents](docs/compiled_agents.md)
- [Provider Configuration](docs/provider_setup.md)
- [Tools](docs/tools.md)
- [Runtime Hooks](docs/runtime_hooks.md)
- [QA audit & provisional user manual (FR)](docs/qa/README.md)

## Tests & Examples

From the SDK packaging checkout (Python 3 and POSIX for the recipes):

```bash
nimble test
nimble examples
nimble sdk_acceptance # Installed-package and terminal checks (Python 3, POSIX)
nimble sdk_async_acceptance # Async tool metadata and existing regressions
nimble sdk_installation_acceptance # Clone/ZIP, local install and source relocation
```

## Roadmap

See [ROADMAP.md](ROADMAP.md).

## License

Apache-2.0. See [LICENSE](LICENSE).
