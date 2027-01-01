## Experimental transport-independent operator link. No sockets or authentication.
## The host authenticates the peer BEFORE connect/submit/poll and exclusively
## owns this Agent on one async event loop. Not a thread-safe RPC server.
import std/[json, strutils, deques, unicode, monotimes, times, options]
import ../core/[runtime, execution, security, run_result]
import ../controls/declarations
import ../memory/session
import ../runtime/[journal, errors]
import ../messages
import ../providers/base
import ../utils/async_compat

const
  OperatorProtocolVersion* = 1
  MaxOperatorFrameBytes* = 16384
  MaxOperatorTextBytes* = 4096
  MaxOperatorEvents = 512
  MaxWireInteger = 9_007_199_254_740_991'i64

type
  RemoteApprovalGate* = proc(request: ApprovalRequest): bool {.closure.}
    ## Trusted host verifies that this exact action may be decided remotely.
    ## Host must present the exact private arguments through a separate trusted
    ## display before granting; wire metadata alone is not informed approval.
  OperatorGrant* = object
    controls*: seq[string] ## Explicit IDs additionally declared on cmRemote.
    allowTurn*, allowCancel*, allowIntervention*, allowText*: bool
    allowCalibration*: bool ## Requires turn and text grants. No new tool or approval rights.
    approvalTimeoutMs*: int ## Zero selects 30 seconds; maximum 120 seconds.
    approvalGate*: RemoteApprovalGate ## nil: preserve local approval handler.
  OperatorLink* = ref object
    agent: Agent
    session: Session
    sessionId: string
    grant: OperatorGrant
    events: Deque[JsonNode]
    capacity: int
    sequence, epoch, highRequest: int64
    connected, closed, active, turnActive: bool
    activeRequest: int64
    token: RunCancellation
    intervention: string
    lastReceipt: JsonNode
    approval: ApprovalRequest
    approvalPending, approvalDecided: bool
    approvalDeadline: MonoTime
    approvalDecision: ApprovalDecision
    work: Future[void]

proc validText(s:string, allowEmpty=false):bool =
  s.len<=MaxOperatorTextBytes and '\0' notin s and validateUtf8(s)<0 and
    (allowEmpty or strutils.strip(s).len>0)

proc usageJson(u:TokenUsage):JsonNode =
  if not u.isReported: return newJNull()
  result=newJObject()
  if u.hasCounter(ucInput): result["input"] = %u.promptTokens
  if u.hasCounter(ucOutput): result["output"] = %u.completionTokens
  if u.hasCounter(ucTotal): result["total"] = %u.totalTokens
  if u.hasCounter(ucCache): result["cache"] = %u.cacheTokens
  if u.hasCounter(ucReasoning): result["reasoning"] = %u.reasoningTokens

proc emit(l:OperatorLink,kind:string,request:int64,data:JsonNode) =
  inc l.sequence
  let event = %*{"version":OperatorProtocolVersion,"session":l.sessionId,
    "seq":l.sequence,"kind":kind,"request":request,"data":data}
  if l.events.len>=l.capacity: discard l.events.popFirst()
  l.events.addLast(event)

proc sameSession(l:OperatorLink):bool =
  l.agent.session==l.session and l.agent.session.sessionId==l.sessionId and
    l.agent.allowsControl(cmRemote)

proc remotelyCallable(item: ControlDeclaration): bool =
  not item.secureInput and item.promptForValue.len == 0 and
    (not item.startupSetting or item.isRemoteSetting)

proc capabilities(l:OperatorLink):JsonNode =
  result = %*{"turn":l.grant.allowTurn,"cancel":l.grant.allowCancel,
    "intervention":l.grant.allowIntervention,"text":l.grant.allowText,
    "remoteApproval":l.grant.approvalGate!=nil,"calibration":l.grant.allowCalibration,"controls":[]}
  for item in l.agent.declaredControls(cmRemote):
    if item.id in l.grant.controls and item.remotelyCallable:
      # No dynamic choices or handler execution on discovery.
      result["controls"].add(%*{"id":item.id,"parameter":item.parameter,
        "inspection":item.isQuery(),"description":item.description,"choices":item.choices})

