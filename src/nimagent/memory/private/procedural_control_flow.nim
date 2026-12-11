## Guarded flow lowering, shares the 11a compiler's admission and bindings.
import nimagent/state_machine

type
  FlowEdge* = object
    id*: string
    source*, target*: int ## One-based template indices; target 0 is terminal.
    field*: string ## Empty only for a sole unconditional edge.
    kind*: string
    equals*: JsonNode
    negate*: bool
  FlowSpec* = object
    id*: string ## Explicit host contract version for the control structure.
    entry*: int = 1
    maxActions*: int = 16
    edges*: seq[FlowEdge]
  CompiledFlowCandidate* = ref object
    linear:CompiledProcedureCandidate
    spec:FlowSpec
    machine:StateMachine
    fingerprint:string
  FlowRunResult* = object
    run*:CompiledRunResult
    transitions*:seq[string]
    stopCode*:string
  FlowCase* = object
    caseData*:CompilationCase
    expected*:CompiledRunStatus
    expectedStop*:string ## Exact stop code for runtime counterexamples.
    expectedActions*:int ## Exact native action count, including stopped runs.
  FlowQualificationReport* = object
    fingerprint*:string
    completed*,refused*,stopped*,improved*:int
    coveredTransitions*:seq[string]
  QualifiedCompiledFlow* = ref object
    candidate:CompiledFlowCandidate
    report:FlowQualificationReport
    witnesses:seq[CompilationCaseWitness]
    binding:CompilationReceiptBinding
  FlowCursor = object
    machine:MachineSnapshot
    templates:seq[int]
    transitions:seq[string]
    node:int
    stop:string
  FlowPolicy = ref object of TaskPolicy
    choose:proc(p:Procedure,v:TaskStateView):PolicyDecision {.closure.}

method decide(p:FlowPolicy,procedure:Procedure,view:TaskStateView):PolicyDecision =
  p.choose(procedure,view)

proc nodeName(i:int):string =
  if i==0: "done" else: "node_" & $i

proc compileGuardedFlow*(c:CompiledProcedureCandidate,spec:FlowSpec):CompiledFlowCandidate =
  ## Host-authored sketch over already admitted tool templates, not automatic
  ## synthesis of executable control from the learned trace classifier.
  if c==nil or not validLabel(spec.id) or spec.entry notin 1..c.steps.len or
      spec.maxActions notin 1..32 or spec.edges.len notin 1..64:
    raise newException(ValueError,"Invalid bounded flow definition")
  var frozen=spec
  var ids:seq[string]
  var graph=MachineDefinition(id:"flow_" & c.fingerprint,version:"1",
    regions: @[MachineRegion(id:"flow",initial:nodeName(spec.entry))],
    states: @[MachineState(id:"done",region:"flow")])
  var outgoing:Table[int,seq[FlowEdge]]
  for i in 1..c.steps.len:
    graph.states.add(MachineState(id:nodeName(i),region:"flow"))
  for i in 0..<frozen.edges.len:
    var e=frozen.edges[i]
    if not validLabel(e.id) or e.id in ids or e.source notin 1..c.steps.len or
        e.target notin 0..c.steps.len:
      raise newException(ValueError,"Invalid or duplicate flow edge")
    ids.add(e.id)
    var guards:seq[MachineGuard]
    if e.field.len>0:
      if not validLabel(e.field) or e.kind notin ["JString","JInt","JBool"] or
          not scalar(e.equals,e.kind) or ($e.equals).len>1024:
        raise newException(ValueError,"Invalid typed flow guard")
      e.equals=e.equals.copy()
      guards.add(MachineGuard(source:mgsEvent,key:e.field,value: $e.equals,
        op:(if e.negate:mgoNotEquals else:mgoEquals)))
    elif e.kind.len>0 or e.equals!=nil or e.negate:
      raise newException(ValueError,"Unconditional edge cannot have a predicate")
    frozen.edges[i]=e
    outgoing.mgetOrPut(e.source,@[]).add(e)
    graph.transitions.add(MachineTransition(id:e.id,source:nodeName(e.source),
      target:nodeName(e.target),event:"step.verified",guards:guards))
  for i in 1..c.steps.len:
    let edges=outgoing.getOrDefault(i)
    if edges.len==0: raise newException(ValueError,"Every template requires an explicit successor")
    for e in edges:
      if e.field!=edges[0].field or e.kind!=edges[0].kind or
          (e.field.len==0 and edges.len!=1):
        raise newException(ValueError,"Outgoing branches must test one typed field or be unconditional")
  # All nodes must be reachable and have a structural path to termination.
  var reachable= @[spec.entry]
  var terminating= @[0]
  for pass in 0..c.steps.len:
    for e in frozen.edges:
      if e.source in reachable and e.target notin reachable: reachable.add(e.target)
      if e.target in terminating and e.source notin terminating: terminating.add(e.source)
  for i in 0..c.steps.len:
    if i notin reachable or i notin terminating:
      raise newException(ValueError,"Unreachable or nonterminating flow node")
  let machine=compileStateMachine(graph)
  CompiledFlowCandidate(linear:c,spec:frozen,machine:machine,
    fingerprint:sha256Hex($( %[c.fingerprint,spec.id,$spec.maxActions,machine.definitionDigest()])))

