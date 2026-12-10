## Version-specific procedural feedback and controlled curation.
## Included by procedural.nim; uses existing evidence store and journal.
type
  ProcedureUtilityPolicy* = object
    enabled*: bool = true
    minUses*: int = 3
    failurePercent*: int = 50
    minPaired*: int = 2
    regressionPercent*: int = 50
    maxFeedback*: int = 4096
    plasticity*: Option[PlasticityPolicy] ## None keeps the original unweighted policy.
  ProcedureUtility* = object
    consultations*, uses*, successes*, failures*: int
    paired*, gains*, regressions*: int
    actionSamples*, tokenSamples*: int
    totalActions*, totalTokens*: int64
    plasticity*: Option[PlasticityAssessment]
  ProcedureRevisionRef* = tuple[id,revision:string]

proc defaultProcedureUtilityPolicy*():ProcedureUtilityPolicy =
  ProcedureUtilityPolicy()

proc validateUtilityPolicy(p:ProcedureUtilityPolicy) =
  if p.minUses notin 1..10000 or p.minPaired notin 1..10000 or
      p.failurePercent notin 1..100 or p.regressionPercent notin 1..100 or
      p.maxFeedback notin 1..8192:
    raise newException(ValueError,"Invalid procedure utility policy")
  if p.plasticity.isSome: validatePlasticityPolicy(p.plasticity.get())

proc utilityKey(id,revision:string):string =
  sha256Hex($( %[id,revision]))

proc feedbackPrefix(id,revision:string):string =
  "procedure-use-" & utilityKey(id,revision) & "-"

proc feedbackName(id,revision,episodeId:string):string =
  feedbackPrefix(id,revision) & episodeId

proc smoothedUtility*(u:ProcedureUtility):int =
  ## Beta(1,1) posterior mean scaled to 1000, not a calibrated prediction.
  if u.plasticity.isSome: return int(u.plasticity.get().fast.confidence*1000)
  (u.successes+1)*1000 div (u.uses+2)

proc needsReview*(u:ProcedureUtility,p=defaultProcedureUtilityPolicy()):bool =
  let pairedReview=u.paired>=p.minPaired and u.regressions*100>=p.regressionPercent*u.paired
  if u.plasticity.isSome:
    return pairedReview or u.plasticity.get().signal==plsReview
  (u.uses>=p.minUses and u.failures*100>=p.failurePercent*u.uses) or pairedReview

proc loadUtility(m:ProceduralMemory,policy:ProcedureUtilityPolicy,
    id="",revision=""):Table[string,ProcedureUtility] =
  validateUtilityPolicy(policy)
  let prefix=if id.len==0: "procedure-use-" else: feedbackPrefix(id,revision)
  let rows=m.memory.readMemorySourcesByPrefix(m.scope,prefix,policy.maxFeedback)
  var seenBaselines:Table[string,seq[string]]
  var observations:Table[string,seq[PlasticityObservation]]
  let evaluatedAt=nowUnixMs()
  # Sorting ensures deterministic handling of duplicate baseline references.
  var ordered=rows
  ordered.sort(proc(x,y:tuple[meta:EvidenceFragmentMeta,content:string]):int =
    cmp(x.meta.sourceUri,y.meta.sourceUri))
  for row in ordered:
    let n=parseStrictObject(row.content)
    if n{"schema"}.getStr()!="nimagent.procedure_use/1":
      raise newException(ValueError,"Unknown procedure feedback format")
    let pid=n["id"].getStr()
    let rev=n["revision"].getStr()
    let episode=n["episode"].getStr()
    if row.meta.sourceUri!="memory://" & memoryScopeName(m.scope) & "/source/" &
        feedbackName(pid,rev,episode):
      raise newException(ValueError,"Procedure feedback identity mismatch")
    let key=utilityKey(pid,rev)
    var u=result.getOrDefault(key)
    inc u.consultations
    if n["used"].getBool():
      inc u.uses
      if policy.plasticity.isSome:
        observations.mgetOrPut(key,@[]).add(PlasticityObservation(id:episode,
          atMs:row.meta.createdAtMs,passed:n["passed"].getBool()))
      if n["passed"].getBool(): inc u.successes
      else: inc u.failures
      let actions=n["actions"].getBiggestInt()
      let tokens=n["tokens"].getBiggestInt()
      if actions>=0:
        inc u.actionSamples
        u.totalActions+=actions
      if tokens>=0:
        inc u.tokenSamples
        u.totalTokens+=tokens
      let baseline=n["baseline"]
      if baseline.kind==JObject:
        let refId=baseline["proofDigest"].getStr()
        var refs=seenBaselines.getOrDefault(key)
        if refId notin refs:
          refs.add(refId)
          seenBaselines[key]=refs
          inc u.paired
          let baselineActions=baseline["actions"].getBiggestInt()
          let baselineTokens=baseline["tokens"].getBiggestInt()
          let passed=n["passed"].getBool()
          let baselinePassed=baseline["passed"].getBool()
          # Business outcome dominates cost. Costs compare only two successes.
          let regression=(not passed and baselinePassed) or
            (passed and baselinePassed and
              ((actions>=0 and baselineActions>=0 and actions>baselineActions) or
               (tokens>=0 and baselineTokens>=0 and tokens>baselineTokens)))
          let gain=(passed and not baselinePassed) or
            (passed and baselinePassed and
              ((actions>=0 and baselineActions>=0 and actions<baselineActions) or
               (tokens>=0 and baselineTokens>=0 and tokens<baselineTokens)))
          if regression: inc u.regressions
          elif gain: inc u.gains
    result[key]=u
  if policy.plasticity.isSome:
    for key,u in result.mpairs:
      u.plasticity=some(assessPlasticity(observations.getOrDefault(key),evaluatedAt,
        policy.plasticity.get()))