proc newOperatorLink*(a:Agent,grant:OperatorGrant,capacity=128):OperatorLink =
  if a==nil or not a.hasControlPolicy() or not a.allowsControl(cmRemote) or
      capacity notin 4..MaxOperatorEvents:
    raise newException(ValueError,"Explicit remote control policy and bounded capacity required")
  a.requireModuleIdle()
  if grant.approvalTimeoutMs notin 0..120_000:
    raise newException(ValueError,"Invalid approval timeout")
  if grant.allowCalibration and (not grant.allowTurn or not grant.allowText or a.provider == nil):
    raise newException(ValueError, "Calibration requires a model and explicit turn and text grants")
  if grant.allowIntervention and (not grant.allowTurn or not grant.allowCancel):
    raise newException(ValueError,"Intervention requires turn and cancellation grants")
  let l=OperatorLink(agent:a,session:a.session,sessionId:a.session.sessionId,
    grant:grant,capacity:capacity,events:initDeque[JsonNode]())
  l.grant.controls = @(grant.controls)
  for id in l.grant.controls:
    var found=false
    for item in a.declaredControls(cmRemote):
      if item.id==id and item.remotelyCallable:
        found=true
    if not found: raise newException(ValueError,"Remote control not explicitly declared")

  l

proc decidePending(l:OperatorLink,approved:bool) =
  if l.approvalPending and not l.approvalDecided:
    let req=l.approval
    l.approvalDecision=ApprovalDecision(sessionId:req.sessionId,runId:req.runId,
      actionId:req.actionId,decisionId:"remote-" & $l.epoch & "-" & $l.highRequest,
      approved:approved)
    l.approvalDecided=true

proc disconnect*(l:OperatorLink,epoch:int64) =
  if l==nil or not l.connected or epoch!=l.epoch: return
  l.connected=false
  l.intervention=""
  l.decidePending(false)
  if l.active: l.token.requestCancellation()
  l.emit("disconnected",l.activeRequest,%*{"cancellationRequested":l.active})

proc connect*(l:OperatorLink):JsonNode =
  ## Caller already authenticated. Rotate the connection epoch; never replay work.
  if l==nil or l.closed or not l.sameSession(): raise newException(ValueError,"Operator link unavailable")
  if l.connected: l.disconnect(l.epoch)
  inc l.epoch
  l.connected=true
  %*{"version":OperatorProtocolVersion,"session":l.sessionId,"connection":l.epoch,
    "nextRequest":l.highRequest+1,"latestSeq":l.sequence,"activeRequest":l.activeRequest,
    "capabilities":l.capabilities(),"lastReceipt":(if l.lastReceipt==nil:newJNull() else:copy(l.lastReceipt))}

proc close*(l:OperatorLink) =
  if l==nil or l.closed: return
  l.disconnect(l.epoch)
  l.closed=true

proc pendingApproval(l:OperatorLink):JsonNode =
  if l.approvalPending and not l.approvalDecided and
      not l.token.cancellationRequested() and getMonoTime()<l.approvalDeadline:
    return %*{"target":l.activeRequest,"run":l.approval.runId,"action":l.approval.actionId}
  newJNull()

proc poll*(l:OperatorLink,epoch,after:int64,limit=64):JsonNode =
  if l==nil or l.closed or not l.connected or epoch!=l.epoch or not l.sameSession() or
      after<0 or after>l.sequence or limit notin 1..128:
    raise newException(ValueError,"Invalid control receipt cursor")
  let oldest=if l.events.len==0:l.sequence+1 else:l.events.peekFirst()["seq"].getBiggestInt()
  result = %*{"version":OperatorProtocolVersion,"session":l.sessionId,"connection":epoch,
    "gap":after<oldest-1,"oldestSeq":oldest,"latestSeq":l.sequence,"events":[],
    "activeRequest":l.activeRequest,"interventionPending":l.intervention.len>0,
    "pendingApproval":l.pendingApproval(),
    "lastReceipt":(if l.lastReceipt==nil:newJNull() else:copy(l.lastReceipt))}
  for ev in l.events:
    if ev["seq"].getBiggestInt()>after and result["events"].len<limit:
      result["events"].add(copy(ev))

