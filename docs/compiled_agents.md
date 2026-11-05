# Compiled agents

A practical advantage of `nimagent` is that an agent compiles into a single native executable with zero Python or Node runtime overhead.

## Why compile?

- Simple distribution: one binary instead of a virtual environment or `node_modules` tree.
- Local-first deployment: ideal for CLI utilities, daemons, local assistants, and edge devices.
- Predictable runtime surface: explicit compile-time types, permissions, and runtime config gates (`allowedRuntimeConfigs`).
- Small container images: multi-stage builds only need `ca-certificates` and `libssl3` for HTTPS APIs.

## Minimal example

```nim
import std/asyncdispatch
import nimagent

proc main() {.async.} =
  let provider = newOllamaProvider(
    baseUrl = "http://localhost:11434",
    model = "llama3.2"
  )

  let agent = newAgent(
    name = "CompiledAgent",
    provider = provider
  )

  let response = await agent.run("Explain compilation in Nim.")
  echo response

waitFor main()
```

## Compilation

Development:

```bash
nim c -d:ssl -r agent.nim
```

Release build:

```bash
nim c -d:release -d:ssl agent.nim
```

Size-oriented build:

```bash
nim c -d:release -d:ssl --opt:size agent.nim
```

Cross-compilation (when target toolchain is installed):

```bash
nim c -d:release -d:ssl --os:windows --cpu:amd64 agent.nim
nim c -d:release -d:ssl --os:linux --cpu:amd64 agent.nim
```

## Basic runtime practices

- Keep `maxSteps` bounded for CLI agents.
- Set `enableTracing = false` in production CLI binaries for clean `stdout` output (file logging is disabled by default unless `traceLogEnabled` is explicitly enabled).
- Enable `secStandard` (or `secCognitif`) whenever tools interact with files or external resources.
- Prefer `defaultConfig()` and override specific fields:

```nim
var cfg = defaultConfig()
cfg.maxSteps = 8
cfg.maxContextTokens = 16000
cfg.enableTracing = false

let agent = newAgent(
  name = "SmallAgent",
  provider = provider,
  config = cfg
)
```

## Docker sketch

```dockerfile
FROM nimlang/nim:latest AS builder
WORKDIR /app
COPY . .
RUN nimble install -y --depsOnly
RUN nim c -d:release -d:ssl agent.nim

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libssl3 && rm -rf /var/lib/apt/lists/*
COPY --from=builder /app/agent /usr/local/bin/agent
ENTRYPOINT ["/usr/local/bin/agent"]
```
