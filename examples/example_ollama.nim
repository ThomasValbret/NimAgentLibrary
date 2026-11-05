## Example 2: Agent with Ollama (local model)
## Compile with: nim c -d:release -d:ssl --path:src examples/example_ollama.nim
## Requires: ollama run llama3.2

import std/asyncdispatch
import nimagent

proc main() {.async.} =
  echo "=== Local Ollama Agent ==="

  let provider = newOllamaProvider(
    baseUrl = getOllamaHost(),
    model = "llama3.2",
    temperature = 0.7
  )

  let agent = newAgent(
    name = "LocalBot",
    provider = provider
  )

  let response = await agent.run("Explain the advantages of compiled LLM agents to me")
  echo "\nResponse: ", response

when isMainModule:
  waitFor main()
