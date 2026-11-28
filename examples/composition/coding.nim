import nimagent
import nimagent/tools/work_tools

proc codingAgent*(provider: LLMProvider, root: string, files: seq[string],
    strategy = esExact, commands: seq[ApprovedCommandSpec] = @[]): Agent =
  var config = defaultConfig()
  config.workspaceRoot = root
  result = newAgent(provider, offline = provider == nil, config = config)
  result.bindWorkTools(root, files, strategy, commands)
