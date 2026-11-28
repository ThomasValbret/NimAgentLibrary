# Runtime hooks

Runtime hooks let you observe, audit, or gate every phase of the ReAct lifecycle without modifying the core agent loop.

For **presentation observers** that must not change work organization or repeat
effects, prefer `agent.observe` (best-effort `JournalListener`). See
[runtime_composition.md](runtime_composition.md). Hooks remain the place to
**gate** inference or tool calls.

## Available extension points

| Hook | Runs before/after | Can stop execution? |
|------|-------------------|---------------------|
| `beforeInference` | Before an LLM `generate` / `generateStream` call | Yes, by returning `false` |
| `afterInference` | After an LLM response is received | No |
| `beforeToolCall` | After security/HITL checks, right before tool execution | Yes, by returning `false` (emits a paired `Role.Tool` skip message so conversation history stays valid) |
| `afterToolCall` | After a tool returns its result string | No |
| `onCycleEnd` | At the end of each ReAct step (`step`, `response`) | No |
| `onError` | When a provider exception is caught | No |

## Basic example

```nim
import std/[asyncdispatch, json]
import nimagent

var hooks = defaultHooks()

hooks.beforeInference = proc(agent: Agent, messages: seq[Message]): Future[bool] {.async.} =
  echo "LLM call with ", messages.len, " messages"
  return true

hooks.afterInference = proc(agent: Agent, response: Message): Future[void] {.async.} =
  echo "Step tokens: ", response.usage.totalTokens

hooks.onCycleEnd = proc(agent: Agent, step: int, response: string): Future[void] {.async.} =
  echo "Completed step #", step

let agent = newAgent(
  name = "HookedAgent",
  provider = provider,
  hooks = hooks
)
```

## Tool gating example

When `beforeToolCall` returns `false`, `nimagent` skips executing the tool and automatically records a `Role.Tool` message explaining that the call was blocked—preventing orphaned `tool_calls` errors on subsequent OpenAI, Anthropic, or Gemini turns:

```nim
hooks.beforeToolCall = proc(agent: Agent, toolName: string, args: JsonNode): Future[bool] {.async.} =
  if toolName == "workspaceWrite" and agent.name != "trusted-writer":
    return false
  return true
```

## Execution order per ReAct step

```text
1. beforeInference(agent, context) → true/false
2. provider.generate / provider.generateStream
3. afterInference(agent, response)
4. For each ToolCall:
     a. Technical security check (`secStandard` / `secCognitif`)
     b. Cognitive LLM supervisor (`secCognitif`)
     c. Human confirmation callback (`confirmationHandler`)
     d. beforeToolCall(agent, toolName, args) → true/false
     e. JSON Schema validation + tool.action(args)
     f. afterToolCall(agent, toolName, result)
5. onCycleEnd(agent, step, finalResponse)
6. onError(agent, error) when an inference exception is caught
```
