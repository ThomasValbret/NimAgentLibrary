## Example 4: Agent compiled into standalone binary
## Compile with: nim c -d:release -d:ssl --path:src examples/example_compiled_binary.nim
## Run: ./example_compiled_binary "Summarize system health"
##
## Produces a single native binary with zero external runtime dependencies.

import std/[asyncdispatch, os]
import nimagent

proc main() {.async.} =
  let args = commandLineParams()
  let prompt = if args.len > 0: args[0] else: "Say hello"

  echo "=== Standalone compiled agent ==="
  echo "Prompt: ", prompt
  echo ""

  var provider = newOllamaProvider(
    baseUrl = getOllamaHost(),
    model = "llama3.2"
  )
  # Fast fail / short retry for CLI responsiveness when daemon is offline
  provider.options.timeoutMs = 5_000
  provider.options.maxRetries = 0

  var cfg = defaultConfig()
  cfg.maxSteps = 5
  cfg.enableTracing = false

  let agent = newAgent(
    name = "CompiledAgent",
    provider = provider,
    config = cfg
  )

  let response = await agent.run(prompt)
  echo response

when isMainModule:
  waitFor main()
