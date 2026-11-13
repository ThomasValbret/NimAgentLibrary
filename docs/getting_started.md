# Getting started with nimagent

## Prerequisites

- Nim `2.4.0` (required by the package and CI; older toolchains are unsupported for this tree).
- OpenSSL (`libssl`) installed on the host when calling HTTPS cloud providers (`-d:ssl` is enabled automatically inside the repo via `config.nims`; pass `-d:ssl` when compiling external projects).
- Either an API key for a hosted provider or a local model server such as Ollama, LM Studio, or `llama.cpp`.

## Installation

```bash
nimble install nimagent
```

## First agent

Create `hello.nim`:

```nim
import std/asyncdispatch
import nimagent

proc main() {.async.} =
  let provider = newOpenAIProvider(
    apiKey = getApiKey("openai"),
    model = "gpt-4o-mini"
  )

  let agent = newAgent(
    name = "Assistant",
    provider = provider
  )

  let response = await agent.run("Hello! Who are you?")
  echo response

waitFor main()
```

Set the API key:

```bash
export OPENAI_API_KEY="<your-openai-api-key>"
```

Compile and run:

```bash
nim c -d:ssl -r hello.nim
```

Release build:

```bash
nim c -d:release -d:ssl hello.nim
./hello
```

## Streaming responses

Use `runStream` to print tokens as they arrive over SSE:

```nim
discard await agent.runStream(
  "Write a haiku about compiled code.",
  onChunk = proc(chunk: string): Future[void] {.async.} =
    stdout.write(chunk)
    stdout.flushFile()
)
echo ""
```

## Local provider example

With Ollama running locally:

```nim
import nimagent

let provider = newOllamaProvider(
  baseUrl = getOllamaHost(),
  model = "llama3.2"
)
```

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