proc flowFingerprint*(c:CompiledFlowCandidate):string =
  if c==nil: raise newException(ValueError,"Missing compiled flow")
  c.fingerprint

proc flowSlot(i:int):string = "flow_" & $i

proc verifiedReply(v:TaskStateView,slot:int):JsonNode =
  let attempt=v.latestAttempt(flowSlot(slot))
  if attempt.isNone or not attempt.get().verified or attempt.get().superseded or
      attempt.get().state!=asCompleted or attempt.get().rawOutput.len notin 1..65536:
    return nil
  try: return parseStrictObject(attempt.get().rawOutput)
  except CatchableError: return nil

proc projectReply(c:CompiledFlowCandidate,node:int,reply:JsonNode):Option[seq[MachineFact]] =
  for e in c.spec.edges:
    if e.source!=node: continue
    if e.field.len==0: return some(newSeq[MachineFact]())
    if reply==nil or not reply.hasKey(e.field) or not scalar(reply[e.field],e.kind) or
        ($reply[e.field]).len>1024: return none(seq[MachineFact])
    return some(@[(e.field,$reply[e.field])])
  none(seq[MachineFact])

proc cursor(c:CompiledFlowCandidate,v:TaskStateView):FlowCursor =
  ## Reconstruct control from the actual verified prefix, not mutable model
  ## observations or an independently persisted program counter.
  result.machine=c.machine.initialSnapshot("compiled-flow")
  result.node=c.spec.entry
  if v.verifiedSteps.len>c.spec.maxActions:
    result.stop="flow_invalid_prefix"
    return
  for i,name in v.verifiedSteps:
    let slot=i+1
    if name!=flowSlot(slot) or result.node==0:
      result.stop="flow_invalid_prefix"
      return
    let attempt=v.latestAttempt(name)
    if attempt.isNone or not attempt.get().verified or attempt.get().superseded or
        attempt.get().state!=asCompleted or attempt.get().toolName!=c.linear.steps[result.node-1].tool:
      result.stop="flow_invalid_prefix"
      return
    result.templates.add(result.node)
    let facts=c.projectReply(result.node,verifiedReply(v,slot))
    if facts.isNone:
      result.stop="flow_guard_unavailable"
      return
    let decision=c.machine.advanceMachine(result.machine,
      MachineEvent(id:"verified_" & $slot,kind:"step.verified",facts:facts.get()))
    if decision.status!=msAdvanced or decision.selections.len!=1:
      result.stop=if decision.status==msConflict: "flow_guard_conflict" else: "flow_guard_unmatched"
      return
    let edgeId=decision.selections[0].transitionId
    result.transitions.add(edgeId)
    for edge in c.spec.edges:
      if edge.id==edgeId:
        result.node=edge.target
        break
  if result.node!=0 and result.templates.len>=c.spec.maxActions:
    result.stop="flow_action_limit"

