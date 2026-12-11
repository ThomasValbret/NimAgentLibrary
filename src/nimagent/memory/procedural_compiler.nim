## Optional lowering of a promoted learned routine to the existing TaskRuntime.
## First increment: bounded straight-line, native local read-only scalar tools.
## No generated code, new executor, automatic fallback, or implicit inference.
import std/[algorithm, json, options, strutils, tables]
import ../core/[runtime, execution, task_runtime]
import ../core/procedure as executable
import ../tools/registry
import ../runtime/journal
import ../storage/backend
import ../utils/provider_send_registry
import std/sets
import ../utils/[async_compat, digest]
import ../validation/[strict_json, json_schema]
import ./procedural as learned
import ./editable
import ../context/store_contract

export learned

type
  CompiledInput* = object
    parameter*, kind*: string
  CompilationStepOracle* = proc(a:Agent,index:int,view:TaskStateView,
    attempt:StepAttemptRecord):StepCheckOutcome {.closure.}
  CompilationFinalOracle* = proc(a:Agent,view:TaskStateView):StepCheckOutcome {.closure.}
  CompilationContract* = object
    id*: string ## Host version of the independent oracle and binding semantics.
    step*: CompilationStepOracle
    final*: CompilationFinalOracle
    useObservedOutputs*: bool ## Explicitly permit learned output links.
  CompilationField = object
    field,kind,parameter:string
    sourceStep:int
    sourceField:string
  CompilationStep = object
    tool:string
    fields:seq[CompilationField]
  CompiledProcedureCandidate* = ref object
    memory:ProceduralMemory
    skill:LearnedProcedure
    contract:CompilationContract
    steps:seq[CompilationStep]
    inputs:seq[CompiledInput]
    fingerprint:string
  CompiledRunStatus* = enum
    crRefused, crCompleted, crStopped
  CompiledRunResult* = object
    status*:CompiledRunStatus
    reason*:string
    hasRun*:bool
    task*:TaskRunResult
    proofRef:string
  CompilationBaseline* = object
    trial*:ProcedureTrial ## Independently measured comparable baseline.
    inferenceAttempts*:int ## -1 unknown; never count missing as zero.
  CompilationCase* = object
    id*:string
    context*:ProcedureContext
    inputs*:JsonNode
    expectApplicable*:bool
    baseline*:CompilationBaseline
  CompilationFixtureFactory* = proc(c:CompilationCase):Agent {.closure.}
  CompilationQualificationReport* = object
    fingerprint*:string
    positiveCases*,negativeCases*,completed*,improved*:int
    baselineInferences*,compiledInferences*,baselineInferenceSamples*:int
  CompilationRegistry* = ref object
    memory:EditableMemory
    scope:MemoryScope
  CompilationReceiptBinding = object
    registry:CompilationRegistry
    reference:string
  CompilationGate = proc():bool {.closure.}
  CompilationCaseWitness = object
    caseDigest,baselineProofDigest,finalProofDigest:string
    status:CompiledRunStatus
    actions,inferences,baselineActions,baselineInferences:int
    baselinePassed:bool
    transitions:seq[string]
    stopCode:string
  QualifiedCompiledProcedure* = ref object
    candidate:CompiledProcedureCandidate
    report:CompilationQualificationReport
    witnesses:seq[CompilationCaseWitness]
    binding:CompilationReceiptBinding

proc validLabel(s:string):bool =
  s.len in 1..128 and s.allCharsInSet(Letters+Digits+{'_','-','.',':','/'})

proc scalarKind(kind:string):bool = kind in ["JString","JInt","JFloat","JBool"]

proc scalar(value:JsonNode,kind:string):bool =
  value!=nil and scalarKind(kind) and $value.kind==kind and
    (value.kind!=JString or value.getStr().len<=4096)

