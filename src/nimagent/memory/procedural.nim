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
  MaxLearningEpisodes = 8
  MaxObservedFields = 16
  MaxCatalogue = 1000

type
  ProcedureFact* = tuple[key, value: string]
  ProcedureContext* = object
    family*, environment*: string ## Trusted host state, not model arguments.
    facts*: seq[ProcedureFact]
  ProcedureContextReader* = proc(a:Agent):ProcedureContext {.closure.}
  ProcedureStep* = object
    tool*, contract*: string
  ArgumentField* = tuple[tool, key: string] ## Explicit host allowlist.
  ArgumentObservation = object
    key, kind: string
    group: int
  ArgumentBinding* = object
    step*: int ## One-based index into the induced subroutine.
    field*, kind*, parameter*: string
  RecoveredReadFailure* = object
    tool*, contract*: string
    afterSteps*: int
  ProcedureEpisode* = object
    # Deliberately opaque to callers; constructed from settled native events.
    id, environment, family: string
    steps: seq[ProcedureStep]
    proofDigest: string
    facts: seq[ProcedureFact]
    arguments: seq[seq[ArgumentObservation]]
    segments: seq[int]
    failures: seq[RecoveredReadFailure]
  ProcedureState* = enum
    psCandidate = "candidate"
    psPromoted = "promoted"
  LearnedProcedure* = object
    id*, revision*, family*, environment*, description*, postcondition*: string
    preconditions*: seq[ProcedureFact]
    steps*: seq[ProcedureStep]
    sourceEpisodes*: seq[string]
    bindings*: seq[ArgumentBinding]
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
    context:ProcedureContext, argumentFields:seq[ArgumentField] = @[],
    allowRecoveredReadFailures = false):ProcedureEpisode =
  ## Only a host-verified conversational goal's last run. No raw arguments,
  ## output, prompt, credentials, paths, or arbitrary model reflections copied.
  a.requireModuleIdle()
  validateContext(context)
  if argumentFields.len > MaxObservedFields:
    raise newException(ValueError,"Too many argument fields")
  var allowed:seq[ArgumentField]
  for field in argumentFields:
    requireText(field.tool,"argument tool",128)
    requireText(field.key,"argument field",128)
    if field in allowed or a.tools==nil or not a.tools.hasTool(field.tool):
      raise newException(ValueError,"Invalid argument observation allowlist")
    let schema=a.tools.getTool(field.tool).schema
    let props=if schema!=nil and schema.kind==JObject: schema{"properties"} else: nil
    if props==nil or props.kind!=JObject or not props.hasKey(field.key):
      raise newException(ValueError,"Argument field must be in the declared tool schema")
    let declared=props[field.key]{"type"}.getStr()
    if declared notin ["string","integer","number","boolean"]:
      raise newException(ValueError,"Only declared scalar argument fields can be observed")
    allowed.add(field)
  allowed.sort(proc(x,y:ArgumentField):int =
    let order=cmp(x.tool,y.tool)
    if order!=0: order else: cmp(x.key,y.key))
  # Values are transient and never serialized, hashed, or included in prompts.
  var localValues:seq[JsonNode]
  var segment=0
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
      let recovered=allowRecoveredReadFailures and rec.state==asFailed and
        rec.effectClass=="teReadOnly" and a.tools.hasTool(rec.toolName) and
        a.tools.getTool(rec.toolName).effectClass()==teReadOnly
      if (rec.state!=asCompleted and not recovered) or contract.len==0 or rec.effectSkipped or
          (rec.effectClass!="teReadOnly" and
            (rec.effectClass!="teVerified" or not rec.effectConfirmed or rec.effectOutcome!="epsPresent")):
        raise newException(ValueError,"Episode contains an unverified, opaque or unsupported action")
      inc actionCount
      if actionCount>MaxEpisodeSteps: raise newException(ValueError,"Episode too large")
      pending=ev.actionId
      if recovered:
        result.failures.add(RecoveredReadFailure(tool:rec.toolName,contract:contract,
          afterSteps:result.steps.len))
        inc segment
        continue
      result.steps.add(ProcedureStep(tool:rec.toolName,contract:contract))
      result.segments.add(segment)
      var observed:seq[ArgumentObservation]
      # Normalized calls may not retain their actual arguments. Abstain rather
      # than guess from a model request or from effect witnesses.
      if allowed.len>0 and rec.arguments.len in 1..65536:
        let input=parseJson(rec.arguments)
        if input.kind==JObject:
          for field in allowed:
            if field.tool!=rec.toolName or not input.hasKey(field.key): continue
            let value=input[field.key]
            if value.kind notin {JString,JInt,JFloat,JBool} or
                (value.kind==JString and value.getStr().len>4096): continue
            var group=0
            for i, old in localValues:
              if old.kind==value.kind and old==value:
                group=i+1
                break
            if group==0:
              localValues.add(value.copy())
              group=localValues.len
            observed.add(ArgumentObservation(key:field.key,kind: $value.kind,group:group))
      result.arguments.add(observed)
    of jekToolCompleted:
      if pending!=ev.actionId:
        raise newException(ValueError,"Episode contains a composition or non-native completion")
      pending=""
    of jekToolFailed:
      if not allowRecoveredReadFailures or pending!=ev.actionId or
          not a.journal.actions.hasKey(ev.actionId) or
          a.journal.actions[ev.actionId].state!=asFailed or
          a.journal.actions[ev.actionId].effectClass!="teReadOnly" or
          ev.attributes==nil or ev.attributes{"errorKind"}.getStr() notin ["","ekTool"]:
        raise newException(ValueError,"Episode contains an unsupported failure")
      pending=""
    of jekToolDenied,jekRunFailed,jekTaskSuspended:
      raise newException(ValueError,"Episode has a refused or suspended action")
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
  if argumentFields.len==0: result.arguments.setLen(0)
  if result.failures.len==0: result.segments.setLen(0)

