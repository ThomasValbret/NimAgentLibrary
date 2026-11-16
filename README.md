# nimagent

A lightweight Nim SDK for building small, inspectable AI agents that compile to native binaries.

## Key features

- **Native binaries**: compile agents to standalone executables with zero mandatory runtime dependencies (Nim >= 2.4.0).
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

`nimagent` `v0.2.0` is an active public SDK suitable for local-first CLI tools, embedded assistants, and lightweight agent workflows.

## Installation

```bash
nimble install nimagent
```

Or add it to your `.nimble` file:

```nim
requires "nimagent >= 0.2.0"
```

## Quick start

With Ollama running locally and `llama3.2` installed (`ollama pull llama3.2`),
save this as `agent.nim` in your own project after installing the package:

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
```

```bash
nim c -r agent.nim
```

`newAgent()` uses Ollama at `OLLAMA_HOST` (default `http://localhost:11434`),
model `llama3.2`. No paid provider is selected automatically. To pin the local
endpoint regardless of environment, pass
`newOllamaProvider(baseUrl = "http://localhost:11434")` as the first argument.
To choose another provider, pass it explicitly, for example
`newAgent(newLMStudioProvider(), tools = [addTool()])`.
Hosted providers require an explicit constructor and credentials; see
[provider configuration](docs/provider_setup.md). Global defaults are unchanged.

`runSync` blocks and returns the same `RunResult` as `await agent.runResult(...)`,
including `rsPartial`, `rsBlocked`, `rsSuspended` and `rsFailed`. Use it only at
the top level of a script; inside an async application or callback, await
`agent.runResult(...)` instead. The historical `await agent.run(...)` still
returns a string and can lose the distinction between completed and partial text.

For a deterministic installed-package run without a model or API key, see the
[SDK acceptance recipe](docs/sdk_simple_api.md).

## Optional CLI & Minimal Native Binaries

By default, CLI code (`nimagent/cli/agentcli`) is **excluded at compile time** so standalone binaries stay small and fast:

```bash
# Default build (CLI excluded)
nim c -d:release -d:ssl examples/example_compiled_binary.nim

# Opt-in native CLI (--workspace, --model, --security, --mode, -i, --help)
nim c -d:release -d:ssl -d:withCli examples/example_compiled_binary.nim

# Ultra-minimal build (strips RAG, Skills, and Built-in tools at compile time)
nim c -d:release -d:ssl -d:nimagentMinimal my_agent.nim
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

```bash
nimble test
nimble examples
nimble sdk_acceptance # Installed-package and terminal checks (Python 3, POSIX)
```

## Roadmap

See [ROADMAP.md](ROADMAP.md).

## License

Apache-2.0. See [LICENSE](LICENSE).
