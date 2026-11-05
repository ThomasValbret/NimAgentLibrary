## Example 1: Basic chat agent
## Compile with: nim c -d:release -d:ssl --path:src examples/example_basic_chat.nim

import std/asyncdispatch
import nimagent

proc main() {.async.} =
  echo "=== Basic chat agent ==="

  let provider = newOpenAIProvider(
    apiKey = getApiKey("openai"),
    model = "gpt-4o-mini"
  )

  var cfg = defaultConfig()
  cfg.maxSteps = 10
  cfg.maxContextTokens = 16000
  cfg.enableTracing = true

  let agent = newAgent(
    name = "ChatBot",
    provider = provider,
    config = cfg
  )

  let response = await agent.run("Hello! Who are you?")
  echo "\nResponse: ", response
  echo "Tokens used: ", agent.totalUsage.totalTokens

when isMainModule:
  waitFor main()
