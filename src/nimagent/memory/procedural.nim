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
import ../messages
import ../validation/strict_json
import ../providers/base
import ../context/task_assembler
import ../runtime/errors
import ./editable
import ./plasticity
export plasticity

export MemoryScope, projectMemoryScope, sessionMemoryScope, missionMemoryScope,
  MemoryWriteResult, MemoryWriteStatus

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
  OutputBinding* = object
    sourceStep*, targetStep*: int
    sourceField*, targetField*, kind*: string
  RecoveredReadFailure* = object
    tool*, contract*: string
    afterSteps*: int
  ProcedureEpisode* = object
    # Deliberately opaque to callers; constructed from settled native events.
    id, environment, family: string
    steps: seq[ProcedureStep]
    proofDigest: string
    facts: seq[ProcedureFact]
    arguments, outputs: seq[seq[ArgumentObservation]]
    negative: bool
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
    outputBindings*: seq[OutputBinding]
    contrastEpisodes*: seq[string]
    cautions*: seq[string]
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
    utilityScore*: int ## Smoothed observed success, secondary to lexical match.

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

proc proceduralScopeName*(m:ProceduralMemory):string =
  ## Exact host-granted scope identity for optional qualified-program stores.
  if m==nil: raise newException(ValueError,"Missing procedural memory")
  memoryScopeName(m.scope)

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

proc exactNativeOutput(a:Agent,rec:ActionRecord):JsonNode =
  ## Never parse an excerpt as if it were the original tool output.
  var found=0
  var raw=""
  for entry in a.session.entries:
    if entry.runId!=rec.runId or entry.actionId!=rec.actionId: continue
    inc found
    if found>1 or entry.message.role!=Role.Tool or
        entry.message.toolName!=rec.toolName or entry.message.toolCallId!=rec.toolCallId or
        entry.artifactId!=rec.artifactId: return nil
    if entry.artifactId.len>0:
      if a.storage==nil: return nil
      let meta=a.storage.getArtifactMeta(entry.artifactId)
      if meta.isNone: return nil
      let m=meta.get()
      if m.sessionId!=rec.sessionId or m.runId!=rec.runId or m.actionId!=rec.actionId or
          m.toolName!=rec.toolName or m.byteSize notin 1..65536: return nil
      raw=a.storage.getArtifactRaw(entry.artifactId)
      if raw.len!=m.byteSize: return nil
    else:
      if entry.hasProjection: return nil
      raw=entry.message.content
  if found!=1 or raw.len notin 1..65536: return nil
  try: return parseStrictObject(raw)
  except CatchableError: return nil

proc observeFields(input:JsonNode,fields:seq[ArgumentField],tool:string,
    localValues:var seq[JsonNode]):seq[ArgumentObservation] =
  if input==nil or input.kind!=JObject: return
  for field in fields:
    if field.tool!=tool or not input.hasKey(field.key): continue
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
    result.add(ArgumentObservation(key:field.key,kind: $value.kind,group:group))