proc flowResolve(c:CompiledFlowCandidate,a:Agent,position:FlowCursor,
    inputs:JsonNode,v:TaskStateView):JsonNode =
  if position.node==0 or position.stop.len>0: return nil
  let step=c.linear.steps[position.node-1]
  result=newJObject()
  for field in step.fields:
    var value:JsonNode
    if field.sourceStep==0: value=inputs{field.parameter}
    else:
      # Select the latest verified occurrence on the actual path. Never use
      # the output from an unexecuted branch or a future iteration.
      for i in countdown(position.templates.high,0):
        if position.templates[i]==field.sourceStep:
          let reply=verifiedReply(v,i+1)
          if reply!=nil: value=reply{field.sourceField}
          break
      if inputs.hasKey(field.parameter) and value!=inputs[field.parameter]: return nil
    if not scalar(value,field.kind): return nil
    result[field.field]=value.copy()
  if not allowedTool(a,step.tool) or
      validateNode(result,a.tools.getTool(step.tool).schema).len>0: return nil

proc runFlow(c:CompiledFlowCandidate,a:Agent,inputs:JsonNode,
    readContext:ProcedureContextReader,gate:CompilationGate=nil,
    control:CompiledRunControl=CompiledRunControl(),receipt=""):Future[FlowRunResult] {.async.} =
  if c==nil or readContext==nil: raise newException(ValueError,"Missing flow or context")
  a.requireModuleIdle()
  let frozen=if inputs==nil: nil else: inputs.copy()
  if gate!=nil and not gate():
    return FlowRunResult(run:CompiledRunResult(status:crRefused,reason:"compiled_qualification_unavailable"),
      stopCode:"compiled_qualification_unavailable")
  if not c.linear.preflight(a,readContext(a),frozen):
    return FlowRunResult(run:CompiledRunResult(status:crRefused,reason:"compiled_admission_refused"),
      stopCode:"compiled_admission_refused")
  var finalProof=""
  var stopCode=""
  proc admitted():bool =
    try: (gate==nil or gate()) and c.linear.current(a,readContext(a))
    except CatchableError: false
  proc stop(code:string):PolicyDecision =
    stopCode=code
    decideSuspend(code,"Compiled control flow stopped: " & code,policyId="compiled-flow")
  proc makeSlot(i:int):executable.ProcedureStep =
    let name=flowSlot(i)
    var tools:seq[string]
    for s in c.linear.steps:
      if s.tool notin tools: tools.add(s.tool)
    newProcedureStep(name,"Verified bounded flow invocation",referencedTools=tools,
      isApplicable=proc(v:TaskStateView):bool =
        let pos=c.cursor(v)
        admitted() and i==pos.templates.len+1 and pos.node!=0 and
          pos.stop.len==0 and c.flowResolve(a,pos,frozen,v)!=nil,
      proposeAction=proc(v:TaskStateView):ProposedToolAction =
        let pos=c.cursor(v)
        let args=c.flowResolve(a,pos,frozen,v)
        if args==nil or not admitted():
          return ProposedToolAction(stepName:name,toolName:"",arguments:newJObject())
        ProposedToolAction(stepName:name,toolName:c.linear.steps[pos.node-1].tool,
          arguments:args,targetCriterion:"compiled_flow_oracle"),
      verify=proc(v:TaskStateView,last:Option[StepAttemptRecord]):StepCheckOutcome =
        let pos=c.cursor(v)
        if not admitted() or last.isNone or pos.stop.len>0 or pos.node==0 or
            i!=pos.templates.len+1:
          return suspendCheckOutcome("flow_admission_changed","Compiled flow admission changed")
        let attempt=last.get()
        let args=c.flowResolve(a,pos,frozen,v)
        let tool=c.linear.steps[pos.node-1].tool
        if args==nil or attempt.state!=asCompleted or attempt.toolName!=tool or
            not a.journal.actions.hasKey(attempt.actionId):
          return failCheckOutcome("Compiled flow has no settled native action")
        let rec=a.journal.actions[attempt.actionId]
        if rec.state!=asCompleted or rec.toolName!=tool or rec.effectClass!="teReadOnly" or
            rec.effectSkipped or rec.sessionId!=a.session.sessionId:
          return failCheckOutcome("Compiled flow action contract changed")
        try:
          if parseStrictObject(rec.arguments)!=args:
            return failCheckOutcome("Executed arguments differ from flow binding")
        except CatchableError:
          return failCheckOutcome("Executed arguments cannot be checked")
        let checked=c.linear.contract.step(a,pos.node,v,attempt)
        if not checked.passed or checked.proofRef.strip().len==0 or
            (checked.businessPassed.isSome and not checked.businessPassed.get()):
          stopCode="flow_oracle_rejected"
          return suspendCheckOutcome(stopCode,"Independent flow step oracle rejected")
        passOutcome("Independent flow step verified",criterion="compiled_flow_oracle",
          proofRef=checked.proofRef,proofVersion=checked.proofVersion))
  var steps:seq[executable.ProcedureStep]
  for i in 1..c.spec.maxActions: steps.add(makeSlot(i))
  let p=newProcedure("flow_" & c.fingerprint,c.linear.skill.description,steps,
    globalVerify=proc(v:TaskStateView):StepCheckOutcome =
      let pos=c.cursor(v)
      if pos.node!=0 or pos.stop.len>0 or not admitted():
        return failCheckOutcome("Flow did not reach an admissible terminal state")
      let checked=c.linear.contract.final(a,v)
      if not checked.passed or checked.proofRef.strip().len==0 or
          (checked.businessPassed.isSome and not checked.businessPassed.get()):
        stopCode="flow_final_oracle_rejected"
        return failCheckOutcome("Independent flow final oracle rejected")
      finalProof=checked.proofRef
      passOutcome("Independent flow goal verified",businessPassed=some(true),
        criterion="compiled_flow_final",proofRef=checked.proofRef,proofVersion=checked.proofVersion))
  let policy=FlowPolicy(id:"compiled-flow",source:dsDeterministic,
    choose:proc(p:Procedure,v:TaskStateView):PolicyDecision =
      if not admitted(): return stop("flow_admission_changed")
      let pos=c.cursor(v)
      if pos.stop.len>0: return stop(pos.stop)
      if pos.node==0: return decideProposeComplete("Flow terminal reached",policyId="compiled-flow")
      let name=flowSlot(pos.templates.len+1)
      if v.latestUnverifiedAttempt(name).isSome:
        return decideVerifyResult(name,policyId="compiled-flow")
      let args=c.flowResolve(a,pos,frozen,v)
      if args==nil: return stop("flow_binding_unavailable")
      decideExecuteTool(ProposedToolAction(stepName:name,toolName:c.linear.steps[pos.node-1].tool,
        arguments:args,targetCriterion:"compiled_flow_oracle"),policyId="compiled-flow"))
  let preparation=prepareCompiledRun(a,p,c.linear.inputs,frozen,receipt,c.fingerprint,
    control,c.spec.maxActions,flowSlot)
  if preparation.state==nil:
    return FlowRunResult(run:CompiledRunResult(status:crRefused,reason:preparation.reason),
      stopCode:preparation.reason)
  let task=await a.runTask(p,policy=policy,state=preparation.state,
    stopAfterStep=preparation.stopName,options=preparation.options)
  if control.executionId.len>0:
    recordCompiledPause(a,task,preparation,control,gate)
  let pos=c.cursor(task.state.toView())
  result.transitions=pos.transitions
  result.stopCode=if stopCode.len>0: stopCode elif pos.stop.len>0: pos.stop else: "flow_runtime_stopped"
  result.run=CompiledRunResult(status:crStopped,hasRun:true,task:task,reason:result.stopCode)
  if task.status==tosCompleted and task.businessStatus==bcsPassed and finalProof.len>0 and
      task.state.budget.inferenceAttempts==0:
    result.stopCode=""
    result.run.status=crCompleted
    result.run.reason=""
    result.run.proofRef=finalProof

