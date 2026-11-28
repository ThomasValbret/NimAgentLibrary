import std/[json, os, sequtils, strutils]
import nimagent
import nimagent/runtime/errors

let root = paramStr(1)
let reopen = paramStr(2) == "resume"
let store = newFileStorageBackend(root, "catalog")
doAssert store.hasStoredState() == reopen
let file = root / "effects"
var response = "approve"
var decisions = 0
proc effect(args: JsonNode): Future[string] {.async.} =
  let original = if fileExists(file): readFile(file) else: ""
  writeFile(file, original & args["mark"].getStr)
  if args["mark"].getStr == "U":
    raise newException(ToolOutcomeUnknownError, "receipt unavailable")
  return "written"
let tool = Tool(name:"record", description:"Record a mark",
  schema: %*{"type":"object","properties":{"mark":{"type":"string"}},"required":["mark"]},
  permissions:{tpWriteOnly,tpRequiresConfirmation}, securityLevel:secStandard,
  mandatoryConfirmation:true, requiresResolvedActions:true, action:effect)
let a = buildAgent("desk", AgentOptions(offline:true, storage:store, tools: @[tool],
  config:AgentConfig(enableTracing:false)))
a.approvalHandler = proc(req: ApprovalRequest): Future[ApprovalDecision] {.async.} =
  inc decisions
  doAssert req.sessionId == a.session.sessionId and req.toolName == "record"
  doAssert req.actionId.len > 0 and req.runId.len > 0 and req.toolCallId == "reused"
  req.arguments["mark"] = %"changed by UI"
  if response == "interrupt": a.runCancellation.requestCancellation()
  return ApprovalDecision(sessionId:req.sessionId, runId:req.runId,
    actionId:(if response == "stale": a.session.getFact("approved-action") else: req.actionId),
    approved:response != "decline", decisionId:"human-" & req.actionId)
proc issue(mark:string): ToolDispatchResult =
  waitFor a.dispatchToolCall(ToolCall(name:"record",id:"reused",arguments: $(%*{"mark":mark})),
    "Write mark",a.journal.newRunId())
if not reopen:
  let yes = issue("A")
  doAssert yes.state == asCompleted and readFile(file) == "A"
  a.session.setFact("approved-action",yes.actionId)
  response = "decline"
  let no = issue("D")
  doAssert no.state == asDenied and "Denied by user" in no.rawOutput
  doAssert a.journal.events.anyIt(it.kind == jekApprovalDecided and it.actionId == no.actionId and
    it.attributes.hasKey("approved") and not it.attributes["approved"].getBool)
  a.runCancellation = newRunCancellation()
  response = "interrupt"
  try:
    discard issue("I")
    doAssert false
  except RunCancelledError: discard
  doAssert readFile(file) == "A" and decisions == 3
  doAssert a.journal.events.countIt(it.kind == jekToolStarted) == 1
else:
  let old = a.session.getFact("approved-action")
  doAssert a.journal.events.countIt(it.kind == jekApprovalDecided and it.actionId == old and
    it.attributes["decisionId"].getStr == "human-" & old and it.attributes["approved"].getBool) == 1
  response = "stale"
  let stale = issue("S")
  doAssert stale.state == asDenied and stale.diagnosticCode == "approval_mismatch" and readFile(file) == "A"
  response = "approve"
  try:
    discard issue("U")
    doAssert false
  except ToolOutcomeUnknownError: discard
  let pending = a.journal.indeterminateActions()
  doAssert pending.len == 1 and readFile(file) == "AU"
  let blocked = issue("R")
  doAssert blocked.state == asDenied and "Reconcile" in blocked.rawOutput and decisions == 2
  # The caller observes the destination independently of the approval.
  a.journal.markActionReconciled(pending[0].actionId, "Verified AU at destination", pending[0].runId)
  doAssert a.journal.indeterminateActions.len == 0 and readFile(file) == "AU"
  doAssert a.journal.events.countIt(it.kind == jekActionReconciled and it.actionId == pending[0].actionId) == 1
store.close()
echo "PASS ", paramStr(2)
