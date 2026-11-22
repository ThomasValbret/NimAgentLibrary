import nimagent

llmTool "Convert a duration in hours to minutes":
  proc minutes(hours: int): int = hours * 60

proc durationAgent*(provider: LLMProvider, storage: StorageBackend = nil): Agent =
  newAgent(provider, offline = provider == nil, storage = storage, tools = [minutesTool()])