proc matchesDeclared(kind,declared:string):bool =
  case declared
  of "string": kind=="JString"
  of "integer": kind=="JInt"
  of "number": kind in ["JInt","JFloat"]
  of "boolean": kind=="JBool"
  else: false

proc allowedTool(a:Agent,name:string):bool =
  if a==nil or a.tools==nil or not a.tools.hasTool(name): return false
  let t=a.tools.getTool(name)
  # Host's read-only declaration is a contract, not sandbox proof.
  t.effectClass()==teReadOnly and tpNoNetwork in t.permissions and
    tpNetwork notin t.permissions and t.action!=nil and
    t.contextualAction==nil and t.guardedPatchAction==nil and t.preparedAction==nil

proc current(c:CompiledProcedureCandidate,a:Agent,context:ProcedureContext):bool =
  if c==nil or a==nil or not a.security or a.normalizeArguments()!=nil or
      a.session==nil or a.session.getFact("_nimagent.normalization") notin ["","off"]:
    return false
  # No hidden host-dispatched hook calls in the initial compiled subset.
  if a.hooks!=nil and (a.hooks.calls.len>0 or a.hooks.sessionCalls.len>0 or
      a.hooks.beforeToolCall!=nil or a.hooks.afterToolCall!=nil or
      a.hooks.beforeInference!=nil or a.hooks.afterInference!=nil or
      a.hooks.onCycleEnd!=nil or a.hooks.onError!=nil): return false
  try:
    if c.memory.readApplicableProcedure(a,context,c.skill.id,c.skill.revision).isNone:
      return false
    for step in c.steps:
      if not allowedTool(a,step.tool): return false
    true
  except CatchableError: false

proc compileProcedureCandidate*(m:ProceduralMemory,a:Agent,context:ProcedureContext,
    id,revision:string,contract:CompilationContract):CompiledProcedureCandidate =
  ## Host authorizes a particular oracle contract and exact promoted source.
  ## All declared arguments must be covered by observed typed bindings.
  a.requireModuleIdle()
  if m==nil or not validLabel(contract.id) or contract.step==nil or contract.final==nil:
    raise newException(ValueError,"Explicit independent compilation oracles required")
  let got=m.readApplicableProcedure(a,context,id,revision)
  if got.isNone: raise newException(ValueError,"Procedure is not current and applicable")
  let skill=got.get()
  result=CompiledProcedureCandidate(memory:m,skill:skill,contract:contract)
  var parameters:Table[string,string]
  var outputOnly:Table[string,int]
  for i,s in skill.steps:
    if not allowedTool(a,s.tool): raise newException(ValueError,"Compiler supports local native read-only tools only")
    let schema=a.tools.getTool(s.tool).schema
    if schema==nil or schema.kind!=JObject or schema{"type"}.getStr()!="object" or
        schema{"properties"}==nil or schema["properties"].kind!=JObject or
        schema{"additionalProperties"}==nil or schema["additionalProperties"].kind!=JBool or
        schema["additionalProperties"].getBool() or schema["properties"].len>32:
      raise newException(ValueError,"Compiler requires a closed object tool schema")
    var step=CompilationStep(tool:s.tool)
    for field,fieldSchema in schema["properties"]:
      var bindings:seq[ArgumentBinding]
      for b in skill.bindings:
        if b.step==i+1 and b.field==field: bindings.add(b)
      if bindings.len!=1 or not validLabel(bindings[0].parameter) or
          fieldSchema.kind!=JObject or not matchesDeclared(bindings[0].kind,fieldSchema{"type"}.getStr()):
        raise newException(ValueError,"Every declared field needs one observed scalar binding")
      let b=bindings[0]
      var arg=CompilationField(field:field,kind:b.kind,parameter:b.parameter)
      if parameters.hasKey(b.parameter) and parameters[b.parameter]!=b.kind:
        raise newException(ValueError,"Inconsistent parameter type")
      parameters[b.parameter]=b.kind
      if contract.useObservedOutputs:
        for link in skill.outputBindings:
          if link.targetStep==i+1 and link.targetField==field:
            if arg.sourceStep!=0 or link.sourceStep notin 1..i or link.kind!=b.kind or
                link.sourceField.len notin 1..128:
              raise newException(ValueError,"Invalid observed output link")
            arg.sourceStep=link.sourceStep
            arg.sourceField=link.sourceField
      if arg.sourceStep==0:
        let input=CompiledInput(parameter:b.parameter,kind:b.kind)
        if input notin result.inputs: result.inputs.add(input)
      else:
        outputOnly[b.parameter]=outputOnly.getOrDefault(b.parameter)+1
      step.fields.add(arg)
    step.fields.sort(proc(x,y:CompilationField):int=cmp(x.field,y.field))
    # Refuse stale bindings rather than silently omit a formerly observed field.
    for b in skill.bindings:
      if b.step==i+1 and not schema["properties"].hasKey(b.field):
        raise newException(ValueError,"Observed field not in current schema")
    result.steps.add(step)
  result.inputs.sort(proc(x,y:CompiledInput):int=cmp(x.parameter,y.parameter))
  for parameter,count in outputOnly:
    var external=false
    for input in result.inputs:
      if input.parameter==parameter: external=true
    if not external and count>1:
      raise newException(ValueError,"Multiple output-only uses of a parameter require a later compiler")
  if not result.current(a,context):
    raise newException(ValueError,"Compilation environment unavailable")
  result.fingerprint=sha256Hex($( %*[skill.id,skill.revision,contract.id,
    $contract.useObservedOutputs,"nimagent.compiled_procedure/1"]))

