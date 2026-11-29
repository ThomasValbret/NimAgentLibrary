## Compose registered tools in declaration order and expose the owner's public name.
import std/json
import ../core/runtime
import ../utils/[async_compat, provider_send_registry]
import ../validation/json_schema
import ./[registry, composition_contract]

type
  MetaInput* = object
    initial*, answer*: JsonNode
    outputs*: seq[string] ## Raw completed child receipts for trusted argument bindings.
  MetaStep* = object
    tool*: string
    arguments*: proc(input: MetaInput): JsonNode {.closure.}
    ask*: JsonNode ## If set, return control to the agent BEFORE this step. Schema of its answer.
    accepts*: proc(input: MetaInput, output: string): bool {.closure.} ## Domain success, e.g. applied == true.
  Pending = object
    token, sessionId, runId: string
    index, retainedBytes: int
    ownerCompleted: bool
    input: MetaInput

proc fixedArgs*(args: JsonNode): proc(input: MetaInput): JsonNode =
  if args == nil or args.kind != JObject: raise newException(ValueError, "Expected fixed tool arguments")
  let frozen = args.copy()
  return proc(input: MetaInput): JsonNode = frozen.copy()

proc installMetatool*(agent: Agent, name, owner: string, steps: openArray[MetaStep],
                      inputSchema: JsonNode = nil, description = "", maxRetainedBytes = 256 * 1024) =
  ## Each call starts, continues or cancels the composition. One in-memory preview
  ## per binding; a new start replaces it. Continuations expire across runs/restarts.
  if name.len == 0 or steps.len == 0 or steps.len > 32 or maxRetainedBytes <= 0 or not agent.tools.hasTool(owner):
    raise newException(ValueError, "Expected a named composition of 1..32 registered tools")
  var owners = 0
  var plan = @steps
  for step in plan.mitems:
    if step.tool == owner: inc owners
    if not agent.tools.hasTool(step.tool) or step.arguments == nil:
      raise newException(ValueError, "Invalid metatool step: " & step.tool)
    if step.ask != nil:
      if step.ask.kind != JObject: raise newException(ValueError, "Expected decision schema")
      step.ask = step.ask.copy()
  if owners != 1: raise newException(ValueError, "The owner must occur exactly once")
  for binding in agent.metaBindings:
    if binding.owner == owner or binding.name == name: raise newException(ValueError, "Owner already has a metatool")
  let tool = agent.tools.getTool(owner)
  let startSchema = if inputSchema != nil: inputSchema.copy()
                    elif tool.schema != nil: tool.schema.copy()
                    else: %*{"type":"object"}
  if startSchema.kind != JObject: raise newException(ValueError, "Expected start schema")
  let publicSchema = %*{"type":"object","additionalProperties":false,
    "properties":{"input":{"type":"object"},
      "decision":{"type":"string","enum":["start","continue","cancel"],
        "description":"Start the sequence. After awaiting_decision, continue with the requested input or cancel."},
      "token":{"type":"string","description":"Copy the token from the latest awaiting_decision result to continue or cancel."}},
    "required":["decision"]}
  publicSchema["properties"]["input"]["description"] = %("For start use " & $startSchema &
    ". For continue use the returned answerSchema.")
  var pending: Pending
  var busy = false
  proc invoke(sessionId, runId: string, args: JsonNode, call: ChildDispatch): Future[JsonNode] {.async.} =
    if busy: return %*{"status":"busy"}
    busy = true
    defer: busy = false
    let decision = args["decision"].getStr()
    let supplied = args{"input"}
    let input = if supplied == nil: newJObject() else: supplied
    var frame: Pending
    var answered = false
    if decision == "start":
      if ($input).len > maxRetainedBytes or args.hasKey("token") or validateToolArguments(input, startSchema).len > 0:
        return %*{"status":"invalid_start"}
      pending = Pending()
      frame = Pending(retainedBytes: ($input).len, sessionId: sessionId, runId: runId, input: MetaInput(initial: input.copy()))
    else:
      if pending.token.len == 0 or args{"token"}.getStr != pending.token or
          pending.sessionId != sessionId or pending.runId != runId:
        return %*{"status":"invalid_continuation"}
      if decision == "cancel":
        pending = Pending()
        return %*{"status":"cancelled"}
      if ($input).len > maxRetainedBytes - pending.retainedBytes or
          validateToolArguments(input, plan[pending.index].ask).len > 0:
        return %*{"status":"invalid_answer","answerSchema":plan[pending.index].ask}
      frame = pending
      pending = Pending() # Consume before effects, including on exception or cancellation.
      frame.retainedBytes += ($input).len
      frame.input.answer = input.copy()
      answered = true
    var receipts = newJArray()
    while frame.index < plan.len:
      let step = plan[frame.index]
      if step.ask != nil and not answered:
        frame.token = newProviderSendId("review")
        pending = frame
        return %*{"status":"awaiting_decision","metatool":name,"token":frame.token,
          "answerSchema":step.ask,"results":receipts,"ownerCompleted":frame.ownerCompleted}
      answered = false
      var bound: JsonNode
      try:
        bound = step.arguments(frame.input)
      except CatchableError:
        return %*{"status":"binding_failed","step":step.tool,"results":receipts,
          "ownerCompleted":frame.ownerCompleted}
      let child = await call(step.tool, bound)
      receipts.add(%*{"tool":step.tool,"output":child.visible})
      var accepted = child.completed
      if accepted and step.accepts != nil:
        try: accepted = step.accepts(frame.input, child.output)
        except CatchableError:
          return %*{"status":"unverified_receipt","step":step.tool,"results":receipts,
            "ownerCompleted":(if step.tool == owner: newJNull() else: %frame.ownerCompleted)}
      if step.tool == owner: frame.ownerCompleted = accepted
      if not child.ok or not accepted:
        return %*{"status":(if child.ok: "step_declined" else: "step_failed"),
          "step":step.tool,"results":receipts,"ownerCompleted":frame.ownerCompleted}
      if frame.index + 1 < plan.len:
        if child.output.len > maxRetainedBytes - frame.retainedBytes:
          return %*{"status":"receipt_limit","step":step.tool,"results":receipts,"ownerCompleted":frame.ownerCompleted}
        frame.retainedBytes += child.output.len
        frame.input.outputs.add(child.output)
      inc frame.index
    return %*{"status":"completed","results":receipts,"ownerCompleted":frame.ownerCompleted}
  agent.metaBindings.add MetaBinding(name: name, owner: owner, schema: publicSchema, invoke: invoke,
    description: (if description.len > 0: description else: tool.description))
