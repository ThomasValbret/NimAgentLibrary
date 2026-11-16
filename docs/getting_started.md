# Getting started with nimagent

## Prerequisites

- Nim `2.4.0` (required by the package and CI; older toolchains are unsupported for this tree).
- OpenSSL (`libssl`) installed on the host when calling HTTPS cloud providers (`-d:ssl` is enabled automatically inside the repo via `config.nims`; pass `-d:ssl` when compiling external projects).
- Either an API key for a hosted provider or a local model server such as Ollama, LM Studio, or `llama.cpp`.

## Installation

```bash
nimble install nimagent
```

## First agent with a tool

Start Ollama locally and install its model (`ollama pull llama3.2`). Create
`agent.nim` outside the SDK checkout:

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

Only the installed `nimagent` package is imported. There is no manual registry or
async procedure to write. To inspect a tool result after execution:

```nim
for message in agent.memory.messages:
  if message.role == Role.Tool:
    echo message.content
```

The local default is `newOllamaProvider()` with `llama3.2` at `OLLAMA_HOST`
(default `http://localhost:11434`). No paid provider is chosen from an API key
found in the environment. An unavailable server produces `rsFailed`; no hosted
fallback is selected. To override the provider:

```nim
let other = newAgent(newLMStudioProvider(), tools = [addTool()])
```

To force a local address independently of `OLLAMA_HOST`:

```nim
let local = newAgent(newOllamaProvider(baseUrl = "http://localhost:11434"),
  tools = [addTool()])
```

See [provider configuration](provider_setup.md) for explicit hosted providers.
Defaults have not changed: `AgentConfig.model` historically starts at
`gpt-4o-mini`, but the provider's own model determines the actual request;
`newAgent()` constructs an Ollama provider with `llama3.2`.

`runSync` returns `RunResult` without changing its status or diagnostics. Only
`rsCompleted` means a completed final answer. `rsPartial` retains truncated text;
`rsBlocked`, `rsSuspended` and `rsFailed` retain their reasons. Provider failures
produce `rsFailed`; storage exceptions still propagate, as on `runResult`.
Use `runSync` only at a script's top level: it drives the event loop and
blocks. Do not nest it in an async callback or running event loop.

The [acceptance recipe](sdk_simple_api.md) runs this path with a deterministic
local HTTP fixture, including the real tool result, without Ollama or paid calls.

## Advanced: async applications and streaming

Keep async code when your application already runs an event loop:

```nim
import std/asyncdispatch
import nimagent

proc main() {.async.} =
  let agent = newAgent()
  let reply = await agent.runResult("Hello!")
  echo reply.status, ": ", reply.text

waitFor main()
```

Streaming callbacks remain async:

```nim
discard await agent.runStream(
  "Write a haiku about compiled code.",
  onChunk = proc(chunk: string): Future[void] {.async.} =
    stdout.write(chunk)
    stdout.flushFile()
)
```

For terminal confirmation, compile with `-d:withCli` and call
`discard waitFor agent.runCli()`; the built-in handler asks for real consent.
No terminal means immediate refusal of gated tool calls, with no read from stdin.
Without CLI support, missing handlers keep refusing gated tools. Approval requests
are not resumable in this delivery; a tool denial is a tool error, and the final
answer can still complete. See [security and HITL](../README.md#security--human-in-the-loop-hitl).

## Configuration helpers

- `getApiKey("openai")` reads `OPENAI_API_KEY`.
- `getApiKey("anthropic")` reads `ANTHROPIC_API_KEY`.
- `getApiKey("gemini")` reads `GEMINI_API_KEY`.
- `getOllamaHost()` reads `OLLAMA_HOST`, defaulting to `http://localhost:11434`.

## Next steps

- [Create an agent with tools](tools.md)
- [Configure providers](provider_setup.md)
- [Compile an agent](compiled_agents.md)
- [Use runtime hooks](runtime_hooks.md)
