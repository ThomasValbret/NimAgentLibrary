## Host callbacks used by the shared dispatcher. The metatool interpreter is opt-in.
import std/json
import ../utils/async_compat

type
  ChildResult* = object
    ok*, completed*: bool
    output*, visible*: string
  ChildDispatch* = proc(name: string, args: JsonNode): Future[ChildResult] {.closure.}
  HookPhase* = enum beforeTool, afterTool, sessionStart, sessionResume, sessionRecover, sessionEnd
  SessionPhase* = range[sessionStart..sessionEnd]
  HookInput* = object
    phase*: HookPhase
    sessionId*, openingId*, previousOpeningId*: string
    indeterminateActions*: int
    tool*, taskId*, runId*, actionId*: string
    arguments*: JsonNode
    output*: string
  HookCall* = object
    owner*: string
    phase*: HookPhase
    tool*: string
    arguments*: proc(input: HookInput): JsonNode {.closure.}
    utility*: proc(input: HookInput) {.closure.}
    accepts*: proc(output: string): bool {.closure.}
    enabled*: proc(input: HookInput): bool {.closure.}
  MetaBinding* = object
    name*, owner*, description*: string
    schema*: JsonNode
    invoke*: proc(sessionId, runId: string, args: JsonNode,
                  call: ChildDispatch): Future[JsonNode] {.closure.}
