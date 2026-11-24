## A non-coding consumer. The tool has no filesystem or network effects.
import nimagent
import nimagent/[normalization, composition]

llmTool "Convert whole hours to minutes":
  proc toMinutes(hours: int): int = hours * 60

proc lookupAgent*(provider: LLMProvider): Agent =
  result = newAgent(provider, tools = [toMinutesTool()])
  result.enableNormalization()
  result.exposeTools(@["toMinutes"])
