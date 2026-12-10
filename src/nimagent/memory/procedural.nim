## Optional procedural learning: verified episodes -> short candidate -> held-out
## evaluation -> scoped, revision-checked advisory retrieval. No generated code,
## implicit network call, automatic promotion or duplicate execution engine.
import std/[algorithm, json, options, strutils, tables]
import ../core/[config, runtime, goal, execution]
import ../tools/registry
import ../runtime/journal
import ../storage/backend
import ../utils/[async_compat, digest]
import ../controls/declarations
import ../context/store_contract
import ./editable

export MemoryScope, projectMemoryScope, sessionMemoryScope, missionMemoryScope,
  MemoryWriteResult, MemoryWriteStatus, mwsApplied, mwsStaleRevision,
  mwsAlreadyExists, mwsNotFound, mwsForbiddenScope

const
  ProcedureFindTool* = "procedureFind"
  ProcedureReadTool* = "procedureRead"
  MaxEpisodeSteps = 64
  MaxProcedureSteps = 6
  MaxCatalogue = 1000

type
  ProcedureFact* = tuple[key, value: string]
  ProcedureContext* = object
    family*, environment*: string ## Trusted host state, not model arguments.
    facts*: seq[ProcedureFact]
  ProcedureContextReader* = proc(a:Agent):ProcedureContext {.closure.}
  ProcedureStep* = object
    tool*, contract*: string
  ProcedureEpisode* = object
    # Deliberately opaque to callers; constructed from settled native events.
    id, environment, family: string
    steps: seq[ProcedureStep]
    proofDigest: string
    facts: seq[ProcedureFact]
  ProcedureState* = enum
    psCandidate = "candidate"
    psPromoted = "promoted"
  LearnedProcedure* = object
    id*, revision*, family*, environment*, description*, postcondition*: string
    preconditions*: seq[ProcedureFact]
    steps*: seq[ProcedureStep]
    sourceEpisodes*: seq[string]
    state*: ProcedureState
  ProceduralMemory* = ref object
    memory: EditableMemory
    scope: MemoryScope
  ProcedureValidationCase* = object
    id*: string
    context*: ProcedureContext
    expectApplicable*: bool
  ProcedureTrial* = object
    passed*, verified*: bool
    actions*, tokens*: int ## -1 = unknown; missing metrics cannot prove savings.
    proofRef*: string
  ProcedureEvaluator* = proc(skill:LearnedProcedure, testCase:ProcedureValidationCase,
    withProcedure:bool):ProcedureTrial {.closure.}
  ProcedureHit* = object
    id*, revision*, description*: string
    score*: int

proc requireText(value,label:string,maximum=512) =
  if value.strip().len==0 or value.len>maximum or '\0' in value:
    raise newException(ValueError,"Invalid " & label)

proc validateContext(c:ProcedureContext) =
  requireText(c.family,"task family",128)
  requireText(c.environment,"environment revision",256)
  if c.facts.len>32: raise newException(ValueError,"Too many state facts")
  var keys:seq[string]
  for f in c.facts:
    requireText(f.key,"fact key",128)
    requireText(f.value,"fact value",256)
    if f.key in keys: raise newException(ValueError,"Duplicate state fact")
    keys.add(f.key)

proc openProceduralMemory*(dir:string,scope:MemoryScope):ProceduralMemory =
  ## Dedicated namespace/store. Do not mount this directory as general semantic
  ## memory: candidates must not become ordinary context fragments.
  ProceduralMemory(memory:openMemory(dir,@[scope]),scope:scope)

proc toolContract(a:Agent,name:string):string =
  if a==nil or a.tools==nil or not a.tools.hasTool(name): return ""
  let t=a.tools.getTool(name)
  if t.owner=="procedural_learning" or t.permissionsInferred or
      t.effectClass()==teOpaque: return ""
  # A schema fingerprint cannot attest native implementation equivalence.
  # The host's environment revision is also required and checked on recall.
  sha256Hex($( %*{"name":t.name,"owner":t.owner,"schema":t.schema,
    "permissions": $t.permissions,"effect": $t.effectClass(),
    "effectContract":t.effectContractId,"security": $a.getToolSecurity(name)}))