proc captureEpisode(a:Agent,goalId,runId:string,
    context:ProcedureContext, argumentFields,outputFields:seq[ArgumentField],
    allowRecoveredReadFailures,negative:bool):ProcedureEpisode =
  ## Only a host-verified conversational goal's last run. No raw arguments,
  ## output, prompt, credentials, paths, or arbitrary model reflections copied.
  a.requireModuleIdle()
  validateContext(context)
  if argumentFields.len + outputFields.len > MaxObservedFields:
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
  var allowedOutputs:seq[ArgumentField]
  for field in outputFields:
    requireText(field.tool,"output tool",128)
    requireText(field.key,"output field",128)
    if field in allowedOutputs or a.tools==nil or not a.tools.hasTool(field.tool):
      raise newException(ValueError,"Invalid output observation allowlist")
    allowedOutputs.add(field)
  allowedOutputs.sort(proc(x,y:ArgumentField):int =
    let order=cmp(x.tool,y.tool)
    if order!=0: order else: cmp(x.key,y.key))
  # Values are transient and never serialized, hashed, or included in prompts.
  var localValues:seq[JsonNode]
  var segment=0
  let got=a.getGoal(goalId)
  if got.isNone: raise newException(ValueError,"Unknown goal")
  let g=got.get()
  if g.journalRefs.len==0 or g.journalRefs[^1]!=runId:
    raise newException(ValueError,"Episode must refer to the latest goal run")
  if negative:
    # A transport failure, denial, incomplete output or unverified final
    # answer is not a negative business example.
    if not ((g.phase==gpActive and g.transitionReason=="verification_requires_revision") or
        (g.phase==gpSuspended and g.transitionReason=="max_strategy_revisions")):
      raise newException(ValueError,"Negative episode requires a settled failed host verification")
  elif g.phase!=gpVerified:
    raise newException(ValueError,"Episode requires the final independently verified goal run")
  result.negative=negative
  var proof:seq[string]
  var stale:seq[string]
  for obs in g.observations:
    if obs.kind=="run_result": proof.setLen(0)
    elif (negative and obs.kind=="verification_failed") or
        (not negative and obs.kind=="verification"): proof= @(obs.proofRefs)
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
      if negative and rec.effectClass!="teReadOnly":
        raise newException(ValueError,"Negative episode must contain read-only native actions")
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
      var input:JsonNode
      # Normalized calls may not retain their actual arguments.
      if allowed.len>0 and rec.arguments.len in 1..65536:
        try: input=parseStrictObject(rec.arguments)
        except CatchableError: discard
      result.arguments.add(observeFields(input,allowed,rec.toolName,localValues))
      var output:JsonNode
      for field in allowedOutputs:
        if field.tool==rec.toolName:
          output=exactNativeOutput(a,rec)
          break
      result.outputs.add(observeFields(output,allowedOutputs,rec.toolName,localValues))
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
  if not started or not completed or
      (not negative and result.steps.len<2) or (negative and actionCount<1):
    raise newException(ValueError,"Insufficient settled native actions in episode")
  result.id=sha256Hex(a.session.sessionId & "\n" & runId)
  result.family=context.family
  result.environment=context.environment
  result.proofDigest=sha256Hex($(%proof))
  result.facts= @(context.facts)
  result.facts.sort(proc(x,y:ProcedureFact):int = cmp(x.key,y.key))
  if argumentFields.len==0: result.arguments.setLen(0)
  if outputFields.len==0: result.outputs.setLen(0)
  if result.failures.len==0: result.segments.setLen(0)

proc captureProcedureEpisode*(a:Agent,goalId,runId:string,
    context:ProcedureContext, argumentFields:seq[ArgumentField] = @[],
    allowRecoveredReadFailures=false,outputFields:seq[ArgumentField] = @[]):ProcedureEpisode =
  captureEpisode(a,goalId,runId,context,argumentFields,outputFields,
    allowRecoveredReadFailures,false)

proc captureNegativeProcedureEpisode*(a:Agent,goalId,runId:string,
    context:ProcedureContext,argumentFields:seq[ArgumentField] = @[],
    outputFields:seq[ArgumentField] = @[]):ProcedureEpisode =
  ## Host-verified failed business attempt; never a positive training episode.
  captureEpisode(a,goalId,runId,context,argumentFields,outputFields,true,true)

proc isNegativeEpisode*(episode:ProcedureEpisode):bool = episode.negative

proc recoveredReadFailures*(episode:ProcedureEpisode):seq[RecoveredReadFailure] =
  @(episode.failures)

proc episodeBody(ep:ProcedureEpisode):string =
  var trace=newJArray()
  for step in ep.steps: trace.add(%*{"tool":step.tool,"contract":step.contract})
  var facts=newJArray()
  for fact in ep.facts: facts.add(%*{"key":fact.key,"value":fact.value})
  let body= %*{"schema":"nimagent.procedure_episode/1","id":ep.id,"family":ep.family,
    "environment":ep.environment,"proofDigest":ep.proofDigest,"facts":facts,"steps":trace}
  if ep.arguments.len>0 or ep.failures.len>0 or ep.outputs.len>0 or ep.negative:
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
  if ep.outputs.len>0 or ep.negative:
    body["schema"]= %"nimagent.procedure_episode/3"
    body["negative"]= %ep.negative
    var outputs=newJArray()
    for observations in ep.outputs:
      var row=newJArray()
      for obs in observations:
        row.add(%*{"key":obs.key,"kind":obs.kind,"group":obs.group})
      outputs.add(row)
    body["outputs"]=outputs
  $body

proc episodeUri(m:ProceduralMemory,episodeRef:string):string =
  if episodeRef.len!=64 or not episodeRef.allCharsInSet(HexDigits):
    raise newException(ValueError,"Invalid episode reference")
  "memory://" & memoryScopeName(m.scope) & "/source/episode-" & episodeRef

