## Heritage tool-call text formats → current normalization path.

import std/[unittest, json, strutils]
import ../src/nimagent/providers/tool_call_adapter
import ../src/nimagent/normalization/normalizer
import ../src/nimagent/validation/json_schema

suite "ProviderToolCallAdapter → normalization":
  test "parse json tool call fence":
    let text = """
Here is my response.
```json
{
  "name": "ctx_memory_search",
  "arguments": {"query": "math.nim"}
}
```
"""
    let calls = extractToolCalls(text)
    check calls.len == 1
    check calls[0].name == "ctx_memory_search"
    check calls[0].arguments.contains("math.nim")
    let schema = %*{
      "type": "object",
      "properties": {"query": {"type": "string"}},
      "required": ["query"]
    }
    let adj = defaultNormalization().normalizeCall(calls[0], schema)
    check adj.refusal == ""
    check validateToolArguments(parseJson(adj.arguments), schema).len == 0

  test "parse cogito tool tags":
    let text = """
Je vais vous aider à résoudre ce problème étape par étape.
1. D'abord, je vais chercher des informations en mémoire :
<|tool▁calls▁begin|><|tool▁call▁begin|><|tool▁class▁begin|>ctx_memory_search<|tool▁class▁end|><|tool▁function▁begin|>ctx_memory_search<|tool▁sep|>{"query": "math.nim"}<|tool▁function▁end|><|tool▁call▁end|><|tool▁calls▁end|>
"""
    let calls = extractToolCalls(text)
    check calls.len == 1
    check calls[0].name == "ctx_memory_search"
    check calls[0].arguments.contains("math.nim")
    check detectedFormat(text) == tcfCogitoTags

  test "parse multiple tool calls":
    let text = """
<|tool▁calls▁begin|><|tool▁call▁begin|><|tool▁class▁begin|>first_tool<|tool▁class▁end|><|tool▁function▁begin|>first_tool<|tool▁sep|>{"a": 1}<|tool▁function▁end|><|tool▁call▁end|><|tool▁call▁begin|><|tool▁class▁begin|>second_tool<|tool▁class▁end|><|tool▁function▁begin|>second_tool<|tool▁sep|>{"b": 2}<|tool▁function▁end|><|tool▁call▁end|><|tool▁calls▁end|>
"""
    let calls = extractToolCalls(text)
    check calls.len == 2
    check calls[0].name == "first_tool"
    check calls[0].arguments == """{"a": 1}"""
    check calls[1].name == "second_tool"
    check calls[1].arguments == """{"b": 2}"""

  test "reject malformed json args via current schema validator":
    let schema = %*{
      "type": "object",
      "properties": {"query": {"type": "string"}},
      "required": ["query"]
    }
    let call = ToolCall(id: "c0", name: "lookup", arguments: "{malformed json}")
    let adj = defaultNormalization().normalizeCall(call, schema)
    check adj.refusal.len > 0

  test "parser does not execute":
    let text = "```json\n{\"name\":\"rm\",\"arguments\":{\"target\":\"/\"}}\n```"
    let calls = extractToolCalls(text)
    check calls.len == 1
    check calls[0].name == "rm"

  test "unknown tool left for registry — schema object alone validates":
    let schema = %*{"type": "object"}
    let call = ToolCall(id: "c1", name: "unknown_tool", arguments: "{\"test\": 1}")
    let adj = defaultNormalization().normalizeCall(call, schema)
    check adj.refusal == ""

  test "narrative citation with JSON stays text":
    # Mentions a tool and JSON without a recognized envelope → not a call.
    let text = "Je vais appeler ctx_memory_search avec la query math.nim: {\"query\": \"math.nim\"}."
    let calls = extractToolCalls(text)
    check calls.len == 0
    check detectedFormat(text) == tcfNative
