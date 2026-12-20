## Compile with -d:withCli; pass the task using --prompt.
import nimagent

proc basicHarness*(provider: LLMProvider = nil): Agent =
  newAgent(provider = provider)

when isMainModule:
  quit(waitFor basicHarness().runCliMain())
