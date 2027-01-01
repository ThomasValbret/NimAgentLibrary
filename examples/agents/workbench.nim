## Run beside separate documents/ and project/ directories. Keep state/ private.
import nimagent

let agent = newAgent(model = ollama(), modules = [
  roles([documentalist, coder, researcher]),
  documents("./documents"), project("./project"), persistentMemory("./state"),
  lifecycle(12, maxProviderSends = 40, maxProviderPosts = 60, repeatedReads = 4),
  planning(actWithTools), reflection(), safeguards(),
  reviewer(tools = @["read_context_fragment"], maxToolCalls = 16),
  switchableTools(["searchDiscovery", "reviewer"]), tui(), cli()
])
var code: int
try:
  code = agent.start()
finally:
  agent.storage.close()
quit(code)