proc reply(l:OperatorLink,id:int64,kind,code:string):JsonNode =
  %*{"version":OperatorProtocolVersion,"session":l.sessionId,"connection":l.epoch,
    "request":id,"kind":kind,"code":code}

proc finish(l:OperatorLink,id:int64,data:JsonNode) =
  l.lastReceipt=copy(data)
  l.lastReceipt["request"] = %id
  l.active=false
  l.turnActive=false
  l.activeRequest=0
  l.token=nil
  l.emit("receipt",id,data)

proc calibrationLimits*(a: Agent): JsonNode =
  if a.provider == nil: return newJNull()
  let opts = a.provider.options
  var cap = opts.maxTokens.get(65536)
  if a.config.contextBudget.fullOutputReservation:
    cap = min(cap, a.config.contextBudget.reservedOutputTokens)
  %*{"temperature": opts.temperature, "topP": opts.topP, "maxTokens": cap,
    "timeoutMs": opts.timeoutMs, "maxRetries": opts.maxRetries,
    "efforts": a.provider.reasoningEfforts(), "effort": opts.reasoningEffort}

proc validSampling(a: Agent, values: JsonNode): bool =
  if a.provider == nil or values == nil or values.kind != JObject: return false
  let limits = a.calibrationLimits()
  for field, value in values:
    case field
    of "temperature", "topP":
      if value.kind notin {JInt, JFloat}: return false
      let n = value.getFloat()
      if field == "temperature":
        if not (n >= 0.0 and n <= 2.0): return false
      elif not (n > 0.0 and n <= 1.0): return false
    of "maxTokens", "timeoutMs", "maxRetries":
      if value.kind != JInt: return false
      let low = if field == "maxRetries": 0 else: 1
      var high = limits[field].getBiggestInt()
      if field == "timeoutMs" and high == 0: high = 600000
      if value.getBiggestInt() notin low.int64..high: return false
    of "effort":
      if value.kind != JString or value.getStr() notin a.provider.reasoningEfforts(): return false
    else: return false
  true

proc applySampling(values: JsonNode, opts: var GenerationOptions) =
  for key, value in values:
    case key
    of "temperature": opts.temperature = some(value.getFloat())
    of "topP": opts.topP = some(value.getFloat())
    of "maxTokens": opts.maxTokens = some(value.getInt())
    of "maxRetries": opts.maxRetries = value.getInt()
    of "timeoutMs": opts.timeoutMs = value.getInt()
    of "effort": opts.reasoningEffort = value.getStr()
    else: raise newException(ValueError, "Unsupported calibration field")

