## test_tools.nim
## Unit tests for ToolRegistry, `llmTool` (including typed seq items & permissions), and `agentTool`.

import std/[json, asyncdispatch, unittest, tables, strutils]
import nimagent/tools/registry
import nimagent/tools/macros
import nimagent/tools/permissions

llmTool "Returns the sum of two integers.":
  proc testAdd*(a: int, b: int): string =
    return $(a + b)

llmTool "Greets someone, optionally with a suffix.":
  proc testGreet*(name: string, suffix: string = "!"): string =
    return "Hello " & name & suffix

llmTool("Joins integer tags", defaultWritePermissions()):
  proc testSeqTags*(tags: seq[int]): string =
    return tags.join(",")

suite "ToolRegistry":
  test "newToolRegistry creates empty registry":
    let reg = newToolRegistry()
    check len(reg.tools) == 0
    check isNil(reg.getToolsSchema())

  test "register and getToolsSchema":
    let reg = newToolRegistry()
    reg.register(Tool(
      name: "echo",
      description: "Echoes input",
      schema: %*{"type": "object", "properties": {"msg": {"type": "string"}}},
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        return args["msg"].getStr()
    ))
    check len(reg.tools) == 1
    let schema = reg.getToolsSchema()
    check schema.kind == JArray
    check schema.len == 1
    check schema[0]["function"]["name"].getStr() == "echo"

  test "callTool success and automatic JSON Schema rejection":
    let reg = newToolRegistry()
    reg.register(testAddTool())
    check (waitFor reg.invokeToolRaw("testAdd", "{\"a\": 2, \"b\": 3}")) == "5"
    let badType = waitFor reg.invokeToolRaw("testAdd", "{\"a\": \"oops\", \"b\": 3}")
    check "Error validating arguments" in badType

  test "callTool missing tool and runtime exception":
    let reg = newToolRegistry()
    check "does not exist" in (waitFor reg.invokeToolRaw("missing", "{}"))
    reg.register(Tool(
      name: "fail",
      description: "Always fails",
      schema: newJObject(),
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        raise newException(ValueError, "boom")
    ))
    let errRes = waitFor reg.invokeToolRaw("fail", "{}")
    check "Error executing tool" in errRes
    check "boom" in errRes

suite "llmTool and agentTool macros":
  test "llmTool generates typed array items and custom permissions":
    let tool = testSeqTagsTool()
    check tool.schema["properties"]["tags"]["type"].getStr() == "array"
    check tool.schema["properties"]["tags"]["items"]["type"].getStr() == "integer"
    check tpWriteOnly in tool.permissions
    check (waitFor tool.action(%*{"tags": [10, 20, 30]})) == "10,20,30"

  test "llmTool handles optional parameters":
    let tool = testGreetTool()
    check (waitFor tool.action(%*{"name": "Nim"})) == "Hello Nim!"
    check (waitFor tool.action(%*{"name": "Nim", "suffix": "?"})) == "Hello Nim?"

  test "agentTool expression macro returns ready-to-use Tool":
    let inlineTool = agentTool("Multiplies two ints"):
      proc mulInline(x, y: int): int = x * y
    check inlineTool.name == "mulInline"
    check (waitFor inlineTool.action(%*{"x": 6, "y": 7})) == "42"
