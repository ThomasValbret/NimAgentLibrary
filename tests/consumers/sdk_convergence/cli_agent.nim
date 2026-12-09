import std/options
import nimagent
import "nimagent/interface/terminal"

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

let primary = newOllamaProvider(model = "llama3.2")
let alternate = newOllamaProvider(model = "qwen2.5-coder:3b")
primary.options.timeoutMs = 180_000
alternate.options.timeoutMs = 180_000
var cfg = buildConfig(interactive = true, workspaceTools = false)
var policy = cfg.control.get()
policy.features.incl(cfgModel)
policy.selections = @[LLMProvider(primary), LLMProvider(alternate)]
cfg.control = some(policy)
let agent = newAgent(primary, tools = [addTool()], config = cfg)
quit(waitFor agent.runCliMain())