proc validEpisode(ep:ProcedureEpisode):bool =
  ep.id.len>0 and ep.proofDigest.len>0 and ep.steps.len<=MaxEpisodeSteps and
    (if ep.negative: ep.steps.len+ep.failures.len>0 else: ep.steps.len>=2)

type
  ProcedureTraceAction* = object
    tool*, contract*: string
    completed*: bool
  ProcedureTraceView* = object
    runIdentity*, episodeRef*, family*, environment*: string
    negative*: bool
    actions*: seq[ProcedureTraceAction]

proc procedureTraceView*(ep:ProcedureEpisode):ProcedureTraceView =
  ## Read-only structural projection for optional trace induction. No raw
  ## values, state facts, prompt, output, or proof references are returned.
  if not validEpisode(ep): raise newException(ValueError,"Invalid procedure episode")
  result=ProcedureTraceView(runIdentity:ep.id,episodeRef:sha256Hex(episodeBody(ep)),
    family:ep.family,environment:ep.environment,negative:ep.negative)
  var failure=0
  for i in 0..ep.steps.len:
    while failure<ep.failures.len and ep.failures[failure].afterSteps==i:
      let item=ep.failures[failure]
      result.actions.add(ProcedureTraceAction(tool:item.tool,contract:item.contract,completed:false))
      inc failure
    if i<ep.steps.len:
      let item=ep.steps[i]
      result.actions.add(ProcedureTraceAction(tool:item.tool,contract:item.contract,completed:true))
  if failure!=ep.failures.len or result.actions.len notin 1..MaxEpisodeSteps:
    raise newException(ValueError,"Invalid ordered episode failure positions")

proc persistEpisode(m:ProceduralMemory,ep:ProcedureEpisode):EvidenceDependency =
  if not validEpisode(ep):
    raise newException(ValueError,"Missing captured episode")
  let body=episodeBody(ep)
  let digest=sha256Hex(body)
  memoryDependency(m.memory.observeMemorySource(m.scope,"episode-" & digest,body,immutable=true))

proc recordProcedureEpisode*(m:ProceduralMemory,ep:ProcedureEpisode):string =
  ## Host-only content-addressed receipt, durable before a second episode exists.
  discard persistEpisode(m,ep)
  sha256Hex(episodeBody(ep))

proc decodeProcedureEpisode(body:string):ProcedureEpisode =
  let n=parseStrictObject(body)
  if n{"schema"}.getStr() notin ["nimagent.procedure_episode/1","nimagent.procedure_episode/2","nimagent.procedure_episode/3"]:
    raise newException(ValueError,"Unknown episode format")
  result.id=n["id"].getStr()
  result.family=n["family"].getStr()
  result.environment=n["environment"].getStr()
  result.proofDigest=n["proofDigest"].getStr()
  for step in n["steps"]:
    result.steps.add(ProcedureStep(tool:step["tool"].getStr(),contract:step["contract"].getStr()))
  for fact in n["facts"]:
    result.facts.add((fact["key"].getStr(),fact["value"].getStr()))
  if n["schema"].getStr()!="nimagent.procedure_episode/1":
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
  if n["schema"].getStr()=="nimagent.procedure_episode/3":
    if n{"negative"}==nil or n["negative"].kind!=JBool:
      raise newException(ValueError,"Missing episode verdict")
    result.negative=n["negative"].getBool()
    for row in n["outputs"]:
      var observations:seq[ArgumentObservation]
      for item in row:
        let obs=ArgumentObservation(key:item["key"].getStr(),kind:item["kind"].getStr(),
          group:item["group"].getInt())
        if obs.group notin 1..MaxEpisodeSteps*MaxObservedFields or
            obs.kind notin ["JString","JInt","JFloat","JBool"] or obs.key.len==0:
          raise newException(ValueError,"Invalid output observation")
        observations.add(obs)
      if observations.len>MaxObservedFields: raise newException(ValueError,"Too many observations")
      result.outputs.add(observations)
    if result.outputs.len!=0 and result.outputs.len!=result.steps.len:
      raise newException(ValueError,"Malformed output observations")
  validateContext(ProcedureContext(family:result.family,environment:result.environment,facts:result.facts))
  if not validEpisode(result):
    raise newException(ValueError,"Invalid captured episode")

proc loadProcedureEpisode*(m:ProceduralMemory,episodeRef:string):ProcedureEpisode =
  let uri=episodeUri(m,episodeRef)
  let store=m.memory.memorySourceContextStore(m.scope)
  let rd=store.getFragment("memory-source:" & sha256Hex(uri),
    allowedScopes= @[memoryScopeName(m.scope)])
  if rd.status!=frsOk or rd.meta.sourceUri!=uri or sha256Hex(rd.content)!=episodeRef:
    raise newException(ValueError,"Episode missing, revoked or changed")
  decodeProcedureEpisode(rd.content)