proc captureProcedureEpisode*(a:Agent,goalId,runId:string,
    context:ProcedureContext):ProcedureEpisode =
  ## Only a host-verified conversational goal's last run. No raw arguments,
  ## output, prompt, credentials, paths, or arbitrary model reflections copied.
  a.requireModuleIdle()
  validateContext(context)
  let got=a.getGoal(goalId)
  if got.isNone: raise newException(ValueError,"Unknown goal")
  let g=got.get()
  if g.phase!=gpVerified or g.journalRefs.len==0 or g.journalRefs[^1]!=runId:
    raise newException(ValueError,"Episode requires the final independently verified goal run")
  var proof:seq[string]
  var stale:seq[string]
  for obs in g.observations:
    if obs.kind=="run_result": proof.setLen(0)
    elif obs.kind=="verification": proof= @(obs.proofRefs)
    elif obs.kind=="stale_proof": stale.add(obs.proofRefs)
  if proof.len==0: raise newException(ValueError,"Missing verification evidence")
  for refId in proof:
    if refId.strip().len==0 or refId in stale:
      raise newException(ValueError,"Unusable verification evidence")
  var started,completed=false
  var pending=""
  var actionCount=0
  for ev in a.journal.events:
    if ev.runId!=runId or ev.sessionId!=a.session.sessionId: continue
    case ev.kind
    of jekRunStarted:
      if started or ev.attributes==nil or ev.attributes{"mode"}.getStr()!="emReAct":
        raise newException(ValueError,"Only an intact ordinary ReAct episode is supported")
      started=true
    of jekToolStarted:
      if not started or completed or pending.len>0 or ev.actionId.len==0 or
          not a.journal.actions.hasKey(ev.actionId):
        raise newException(ValueError,"Episode is incomplete or contains overlapping actions")
      let rec=a.journal.actions[ev.actionId]
      let contract=toolContract(a,rec.toolName)
      if rec.state!=asCompleted or contract.len==0 or rec.effectSkipped or
          (rec.effectClass!="teReadOnly" and
            (rec.effectClass!="teVerified" or not rec.effectConfirmed or rec.effectOutcome!="epsPresent")):
        raise newException(ValueError,"Episode contains an unverified, opaque or unsupported action")
      inc actionCount
      if actionCount>MaxEpisodeSteps: raise newException(ValueError,"Episode too large")
      result.steps.add(ProcedureStep(tool:rec.toolName,contract:contract))
      pending=ev.actionId
    of jekToolCompleted:
      if pending!=ev.actionId:
        raise newException(ValueError,"Episode contains a composition or non-native completion")
      pending=""
    of jekToolDenied,jekToolFailed,jekRunFailed,jekTaskSuspended:
      raise newException(ValueError,"Episode has a refused, failed or suspended action")
    of jekRunCompleted:
      if pending.len>0 or completed: raise newException(ValueError,"Incomplete episode")
      completed=true
    else: discard
  if not started or not completed or result.steps.len<2:
    raise newException(ValueError,"Need a completed trajectory with at least two native actions")
  result.id=sha256Hex(a.session.sessionId & "\n" & runId)
  result.family=context.family
  result.environment=context.environment
  result.proofDigest=sha256Hex($(%proof))
  result.facts= @(context.facts)
  result.facts.sort(proc(x,y:ProcedureFact):int = cmp(x.key,y.key))


proc episodeBody(ep:ProcedureEpisode):string =
  var trace=newJArray()
  for step in ep.steps: trace.add(%*{"tool":step.tool,"contract":step.contract})
  var facts=newJArray()
  for fact in ep.facts: facts.add(%*{"key":fact.key,"value":fact.value})
  $(%*{"schema":"nimagent.procedure_episode/1","id":ep.id,"family":ep.family,
    "environment":ep.environment,"proofDigest":ep.proofDigest,"facts":facts,"steps":trace})