proc recoveredReadFailures*(episode:ProcedureEpisode):seq[RecoveredReadFailure] =
  @(episode.failures)

proc episodeBody(ep:ProcedureEpisode):string =
  var trace=newJArray()
  for step in ep.steps: trace.add(%*{"tool":step.tool,"contract":step.contract})
  var facts=newJArray()
  for fact in ep.facts: facts.add(%*{"key":fact.key,"value":fact.value})
  let body= %*{"schema":"nimagent.procedure_episode/1","id":ep.id,"family":ep.family,
    "environment":ep.environment,"proofDigest":ep.proofDigest,"facts":facts,"steps":trace}
  if ep.arguments.len>0 or ep.failures.len>0:
    body["schema"]= %"nimagent.procedure_episode/2"
    var groups=newJArray()
    for observations in ep.arguments:
      var row=newJArray()
      for obs in observations:
        row.add(%*{"key":obs.key,"kind":obs.kind,"group":obs.group})
      groups.add(row)
    body["arguments"]=groups
    body["segments"]= %ep.segments
    var failures=newJArray()
    for fail in ep.failures:
      failures.add(%*{"tool":fail.tool,"contract":fail.contract,"afterSteps":fail.afterSteps})
    body["failures"]=failures
  $body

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
  if n{"schema"}.getStr() notin ["nimagent.procedure_episode/1","nimagent.procedure_episode/2"]:
    raise newException(ValueError,"Unknown episode format")
  result.id=n["id"].getStr()
  result.family=n["family"].getStr()
  result.environment=n["environment"].getStr()
  result.proofDigest=n["proofDigest"].getStr()
  for step in n["steps"]:
    result.steps.add(ProcedureStep(tool:step["tool"].getStr(),contract:step["contract"].getStr()))
  for fact in n["facts"]:
    result.facts.add((fact["key"].getStr(),fact["value"].getStr()))
  if n["schema"].getStr()=="nimagent.procedure_episode/2":
    for row in n["arguments"]:
      var observations:seq[ArgumentObservation]
      for item in row:
        let obs=ArgumentObservation(key:item["key"].getStr(),kind:item["kind"].getStr(),
          group:item["group"].getInt())
        if obs.group notin 1..MaxEpisodeSteps*MaxObservedFields or
            obs.kind notin ["JString","JInt","JFloat","JBool"] or obs.key.len==0:
          raise newException(ValueError,"Invalid argument observation")
        observations.add(obs)
      if observations.len>MaxObservedFields: raise newException(ValueError,"Too many observations")
      result.arguments.add(observations)
    for item in n["segments"]: result.segments.add(item.getInt())
    for item in n["failures"]:
      let fail=RecoveredReadFailure(tool:item["tool"].getStr(),contract:item["contract"].getStr(),
        afterSteps:item["afterSteps"].getInt())
      if fail.afterSteps notin 0..result.steps.len:
        raise newException(ValueError,"Invalid failure position")
      result.failures.add(fail)
    if (result.arguments.len!=0 and result.arguments.len!=result.steps.len) or
        (result.segments.len!=0 and result.segments.len!=result.steps.len) or
        result.failures.len>MaxEpisodeSteps:
      raise newException(ValueError,"Malformed episode observations")
  validateContext(ProcedureContext(family:result.family,environment:result.environment,facts:result.facts))
  if result.id.len==0 or result.proofDigest.len==0 or result.steps.len notin 2..MaxEpisodeSteps:
    raise newException(ValueError,"Invalid captured episode")

