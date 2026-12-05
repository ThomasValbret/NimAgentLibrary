## Optional web investigation composition, no implicit provider or network backend.
## All I/O goes through existing tool dispatch and existing snapshot store.
import std/[json, strutils, uri, options, monotimes, times]
from std/unicode import validateUtf8
import ../core/[runtime, execution, security]
import ../memory/session
import ../storage/backend
import ../runtime/[journal, errors]
import ../messages
import ../utils/async_compat
import ../tools/[registry, web_search]
import ../context/[store_contract, evidence]
import ../controls/declarations

type
  ResearchLimits* = object
    queries*, acquisitions*, candidatesPerQuery*, maxSourceBytes*, totalSourceBytes*, elapsedMs*: int
  ResearchRefiner* = proc(question: string, dossier: JsonNode): seq[string] {.closure.}
    ## Optional trusted host planner. Receives untrusted excerpts as data.
    ## No implicit LLM call. Proposals are bounded and enter governed dispatch.
  ResearchModuleState = ref object
    store: ContextFragmentStore
    scope: string
    limits: ResearchLimits
    refiner: ResearchRefiner
    sessionId: string

const ResearchFact = "_nimagent.research.web.v1"

proc defaultResearchLimits*(): ResearchLimits =
  ResearchLimits(queries: 6, acquisitions: 8, candidatesPerQuery: 4,
    maxSourceBytes: 262_144, totalSourceBytes: 2_097_152, elapsedMs: 120_000)

proc validate(l: ResearchLimits) =
  if l.queries notin 1..32 or l.acquisitions notin 1..64 or
      l.candidatesPerQuery notin 1..MaxWebCandidates or
      l.maxSourceBytes notin 1..1_048_576 or
      l.totalSourceBytes notin l.maxSourceBytes..67_108_864 or
      l.elapsedMs notin 1..3_600_000:
    raise newException(ValueError,"Invalid research limits")

proc limitsJson(l:ResearchLimits):JsonNode =
  %*{"queries":l.queries,"acquisitions":l.acquisitions,"candidatesPerQuery":l.candidatesPerQuery,
    "maxSourceBytes":l.maxSourceBytes,"totalSourceBytes":l.totalSourceBytes,"elapsedMs":l.elapsedMs}

proc validQuery(q:string):bool =
  strutils.strip(q).len > 0 and q.len <= MaxWebQueryBytes and validateUtf8(q)<0

proc canonicalUrl(url:string):string =
  ## Conservative identity: ignore fragment, case of host/scheme and default port.
  ## Do not reorder or remove query parameters or rewrite path semantics.
  let u = parseUri(url)
  let scheme = u.scheme.toLowerAscii()
  let rawHost = u.hostname.toLowerAscii()
  let host = if ':' in rawHost and not rawHost.startsWith("["): "[" & rawHost & "]" else: rawHost
  let port = if (scheme=="https" and u.port=="443") or (scheme=="http" and u.port=="80"): "" else: u.port
  scheme & "://" & host & (if port.len>0: ":" & port else: "") &
    (if u.path.len>0: u.path else: "/") & (if u.query.len>0: "?" & u.query else: "")

proc verified(m:ResearchModuleState, row:JsonNode):bool =
  let source = row{"source"}.getStr()
  let rev = row{"revision"}.getStr()
  let frag = row{"fragmentId"}.getStr()
  let excerpt = row{"excerpt"}.getStr()
  let lo = row{"startLine"}.getInt()
  let hi = row{"endLine"}.getInt()
  if row{"scope"}.getStr()!=m.scope or frag!=snapshotFragmentId(source) or
      lo<1 or hi<lo or hi-lo>=100 or excerpt.len==0 or excerpt.len>MaxWebExcerptBytes:
    return false
  let latest = m.store.latestRevision(source)
  if latest.isNone or latest.get()!=rev: return false
  let got = m.store.getFragment(frag,rev,@[m.scope],startLine=lo,maxLines=hi-lo+1)
  got.status==frsOk and got.meta.sourceUri==source and got.meta.scope==m.scope and
    got.meta.contentSha256==row{"contentSha256"}.getStr() and
    got.returnedRange.startLine==lo and got.returnedRange.endLine==hi and excerpt in got.content