type
  StoredProcedureEpisode* = object
    reference*, runIdentity*: string
    observedAtMs*: int64
    episode*: ProcedureEpisode

proc listProcedureEpisodes*(m:ProceduralMemory,context:ProcedureContext,
    maxScan=256):seq[StoredProcedureEpisode] =
  ## Bounded, scope-local observation batch. Different captures of the same
  ## run are ambiguous, not independent samples. No revoked/historical source.
  validateContext(context)
  if maxScan notin 1..8192: raise newException(ValueError,"Invalid episode scan limit")
  let rows=m.memory.readMemorySourcesByPrefix(m.scope,"episode-",maxScan)
  var seen:seq[string]
  for row in rows:
    let digest=sha256Hex(row.content)
    if row.meta.sourceUri!=episodeUri(m,digest):
      raise newException(ValueError,"Procedure episode content identity mismatch")
    let ep=decodeProcedureEpisode(row.content)
    if ep.family!=context.family or ep.environment!=context.environment: continue
    if ep.id in seen:
      raise newException(ValueError,"Ambiguous multiple captures of a training run")
    seen.add(ep.id)
    result.add(StoredProcedureEpisode(reference:digest,runIdentity:ep.id,
      observedAtMs:row.meta.createdAtMs,episode:ep))
  result.sort(proc(x,y:StoredProcedureEpisode):int =
    let order=cmp(y.observedAtMs,x.observedAtMs)
    if order!=0: order else: cmp(x.runIdentity,y.runIdentity))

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

proc observedOutputBindings(episodes:seq[ProcedureEpisode],offsets:seq[int],
    length:int):seq[OutputBinding] =
  for i, ep in episodes:
    if offsets[i]<0 or ep.arguments.len!=ep.steps.len or ep.outputs.len!=ep.steps.len: return
  for target in 1..<length:
    for arg in episodes[0].arguments[offsets[0]+target]:
      var agreed:OutputBinding
      var consistent=true
      for i, ep in episodes:
        let offset=offsets[i]
        var group=0
        for obs in ep.arguments[offset+target]:
          if obs.key==arg.key and obs.kind==arg.kind: group=obs.group
        if group==0:
          consistent=false
          break
        var matches:seq[OutputBinding]
        for source in 0..<target:
          for obs in ep.outputs[offset+source]:
            if obs.kind==arg.kind and obs.group==group:
              matches.add(OutputBinding(sourceStep:source+1,targetStep:target+1,
                sourceField:obs.key,targetField:arg.key,kind:arg.kind))
        # Ambiguous earlier sources do not establish a data-flow relation.
        if matches.len!=1 or (i>0 and matches[0]!=agreed):
          consistent=false
          break
        agreed=matches[0]
      if consistent: result.add(agreed)

proc outputBindingJson(p:LearnedProcedure):JsonNode =
  result=newJArray()
  for b in p.outputBindings:
    result.add(%*{"sourceStep":b.sourceStep,"sourceField":b.sourceField,
      "targetStep":b.targetStep,"targetField":b.targetField,"kind":b.kind})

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
  if p.outputBindings.len>0 or p.contrastEpisodes.len>0 or p.cautions.len>0:
    result["schema"]= %"nimagent.procedure/3"
    result["bindings"]=bindingJson(p)
    result["outputBindings"]=outputBindingJson(p)
    result["contrasts"]= %p.contrastEpisodes
    result["cautions"]= %p.cautions

