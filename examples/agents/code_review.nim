## Read-only review of the project/ directory.
import nimagent

let agent = newAgent(role = coder, model = ollama(), modules = [
  project("./project"), verification(), memory(), lifecycle(),
  planning(actWithTools), switchableTools(["searchDiscovery"]), tui(), cli()
])
quit(agent.start())
