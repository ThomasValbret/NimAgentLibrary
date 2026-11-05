## Example 5: Agent with custom runtime hooks
## Compile with: nim c -d:release -d:ssl --path:src examples/example_runtime_hooks.nim

import std/[asyncdispatch, json]
import nimagent

proc main() {.async.} =
  echo "=== Agent with runtime hooks ==="

  var customHooks = defaultHooks()

  customHooks.beforeInference = proc(agent: Agent, messages: seq[Message]): Future[bool] {.async.} =
    echo "[HOOK] Inference requested with ", messages.len, " messages"
    return true

  customHooks.afterInference = proc(agent: Agent, response: Message): Future[void] {.async.} =
    echo "[HOOK] Response received: ", response.content[0 ..< min(50, response.content.len)], "..."

  customHooks.beforeToolCall = proc(agent: Agent, toolName: string, args: JsonNode): Future[bool] {.async.} =
    echo "[HOOK] Tool call: ", toolName, " with args: ", args
    return true

  customHooks.afterToolCall = proc(agent: Agent, toolName: string, toolResult: string): Future[void] {.async.} =
    echo "[HOOK] Result from ", toolName, ": ", toolResult[0 ..< min(50, toolResult.len)], "..."

  customHooks.onCycleEnd = proc(agent: Agent, step: int, response: string): Future[void] {.async.} =
    echo "[HOOK] Completed ReAct step #", step

  customHooks.onError = proc(agent: Agent, error: ref Exception): Future[void] {.async.} =
    echo "[HOOK] Error caught: ", error.msg

  let provider = newOpenAIProvider(
    apiKey = getApiKey("openai"),
    model = "gpt-4o-mini"
  )

  let agent = newAgent(
    name = "HookedAgent",
    provider = provider,
    hooks = customHooks
  )

  let response = await agent.run("Explain what a hook is in programming")
  echo "\nResponse:\n", response

when isMainModule:
  waitFor main()
