## Controlled-stop resumption of qualified compiled tasks, not arbitrary crash recovery.
## Included by procedural_compiler. Uses TaskRuntime's existing scoped checkpoint.
type
  CompiledRunControl* = object
    executionId*: string ## Host-chosen unique ID per owning session.
    resume*: bool
    stopAfterActions*: int ## Absolute cumulative count, zero = no requested pause.
  CompiledPreparation = object
    state:TaskState
    options:TaskExecutionOptions
    stopName,reason,key,pauseKey,identity:string
  CompiledSlotName = proc(i:int):string {.nimcall.}

proc compiledExecutionIdentity(a:Agent,executionId:string):string =
  sha256Hex($( %[a.session.sessionId,executionId]))

proc inputDigest(inputs:JsonNode,params:seq[CompiledInput]):string =
  var values=newJArray()
  for p in params: values.add(%*[p.parameter, $inputs[p.parameter]])
  sha256Hex($values)

proc lastTaskRun(a:Agent,taskId:string):string =
  for ev in a.journal.events:
    if ev.kind==jekRunStarted and ev.attributes{"taskId"}.getStr()==taskId:
      result=ev.runId

proc lastSessionRun(a:Agent):string =
  for ev in a.journal.events:
    if ev.kind==jekRunStarted: result=ev.runId

proc settledPrefix(a:Agent,state:TaskState,slot:CompiledSlotName,ceiling:int,
    stoppedRun:string):bool =
  if state==nil or state.status!=tosSuspended or state.suspension.isNone or
      state.suspension.get().code!="controlled_stop" or
      state.activeSource!=dsDeterministic or state.recordedErrors.len!=0:
    return false
  let n=state.verifiedSteps.len
  if n notin 1..ceiling or state.stepAttempts.len!=n or
      state.suspension.get().stepName!=slot(n) or
      state.budget.maxSteps!=2*ceiling+2 or state.budget.maxToolCalls!=ceiling or
      state.budget.stepsUsed!=2*n or state.budget.toolCallsUsed!=n or
      state.budget.inferenceAttempts!=0 or state.budget.inferencesUsed!=0 or
      state.budget.tokensUsed.totalTokens!=0 or state.budget.maxInferences!=0 or
      state.budget.maxTotalTokens!=0:
    return false
  let runs=state.taskRunIds(a.journal)
  if stoppedRun.len==0 or stoppedRun notin runs or
      lastTaskRun(a,state.taskId)!=stoppedRun or lastSessionRun(a)!=stoppedRun or
      a.journal.unresolvedActions().len>0:
    return false
  var stopped=false
  var ids:seq[string]
  for ev in a.journal.events:
    if ev.runId!=stoppedRun: continue
    if ev.kind in {jekRunCompleted,jekRunFailed}: return false
    if ev.kind==jekTaskSuspended and ev.attributes{"code"}.getStr()=="controlled_stop":
      stopped=true
  if not stopped: return false
  for i,att in state.stepAttempts:
    let name=slot(i+1)
    if state.verifiedSteps[i]!=name or att.stepName!=name or
        att.actionId.len==0 or att.actionId in ids or not att.verified or att.superseded or
        att.state!=asCompleted or att.decisionSource!=dsDeterministic or
        not a.journal.actions.hasKey(att.actionId):
      return false
    let rec=a.journal.actions[att.actionId]
    if rec.sessionId!=a.session.sessionId or rec.runId notin runs or
        rec.state!=asCompleted or rec.toolName!=att.toolName or
        rec.toolCallId!=att.toolCallId or rec.arguments!=att.arguments or
        rec.artifactId!=att.artifactId or rec.effectClass!="teReadOnly" or rec.effectSkipped:
      return false
    var verified=0
    for ev in a.journal.events:
      if ev.kind==jekStepVerified and ev.actionId==att.actionId and
          ev.runId==rec.runId and ev.attributes{"stepName"}.getStr()==name and
          ev.attributes{"proofRef"}.getStr().strip().len>0 and
          ev.attributes{"criterion"}.getStr() in ["compiled_step_oracle","compiled_flow_oracle"]:
        inc verified
    if verified!=1: return false
    ids.add(att.actionId)
  for id,rec in a.journal.actions:
    if rec.runId in runs and id notin ids: return false
  true

