## Public consumer. Real scoped file tools and a scripted decision between two tool returns.
import std/[json, options, os, osproc, sequtils, strutils, tempfiles]
import nimagent
import nimagent/tools/[metatools, work_tools]
import nimagent/runtime/hooks

let target = %*{"type":"object","additionalProperties":false,"properties":{
  "path":{"type":"string"},"line":{"type":"integer","minimum":1,"maximum":1000000}},
  "required":["path","line"]}
let replacement = %*{"type":"object","additionalProperties":false,"properties":{
  "text":{"type":"string","maxLength":256}},"required":["text"]}

proc window(input: MetaInput): JsonNode =
  let line = input.initial["line"].getInt()
  let first = max(1, line - 5)
  %*{"path":input.initial["path"],"startLine":first,"maxLines":line + 5 - first + 1}

proc oneLineEdit(input: MetaInput): JsonNode =
  let preview = parseJson(input.outputs[0])
  let offset = input.initial["line"].getInt - preview["startLine"].getInt
  let text = input.answer["text"].getStr
  if offset < 0 or offset >= preview["returnedLines"].getInt or text.contains({'\n','\r'}):
    raise newException(ValueError, "Select one complete previewed line")
  let old = preview["content"].getStr.splitLines()[offset]
  %*{"path":input.initial["path"],"expectedRevision":preview["revision"],"oldText":old,"newText":text}

proc installReview(a: Agent) =
  a.installMetatool("editsecur", WorkEditToolName, [
    MetaStep(tool: WorkReadToolName, arguments: window,
      accepts: proc(input: MetaInput, s: string): bool = parseJson(s){"status"}.getStr == "ok"),
    MetaStep(tool: WorkEditToolName, ask: replacement, arguments: oneLineEdit,
      accepts: proc(input: MetaInput, s: string): bool = parseJson(s){"applied"}.getBool),
    MetaStep(tool: WorkReadToolName, arguments: window,
      accepts: proc(input: MetaInput, s: string): bool =
        let after = parseJson(s)
        after{"status"}.getStr == "ok" and
          after{"revision"}.getStr == parseJson(input.outputs[^1])["revision"].getStr)], target)

type Reviewer = ref object of LLMProvider
  response: string
  turn: int
  preview, verification: string

