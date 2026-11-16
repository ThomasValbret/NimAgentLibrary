import nimagent

type Nothing = void
var completed = 0

llmTool("Aliased void result", async = true):
  proc notifyAlias(): Nothing =
    await sleepAsync(1)
    inc completed

let registry = newToolRegistry([notifyAliasTool()])
doAssert (waitFor registry.callTool("notifyAlias", "{}")) == ""
doAssert completed == 1
echo "void alias: payload empty, completed=", completed