proc revokeProcedureEpisode*(m:ProceduralMemory,episodeRef,reason:string) =
  ## Existing evidence invalidation propagates to all dependent procedures.
  m.memory.markMemorySourcesUnavailable(m.scope,@[episodeUri(m,episodeRef)],reason)

proc sameSegment(ep:ProcedureEpisode,start,last:int):bool =
  ep.segments.len==0 or ep.segments[start]==ep.segments[last]

proc commonSubroutine(episodes:seq[ProcedureEpisode]):tuple[steps:seq[ProcedureStep],offsets:seq[int]] =
  ## Maximal bounded contiguous subroutine supported by every episode.
  ## Canonical episode order makes selection independent of caller order.
  let anchor=episodes[0]
  for start in 0..<anchor.steps.len:
    for size in countdown(min(MaxProcedureSteps,anchor.steps.len-start),2):
      if size<=result.steps.len: break
      if not sameSegment(anchor,start,start+size-1): continue
      let candidate=anchor.steps[start..<start+size]
      var offsets= @[start]
      for i in 1..<episodes.len:
        let ep=episodes[i]
        var offset = -1
        for j in 0..ep.steps.len-size:
          if sameSegment(ep,j,j+size-1) and ep.steps[j..<j+size]==candidate:
            # Multiple occurrences make argument alignment ambiguous. Retain
            # structure but do not infer equality from an arbitrary occurrence.
            if offset>=0:
              offset = -2
              break
            offset=j
        if offset == -1: break
        offsets.add(offset)
      if offsets.len==episodes.len:
        # The anchor can be ambiguous as well.
        for j in 0..anchor.steps.len-size:
          if j!=start and sameSegment(anchor,j,j+size-1) and anchor.steps[j..<j+size]==candidate:
            offsets[0] = -2
            break
        result=(candidate,offsets)
        break

proc observedBindings(episodes:seq[ProcedureEpisode],offsets:seq[int],
    length:int):seq[ArgumentBinding] =
  for i, ep in episodes:
    if offsets[i]<0 or ep.arguments.len!=ep.steps.len: return
  var signatures:seq[seq[int]]
  for step in 0..<length:
    for first in episodes[0].arguments[offsets[0]+step]:
      var signature= @[first.group]
      for i in 1..<episodes.len:
        for obs in episodes[i].arguments[offsets[i]+step]:
          if obs.key==first.key and obs.kind==first.kind:
            signature.add(obs.group)
            break
      if signature.len!=episodes.len: continue
      var index=signatures.find(signature)
      if index<0:
        signatures.add(signature)
        index=signatures.high
      result.add(ArgumentBinding(step:step+1,field:first.key,kind:first.kind,
        parameter:"p" & $(index+1)))

proc sharedProcedureFacts*(episodes:openArray[ProcedureEpisode]):seq[ProcedureFact] =
  ## Correlated observations, not causal preconditions. Host may opt in to
  ## using this conservative intersection for a candidate.
  if episodes.len==0: return
  for fact in episodes[0].facts:
    var common=true
    for i in 1..<episodes.len:
      if fact notin episodes[i].facts: common=false
    if common: result.add(fact)

proc bindingJson(p:LearnedProcedure):JsonNode =
  result=newJArray()
  for b in p.bindings:
    result.add(%*{"step":b.step,"field":b.field,"kind":b.kind,"parameter":b.parameter})

proc encoded(p:LearnedProcedure):JsonNode =
  var facts=newJArray()
  for f in p.preconditions: facts.add(%*{"key":f.key,"value":f.value})
  var steps=newJArray()
  for s in p.steps: steps.add(%*{"tool":s.tool,"contract":s.contract})
  result= %*{"schema":"nimagent.procedure/1","id":p.id,"family":p.family,
    "environment":p.environment,"description":p.description,"postcondition":p.postcondition,
    "preconditions":facts,"steps":steps,"episodes":p.sourceEpisodes,"state": $p.state}
  if p.bindings.len>0:
    result["schema"]= %"nimagent.procedure/2"
    result["bindings"]=bindingJson(p)

