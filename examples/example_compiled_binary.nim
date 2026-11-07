## Example 4: Agent compiled into standalone binary
## Minimal default build (no CLI overhead):
##   nim c -d:release -d:ssl --path:src examples/example_compiled_binary.nim
## With full optional CLI (`--workspace`, `--model`, `--security`, `-i`, `--help`):
##   nim c -d:release -d:ssl -d:withCli --path:src examples/example_compiled_binary.nim

import std/asyncdispatch
import nimagent

when not NimAgentWithCli:
  import std/os

proc main() {.async.} =
  var provider = newOllamaProvider()
  provider.options.timeoutMs = 5_000
  provider.options.maxRetries = 0

  var cfg = defaultConfig()
  cfg.maxSteps = 5
  cfg.enableTracing = false

  let agent = newAgent(
    name = "CompiledAgent",
    provider = provider,
    tools = newToolRegistry(newWorkspaceTools()),
    config = cfg
  )

  when NimAgentWithCli:
    discard await agent.runCli()
  else:
    let args = commandLineParams()
    let prompt = if args.len > 0: args[0] else: "Say hello"
    echo "=== Standalone compiled agent (CLI excluded) ==="
    echo await agent.run(prompt)

when isMainModule:
  waitFor main()
