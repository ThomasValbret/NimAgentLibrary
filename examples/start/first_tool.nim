import nimagent

llmTool("Add two integers", defaultSafePermissions()):
  proc add(a, b: int): int = a + b

let agent = newAgent(offline = true, tools = [addTool()])
let call = ToolCall(id: "sum", name: "add", arguments: """{"a":20,"b":22}""")
let receipt = waitFor agent.dispatchToolCall(call, "Add", agent.journal.newRunId())
doAssert receipt.state == asCompleted and receipt.rawOutput == "42"
echo receipt.rawOutput