proc decoded(card:MemoryCard):LearnedProcedure =
  let n=parseJson(card.text)
  if n{"schema"}.getStr() notin ["nimagent.procedure/1","nimagent.procedure/2","nimagent.procedure/3"] or n{"id"}.getStr()!=card.id:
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
  if n["schema"].getStr()!="nimagent.procedure/1":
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
  if n["schema"].getStr()=="nimagent.procedure/3":
    var targets:seq[tuple[step:int,key:string]]
    for item in n["outputBindings"]:
      let b=OutputBinding(sourceStep:item["sourceStep"].getInt(),targetStep:item["targetStep"].getInt(),
        sourceField:item["sourceField"].getStr(),targetField:item["targetField"].getStr(),
        kind:item["kind"].getStr())
      if b.sourceStep notin 1..result.steps.len or b.targetStep notin 1..result.steps.len or
          b.sourceStep>=b.targetStep or b.sourceField.len==0 or b.targetField.len==0 or
          b.kind notin ["JString","JInt","JFloat","JBool"] or (b.targetStep,b.targetField) in targets:
        raise newException(ValueError,"Invalid output binding")
      targets.add((b.targetStep,b.targetField))
      result.outputBindings.add(b)
    if result.outputBindings.len>MaxProcedureSteps*MaxObservedFields:
      raise newException(ValueError,"Too many output bindings")
    for item in n["contrasts"]:
      let id=item.getStr()
      if id.len==0 or id in seen: raise newException(ValueError,"Duplicate contrast episode")
      seen.add(id)
      result.contrastEpisodes.add(id)
    for item in n["cautions"]:
      requireText(item.getStr(),"advisory caution",512)
      result.cautions.add(item.getStr())
    if result.contrastEpisodes.len>MaxLearningEpisodes or result.cautions.len>4 or
        (result.cautions.len>0 and result.contrastEpisodes.len==0):
      raise newException(ValueError,"Invalid contrast evidence")

proc inspectProcedure*(m:ProceduralMemory,id:string):Option[LearnedProcedure] =
  let card=m.memory.readMemory(m.scope,id)
  if card.isNone or card.get().state!=mcsCurrent: return none(LearnedProcedure)
  some(decoded(card.get()))

proc buildCandidate(episodes:openArray[ProcedureEpisode],
    description,postcondition:string,preconditions:seq[ProcedureFact],
    inferSharedFacts:bool,contrasts:openArray[ProcedureEpisode],
    cautions:seq[string]):LearnedProcedure =
  requireText(description,"description",1024)
  requireText(postcondition,"postcondition",1024)
  if episodes.len notin 2..MaxLearningEpisodes or contrasts.len>MaxLearningEpisodes:
    raise newException(ValueError,"Need two to eight distinct positive episodes and bounded contrasts")
  var ordered= @episodes
  ordered.sort(proc(x,y:ProcedureEpisode):int = cmp(x.id,y.id))
  let first=ordered[0]
  var ids:seq[string]
  for ep in ordered:
    if not validEpisode(ep) or ep.negative or ep.id in ids or ep.family!=first.family or
        ep.environment!=first.environment:
      raise newException(ValueError,"Need distinct verified positive episodes in the same family/environment")
    ids.add(ep.id)
  var negativeIds:seq[string]
  for ep in contrasts:
    if not validEpisode(ep) or not ep.negative or ep.id in ids or ep.id in negativeIds or
        ep.family!=first.family or ep.environment!=first.environment:
      raise newException(ValueError,"Invalid negative contrast episode")
    negativeIds.add(ep.id)
  negativeIds.sort()
  if cautions.len>4 or (cautions.len>0 and contrasts.len==0):
    raise newException(ValueError,"Cautions require bounded negative evidence")
  for caution in cautions: requireText(caution,"advisory caution",512)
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
  result=LearnedProcedure(family:first.family,environment:first.environment,
    description:description,postcondition:postcondition,preconditions:facts,
    steps:matched.steps,sourceEpisodes:ids,state:psCandidate,
    bindings:observedBindings(ordered,matched.offsets,matched.steps.len),
    outputBindings:observedOutputBindings(ordered,matched.offsets,matched.steps.len),
    contrastEpisodes:negativeIds,cautions:cautions)
  result.preconditions.sort(proc(x,y:ProcedureFact):int = cmp(x.key,y.key))

proc saveCandidate(m:ProceduralMemory,p:LearnedProcedure,
    episodes,contrasts:openArray[ProcedureEpisode],
    semanticReceipt:JsonNode=nil):MemoryWriteResult =
  var candidate=p
  let identity=encoded(candidate)
  identity.delete("episodes")
  if identity.hasKey("contrasts"): identity.delete("contrasts")
  candidate.id="proc_" & sha256Hex($identity)
  let existing=m.memory.readMemory(m.scope,candidate.id)
  if existing.isSome:
    return MemoryWriteResult(status:mwsAlreadyExists,currentRevision:existing.get().revision)
  var deps:seq[EvidenceDependency]
  for ep in episodes: deps.add(persistEpisode(m,ep))
  for ep in contrasts: deps.add(persistEpisode(m,ep))
  if semanticReceipt!=nil:
    let body= $semanticReceipt
    deps.add(memoryDependency(m.memory.observeMemorySource(m.scope,
      "semantic-" & sha256Hex(body),body)))
  m.memory.createMemory(m.scope,candidate.id,$encoded(candidate),deps)

