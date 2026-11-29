## An explicitly exposed tool uses exactly the same dispatch as a model request.
import std/json
import ./declarations
import ../core/[runtime, execution]
import ../messages
import ../tools/registry

proc controlToolCall(agent: Agent, tool: string, args: JsonNode,
                      channel: ControlMode, record: proc(a: Agent,
                          reply: ToolDispatchResult) {.closure.} = nil): Future[ToolDispatchResult] {.async.} =
  ## Host implementation helper. Only the constructed declaration calls this helper.
  agent.requireControl(channel)
  agent.requireModuleIdle()
  let run = agent.journal.newRunId()
  if not agent.session.tryAcquireSessionRun(run): raise newException(ValueError, "Session is busy")
  defer: agent.session.releaseSessionRun(run)
  await agent.ensureSessionStarted(run)
  let call = ToolCall(id: run & "-user", name: tool, arguments: $args)
  result = await agent.dispatchToolCall(call, "Explicit user control", run, decisionSource = "user:" & $channel)
  if record != nil and result.state == asCompleted: record(agent, result)

proc toolControl*[T](id, description, tool: string, channels: set[ControlMode],
    arguments: proc(value: T): JsonNode {.closure.},
    record: proc(a: Agent, reply: ToolDispatchResult) {.closure.} = nil): ControlDeclaration =
  ## Bind one tool at construction. User input can supply arguments only.
  declareControl[T](id, description, channels,
    proc(a: Agent, value: T, ch: ControlMode): Future[string] {.async.} =
    let args = arguments(value)
    if args == nil or args.kind != JObject: raise newException(ValueError, "Expected tool arguments object")
    let reply = await a.controlToolCall(tool, args, ch, record)
    if reply.state != asCompleted: raise newException(ValueError, $reply.state & ": " & reply.rawOutput)
    return reply.rawOutput,
    permitted = proc(a: Agent): bool = a.tools != nil and a.tools.hasTool(tool))

proc toolControl*(id, description, tool: string, channels: set[ControlMode], noArguments = false): ControlDeclaration =
  if noArguments:
    return declareCommand(id, description, channels, proc(a: Agent, ch: ControlMode): Future[string] {.async.} =
      let reply = await a.controlToolCall(tool, newJObject(), ch)
      if reply.state != asCompleted: raise newException(ValueError, $reply.state & ": " & reply.rawOutput)
      return reply.rawOutput)
  toolControl[JsonNode](id, description, tool, channels, proc(args: JsonNode): JsonNode = args)