proc episodeUri(m:ProceduralMemory,episodeRef:string):string =
  if episodeRef.len!=64 or not episodeRef.allCharsInSet(HexDigits):
    raise newException(ValueError,"Invalid episode reference")
  "memory://" & memoryScopeName(m.scope) & "/source/episode-" & episodeRef

proc persistEpisode(m:ProceduralMemory,ep:ProcedureEpisode):EvidenceDependency =
  if ep.id.len==0 or ep.proofDigest.len==0 or ep.steps.len notin 2..MaxEpisodeSteps:
    raise newException(ValueError,"Missing captured episode")
  let body=episodeBody(ep)
  let digest=sha256Hex(body)
  if episodeUri(m,digest) in m.memory.unavailableMemorySources(m.scope):
    raise newException(ValueError,"Revoked episode cannot be reimported")
  memoryDependency(m.memory.observeMemorySource(m.scope,"episode-" & digest,body))

proc recordProcedureEpisode*(m:ProceduralMemory,ep:ProcedureEpisode):string =
  ## Host-only content-addressed receipt, durable before a second episode exists.
  discard persistEpisode(m,ep)
  sha256Hex(episodeBody(ep))

proc loadProcedureEpisode*(m:ProceduralMemory,episodeRef:string):ProcedureEpisode =
  let uri=episodeUri(m,episodeRef)
  let store=m.memory.memorySourceContextStore(m.scope)
  let rd=store.getFragment("memory-source:" & sha256Hex(uri),
    allowedScopes= @[memoryScopeName(m.scope)])
  if rd.status!=frsOk or rd.meta.sourceUri!=uri or sha256Hex(rd.content)!=episodeRef:
    raise newException(ValueError,"Episode missing, revoked or changed")
  let n=parseJson(rd.content)
  if n{"schema"}.getStr()!="nimagent.procedure_episode/1":
    raise newException(ValueError,"Unknown episode format")
  result.id=n["id"].getStr()
  result.family=n["family"].getStr()
  result.environment=n["environment"].getStr()
  result.proofDigest=n["proofDigest"].getStr()
  for step in n["steps"]:
    result.steps.add(ProcedureStep(tool:step["tool"].getStr(),contract:step["contract"].getStr()))
  for fact in n["facts"]:
    result.facts.add((fact["key"].getStr(),fact["value"].getStr()))
  validateContext(ProcedureContext(family:result.family,environment:result.environment,facts:result.facts))
  if result.id.len==0 or result.proofDigest.len==0 or result.steps.len notin 2..MaxEpisodeSteps:
    raise newException(ValueError,"Invalid captured episode")

proc revokeProcedureEpisode*(m:ProceduralMemory,episodeRef,reason:string) =
  ## Existing evidence invalidation propagates to all dependent procedures.
  m.memory.markMemorySourcesUnavailable(m.scope,@[episodeUri(m,episodeRef)],reason)

proc commonSubroutine(a,b:seq[ProcedureStep]):seq[ProcedureStep] =
  ## Bounded longest common contiguous subsequence, deterministic tie break.
  ## This is structural induction, not semantic program synthesis. Arguments
  ## are intentionally abstracted; the caller must bind them in the new state.
  for i in 0..<a.len:
    for j in 0..<b.len:
      var n=0
      while n<MaxProcedureSteps and i+n<a.len and j+n<b.len and a[i+n]==b[j+n]:
        inc n
      if n>result.len: result=a[i..<i+n]

proc encoded(p:LearnedProcedure):JsonNode =
  var facts=newJArray()
  for f in p.preconditions: facts.add(%*{"key":f.key,"value":f.value})
  var steps=newJArray()
  for s in p.steps: steps.add(%*{"tool":s.tool,"contract":s.contract})
  %*{"schema":"nimagent.procedure/1","id":p.id,"family":p.family,
    "environment":p.environment,"description":p.description,"postcondition":p.postcondition,
    "preconditions":facts,"steps":steps,"episodes":p.sourceEpisodes,"state": $p.state}

