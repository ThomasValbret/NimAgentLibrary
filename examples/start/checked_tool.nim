import nimagent
import nimagent/testing
import nimagent/runtime/inspection

llmTool("Add two integers", defaultSafePermissions()):
  proc add(a, b: int): int = a + b

let model = newScriptedProvider([
  assistantMsg("", @[ToolCall(id: "sum", name: "add", arguments: """{"a":20,"b":22}""")]),
  assistantMsg("Done")])
var cfg = applicationConfig(interfaceEnabled = false, workspaceTools = false)
cfg.maxSteps = 3
let agent = buildAgent("calculator", AgentOptions(provider: model, config: cfg,
  tools: @[addTool()], storage: newMemoryStorageBackend()))
doAssert agent.constructionManifest()["tools"].len == 1
let reply = agent.runSync("Add 20 and 22.")
doAssert reply.status == rsCompleted
doAssert model.calls == 2 and model.toolReplies == @["42"]
echo model.toolReplies[0]