proc compiledInputs*(c:CompiledProcedureCandidate):seq[CompiledInput] =
  if c==nil: raise newException(ValueError,"Missing compiled candidate")
  @(c.inputs)

proc compiledFingerprint*(c:CompiledProcedureCandidate):string =
  if c==nil: raise newException(ValueError,"Missing compiled candidate")
  c.fingerprint

proc inputValid(c:CompiledProcedureCandidate,inputs:JsonNode):bool =
  if c==nil or inputs==nil or inputs.kind!=JObject or inputs.len!=c.inputs.len: return false
  let raw= $inputs
  if raw.len>65536: return false
  try: discard parseStrictObject(raw)
  except CatchableError: return false
  for input in c.inputs:
    if not inputs.hasKey(input.parameter) or not scalar(inputs[input.parameter],input.kind):
      return false
  true

proc stepName(i:int):string = "compiled_" & $i

proc verifiedOutput(view:TaskStateView,source:int,field,kind:string):JsonNode =
  let name=stepName(source)
  let attempt=view.latestAttempt(name)
  if not view.isStepVerified(name) or attempt.isNone or not attempt.get().verified or
      attempt.get().superseded or attempt.get().state!=asCompleted or
      attempt.get().rawOutput.len notin 1..65536: return nil
  try:
    let output=parseStrictObject(attempt.get().rawOutput)
    if output.hasKey(field) and scalar(output[field],kind): return output[field].copy()
  except CatchableError: discard

proc resolve(c:CompiledProcedureCandidate,a:Agent,i:int,inputs:JsonNode,
    view:TaskStateView):JsonNode =
  let step=c.steps[i-1]
  result=newJObject()
  for field in step.fields:
    var value:JsonNode
    if field.sourceStep==0:
      value=inputs{field.parameter}
    else:
      value=verifiedOutput(view,field.sourceStep,field.sourceField,field.kind)
      # Equality observed across arguments is a runtime guard, not a causal axiom.
      if inputs.hasKey(field.parameter) and value!=inputs[field.parameter]: return nil
    if not scalar(value,field.kind): return nil
    result[field.field]=value.copy()
  if not allowedTool(a,step.tool) or
      validateNode(result,a.tools.getTool(step.tool).schema).len>0: return nil

