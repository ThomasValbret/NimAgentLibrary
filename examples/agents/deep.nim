## A local investigation. The child can only read the explicitly granted tool.
import nimagent

let agent = newAgent(role = researcher, model = ollama(), modules = [
  project("./project"), memory(), planning(), reflection(),
  lifecycle(12, maxProviderSends = 24, maxProviderPosts = 36, repeatedReads = 4),
  reviewer(tools = @["read_context_fragment"]),
  switchableTools(["reviewer"]), tui(), cli()
])
quit(agent.start())