proc dossier(m:ResearchModuleState, state:JsonNode):JsonNode =
  result = copy(state)
  var hashes:seq[string]
  var count=0
  for row in result["sources"]:
    let ok = m.verified(row)
    row["verified"] = %ok
    let digest = row{"contentSha256"}.getStr()
    let duplicate = ok and digest in hashes
    row["mirror"] = %duplicate
    if ok and not duplicate:
      hashes.add(digest)
      inc count
  result["distinctVerifiedSources"] = %count
  result["semanticConclusion"] = %"not_assessed"
  result["coverage"] = %"acquisition_only"
  result["warning"] = %"Verified passages prove provenance, not truth or relevance; unresolved gaps remain."
  # A persisted terminal outcome never implies its citations are still current.
  var stale = false
  for row in result["sources"]:
    if not row["verified"].getBool(): stale = true
  result["citationReviewRequired"] = %stale

proc save(a:Agent,state:JsonNode) =
  a.session.setFact(ResearchFact,$state)

proc load(a:Agent):JsonNode =
  let raw = a.session.getFact(ResearchFact)
  if raw.len==0: return nil
  result=parseJson(raw)
  if result.kind!=JObject or result{"version"}.getInt()!=1 or
      result{"session"}.getStr()!=a.session.sessionId:
    raise newException(ValueError,"Invalid research checkpoint")

proc dispatchResearch(a:Agent, state:JsonNode, name:string, args:JsonNode):Future[JsonNode] {.async.} =
  # Never silently invoke a paid cognitive supervisor. Respect its policy by
  # refusing rather than lowering the security level.
  if a.getToolSecurity(name)==secCognitif:
    return %*{"status":"cognitive_supervisor_requires_explicit_host_workflow"}
  let id = a.journal.newActionId("research")
  state["pending"] = %*{"id":id,"tool":name,"arguments":args}
  a.save(state) # write-ahead; an interrupted operation is never replayed
  var reply: ToolDispatchResult
  try:
    reply = await a.dispatchToolCall(ToolCall(id:id,name:name,arguments: $args),
      state["question"].getStr(),state["runId"].getStr(),decisionSource="operator_research")
  except ToolOutcomeUnknownError:
    state["outcome"] = %"unresolved_operation"
    a.save(state)
    return %*{"status":"unresolved_operation"}
  var outcome:JsonNode
  if reply.state==asCompleted:
    try:
      outcome = %*{"status":"ok","data":parseJson(reply.rawOutput)}
    except CatchableError: outcome = %*{"status":"invalid_receipt"}
  else: outcome = %*{"status": $reply.state}
  # Caller checkpoints the result and clears pending together.
  return outcome

proc stopped(a:Agent,state:JsonNode,deadline:MonoTime):string =
  if a.runCancellation.cancellationRequested(): return "cancelled"
  if getMonoTime()>=deadline or nowUnixMs()>=state["deadlineMs"].getBiggestInt(): return "elapsed_limit"
  ""

proc queueQuery(state:JsonNode,q:string,l:ResearchLimits) =
  if not validQuery(q): return
  for old in state["queries"]:
    if old["query"].getStr().strip().toLowerAscii()==q.strip().toLowerAscii(): return
  if state["queries"].len<l.queries:
    state["queries"].add(%*{"query":q.strip(),"status":"pending"})