proc runWork(l:OperatorLink,id:int64,kind,text,control:string, sampling: JsonNode):Future[void] {.async.} =
  let a=l.agent
  let started = getMonoTime()
  let priorSampling = a.turnSampling
  let priorToken=a.runCancellation
  let priorApproval=a.approvalHandler
  let priorConfirm=a.confirmationHandler
  a.runCancellation=l.token
  if kind == "test":
    a.turnSampling = proc(opts: var GenerationOptions) =
      sampling.applySampling(opts)
      if priorSampling != nil: priorSampling(opts)
  defer:
    a.turnSampling = priorSampling
    a.runCancellation=priorToken
    a.approvalHandler=priorApproval
    a.confirmationHandler=priorConfirm
    l.approvalPending=false
    l.approvalDecided=false
    l.approval=ApprovalRequest()
  # Every remote-initiated run uses normal approval dispatch. By default
  # preserve local approval, but never start foreground sudo from this link.
  a.approvalHandler=proc(req:ApprovalRequest):Future[ApprovalDecision] {.async.} =
    let denied=ApprovalDecision(sessionId:req.sessionId,runId:req.runId,
      actionId:req.actionId,decisionId:"remote-denied-" & $id,approved:false)
    # Calibration never asks a local or remote operator to approve a tool.
    if kind == "test" or not l.connected or l.token.cancellationRequested() or
        a.getToolSecurity(req.toolName)==secSudo: return denied
    if l.grant.approvalGate==nil:
      if priorApproval!=nil: return await priorApproval(req)
      if priorConfirm!=nil:
        var d=denied
        d.approved=await priorConfirm(a,req.toolName,req.arguments,req.reason)
        return d
      return denied
    if not l.grant.approvalGate(req): return denied
    l.approval=req
    l.approvalPending=true
    l.approvalDecided=false
    l.approvalDeadline=getMonoTime()+initDuration(milliseconds=(if l.grant.approvalTimeoutMs==0:30_000 else:l.grant.approvalTimeoutMs))
    l.emit("approval",id,%*{"run":req.runId,"action":req.actionId})
    while not l.approvalDecided:
      if not l.connected or l.token.cancellationRequested() or getMonoTime()>=l.approvalDeadline:
        l.decidePending(false)
      if not l.approvalDecided: await sleepAsync(20)
    let decision=l.approvalDecision
    l.approvalPending=false
    l.approvalDecided=false
    l.approval=ApprovalRequest()
    return decision
  var data:JsonNode
  try:
    if kind=="control":
      let output=await a.invokeControl(control,text,cmRemote)
      data = %*{"status":"returned","control":control}
      if l.grant.allowText:
        data["text"] = %(if output.len<=MaxOperatorTextBytes:output else:"[output exceeds projection limit]")
    else:
      var cb:StreamCallback
      if l.grant.allowText and a.provider!=nil and a.provider.supportsProgressiveTransmission():
        cb=proc(chunk:string):Future[void] {.async.} =
          if chunk.len<=MaxOperatorTextBytes:
            l.emit("text",id,%*{"text":chunk})
          else:
            l.emit("text_omitted",id,newJObject())
      let outcome=await a.runResult(text,onChunk=cb)
      data = %*{"status": $outcome.status,"run":outcome.runId,"usage":usageJson(outcome.usage),
        "reconciliationRequired":a.journal.indeterminateActions.len>0}
      if l.grant.allowText:
        data["text"] = %(if outcome.text.len<=MaxOperatorTextBytes:outcome.text else:"[output exceeds projection limit]")
  except CatchableError:
    data = %*{"status":"exception","reconciliationRequired":a.journal.indeterminateActions.len>0}
  data["cancellationRequested"] = %l.token.cancellationRequested()
  if kind == "test":
    data["sampling"] = copy(sampling)
    data["model"] = %a.provider.resolvedModel()
    data["elapsedMs"] = %((getMonoTime() - started).inMilliseconds)
  # Restore callbacks before exposing idle/receipt to the caller.
  a.turnSampling = priorSampling
  a.runCancellation=priorToken
  a.approvalHandler=priorApproval
  a.confirmationHandler=priorConfirm
  l.finish(id,data)