proc induceProcedure*(m:ProceduralMemory,episodes:openArray[ProcedureEpisode],
    description,postcondition:string,preconditions:seq[ProcedureFact]= @[],
    inferSharedFacts=false,contrasts:seq[ProcedureEpisode]= @[],
    cautions:seq[string]= @[]):MemoryWriteResult =
  let p=buildCandidate(episodes,description,postcondition,preconditions,
    inferSharedFacts,contrasts,cautions)
  m.saveCandidate(p,episodes,contrasts)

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
    if c.id in seen or c.id in p.sourceEpisodes or c.id in p.contrastEpisodes:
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

include ./private/procedural_feedback

proc words(s:string):seq[string] =
  for word in s.toLowerAscii().split({' ','\t','\n','.',',',':',';','/','-','_','?','!'}):
    if word.len>=3 and word notin result: result.add(word)

proc findProcedures*(m:ProceduralMemory,a:Agent,c:ProcedureContext,
    query:string,limit=3,utility=defaultProcedureUtilityPolicy()):seq[ProcedureHit] =
  validateContext(c)
  requireText(query,"procedure query",1024)
  if limit notin 1..8: raise newException(ValueError,"Invalid result limit")
  validateUtilityPolicy(utility)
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
    if score>0: result.add(ProcedureHit(id:p.id,revision:p.revision,description:p.description,
      score:score,utilityScore:500))
  if utility.enabled and result.len>0:
    try:
      let summaries=loadUtility(m,utility)
      var retained:seq[ProcedureHit]
      for hit in result:
        var item=hit
        let summary=summaries.getOrDefault(utilityKey(hit.id,hit.revision))
        if needsReview(summary,utility): continue
        item.utilityScore=smoothedUtility(summary)
        retained.add(item)
      result=retained
    except RunCancelledError,ToolOutcomeUnknownError: raise
    except CatchableError:
      # Adaptive evidence unavailable: abstain, never expose an unreviewed
      # skill by bypassing an unknown suppression. Ordinary ReAct continues.
      result.setLen(0)
      return
  result.sort(proc(x,y:ProcedureHit):int =
    let rank=cmp(y.score,x.score)
    if rank!=0: return rank
    let measured=cmp(y.utilityScore,x.utilityScore)
    if measured!=0: measured else: cmp(x.id,y.id))
  if result.len>limit: result.setLen(limit)

proc readApplicableProcedure*(m:ProceduralMemory,a:Agent,c:ProcedureContext,
    id,revision:string,utility=defaultProcedureUtilityPolicy()):Option[LearnedProcedure] =
  validateUtilityPolicy(utility)
  let p=m.inspectProcedure(id)
  if p.isSome and p.get().revision==revision and p.get().state==psPromoted and
      applicable(p.get(),a,c):
    if utility.enabled:
      try:
        if needsReview(m.procedureUtility(id,revision,utility),utility):
          return none(LearnedProcedure)
      except RunCancelledError,ToolOutcomeUnknownError: raise
      except CatchableError: return none(LearnedProcedure)
    return p
  none(LearnedProcedure)

proc proceduralLearningModule*(memory:ProceduralMemory,
    currentContext:ProcedureContextReader,utility=defaultProcedureUtilityPolicy()):ControlModule =
  ## No default path or state: the host must grant these explicitly.
  ## Recall is progressive and read-only; induction/promotion are host APIs.
  if memory==nil or currentContext==nil:
    raise newException(ValueError,"Explicit procedural memory and state reader required")
  validateUtilityPolicy(utility)
  operatorModule(cmkProceduralLearning, proc():ModuleInstance =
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
          let hits=memory.findProcedures(a,currentContext(a),args["query"].getStr(),utility=utility)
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
            args["id"].getStr(),args["revision"].getStr(),utility=utility)
          if got.isNone: return $(%*{"status":"not_applicable_or_stale"})
          let p=got.get()
          var steps=newJArray()
          for step in p.steps: steps.add(%step.tool)
          return $(%*{"status":"advisory","id":p.id,"revision":p.revision,
            "scope":memoryScopeName(memory.scope),"description":p.description,
            "steps":steps,"bindings":bindingJson(p),"outputBindings":outputBindingJson(p),
            "postcondition":p.postcondition,"cautions":p.cautions,
            "independentVerification":false})))
  )

include ./private/procedural_semantic