proc researchRun(m:ResearchModuleState,a:Agent,question:string,resume:bool):Future[string] {.async.} =
  a.requireModuleIdle()
  if a.session.sessionId!=m.sessionId: raise newException(ValueError,"Research session changed; reassemble module")
  let owner=a.journal.newRunId()
  if not a.session.tryAcquireSessionRun(owner): raise newException(ValueError,"Research session busy")
  defer: a.session.releaseSessionRun(owner)
  var state=a.load()
  m.store.rebuildIndex()
  if resume:
    if state==nil: raise newException(ValueError,"No research checkpoint")
    if state["limits"]!=limitsJson(m.limits) or state["scope"].getStr()!=m.scope:
      raise newException(ValueError,"Research policy changed; checkpoint refused")
    if state["pending"].kind!=JNull:
      state["outcome"] = %"unresolved_operation"
      a.save(state)
      return $m.dossier(state)
    if state["outcome"].getStr() notin ["running","cancelled"]:
      return $m.dossier(state)
  else:
    if not validQuery(question): raise newException(ValueError,"Invalid research question")
    if state!=nil and (state["pending"].kind!=JNull or state["outcome"].getStr() in ["running","cancelled"]):
      raise newException(ValueError,"Resume existing research before starting another")
    state = %*{"version":1,"session":a.session.sessionId,"scope":m.scope,"runId":owner,
      "question":question,"limits":limitsJson(m.limits),"deadlineMs":nowUnixMs()+int64(m.limits.elapsedMs),
      "queries":[],"candidates":[],"sources":[],"failures":[],"acquisitions":0,
      "reservedSourceBytes":0,"pending":newJNull(),"outcome":"running"}
    state.queueQuery(question,m.limits)
    a.save(state)
  let remaining=max(0'i64,state["deadlineMs"].getBiggestInt()-nowUnixMs())
  let deadline=getMonoTime()+initDuration(milliseconds=min(remaining,int64(m.limits.elapsedMs)))
  # Session hooks, if present, must acquire/reuse our run owner. Their policy is
  # the host's, not invented by research; normal dispatch still governs tools.
  await a.ensureSessionStarted(lockOwner=owner)
  while true:
    let stop=stopped(a,state,deadline)
    if stop.len>0:
      state["outcome"] = %stop
      break
    var next = -1
    for i in 0..<state["candidates"].len:
      if state["candidates"][i]["status"].getStr()=="pending":
        next=i
        break
    if next>=0:
      if state["acquisitions"].getInt()>=m.limits.acquisitions or
          state["reservedSourceBytes"].getInt()>m.limits.totalSourceBytes-m.limits.maxSourceBytes:
        state["outcome"] = %"acquisition_budget"
        break
      let row=state["candidates"][next]
      state["acquisitions"] = %(state["acquisitions"].getInt()+1)
      state["reservedSourceBytes"] = %(state["reservedSourceBytes"].getInt()+m.limits.maxSourceBytes)
      row["status"] = %"attempted"
      let receipt=await dispatchResearch(a,state,"webAcquire",%*{"url":row["url"].getStr(),"startLine":1,"maxLines":100})
      if receipt["status"].getStr()=="unresolved_operation": break
      if receipt["status"].getStr()=="ok" and m.verified(receipt["data"]):
        row["status"] = %"acquired"
        state["sources"].add(receipt["data"])
      else:
        row["status"] = %"failed"
        state["failures"].add(%*{"stage":"acquire","url":row["url"],"status":
          (if receipt["status"].getStr()=="ok": "invalid_citation" else: receipt["status"].getStr())})
      state["pending"]=newJNull()
      a.save(state)
      if a.journal.indeterminateActions.len>0:
        state["outcome"] = %"unresolved_operation"
        break
      continue
    var queryIdx = -1
    for i in 0..<state["queries"].len:
      if state["queries"][i]["status"].getStr()=="pending":
        queryIdx=i
        break
    if queryIdx<0:
      let count=state["queries"].len
      if count<m.limits.queries:
        if m.refiner!=nil:
          for q in m.refiner(state["question"].getStr(),m.dossier(state)):
            state.queueQuery(q,m.limits)
        else:
          # Default bounded evidence-gap/counterevidence refinement, not a
          # semantic planner. Distinguish poor acquisition from disagreement.
          let q=state["question"].getStr()
          if m.dossier(state)["distinctVerifiedSources"].getInt()<2:
            state.queueQuery(q & " primary sources",m.limits)
          state.queueQuery(q & " conflicting evidence limitations",m.limits)
      if state["queries"].len==count:
        state["outcome"] = %(if count>=m.limits.queries: "query_budget" else: "search_exhausted")
        break
      a.save(state)
      continue
    let row=state["queries"][queryIdx]
    row["status"] = %"attempted"
    let receipt=await dispatchResearch(a,state,"webSearch",
      %*{"query":row["query"].getStr(),"limit":m.limits.candidatesPerQuery})
    if receipt["status"].getStr()=="unresolved_operation": break
    if receipt["status"].getStr()=="ok" and receipt["data"]{"candidates"}!=nil and
        receipt["data"]["candidates"].kind==JArray and receipt["data"]{"evidence"}!=nil and
        receipt["data"]["evidence"].kind==JBool and
        not receipt["data"]["evidence"].getBool():
      row["status"] = %(if receipt["data"]["candidates"].len==0: "empty" else: "searched")
      for candidate in receipt["data"]["candidates"]:
        let url=candidate{"url"}.getStr()
        let identity=canonicalUrl(url)
        var duplicate=false
        for prior in state["candidates"]:
          if prior["canonical"].getStr()==identity: duplicate=true
        if not duplicate:
          state["candidates"].add(%*{"url":url,"canonical":identity,"query":row["query"],
            "title":candidate{"title"}.getStr(),"status":"pending"})
    else:
      row["status"] = %"failed"
      state["failures"].add(%*{"stage":"search","query":row["query"],"status":receipt["status"]})
    state["pending"]=newJNull()
    a.save(state)
    if a.journal.indeterminateActions.len>0:
      state["outcome"] = %"unresolved_operation"
      break
  a.save(state)
  return $m.dossier(state)

proc researchModule*(search:WebSearchBackend, acquisition:WebAcquireBackend = nil,
    scope="web-research", limits=defaultResearchLimits(), refiner:ResearchRefiner=nil,
    channels=operatorChannels):ControlModule =
  ## Explicit opt-in; fresh store over the existing agent backend per assembly.
  ## With search alone only /research is declared. No interface dependency.
  limits.validate()
  if search==nil or scope.strip().len==0: raise newException(ValueError,"Research backend/scope required")
  operatorModule(proc():ModuleInstance =
    let m=ResearchModuleState(scope:scope,limits:limits,refiner:refiner)
    result.attach=proc(a:Agent) =
      if a.tools.hasTool("webSearch") or (acquisition!=nil and a.tools.hasTool("webAcquire")):
        raise newException(ValueError,"Research tool name already registered")
      m.sessionId=a.session.sessionId
      m.store=newAutonomousContextStore(storage=a.storage,defaultSessionId=m.sessionId)
      m.store.rebuildIndex()
      a.tools.register(webSearchTool(search))
      if acquisition!=nil:
        a.tools.register(webAcquireTool(acquisition,m.store,proc():int64=nowUnixMs(),scope,
          maxBodyBytes=limits.maxSourceBytes))
    result.commands.add(declareControl[string]("research","Search candidate sources (not evidence)",channels,
      proc(a:Agent,q:string,ch:ControlMode):Future[string] {.async.} =
        a.requireModuleIdle()
        if a.getToolSecurity("webSearch")==secCognitif:
          raise newException(ValueError,"Cognitive supervisor requires explicit host workflow")
        let owner=a.journal.newRunId()
        if not a.session.tryAcquireSessionRun(owner): raise newException(ValueError,"Research session busy")
        defer: a.session.releaseSessionRun(owner)
        await a.ensureSessionStarted(lockOwner=owner)
        let reply=await a.dispatchToolCall(ToolCall(id:a.journal.newActionId("search"),name:"webSearch",
          arguments: $(%*{"query":q,"limit":limits.candidatesPerQuery})),q,owner,decisionSource="operator_research")
        if reply.state!=asCompleted: raise newException(ValueError,"Search failed: " & $reply.state)
        return reply.rawOutput, accepts=validQuery))
    if acquisition!=nil:
      result.commands.add(declareControl[string]("research-collect","Collect and verify web evidence (no semantic synthesis)",channels,
        proc(a:Agent,q:string,ch:ControlMode):Future[string] {.async.} =
          return await m.researchRun(a,q,false),accepts=validQuery))
      result.commands.add(declareCommand("research-resume","Resume web investigation checkpoint",channels,
        proc(a:Agent,ch:ControlMode):Future[string] {.async.} =
          return await m.researchRun(a,"",true)))
      result.commands.add(declareQuery("research-status","Inspect current research dossier",channels,
        proc(a:Agent):string =
          let state=a.load()
          if state==nil: return "{}"
          m.store.rebuildIndex()
          $m.dossier(state)))
    )