proc decoded(card:MemoryCard):LearnedProcedure =
  let n=parseJson(card.text)
  if n{"schema"}.getStr()!="nimagent.procedure/1" or n{"id"}.getStr()!=card.id:
    raise newException(ValueError,"Invalid procedural record")
  result=LearnedProcedure(id:card.id,revision:card.revision,family:n["family"].getStr(),
    environment:n["environment"].getStr(),description:n["description"].getStr(),
    postcondition:n["postcondition"].getStr(),state:parseEnum[ProcedureState](n["state"].getStr()))
  for f in n["preconditions"]: result.preconditions.add((f["key"].getStr(),f["value"].getStr()))
  for s in n["steps"]: result.steps.add(ProcedureStep(tool:s["tool"].getStr(),contract:s["contract"].getStr()))
  for id in n["episodes"]: result.sourceEpisodes.add(id.getStr())
  validateContext(ProcedureContext(family:result.family,environment:result.environment,facts:result.preconditions))
  requireText(result.description,"description",1024)
  requireText(result.postcondition,"postcondition",1024)
  if result.steps.len notin 2..MaxProcedureSteps or result.sourceEpisodes.len!=2 or
      result.sourceEpisodes[0]==result.sourceEpisodes[1]:
    raise newException(ValueError,"Malformed procedural record")

proc inspectProcedure*(m:ProceduralMemory,id:string):Option[LearnedProcedure] =
  let card=m.memory.readMemory(m.scope,id)
  if card.isNone or card.get().state!=mcsCurrent: return none(LearnedProcedure)
  some(decoded(card.get()))

proc induceProcedure*(m:ProceduralMemory,first,second:ProcedureEpisode,
    description,postcondition:string,preconditions:seq[ProcedureFact]= @[]):MemoryWriteResult =
  requireText(description,"description",1024)
  requireText(postcondition,"postcondition",1024)
  if first.id.len==0 or second.id.len==0 or first.id==second.id or
      first.family!=second.family or first.environment!=second.environment:
    raise newException(ValueError,"Need two distinct verified episodes in the same family/environment")
  validateContext(ProcedureContext(family:first.family,environment:first.environment,facts:preconditions))
  for fact in preconditions:
    if fact notin first.facts or fact notin second.facts:
      raise newException(ValueError,"Precondition was not observed in both source episodes")
  let steps=commonSubroutine(first.steps,second.steps)
  if steps.len<2: raise newException(ValueError,"No shared sub-procedure")
  var p=LearnedProcedure(family:first.family,environment:first.environment,
    description:description,postcondition:postcondition,preconditions:preconditions,
    steps:steps,sourceEpisodes: @[first.id,second.id],state:psCandidate)
  p.sourceEpisodes.sort()
  p.preconditions.sort(proc(x,y:ProcedureFact):int = cmp(x.key,y.key))
  # Stable semantic identity ignores episode ordering and lifecycle status.
  let identity=encoded(p)
  identity.delete("episodes")
  p.id="proc_" & sha256Hex($identity)
  let existing=m.memory.readMemory(m.scope,p.id)
  if existing.isSome:
    return MemoryWriteResult(status:mwsAlreadyExists,currentRevision:existing.get().revision)
  var deps:seq[EvidenceDependency]
  for ep in [first,second]:
    deps.add(persistEpisode(m,ep))
  m.memory.createMemory(m.scope,p.id,$encoded(p),deps)

proc applicable*(p:LearnedProcedure,a:Agent,c:ProcedureContext):bool =
  validateContext(c)
  if p.family!=c.family or p.environment!=c.environment: return false
  for f in p.preconditions:
    if f notin c.facts: return false
  let schema=a.getEffectiveToolsSchema()
  if schema==nil or schema.kind!=JArray: return false
  for step in p.steps:
    if toolContract(a,step.tool)!=step.contract: return false
    var offered=false
    for item in schema:
      if item{"function","name"}.getStr()==step.tool: offered=true
    if not offered: return false
  true

