## Optional console/embedded access to a shell already registered by the host.
import std/json
import ./[declarations, tool_controls]
import ../core/[runtime, execution]
import ../tools/registry
import ../context/[prepared_sources, task_assembler]

const outputFact = "_nimagent.shell.selectedOutput"
proc attachShellOutput*(agent: Agent) =
  var cache: PreparedSources
  agent.attachContributor(ContextContributor(id: "user-shell", permanent: true, collect: proc(
      a: Agent): FragmentContribution =
    let text = a.session.getFact(outputFact)
    let sources = if text.len == 0: newSeq[PreparedSource]() else: @[PreparedSource(uri: "user-shell/last", text: text)]
    cache.prepareSources("user-shell", sources)))

proc shellControls*(channels: set[ControlMode], allowContext = false): seq[ControlDeclaration] =
  proc args(script: string): JsonNode = %*{"mode": "shell", "script": script}
  result.add(toolControl[string]("shell", "Execute a local shell command", "workShell", channels, args))
  if allowContext:
    result.add(toolControl[string]("shell-context", "Execute and select bounded output for context", "workShell",
      channels, args,
      proc(a: Agent, res: ToolDispatchResult) =
      a.session.setFact(outputFact, if res.projectedOutput.len > 0: res.projectedOutput else: res.rawOutput)))