proc decoded(card:MemoryCard):LearnedProcedure =
  let n=parseJson(card.text)
  if n{"schema"}.getStr() notin ["nimagent.procedure/1","nimagent.procedure/2"] or n{"id"}.getStr()!=card.id:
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
  if result.steps.len notin 2..MaxProcedureSteps or
      result.sourceEpisodes.len notin 2..MaxLearningEpisodes:
    raise newException(ValueError,"Malformed procedural record")
  var seen:seq[string]
  for id in result.sourceEpisodes:
    if id.len==0 or id in seen: raise newException(ValueError,"Duplicate source episode")
    seen.add(id)
  if n["schema"].getStr()=="nimagent.procedure/2":
    var fields:seq[tuple[step:int,key:string]]
    for item in n["bindings"]:
      let b=ArgumentBinding(step:item["step"].getInt(),field:item["field"].getStr(),
        kind:item["kind"].getStr(),parameter:item["parameter"].getStr())
      if b.step notin 1..result.steps.len or b.field.len==0 or b.parameter.len==0 or
          b.kind notin ["JString","JInt","JFloat","JBool"] or (b.step,b.field) in fields:
        raise newException(ValueError,"Invalid procedure binding")
      fields.add((b.step,b.field))
      result.bindings.add(b)
    if result.bindings.len>MaxProcedureSteps*MaxObservedFields:
      raise newException(ValueError,"Too many procedure bindings")

proc inspectProcedure*(m:ProceduralMemory,id:string):Option[LearnedProcedure] =
  let card=m.memory.readMemory(m.scope,id)
  if card.isNone or card.get().state!=mcsCurrent: return none(LearnedProcedure)
  some(decoded(card.get()))

proc induceProcedure*(m:ProceduralMemory,episodes:openArray[ProcedureEpisode],
    description,postcondition:string,preconditions:seq[ProcedureFact]= @[],
    inferSharedFacts=false):MemoryWriteResult =
  requireText(description,"description",1024)
  requireText(postcondition,"postcondition",1024)
  if episodes.len notin 2..MaxLearningEpisodes:
    raise newException(ValueError,"Need two to eight distinct verified episodes")
  var ordered= @episodes
  ordered.sort(proc(x,y:ProcedureEpisode):int = cmp(x.id,y.id))
  let first=ordered[0]
  var ids:seq[string]
  for ep in ordered:
    if ep.id.len==0 or ep.id in ids or ep.family!=first.family or
        ep.environment!=first.environment:
      raise newException(ValueError,"Need distinct verified episodes in the same family/environment")
    ids.add(ep.id)
  if inferSharedFacts and preconditions.len>0:
    raise newException(ValueError,"Choose explicit or inferred preconditions")
  let facts=if inferSharedFacts: sharedProcedureFacts(ordered) else: preconditions
  validateContext(ProcedureContext(family:first.family,environment:first.environment,facts:facts))
  for fact in facts:
    for ep in ordered:
      if fact notin ep.facts:
        raise newException(ValueError,"Precondition was not observed in every source episode")
  let matched=commonSubroutine(ordered)
  if matched.steps.len<2: raise newException(ValueError,"No shared sub-procedure")
  var p=LearnedProcedure(family:first.family,environment:first.environment,
    description:description,postcondition:postcondition,preconditions:facts,
    steps:matched.steps,sourceEpisodes:ids,state:psCandidate,
    bindings:observedBindings(ordered,matched.offsets,matched.steps.len))
  p.preconditions.sort(proc(x,y:ProcedureFact):int = cmp(x.key,y.key))
  let identity=encoded(p)
  identity.delete("episodes")
  p.id="proc_" & sha256Hex($identity)
  let existing=m.memory.readMemory(m.scope,p.id)
  if existing.isSome:
    return MemoryWriteResult(status:mwsAlreadyExists,currentRevision:existing.get().revision)
  var deps:seq[EvidenceDependency]
  for ep in ordered: deps.add(persistEpisode(m,ep))
  m.memory.createMemory(m.scope,p.id,$encoded(p),deps)

proc induceProcedure*(m:ProceduralMemory,first,second:ProcedureEpisode,
    description,postcondition:string,preconditions:seq[ProcedureFact]= @[]):MemoryWriteResult =
  m.induceProcedure([first,second],description,postcondition,preconditions)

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
            "steps":steps,"bindings":bindingJson(p),"postcondition":p.postcondition,
            "independentVerification":false})))
  )