proc procedureUtility*(m:ProceduralMemory,id,revision:string,
    policy=defaultProcedureUtilityPolicy()):ProcedureUtility =
  requireText(id,"procedure id",128)
  requireText(revision,"procedure revision",128)
  result=loadUtility(m,policy,id,revision).getOrDefault(utilityKey(id,revision))
  if policy.plasticity.isSome and result.plasticity.isNone:
    result.plasticity=some(assessPlasticity([],nowUnixMs(),policy.plasticity.get()))

proc goalFeedbackVerdict(a:Agent,goalId,runId:string):tuple[passed:bool,proof:seq[string]] =
  let got=a.getGoal(goalId)
  if got.isNone: raise newException(ValueError,"Unknown feedback goal")
  let g=got.get()
  if g.journalRefs.len==0 or g.journalRefs[^1]!=runId:
    raise newException(ValueError,"Feedback requires the latest goal run")
  result.passed=g.phase==gpVerified
  if not result.passed and not (
      (g.phase==gpActive and g.transitionReason=="verification_requires_revision") or
      (g.phase==gpSuspended and g.transitionReason=="max_strategy_revisions")):
    raise newException(ValueError,"No independent settled business verdict")
  var stale:seq[string]
  for obs in g.observations:
    if obs.kind=="run_result": result.proof.setLen(0)
    elif (result.passed and obs.kind=="verification") or
        (not result.passed and obs.kind=="verification_failed"):
      result.proof= @(obs.proofRefs)
    elif obs.kind=="stale_proof": stale.add(obs.proofRefs)
  if result.proof.len==0: raise newException(ValueError,"Missing outcome proof")
  for refId in result.proof:
    if refId.strip().len==0 or refId in stale:
      raise newException(ValueError,"Stale outcome proof")