proc prepareCompiledRun(a:Agent,p:Procedure,params:seq[CompiledInput],inputs:JsonNode,
    receipt,fingerprint:string,control:CompiledRunControl,ceiling:int,
    slot:CompiledSlotName):CompiledPreparation =
  result.reason="compiled_resume_refused"
  if control.executionId.len==0:
    if control.resume or control.stopAfterActions!=0: return
    result.state=newTaskState(p,budget=initTaskBudget(maxSteps=2*ceiling+2,maxToolCalls=ceiling))
    result.reason=""
    return
  if not validLabel(control.executionId) or receipt.len==0 or
      control.stopAfterActions notin 0..ceiling or
      a.storage==nil or not (a.storage of FileStorageBackend) or
      a.storage.syncPolicy!=sspFsync or a.session.storage!=a.storage or
      a.journal.storage!=a.storage or a.journal.sessionId!=a.session.sessionId:
    return
  let identity=compiledExecutionIdentity(a,control.executionId)
  let taskId="compiled_exec_" & identity
  let route="compiled-" & identity
  let key="_nimagent.goalTask." & route
  let pauseKey="_nimagent.compiledPause." & identity
  let binding= $(%*{"schema":"nimagent.compiled_execution/1",
    "session":a.session.sessionId,"execution":identity,"receipt":receipt,
    "fingerprint":fingerprint,"inputs":inputDigest(inputs,params)})
  result.key=key
  result.pauseKey=pauseKey
  result.identity=binding
  let owner=newProviderSendId("compiled-resume")
  if not a.session.tryAcquireSessionRun(owner): return
  defer: a.session.releaseSessionRun(owner)
  if a.session.advancingGoal or a.journal.unresolvedActions().len>0: return
  let raw=a.session.getFact(key)
  if control.resume:
    # Trusted local checkpoint only; no external checkpoint import or replay.
    let marker=a.session.getFact(pauseKey)
    if raw.len==0 or marker.len==0 or marker=="consumed": return
    try:
      let n=parseStrictObject(marker)
      if n.len!=3 or n{"binding"}.getStr()!=binding or
          n{"checkpoint"}.getStr()!=sha256Hex(raw): return
      let run=n{"run"}.getStr()
      let state=recoverTaskState(a,p,a.config.workspaceRoot,route)
      if state.isNone or state.get().taskId!=taskId or
          state.get().observations{"_nimagent.compiledBinding"}.getStr()!=binding or
          not settledPrefix(a,state.get(),slot,ceiling,run): return
      if control.stopAfterActions!=0 and control.stopAfterActions<=state.get().verifiedSteps.len:
        return
      # Consume before returning to TaskRuntime. If the process crashes here,
      # the pause is not reusable. A new successful controlled stop creates
      # a new marker, never rolls budgets back.
      a.session.setFact(pauseKey,"consumed")
      state.get().goalCheckpointId=route
      result.state=state.get()
    except CatchableError: return
  else:
    if raw.len>0 or a.session.getFact(pauseKey).len>0 or lastTaskRun(a,taskId).len>0:
      return
    # Reserve execution identity durably before any native work.
    a.session.setFact(pauseKey,"consumed")
    result.state=newTaskState(p,taskId=taskId,
      budget=initTaskBudget(maxSteps=2*ceiling+2,maxToolCalls=ceiling),
      initialObservations= %*{"_nimagent.compiledBinding":binding})
    result.state.goalCheckpointId=route
  if control.stopAfterActions>0: result.stopName=slot(control.stopAfterActions)
  let expectedRaw=raw
  let expectedMarker="consumed"
  result.options=TaskExecutionOptions(prepare:proc(host:Agent,tid:string):Option[SuspensionInfo] =
    # Executed inside the native runtime's session run guard.
    if tid!=taskId or host.session.getFact(key)!=expectedRaw or
        host.session.getFact(pauseKey)!=expectedMarker:
      return some(SuspensionInfo(code:"compiled_resume_changed",
        reason:"Controlled execution checkpoint changed before admission"))
    none(SuspensionInfo))
  result.reason=""

proc recordCompiledPause(a:Agent,task:TaskRunResult,preparation:CompiledPreparation,
    control:CompiledRunControl,gate:CompilationGate) =
  if task.status!=tosSuspended or task.state==nil or task.state.suspension.isNone or
      task.state.suspension.get().code!="controlled_stop" or
      control.stopAfterActions==0 or (gate!=nil and not gate()):
    return
  let owner=newProviderSendId("compiled-pause")
  if not a.session.tryAcquireSessionRun(owner): return
  defer: a.session.releaseSessionRun(owner)
  if a.session.advancingGoal or a.journal.unresolvedActions().len>0 or
      lastSessionRun(a)!=task.runId or
      a.session.getFact(preparation.pauseKey)!="consumed":
    return
  let raw=a.session.getFact(preparation.key)
  if raw.len==0: return
  # The native serializer generates a fresh exportedAtMs on every call.
  # Compare all actual state/evidence fields, ignoring ONLY that volatile
  # export metadata. Seal the exact stored bytes, including their timestamp.
  let saved=parseStrictObject(raw)
  let current=taskStateToCheckpointJson(task.state,a.journal)
  if saved{"exportedAtMs"}==nil or saved["exportedAtMs"].kind!=JInt or
      current{"exportedAtMs"}==nil or current["exportedAtMs"].kind!=JInt:
    return
  current["exportedAtMs"]=saved["exportedAtMs"].copy()
  if saved!=current: return
  let marker= $(%*{"binding":preparation.identity,"checkpoint":sha256Hex(raw),
    "run":task.runId})
  a.session.setFact(preparation.pauseKey,marker)