proc qualifyProcedure*(m:ProceduralMemory,a:Agent,id,expectedRevision:string,
    cases:seq[ProcedureValidationCase],evaluate:ProcedureEvaluator):MemoryWriteResult =
  ## Host-only, explicit offline/held-out campaign. The callback is trusted
  ## to run actual independent oracles, not an LLM's assertion of success.
  a.requireModuleIdle()
  let raw=m.memory.readMemory(m.scope,id)
  if raw.isNone: return MemoryWriteResult(status:mwsNotFound)
  let card=raw.get()
  if card.revision!=expectedRevision:
    return MemoryWriteResult(status:mwsStaleRevision,currentRevision:card.revision)
  let p=decoded(card)
  if card.state!=mcsCurrent or p.state!=psCandidate or evaluate==nil or cases.len notin 3..16:
    raise newException(ValueError,"Qualification requires a current candidate and bounded evaluator")
  var positives,negatives=0
  var seen:seq[string]
  # Check all applicability controls before invoking any evaluator.
  for c in cases:
    requireText(c.id,"held-out case identity",128)
    if c.id in seen or c.id in p.sourceEpisodes:
      raise newException(ValueError,"Duplicate or training case")
    seen.add(c.id)
    if applicable(p,a,c.context)!=c.expectApplicable:
      raise newException(ValueError,"Applicability counter-example")
    if c.expectApplicable: inc positives
    else: inc negatives
  if positives<2 or negatives<1:
    raise newException(ValueError,"Need at least two positive and one negative held-out cases")
  var receipts=newJArray()
  var gain=false
  var proofRefs:seq[string]
  for c in cases:
    if not c.expectApplicable: continue
    let baseline=evaluate(p,c,false)
    let learned=evaluate(p,c,true)
    if not baseline.verified or not learned.verified or not learned.passed or
        baseline.proofRef.strip().len==0 or learned.proofRef.strip().len==0 or
        baseline.proofRef==learned.proofRef or
        min(baseline.actions,baseline.tokens) < -1 or min(learned.actions,learned.tokens) < -1:
      raise newException(ValueError,"Independent held-out verification failed")
    if baseline.proofRef in proofRefs or learned.proofRef in proofRefs:
      raise newException(ValueError,"Reused held-out verification receipt")
    proofRefs.add(baseline.proofRef)
    proofRefs.add(learned.proofRef)
    if not applicable(p,a,c.context):
      raise newException(ValueError,"Environment changed during evaluation")
    if (baseline.actions>=0 and learned.actions>=0 and learned.actions>baseline.actions) or
        (baseline.tokens>=0 and learned.tokens>=0 and learned.tokens>baseline.tokens):
      raise newException(ValueError,"Measured regression against baseline")
    gain=gain or not baseline.passed or
      (baseline.actions>=0 and learned.actions>=0 and learned.actions<baseline.actions) or
      (baseline.tokens>=0 and learned.tokens>=0 and learned.tokens<baseline.tokens)
    receipts.add(%*{"case":c.id,"baselinePassed":baseline.passed,
      "baselineActions":baseline.actions,"learnedActions":learned.actions,
      "baselineTokens":baseline.tokens,"learnedTokens":learned.tokens,
      "baselineProof":sha256Hex(baseline.proofRef),"learnedProof":sha256Hex(learned.proofRef)})
  if not gain: raise newException(ValueError,"No measured benefit against baseline")
  let report = $( %*{"procedure":id,"revision":expectedRevision,"receipts":receipts,"negativeCases":negatives})
  let evidence=m.memory.observeMemorySource(m.scope,"validation-" & sha256Hex(report),report)
  var promoted=p
  promoted.state=psPromoted
  m.memory.updateMemory(m.scope,id,expectedRevision,$encoded(promoted),
    card.provenance & @[memoryDependency(evidence)])

proc withdrawProcedure*(m:ProceduralMemory,id,expectedRevision,reason:string):MemoryWriteResult =
  m.memory.withdrawMemory(m.scope,id,expectedRevision,reason)

proc words(s:string):seq[string] =
  for word in s.toLowerAscii().split({' ','\t','\n','.',',',':',';','/','-','_','?','!'}):
    if word.len>=3 and word notin result: result.add(word)

