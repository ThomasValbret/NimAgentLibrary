## Optional event-driven procedural acquisition; not an agent engine.
## No scheduler, background tasks, inference, promotion or mandatory dependency.
import std/[json, options]
import ../core/[runtime, config]
import ../controls/declarations
import ./procedural

type
  ProcedureLearningSpec* = object
    context*: ProcedureContext ## Host-attested initial task state, not inferred post-run facts.
    description*, postcondition*: string
    argumentFields*, outputFields*: seq[ArgumentField]
    allowRecoveredReadFailures*: bool
    inferSharedFacts*: bool
  ProcedureLearningSpecReader* = proc(a:Agent,event:GoalSettlementEvent):
    Option[ProcedureLearningSpec] {.closure.}
  ProcedureLearningEventPolicy* = object
    enabled*: bool = true
    collectNegative*: bool = true
    minPositive*: int = 3
    maxPositive*: int = 4
    induceEvery*: int = 3
    maxContrast*: int = 2
    maxScan*: int = 256
    maxEventsPerInstance*: int = 32
  ProcedureLearningOutcomeKind* = enum
    ploSkipped, ploCaptured, ploCandidateCreated, ploCandidateExists,
    ploNoCandidate, ploUnavailable
  ProcedureLearningOutcome* = object
    kind*: ProcedureLearningOutcomeKind
    goalId*, runId*, episodeRef*, candidateId*, candidateRevision*: string
    reason*: string
    positiveCount*: int
  ProcedureLearningOutcomeObserver* = proc(outcome:ProcedureLearningOutcome) {.closure.}

proc defaultProcedureLearningEventPolicy*():ProcedureLearningEventPolicy =
  ProcedureLearningEventPolicy()

proc validateEventPolicy(p:ProcedureLearningEventPolicy) =
  if p.minPositive notin 2..8 or p.maxPositive notin p.minPositive..8 or
      p.induceEvery notin 1..8192 or p.maxContrast notin 0..8 or
      p.maxScan notin p.maxPositive..8192 or p.maxEventsPerInstance notin 1..8192:
    raise newException(ValueError,"Invalid event learning policy")

proc learnFromSettlement*(m:ProceduralMemory,a:Agent,event:GoalSettlementEvent,
    spec:ProcedureLearningSpec,policy=defaultProcedureLearningEventPolicy()):
    ProcedureLearningOutcome =
  ## Explicit host API for integrations with their own lifecycle source.
  ## Existing capture rechecks the durable goal verdict and native journal.
  ## No paid work; one capture and at most one candidate attempt.
  validateEventPolicy(policy)
  result=ProcedureLearningOutcome(kind:ploSkipped,goalId:event.goalId,runId:event.runId)
  if not policy.enabled or (event.verdict==gsvVerifiedFailure and not policy.collectNegative):
    result.reason="disabled_or_negative_excluded"
    return
  if m==nil or a==nil or a.session==nil or event.sessionId!=a.session.sessionId:
    raise newException(ValueError,"Learning event session mismatch")
  a.requireModuleIdle()
  let episode =
    if event.verdict==gsvVerifiedSuccess:
      captureProcedureEpisode(a,event.goalId,event.runId,spec.context,
        argumentFields=spec.argumentFields,outputFields=spec.outputFields,
        allowRecoveredReadFailures=spec.allowRecoveredReadFailures)
    else:
      captureNegativeProcedureEpisode(a,event.goalId,event.runId,spec.context,
        argumentFields=spec.argumentFields,outputFields=spec.outputFields)
  result.episodeRef=m.recordProcedureEpisode(episode)
  result.kind=ploCaptured
  if event.verdict==gsvVerifiedFailure:
    result.reason="negative_contrast_captured"
    return
  let rows=m.listProcedureEpisodes(spec.context,policy.maxScan)
  var positive,negative:seq[ProcedureEpisode]
  var included=false
  for row in rows:
    if row.episode.isNegativeEpisode():
      if negative.len<policy.maxContrast: negative.add(row.episode)
    else:
      inc result.positiveCount
      if positive.len<policy.maxPositive:
        positive.add(row.episode)
        if row.reference==result.episodeRef: included=true
  if result.positiveCount<policy.minPositive or not included or
      (result.positiveCount-policy.minPositive) mod policy.induceEvery!=0:
    result.reason="awaiting_compatible_evidence_or_cadence"
    return
  if spec.description.len==0 or spec.postcondition.len==0:
    result.reason="capture_only"
    return
  try:
    let saved=m.induceProcedure(positive,spec.description,spec.postcondition,
      inferSharedFacts=spec.inferSharedFacts,contrasts=negative)
    result.candidateRevision=saved.currentRevision
    case saved.status
    of mwsApplied:
      result.kind=ploCandidateCreated
      if saved.card.isSome: result.candidateId=saved.card.get().id
    of mwsAlreadyExists:
      result.kind=ploCandidateExists
      result.reason="existing_candidate_identity"
    else:
      result.kind=ploNoCandidate
      result.reason="candidate_write_refused"
  except ValueError:
    result.kind=ploNoCandidate
    result.reason="induction_refused"

proc proceduralEventLearningModule*(memory:ProceduralMemory,
    describe:ProcedureLearningSpecReader,
    policy=defaultProcedureLearningEventPolicy(),
    onOutcome:ProcedureLearningOutcomeObserver=nil):ControlModule =
  ## Independent assembly from procedural recall and plasticity. Host selects
  ## each learnable task family, its initial state and field disclosure.
  if memory==nil or describe==nil:
    raise newException(ValueError,"Explicit learning memory and task policy required")
  validateEventPolicy(policy)
  operatorModule(cmkProceduralEvents, proc():ModuleInstance =
    var attempts=0
    var active=false
    result.attach=proc(a:Agent) =
      if not policy.enabled: return
      a.attachGoalSettlementObserver(GoalSettlementObserver(id:"procedural_event_learning",
        notify:proc(host:Agent,event:GoalSettlementEvent) =
          if active or attempts>=policy.maxEventsPerInstance: return
          inc attempts
          active=true
          defer: active=false
          var outcome=ProcedureLearningOutcome(kind:ploSkipped,
            goalId:event.goalId,runId:event.runId,reason:"host_not_selected")
          try:
            let spec=describe(host,event)
            if spec.isSome:
              outcome=memory.learnFromSettlement(host,event,spec.get(),policy)
          except CatchableError:
            outcome.kind=ploUnavailable
            outcome.reason="optional_learning_unavailable"
          # Diagnostic is advisory and body-free. A storage/sink failure must
          # not retroactively fail the settled goal or prevent host reporting.
          try:
            discard host.journal.emitEvent(jekPolicyDecision,runId=event.runId,
              attributes= %*{"purpose":"procedural_event_learning",
                "outcome": $outcome.kind,"reason":outcome.reason,
                "positiveCount":outcome.positiveCount})
          except CatchableError: discard
          if onOutcome!=nil: onOutcome(outcome)
      ))
  )