proc preflight(c:CompiledProcedureCandidate,a:Agent,context:ProcedureContext,
    inputs:JsonNode):bool =
  if not c.current(a,context) or not c.inputValid(inputs): return false
  # Validate all fully external steps before doing any work. For a dependent
  # step, actual output-derived values are validated immediately before dispatch.
  for i,step in c.steps:
    var dependent=false
    for field in step.fields:
      if field.sourceStep>0: dependent=true
      elif validateNode(inputs[field.parameter],
          a.tools.getTool(step.tool).schema["properties"][field.field]).len>0: return false
    if not dependent and c.resolve(a,i+1,inputs,TaskStateView())==nil: return false
  true

proc captureWitness(item:CompilationCase,run:CompiledRunResult,
    transitions:seq[string]= @[],stopCode=""):CompilationCaseWitness =
  result=CompilationCaseWitness(caseDigest:sha256Hex(item.id),status:run.status,
    baselineActions: -1,baselineInferences: -1,transitions:transitions,stopCode:stopCode)
  if run.hasRun:
    result.actions=run.task.state.budget.toolCallsUsed
    result.inferences=run.task.state.budget.inferenceAttempts
  if run.status==crCompleted:
    result.baselineProofDigest=sha256Hex(item.baseline.trial.proofRef)
    result.finalProofDigest=sha256Hex(run.proofRef)
    result.baselineActions=item.baseline.trial.actions
    result.baselineInferences=item.baseline.inferenceAttempts
    result.baselinePassed=item.baseline.trial.passed

proc receiptCurrent(b:CompilationReceiptBinding):bool

include ./private/procedural_resume