proc recordProcedureFeedback*(m:ProceduralMemory,a:Agent,goalId,runId,readActionId:string,
    used:bool,baseline:Option[ProcedureTrial]=none(ProcedureTrial)):string =
  ## Explicit trusted host attestation of actual use. A matching native
  ## sequence is necessary but does not prove that the advice caused success.
  ## One immutable observation per run and exact promoted procedure revision.
  a.requireModuleIdle()
  let verdict=goalFeedbackVerdict(a,goalId,runId)
  if not a.journal.actions.hasKey(readActionId):
    raise newException(ValueError,"Unknown consultation action")
  let rec=a.journal.actions[readActionId]
  if rec.runId!=runId or rec.sessionId!=a.session.sessionId or
      rec.toolName!=ProcedureReadTool or rec.state!=asCompleted or
      rec.effectClass!="teReadOnly":
    raise newException(ValueError,"Not a settled procedural consultation")
  let reply=exactNativeOutput(a,rec)
  if reply==nil or reply{"status"}.getStr()!="advisory" or
      reply{"scope"}.getStr()!=memoryScopeName(m.scope):
    raise newException(ValueError,"Missing exact procedural consultation receipt")
  let id=reply{"id"}.getStr()
  let revision=reply{"revision"}.getStr()
  requireText(id,"consulted procedure id",128)
  requireText(revision,"consulted procedure revision",128)
  # Historical versions remain inspectable, but revoked/withdrawn procedures
  # cannot receive new positive utility evidence through this API.
  let current=m.inspectProcedure(id)
  if current.isNone or current.get().revision!=revision or current.get().state!=psPromoted:
    raise newException(ValueError,"Consulted procedure is no longer current")
  let p=current.get()
  var started,ended,consulted,matched=false
  var pending=""
  var position,actions,inferences=0
  var tokens=0'i64
  var completeUsage=true
  for ev in a.journal.events:
    if ev.runId!=runId or ev.sessionId!=a.session.sessionId: continue
    case ev.kind
    of jekRunStarted:
      if started or ev.attributes==nil or ev.attributes{"mode"}.getStr()!="emReAct":
        raise newException(ValueError,"Feedback requires an ordinary ReAct run")
      started=true
    of jekInferenceStarted:
      inc inferences
    of jekInferenceCompleted:
      if not ev.usage.hasCounter(ucTotal) or ev.usage.totalTokens<0:
        completeUsage=false
      else: tokens+=ev.usage.totalTokens.int64
    of jekInferenceFailed: completeUsage=false
    of jekToolStarted:
      inc actions
      if consulted:
        # Overlapping or composed actions cannot attest a contiguous routine.
        if pending.len>0: position=0
        pending=ev.actionId
    of jekToolCompleted:
      if ev.actionId==readActionId:
        if consulted: raise newException(ValueError,"Duplicate consultation completion")
        consulted=true
        position=0
        pending=""
      elif consulted and not matched:
        if pending!=ev.actionId or not a.journal.actions.hasKey(ev.actionId):
          position=0
          pending=""
          continue
        pending=""
        let step=a.journal.actions[ev.actionId]
        if step.state!=asCompleted or step.effectSkipped or
            (step.effectClass!="teReadOnly" and
              (step.effectClass!="teVerified" or not step.effectConfirmed or step.effectOutcome!="epsPresent")):
          position=0
          continue
        let actual=ProcedureStep(tool:step.toolName,contract:toolContract(a,step.toolName))
        if actual==p.steps[position]: inc position
        else: position=if actual==p.steps[0]: 1 else: 0
        if position==p.steps.len: matched=true
    of jekToolDenied,jekToolFailed:
      if not matched: position=0
      pending=""
    of jekRunCompleted:
      if ended: raise newException(ValueError,"Duplicate terminal event")
      ended=true
    of jekRunFailed,jekTaskSuspended:
      raise newException(ValueError,"Run not settled successfully at protocol level")
    else: discard
  if not started or not ended or not consulted or (used and not matched):
    raise newException(ValueError,"Missing observed procedure-use witness")
  if not used and baseline.isSome:
    raise newException(ValueError,"Baseline comparison requires an attested use")
  if not completeUsage or inferences==0: tokens = -1
  var comparison=newJNull()
  if baseline.isSome:
    let b=baseline.get()
    if not b.verified or b.proofRef.strip().len==0 or b.proofRef in verdict.proof or
        b.actions < -1 or b.tokens < -1:
      raise newException(ValueError,"Baseline needs distinct independent evidence")
    comparison= %*{"passed":b.passed,"actions":b.actions,"tokens":b.tokens,
      "proofDigest":sha256Hex(b.proofRef)}
  let episode=sha256Hex(a.session.sessionId & "\n" & runId)
  let name=feedbackName(id,revision,episode)
  let body= $(%*{"schema":"nimagent.procedure_use/1","id":id,"revision":revision,
    "episode":episode,"consultation":sha256Hex(readActionId),
    "used":used,"matched":matched,"passed":verdict.passed,
    "proofDigest":sha256Hex($(%verdict.proof)),
    "actions":actions,"tokens":tokens,"baseline":comparison})
  discard m.memory.observeMemorySource(m.scope,name,body,immutable=true)
  name

proc revokeProcedureFeedback*(m:ProceduralMemory,feedbackRef,reason:string) =
  if not feedbackRef.startsWith("procedure-use-") or feedbackRef.len!=14+64+1+64:
    raise newException(ValueError,"Invalid feedback reference")
  let prefix="memory://" & memoryScopeName(m.scope) & "/source/"
  m.memory.markMemorySourcesUnavailable(m.scope,@[prefix & feedbackRef],reason)