proc findProcedures*(m:ProceduralMemory,a:Agent,c:ProcedureContext,
    query:string,limit=3):seq[ProcedureHit] =
  validateContext(c)
  requireText(query,"procedure query",1024)
  if limit notin 1..8: raise newException(ValueError,"Invalid result limit")
  let terms=words(query)
  if terms.len==0: return
  let cards=m.memory.searchMemory("",MaxCatalogue)
  # Do not silently claim complete coverage of a larger library.
  if cards.len==MaxCatalogue: raise newException(ValueError,"Procedural catalogue requires partitioning")
  for card in cards:
    let p=decoded(card)
    if p.state!=psPromoted or not applicable(p,a,c): continue
    let vocabulary=words(p.family & " " & p.description)
    var score=0
    for term in terms:
      if term in vocabulary: inc score
    if score>0: result.add(ProcedureHit(id:p.id,revision:p.revision,description:p.description,score:score))
  result.sort(proc(x,y:ProcedureHit):int =
    let rank=cmp(y.score,x.score)
    if rank!=0: rank else: cmp(x.id,y.id))
  if result.len>limit: result.setLen(limit)

proc readApplicableProcedure*(m:ProceduralMemory,a:Agent,c:ProcedureContext,
    id,revision:string):Option[LearnedProcedure] =
  let p=m.inspectProcedure(id)
  if p.isSome and p.get().revision==revision and p.get().state==psPromoted and
      applicable(p.get(),a,c): return p
  none(LearnedProcedure)

proc proceduralLearningModule*(memory:ProceduralMemory,
    currentContext:ProcedureContextReader):ControlModule =
  ## No default path or state: the host must grant these explicitly.
  ## Recall is progressive and read-only; induction/promotion are host APIs.
  if memory==nil or currentContext==nil:
    raise newException(ValueError,"Explicit procedural memory and state reader required")
  operatorModule(proc():ModuleInstance =
    result.attach=proc(a:Agent) =
      if a.tools.hasTool(ProcedureFindTool) or a.tools.hasTool(ProcedureReadTool):
        raise newException(ValueError,"Duplicate procedural learning module")
      a.tools=a.tools.forkToolRegistry()
      a.tools.register(Tool(name:ProcedureFindTool,owner:"procedural_learning",
        description:"Find up to three promoted short procedures relevant to this subtask and current host state. Returns metadata only; abstain if none match.",
        schema: %*{"type":"object","required":["query"],"additionalProperties":false,
          "properties":{"query":{"type":"string","minLength":1,"maxLength":1024}}},
        securityLevel:secStandard,permissions:{tpReadOnly,tpNoNetwork},
        action:proc(args:JsonNode):Future[string] {.async.} =
          let hits=memory.findProcedures(a,currentContext(a),args["query"].getStr())
          var rows=newJArray()
          for h in hits: rows.add(%*{"id":h.id,"revision":h.revision,"description":h.description})
          return $(%*{"status":"advisory","matches":rows})))
      a.tools.register(Tool(name:ProcedureReadTool,owner:"procedural_learning",
        description:"Read a selected promoted procedure by exact ID and revision. Rechecks applicability. Advisory steps only; bind fresh arguments and verify the postcondition through ordinary tools.",
        schema: %*{"type":"object","required":["id","revision"],"additionalProperties":false,
          "properties":{"id":{"type":"string","maxLength":128},"revision":{"type":"string","maxLength":128}}},
        securityLevel:secStandard,permissions:{tpReadOnly,tpNoNetwork},
        action:proc(args:JsonNode):Future[string] {.async.} =
          let got=memory.readApplicableProcedure(a,currentContext(a),
            args["id"].getStr(),args["revision"].getStr())
          if got.isNone: return $(%*{"status":"not_applicable_or_stale"})
          let p=got.get()
          var steps=newJArray()
          for step in p.steps: steps.add(%step.tool)
          return $(%*{"status":"advisory","description":p.description,
            "steps":steps,"postcondition":p.postcondition,"independentVerification":false})))
  )