method generate(p: Reviewer, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  inc p.turn
  var args: JsonNode
  case p.turn
  of 1:
    let spec = toolsSchema.elems.filterIt(it["function"]["name"].getStr == WorkEditToolName)
    doAssert spec.len == 1 and spec[0]["function"]["parameters"]["properties"].hasKey("decision")
    args = %*{"decision":"start","input":{"path":"note.txt","line":9}}
  of 2:
    doAssert messages[^1].role == Role.Tool
    let review = parseJson(messages[^1].content)
    doAssert review["status"].getStr == "awaiting_decision" and review["results"].len == 1
    p.preview = parseJson(review["results"][0]["output"].getStr)["content"].getStr
    if p.response == "stop": return assistantMsg("stop")
    args = %*{"decision":p.response,"token":review["token"]}
    if p.response == "continue": args["input"] = %*{"text":"replacement"}
  else:
    let receipt = parseJson(messages[^1].content)
    if p.response == "continue":
      doAssert receipt["status"].getStr == "completed" and receipt["ownerCompleted"].getBool
      doAssert receipt["results"].len == 2
      p.verification = parseJson(receipt["results"][1]["output"].getStr)["content"].getStr
    else: doAssert receipt["status"].getStr == "cancelled"
    return assistantMsg("done")
  return assistantMsg("", @[ToolCall(id: "review" & $p.turn, name: WorkEditToolName, arguments: $args)])

proc call(a: Agent, args: JsonNode, run = "review"): JsonNode =
  let d = waitFor a.dispatchToolCall(ToolCall(id:"tool",name:WorkEditToolName,arguments: $args), "", run)
  parseJson(d.rawOutput)

proc scenarios() =
  let tmp = createTempDir("nimagent-review-", "")
  defer: removeDir(tmp)
  let repo = tmp / "repo"
  createDir(repo)
  let file = repo / "note.txt"
  let original = toSeq(1..18).mapIt("line-" & align($it, 2, '0')).join("\n") & "\n"
  writeFile(file, original)
  for args in [@["init","-q"], @["add","note.txt"],
      @["-c","user.name=Fixture","-c","user.email=fixture@example.invalid","commit","-qm","initial"]]:
    let git = startProcess("git", workingDir = repo, args = args, options = {poUsePath})
    doAssert git.waitForExit() == 0
    git.close()
  for decision in ["stop", "cancel", "continue"]:
    let provider = Reviewer(response: decision, options: defaultGenerationOptions())
    let a = newAgent(provider)
    a.bindWorkTools(repo, @["note.txt"], stateDir = tmp / ("state-" & decision))
    let description = a.tools.getTool(WorkEditToolName).description
    a.installReview()
    doAssert a.getEffectiveToolsSchema.elems.anyIt(it["function"]["description"].getStr == description)
    doAssert a.runSync("Review line nine").status == rsCompleted
    doAssert provider.preview.splitLines() == original.splitLines()[3..13]
    if decision == "continue":
      doAssert provider.verification.splitLines() == original.replace("line-09","replacement").splitLines()[3..13]
      doAssert readFile(file) == original.replace("line-09","replacement")
    else: doAssert readFile(file) == original
  writeFile(file, original)
  let a = newAgent(offline = true)
  a.bindWorkTools(repo, @["note.txt"], stateDir = tmp / "stale")
  a.installReview()
  let start = %*{"decision":"start","input":{"path":"note.txt","line":1}}
  let preview = a.call(start)
  doAssert parseJson(preview["results"][0]["output"].getStr)["returnedLines"].getInt == 6
  let yes = %*{"decision":"continue","token":preview["token"],"input":{"text":"new"}}
  doAssert a.call(yes,"other")["status"].getStr == "invalid_continuation"
  writeFile(file, "concurrent\n" & original)
  let stale = a.call(yes)
  doAssert stale["status"].getStr == "step_declined" and stale["results"].len == 1
  doAssert not stale["ownerCompleted"].getBool and readFile(file) == "concurrent\n" & original
  doAssert a.call(yes)["status"].getStr == "invalid_continuation"

  var allow = false
  a.approvalHandler = proc(req: ApprovalRequest): Future[ApprovalDecision] {.async.} =
    doAssert req.toolName == WorkEditToolName and req.arguments.hasKey("expectedRevision")
    return ApprovalDecision(sessionId:req.sessionId,runId:req.runId,actionId:req.actionId,
      decisionId:"confirmed",approved:allow)
  a.tools.setToolSecurity(WorkEditToolName, secAlways)
  let before = a.call(start)
  let apply = %*{"decision":"continue","token":before["token"],"input":{"text":"updated"}}
  doAssert a.call(apply)["status"].getStr == "step_failed"
  doAssert readFile(file).startsWith("concurrent") and a.journal.indeterminateActions.len == 0
  allow = true
  a.attachUtility(afterTool, WorkEditToolName, proc(input: HookInput) =
    writeFile(file, "another writer\n"))
  let again = a.call(start)
  apply["token"] = again["token"]
  let moved = a.call(apply)
  doAssert moved["status"].getStr == "step_declined" and moved["ownerCompleted"].getBool
  doAssert readFile(file) == "another writer\n"

scenarios()

proc hooksAndBudgets() =
  let a = newAgent(offline = true, config = AgentConfig(enableTracing: false))
  var order: seq[string]
  var denyRead = false
  for name in ["lookup", "inspect", "mutate"]:
    proc instrument(name: string): Tool =
      proc action(args: JsonNode): Future[string] {.async.} =
        order.add(name)
        return name
      return Tool(name: name, description:"Native " & name,
        schema: %*{"type":"object","additionalProperties":false},
        permissions: {tpSafe}, action: action)
    a.tools.register(instrument(name))
  a.mandateCheck = proc(a: Agent, name: string, args: JsonNode): MandateCheckResult =
    if denyRead and name == "lookup": return denyMandate(msTool,"revoked",name,"revoked")
    allowMandate()
  a.security = true
  doAssert a.hooks.calls.len == 0
  a.attachUtility(beforeTool, "mutate", proc(input: HookInput) = order.add("before"))
  a.attachTool(beforeTool, "mutate", "inspect", proc(input: HookInput): JsonNode = newJObject())
  a.attachUtility(afterTool, "mutate", proc(input: HookInput) = order.add("after"))
  a.installMetatool("review","mutate", [
    MetaStep(tool:"lookup", arguments:fixedArgs(newJObject())),
    MetaStep(tool:"mutate", arguments:fixedArgs(newJObject()), ask: %*{"type":"object"}),
    MetaStep(tool:"lookup", arguments:fixedArgs(newJObject()))], description = "Review a change")
  doAssert a.getEffectiveToolsSchema.elems.anyIt(it["function"]["description"].getStr == "Review a change")
  proc dispatch(args: JsonNode): JsonNode =
    let r = waitFor a.dispatchToolCall(ToolCall(id:"m",name:"mutate",arguments: $args),"","r")
    parseJson(r.rawOutput)
  let preview = dispatch(%*{"decision":"start"})
  doAssert order == @["lookup"]
  denyRead = true
  let result = dispatch(%*{"decision":"continue","token":preview["token"]})
  doAssert result["status"].getStr == "step_failed" and result["ownerCompleted"].getBool
  doAssert order == @["lookup","before","inspect","mutate","after"]
  doAssert dispatch(%*{"decision":"continue","token":preview["token"]})["status"].getStr == "invalid_continuation"
  let refused = dispatch(%*{"decision":"start"})
  doAssert refused["status"].getStr == "step_failed" and not refused.hasKey("token")
  doAssert a.journal.events.anyIt(it.kind == jekToolDenied and it.parentActionId.len > 0 and
      it.attributes{"decisionSource"}.getStr == "metatool")
  doAssert a.journal.events.anyIt(it.kind == jekToolCompleted and it.parentActionId.len > 0 and
      it.attributes{"decisionSource"}.getStr == "hook")
  denyRead = false

  let task = newProcedure("startReview","Preview the target", @[
    newProcedureStep("start","Inspect",referencedTools = @["mutate"],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("start"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName:"mutate", arguments: %*{"decision":"start"}),
      verify = proc(v: TaskStateView, att: Option[StepAttemptRecord]): StepCheckOutcome =
        if att.isSome and parseJson(att.get.rawOutput)["status"].getStr == "awaiting_decision":
          return passOutcome("seen")
        failCheckOutcome("unavailable"))])
  let prepare: TaskPreparation = proc(a: Agent, id: string): Option[SuspensionInfo] =
    order.add("prepare")
    none(SuspensionInfo)
  var generation = 0
  var receipt: PreparationReceipt
  let steps = [PreparationStep(capability:"root",prepare:prepare),
    PreparationStep(capability:"index",
      prepare: proc(a: Agent, id: string): Option[SuspensionInfo] =
        inc generation
        receipt = PreparationReceipt(taskId:id, generation:generation, reused:generation-1, state:partial)
        none(SuspensionInfo),
      receipt: proc(): Option[PreparationReceipt] = some(receipt))]
  var reports: seq[PreparationReceipt]
  let opts = TaskExecutionOptions(prepare: composePreparations(steps,
    proc(id: string, r: PreparationReceipt) =
      doAssert id == "index"
      reports.add(r)))
  for limit in [1, 2]:
    order.setLen(0)
    let result = waitFor a.runTask(task,
      state = newTaskState(task, budget = initTaskBudget(maxSteps=3,maxToolCalls=limit)), options=opts)
    doAssert result.state.budget.toolCallsUsed == limit
    if limit == 2:
      doAssert result.status == tosCompleted and order == @["prepare","lookup"]
    else:
      doAssert result.status != tosCompleted and order == @["prepare"]
  doAssert reports.len == 2 and reports[1].reused == 1 and reports[1].state == partial

  var laterRan = false
  let required = PreparationStep(capability:"required",
    prepare: proc(a: Agent, id: string): Option[SuspensionInfo] =
      some(SuspensionInfo(code:"unverified",reason:"Required evidence unavailable")))
  let later = PreparationStep(capability:"later",
    prepare: proc(a: Agent, id: string): Option[SuspensionInfo] =
      laterRan = true
      none(SuspensionInfo))
  let stopped = waitFor a.runTask(task,
    options = TaskExecutionOptions(prepare: composePreparations([required, later])))
  doAssert stopped.status == tosSuspended and stopped.state.budget.toolCallsUsed == 0 and not laterRan

  # Hooks compose without a metatool and reject a cycle before either native effect.
  a.attachTool(beforeTool, "lookup", "inspect", proc(input: HookInput): JsonNode = newJObject())
  a.attachTool(beforeTool, "inspect", "lookup", proc(input: HookInput): JsonNode = newJObject())
  order.setLen(0)
  doAssert dispatch(%*{"decision":"start"})["status"].getStr == "step_failed"
  doAssert order.len == 0

hooksAndBudgets()
