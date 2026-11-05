## Tests for JSON serialization

import std/[unittest, json]
import nimagent/messages

suite "JSON Serialization":
  test "User message to JSON":
    let msg = Message(role: Role.User, content: "Hello")
    let j = %*{
      "role": $msg.role,
      "content": msg.content,
      "toolCallId": msg.toolCallId
    }
    check j["role"].getStr() == "User"
    check j["content"].getStr() == "Hello"

  test "Message with tool calls to JSON":
    let tc = ToolCall(
      id: "call_123",
      name: "read_file",
      arguments: "{\"path\":\"/tmp/test.txt\"}"
    )
    let msg = Message(
      role: Role.Assistant,
      content: "I'm going to read",
      toolCalls: @[tc]
    )

    var toolCallsJson = newJArray()
    for t in msg.toolCalls:
      toolCallsJson.add(%*{
        "id": t.id,
        "name": t.name,
        "arguments": t.arguments
      })

    let j = %*{
      "role": $msg.role,
      "content": msg.content,
      "toolCalls": toolCallsJson
    }

    check j["toolCalls"].len == 1
    check j["toolCalls"][0]["name"].getStr() == "read_file"

  test "Tool schema JSON valid":
    let schema = %*{
      "type": "object",
      "properties": {
        "query": {
          "type": "string",
          "description": "The search query"
        },
        "limit": {
          "type": "integer",
          "description": "Maximum number of results"
        }
      },
      "required": @["query"]
    }

    check schema["type"].getStr() == "object"
    check schema["properties"].hasKey("query")
    check schema["properties"].hasKey("limit")
    check schema["required"][0].getStr() == "query"

  test "Tool arguments JSON parsing":
    let argsStr = "{\"a\": 10, \"b\": 20, \"name\": \"test\"}"
    let args = parseJson(argsStr)

    check args["a"].getInt() == 10
    check args["b"].getInt() == 20
    check args["name"].getStr() == "test"

  test "Empty JSON parsing":
    let args = parseJson("{}")
    check args.kind == JObject
    check args.len == 0

  test "Invalid JSON error capture":
    var errorCaught = false
    try:
      discard parseJson("{invalid}")
    except JsonParsingError:
      errorCaught = true
    check errorCaught == true

  test "Role enum to string conversion":
    check $Role.System == "System"
    check $Role.User == "User"
    check $Role.Assistant == "Assistant"
    check $Role.Tool == "Tool"