proc qualifyCompiledFlow*(c:CompiledFlowCandidate,cases:seq[FlowCase],
    factory:CompilationFixtureFactory):Future[QualifiedCompiledFlow] {.async.} =
  if c==nil or factory==nil or cases.len notin 4..16:
    raise newException(ValueError,"Bounded flow qualification required")
  var report=FlowQualificationReport(fingerprint:c.fingerprint)
  var witnesses:seq[CompilationCaseWitness]
  var ids,proofs,inputsSeen,sessions:seq[string]
  var agents:seq[Agent]
  var positives,negatives,stops=0
  for item in cases:
    let caseData=item.caseData
    if not validLabel(caseData.id) or caseData.id in ids or
        caseData.id in c.linear.skill.sourceEpisodes or caseData.id in c.linear.skill.contrastEpisodes or
        item.expectedActions notin 0..c.spec.maxActions or
        caseData.expectApplicable!=(item.expected!=crRefused) or
        (item.expected==crStopped and item.expectedStop.len==0) or
        (item.expected==crRefused and item.expectedActions!=0):
      raise newException(ValueError,"Invalid flow qualification case")
    ids.add(caseData.id)
    let a=factory(caseData)
    if a==nil or not a.offline or a.provider!=nil or a.session==nil or
        a.session.entries.len>0 or a.journal==nil or a.journal.actions.len>0 or
        a.session.sessionId in sessions:
      raise newException(ValueError,"Need fresh isolated offline fixture sessions")
    a.requireModuleIdle()
    agents.add(a)
    sessions.add(a.session.sessionId)
    if c.linear.preflight(a,caseData.context,caseData.inputs)!=caseData.expectApplicable:
      raise newException(ValueError,"Flow preflight counter-example")
    if item.expected!=crRefused:
      var ordered=newJArray()
      for input in c.linear.inputs: ordered.add(caseData.inputs[input.parameter])
      let raw= $ordered
      if raw in inputsSeen: raise newException(ValueError,"Duplicate held-out flow input")
      inputsSeen.add(raw)
    case item.expected
    of crRefused: inc negatives
    of crStopped: inc stops
    of crCompleted:
      inc positives
      let b=caseData.baseline.trial
      if not b.verified or b.proofRef.strip().len==0 or b.proofRef in proofs or
          b.actions < -1 or b.tokens < -1 or caseData.baseline.inferenceAttempts < -1:
        raise newException(ValueError,"Independent baseline witness required")
      proofs.add(b.proofRef)
  if positives<2 or negatives<1 or stops<1:
    raise newException(ValueError,"Need success, preflight refusal and runtime stop cases")
  for i,item in cases:
    let ctx=item.caseData.context
    let read:ProcedureContextReader=proc(a:Agent):ProcedureContext = ctx
    let actual=await runFlow(c,agents[i],item.caseData.inputs,read)
    witnesses.add(captureWitness(item.caseData,actual.run,actual.transitions,actual.stopCode))
    let actions=if actual.run.hasRun: actual.run.task.state.budget.toolCallsUsed else: 0
    if actual.run.status!=item.expected or actions!=item.expectedActions or
        (actual.run.hasRun and actual.run.task.state.budget.inferenceAttempts!=0):
      raise newException(ValueError,"Flow qualification outcome mismatch")
    case item.expected
    of crRefused:
      if actual.run.hasRun: raise newException(ValueError,"Refused flow performed work")
      inc report.refused
    of crStopped:
      if actual.stopCode!=item.expectedStop:
        raise newException(ValueError,"Flow stopped for an unexpected reason")
      inc report.stopped
    of crCompleted:
      if actual.run.proofRef in proofs: raise newException(ValueError,"Reused final proof")
      proofs.add(actual.run.proofRef)
      inc report.completed
      let baseline=item.caseData.baseline.trial
      if baseline.actions>=0 and actions>baseline.actions:
        raise newException(ValueError,"Flow action regression")
      if not baseline.passed or (baseline.actions>=0 and actions<baseline.actions) or
          item.caseData.baseline.inferenceAttempts>0: inc report.improved
      for edge in actual.transitions:
        if edge notin report.coveredTransitions: report.coveredTransitions.add(edge)
  if report.improved==0: raise newException(ValueError,"No measured flow benefit")
  for edge in c.spec.edges:
    if edge.id notin report.coveredTransitions:
      raise newException(ValueError,"Unqualified flow transition")
  report.coveredTransitions.sort()
  return QualifiedCompiledFlow(candidate:c,report:report,witnesses:witnesses)

proc flowQualificationReport*(q:QualifiedCompiledFlow):FlowQualificationReport =
  if q==nil: raise newException(ValueError,"Missing flow qualification")
  q.report

proc runQualifiedCompiledFlow*(q:QualifiedCompiledFlow,a:Agent,inputs:JsonNode,
    readContext:ProcedureContextReader,control:CompiledRunControl=CompiledRunControl()):Future[FlowRunResult] {.async.} =
  if q==nil or q.candidate==nil or q.report.fingerprint!=q.candidate.fingerprint or
      q.report.completed<2 or q.report.refused<1 or q.report.stopped<1 or q.report.improved<1:
    raise newException(ValueError,"Missing valid flow qualification")
  let gate:CompilationGate=proc():bool = receiptCurrent(q.binding)
  return await runFlow(q.candidate,a,inputs,readContext,gate,control,q.binding.reference)