proc submit*(l:OperatorLink,frame:string):JsonNode =
  ## Accept a strict bounded JSON frame after authentication. No arbitrary
  ## dispatch, paths, code, auth tokens, or SDK object deserialization.
  if l==nil or l.closed: raise newException(ValueError,"Operator link closed")
  if frame.len notin 1..MaxOperatorFrameBytes or validateUtf8(frame)>=0:
    return l.reply(0,"reject","invalid_frame")
  var n:JsonNode
  try: n=parseJson(frame)
  except CatchableError: return l.reply(0,"reject","invalid_frame")
  if n.kind!=JObject: return l.reply(0,"reject","invalid_frame")
  for key in ["version","connection","request"]:
    if n{key}==nil or n[key].kind!=JInt: return l.reply(0,"reject","invalid_frame")
  for key in ["session","kind"]:
    if n{key}==nil or n[key].kind!=JString: return l.reply(0,"reject","invalid_frame")
  let id=n["request"].getBiggestInt()
  if not l.connected or not l.sameSession() or n["version"].getInt()!=OperatorProtocolVersion or
      n["connection"].getBiggestInt()!=l.epoch or n{"session"}.getStr()!=l.sessionId:
    return l.reply(id,"reject","stale_connection_or_session")
  if id<=0 or id>=MaxWireInteger or id!=l.highRequest+1:
    return l.reply(id,"reject","request_sequence")
  # Consume every correctly correlated sequence, including rejected commands.
  l.highRequest=id
  let kind=n{"kind"}.getStr()
  for key,value in n.pairs:
    if key in ["version","connection","request","session","kind"]: continue
    let allowed=case kind
      of "turn": key=="text"
      of "test": key in ["text", "sampling"]
      of "control": key in ["control","text"]
      of "cancel": key=="target"
      of "intervene": key in ["target","text"]
      of "approval": key in ["target","run","action","approved"]
      of "continue","discard-intervention": false
      else: false
    if not allowed: return l.reply(id,"reject","unexpected_field")
    if key in ["text","control","run","action"] and value.kind!=JString:
      return l.reply(id,"reject","invalid_field_type")
  if kind in ["cancel","intervene","approval"]:
    if not l.active or n{"target"}==nil or n["target"].kind!=JInt or
        n["target"].getBiggestInt()!=l.activeRequest:
      return l.reply(id,"reject","stale_target")
    case kind
    of "cancel":
      if not l.grant.allowCancel: return l.reply(id,"reject","not_granted")
      l.token.requestCancellation()
      l.decidePending(false)
    of "intervene":
      let text=n{"text"}.getStr()
      if not l.grant.allowIntervention or not l.turnActive or l.intervention.len>0 or
          l.token.cancellationRequested() or l.approvalPending or not validText(text):
        return l.reply(id,"reject","intervention_refused")
      l.intervention=text
      l.token.requestCancellation()
    of "approval":
      if l.grant.approvalGate==nil or not l.approvalPending or l.approvalDecided or
          l.token.cancellationRequested() or getMonoTime()>=l.approvalDeadline or
          n{"run"}.getStr()!=l.approval.runId or
          n{"action"}.getStr()!=l.approval.actionId or n{"approved"}==nil or n["approved"].kind!=JBool:
        return l.reply(id,"reject","approval_mismatch")
      l.decidePending(n["approved"].getBool())
    else: discard
    return l.reply(id,"ack","accepted_not_completed")
  if l.active: return l.reply(id,"reject","busy")
  if kind=="discard-intervention":
    if l.intervention.len==0: return l.reply(id,"reject","no_intervention")
    l.intervention=""
    return l.reply(id,"ack","discarded_no_reconciliation")
  if kind notin ["turn","test","control","continue"]: return l.reply(id,"reject","unknown_kind")
  if not l.agent.security or l.agent.runCancellation.cancellationRequested():
    return l.reply(id,"reject","host_policy_refused")
  try: l.agent.requireModuleIdle()
  except CatchableError: return l.reply(id,"reject","session_not_reconciled")
  var text=n{"text"}.getStr()
  let control=n{"control"}.getStr()
  if kind=="control":
    if l.intervention.len>0: return l.reply(id,"reject","intervention_pending")
    if control notin l.grant.controls or not validText(text,allowEmpty=true):
      return l.reply(id,"reject","control_refused")
    var found=false
    for item in l.agent.declaredControls(cmRemote):
      if item.id==control and item.remotelyCallable:
        found=true
    if not found: return l.reply(id,"reject","control_refused")
  else:
    if not l.grant.allowTurn: return l.reply(id,"reject","not_granted")
    if kind == "test" and (not l.grant.allowCalibration or not l.agent.validSampling(n{"sampling"})):
      return l.reply(id,"reject","calibration_refused")
    if kind=="continue":
      if l.intervention.len==0 or not l.grant.allowIntervention:
        return l.reply(id,"reject","no_intervention")
      text="Operator intervention after the preceding run returned:\n" & l.intervention &
        "\nContinue only under current authority. Never replay an unconfirmed action."
    elif l.intervention.len>0 or not validText(text):
      return l.reply(id,"reject","turn_refused")
  if l.sequence>=MaxWireInteger-1_000_000: return l.reply(id,"reject","link_epoch_exhausted")
  l.active=true
  l.turnActive=kind!="control"
  l.activeRequest=id
  let hostToken=l.agent.runCancellation
  l.token=newRunCancellation(proc():bool = hostToken.cancellationRequested())
  if kind=="continue": l.intervention=""
  l.emit("accepted",id,newJObject())
  l.work=l.runWork(id,kind,text,control,n{"sampling"})
  return l.reply(id,"ack","accepted_not_completed")

proc waitIdle*(l:OperatorLink):Future[void] {.async.} =
  ## Host-side join, never an implicit retry.
  if l.work!=nil: await l.work
