## Public opt-in working tools. Core `import nimagent` does not load process/patch tooling.
## Compose with newAgent(session = session, tools = newWorkTools(root, session, ...)).
import ./tools/work_tools
export work_tools

import ./core/runtime
import ./memory/session
import ./providers/base
import ./tools/registry

proc bindWorkTools*(agent: Agent, root: string, modifiableFiles: seq[string],
    strategy = esExact, commands: seq[ApprovedCommandSpec] = @[],
    readableFiles: seq[string] = @[], readablePrefixes = @["."],
    limits = defaultWorkToolLimits(), stateDir = ""): WorkEditor {.discardable.} =
  ## Attach a host mandate to an existing agent without replacing its validators,
  ## registry, confirmation policy or other tools.
  if agent == nil or agent.session == nil or agent.session.isSessionRunBusy:
    raise newException(ValueError, "Working tools require an idle agent")
  if agent.provider != nil and not agent.provider.supportsTools():
    raise newException(ValueError, "Provider lacks tool calling")
  for name in [WorkReadToolName, WorkSearchToolName, WorkEditToolName, WorkCommandToolName]:
    if agent.tools.hasTool(name): raise newException(ValueError, "Tool already registered: " & name)
  result = newWorkEditor(strategy)
  agent.tools.registerAll(newWorkTools(root, agent.session, modifiableFiles, readableFiles,
    readablePrefixes, commands, stateDir, limits, result))