proc runCandidate(c:CompiledProcedureCandidate,a:Agent,inputs:JsonNode,
    readContext:ProcedureContextReader,gate:CompilationGate=nil,
    control:CompiledRunControl=CompiledRunControl(),receipt=""):Future[CompiledRunResult] {.async.} =
  if c==nil or readContext==nil:
    raise newException(ValueError,"Compiled execution requires explicit host context")
  a.requireModuleIdle()
  let frozen=if inputs==nil: nil else: inputs.copy()
  if gate!=nil and not gate():
    return CompiledRunResult(status:crRefused,reason:"compiled_qualification_unavailable")
  if not c.preflight(a,readContext(a),frozen):
    return CompiledRunResult(status:crRefused,reason:"compiled_admission_refused")
  var finalProof=""
  proc admitted():bool =
    try: (gate==nil or gate()) and c.current(a,readContext(a))
    except CatchableError: false
  proc allVerified(view:TaskStateView):bool =
    for i in 1..c.steps.len:
      if not view.isStepVerified(stepName(i)): return false
    true
  proc makeStep(i:int):executable.ProcedureStep =
    let step=c.steps[i-1]
    let name=stepName(i)
    newProcedureStep(name,"Compiled read " & step.tool,
      referencedTools= @[step.tool],
      isApplicable=proc(view:TaskStateView):bool =
        if not admitted() or view.isStepVerified(name): return false
        for prior in 1..<i:
          if not view.isStepVerified(stepName(prior)): return false
        c.resolve(a,i,frozen,view)!=nil,
      proposeAction=proc(view:TaskStateView):ProposedToolAction =
        let args=c.resolve(a,i,frozen,view)
        if args==nil or not admitted():
          return ProposedToolAction(stepName:name,toolName:"",
            arguments:newJObject(),targetCriterion:"compiled_admission_refused")
        ProposedToolAction(stepName:name,toolName:step.tool,
          arguments:args,targetCriterion:"compiled_step_oracle"),
      verify=proc(view:TaskStateView,last:Option[StepAttemptRecord]):StepCheckOutcome =
        if not admitted() or last.isNone:
          return suspendCheckOutcome("compiled_unavailable","Compiled source or observation unavailable")
        let attempt=last.get()
        let args=c.resolve(a,i,frozen,view)
        if attempt.state!=asCompleted or attempt.toolName!=step.tool or args==nil or
            not a.journal.actions.hasKey(attempt.actionId):
          return failCheckOutcome("Compiled step has no settled native action")
        let rec=a.journal.actions[attempt.actionId]
        if rec.state!=asCompleted or rec.toolName!=step.tool or rec.effectClass!="teReadOnly" or
            rec.effectSkipped or rec.sessionId!=a.session.sessionId:
          return failCheckOutcome("Compiled action contract changed")
        try:
          if parseStrictObject(rec.arguments)!=args:
            return failCheckOutcome("Executed arguments differ from compiled binding")
        except CatchableError:
          return failCheckOutcome("Executed arguments cannot be independently checked")
        let checked=c.contract.step(a,i,view,attempt)
        if not checked.passed or checked.proofRef.strip().len==0 or
            (checked.businessPassed.isSome and not checked.businessPassed.get()):
          return suspendCheckOutcome("compiled_oracle_rejected","Independent step oracle did not verify")
        # No arbitrary observations or artifact registration from this adapter.
        passOutcome("Independent compiled step verified",criterion="compiled_step_oracle",
          proofRef=checked.proofRef,proofVersion=checked.proofVersion))
  var steps:seq[executable.ProcedureStep]
  for i in 1..c.steps.len: steps.add(makeStep(i))
  let p=newProcedure("compiled_" & c.fingerprint,c.skill.description,steps,
    globalVerify=proc(view:TaskStateView):StepCheckOutcome =
      if not allVerified(view) or not admitted():
        return failCheckOutcome("Compiled routine incomplete or no longer admissible")
      let checked=c.contract.final(a,view)
      if not checked.passed or checked.proofRef.strip().len==0 or
          (checked.businessPassed.isSome and not checked.businessPassed.get()):
        return failCheckOutcome("Independent final oracle did not verify")
      finalProof=checked.proofRef
      passOutcome("Independent compiled goal verified",businessPassed=some(true),
        criterion="compiled_final_oracle",proofRef=checked.proofRef,proofVersion=checked.proofVersion))
  let preparation=prepareCompiledRun(a,p,c.inputs,frozen,receipt,c.fingerprint,
    control,steps.len,stepName)
  if preparation.state==nil:
    return CompiledRunResult(status:crRefused,reason:preparation.reason)
  let task=await a.runTask(p,policy=newDeterministicPolicy(),state=preparation.state,
    stopAfterStep=preparation.stopName,options=preparation.options)
  if control.executionId.len>0:
    recordCompiledPause(a,task,preparation,control,gate)
  result=CompiledRunResult(status:crStopped,hasRun:true,task:task,reason:"compiled_execution_stopped")
  if task.status==tosCompleted and task.businessStatus==bcsPassed and finalProof.len>0 and
      task.state.budget.inferenceAttempts==0:
    result.status=crCompleted
    result.reason=""
    result.proofRef=finalProof