proc withdrawUnderperformingProcedure*(m:ProceduralMemory,id,expectedRevision,reason:string,
    policy=defaultProcedureUtilityPolicy()):MemoryWriteResult =
  ## Explicit host action. Suppression at recall does not delete or mutate a skill.
  let raw=m.memory.readMemory(m.scope,id)
  if raw.isNone: return MemoryWriteResult(status:mwsNotFound)
  let card=raw.get()
  if card.revision!=expectedRevision:
    return MemoryWriteResult(status:mwsStaleRevision,currentRevision:card.revision)
  if card.state!=mcsCurrent or decoded(card).state!=psPromoted or
      not needsReview(m.procedureUtility(id,expectedRevision,policy),policy):
    raise newException(ValueError,"No current underperformance signal")
  m.withdrawProcedure(id,expectedRevision,reason)

proc reviseProcedure*(m:ProceduralMemory,id,expectedRevision,reason:string,
    episodes:openArray[ProcedureEpisode],description,postcondition:string,
    preconditions:seq[ProcedureFact]= @[],inferSharedFacts=false,
    contrasts:seq[ProcedureEpisode]= @[],cautions:seq[string]= @[]):MemoryWriteResult =
  ## CAS replacement under the stable library identity. All previous
  ## qualification is historical; the new body must qualify independently.
  requireText(reason,"revision reason",1024)
  let raw=m.memory.readMemory(m.scope,id)
  if raw.isNone: return MemoryWriteResult(status:mwsNotFound)
  let card=raw.get()
  if card.revision!=expectedRevision:
    return MemoryWriteResult(status:mwsStaleRevision,currentRevision:card.revision)
  if card.state!=mcsCurrent:
    raise newException(ValueError,"Withdrawn or invalidated procedures require fresh induction")
  let old=decoded(card)
  var p=buildCandidate(episodes,description,postcondition,preconditions,
    inferSharedFacts,contrasts,cautions)
  if p.family!=old.family or p.environment!=old.environment:
    raise newException(ValueError,"Revision cannot change family or environment")
  p.id=id
  var deps:seq[EvidenceDependency]
  for ep in episodes: deps.add(persistEpisode(m,ep))
  for ep in contrasts: deps.add(persistEpisode(m,ep))
  let lineage= $(%*{"schema":"nimagent.procedure_revision/1","id":id,
    "previousRevision":expectedRevision,"reason":reason})
  deps.add(memoryDependency(m.memory.observeMemorySource(m.scope,
    "procedure-revision-" & sha256Hex(lineage),lineage,immutable=true)))
  m.memory.updateMemory(m.scope,id,expectedRevision,$encoded(p),deps)

proc proposeProcedureConsolidation*(m:ProceduralMemory,parents:openArray[ProcedureRevisionRef],
    episodes:openArray[ProcedureEpisode],description,postcondition:string,
    preconditions:seq[ProcedureFact]= @[],inferSharedFacts=false,
    contrasts:seq[ProcedureEpisode]= @[],cautions:seq[string]= @[]):MemoryWriteResult =
  ## Explicit conservative merge proposal, never a union of arbitrary bodies.
  ## Reinduce a common routine over all original source episodes; parents stay
  ## active until host qualifies the candidate and explicitly retires them.
  if parents.len notin 2..4: raise newException(ValueError,"Need two to four parent procedures")
  let p=buildCandidate(episodes,description,postcondition,preconditions,
    inferSharedFacts,contrasts,cautions)
  var ids:seq[string]
  var refs=newJArray()
  for parent in parents:
    if parent.id in ids: raise newException(ValueError,"Duplicate consolidation parent")
    ids.add(parent.id)
    let got=m.inspectProcedure(parent.id)
    if got.isNone or got.get().revision!=parent.revision:
      raise newException(ValueError,"Stale consolidation parent")
    let prior=got.get()
    if prior.family!=p.family or prior.environment!=p.environment:
      raise newException(ValueError,"Incompatible consolidation parent")
    for ep in prior.sourceEpisodes:
      if ep notin p.sourceEpisodes: raise newException(ValueError,"Missing parent training episode")
    for ep in prior.contrastEpisodes:
      if ep notin p.contrastEpisodes: raise newException(ValueError,"Missing parent contrast episode")
    refs.add(%*{"id":parent.id,"revision":parent.revision})
  let receipt= %*{"schema":"nimagent.procedure_consolidation/1","parents":refs,
    "independentVerification":false}
  m.saveCandidate(p,episodes,contrasts,receipt)
