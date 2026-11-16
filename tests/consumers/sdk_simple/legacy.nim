## Historical registry constructors and async/string entrypoints.
import std/asyncdispatch
import nimagent

llmTool "Add":
  proc add(a, b: int): Future[int] {.async.} = return a + b

let registry = newToolRegistry([addTool()])
let agent = newAgent("Legacy", newOllamaProvider(), nil, registry)
let unnamed = newAgent(newOllamaProvider(), tools = registry)
proc oldMain() {.async.} =
  let text: string = await agent.run("hello")
  let reply: RunResult = await unnamed.runResult("hello")
  discard text
  discard reply
# Compile only: never contact a provider.
doAssert agent.tools == registry