proc qualifyCompiledProcedure*(c:CompiledProcedureCandidate,cases:seq[CompilationCase],
    factory:CompilationFixtureFactory):Future[QualifiedCompiledProcedure] {.async.} =
  ## Host explicitly supplies isolated offline fixtures and independently
  ## measured comparable baselines. This runs the actual existing TaskRuntime.
  if c==nil or factory==nil or cases.len notin 3..16:
    raise newException(ValueError,"Bounded compilation qualification required")
  var ids,proofs,inputsSeen,sessions:seq[string]
  var agents:seq[Agent]
  var report=CompilationQualificationReport(fingerprint:c.fingerprint)
  var witnesses:seq[CompilationCaseWitness]
  for item in cases:
    if not validLabel(item.id) or item.id in ids or item.id in c.skill.sourceEpisodes or
        item.id in c.skill.contrastEpisodes:
      raise newException(ValueError,"Duplicate or training case")
    ids.add(item.id)
    let a=factory(item)
    if a==nil or not a.offline or a.provider!=nil or a.session==nil or
        a.session.entries.len>0 or a.journal==nil or a.journal.actions.len>0 or
        a.session.sessionId in sessions:
      raise newException(ValueError,"Qualification requires distinct fresh offline fixture sessions")
    a.requireModuleIdle()
    sessions.add(a.session.sessionId)
    agents.add(a)
    if c.preflight(a,item.context,item.inputs)!=item.expectApplicable:
      raise newException(ValueError,"Compilation applicability counter-example")
    if item.expectApplicable:
      inc report.positiveCases
      var ordered=newJArray()
      for input in c.inputs:
        ordered.add(item.inputs[input.parameter])
      let raw= $ordered
      if raw in inputsSeen: raise newException(ValueError,"Duplicate held-out input")
      inputsSeen.add(raw)
      let b=item.baseline.trial
      if not b.verified or b.proofRef.strip().len==0 or b.proofRef in proofs or
          b.actions < -1 or b.tokens < -1 or item.baseline.inferenceAttempts < -1:
        raise newException(ValueError,"Independent baseline witness required")
      proofs.add(b.proofRef)
    else: inc report.negativeCases
  if report.positiveCases<2 or report.negativeCases<1:
    raise newException(ValueError,"Need two positive and one negative qualification cases")
  for i,item in cases:
    let ctx=item.context
    let read:ProcedureContextReader=proc(a:Agent):ProcedureContext = ctx
    let run=await runCandidate(c,agents[i],item.inputs,read)
    witnesses.add(captureWitness(item,run))
    if not item.expectApplicable:
      if run.status!=crRefused or run.hasRun:
        raise newException(ValueError,"Negative case performed work")
      continue
    let baseline=item.baseline.trial
    if run.status!=crCompleted or run.proofRef in proofs:
      raise newException(ValueError,"Independent compiled case failed")
    proofs.add(run.proofRef)
    inc report.completed
    let budget=run.task.state.budget
    if baseline.actions>=0 and budget.toolCallsUsed>baseline.actions:
      raise newException(ValueError,"Compiled action regression")
    if item.baseline.inferenceAttempts>=0:
      inc report.baselineInferenceSamples
      report.baselineInferences+=item.baseline.inferenceAttempts
    report.compiledInferences+=budget.inferenceAttempts
    # Unknown token accounting is not zero token accounting. Compare only
    # observed action counts, measured inference attempts or business verdict.
    if not baseline.passed or (baseline.actions>=0 and budget.toolCallsUsed<baseline.actions) or
        item.baseline.inferenceAttempts>0:
      inc report.improved
  if report.improved==0:
    raise newException(ValueError,"No observed benefit relative to the baseline")
  return QualifiedCompiledProcedure(candidate:c,report:report,witnesses:witnesses)

proc compilationReport*(q:QualifiedCompiledProcedure):CompilationQualificationReport =
  if q==nil: raise newException(ValueError,"Missing compilation qualification")
  q.report

proc runQualifiedCompiledProcedure*(q:QualifiedCompiledProcedure,a:Agent,inputs:JsonNode,
    readContext:ProcedureContextReader,control:CompiledRunControl=CompiledRunControl()):Future[CompiledRunResult] {.async.} =
  ## Explicit host execution only. The source must still be current/promoted;
  ## exact oracles run afresh. No implicit ReAct retry on refusal or suspension.
  if q==nil or q.candidate==nil or q.report.fingerprint!=q.candidate.fingerprint or
      q.report.completed<2 or q.report.negativeCases<1 or q.report.improved<1:
    raise newException(ValueError,"Missing valid compilation qualification")
  let gate:CompilationGate=proc():bool = receiptCurrent(q.binding)
  return await runCandidate(q.candidate,a,inputs,readContext,gate,control,q.binding.reference)

include ./private/procedural_control_flow

include ./private/procedural_qualification_store
