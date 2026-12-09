## Optional web investigation composition, no implicit provider or network backend.
## All I/O goes through existing tool dispatch and existing snapshot store.
import std/[json, strutils, uri, options, monotimes, times, tables, os]
from std/unicode import validateUtf8
import ../core/[runtime, execution, security]
import ../memory/session
import ../storage/backend
import ../runtime/[journal, errors]
import ../messages
import ../providers/base
import ../utils/[async_compat, provider_send_registry]
import ../tools/[registry, web_search, composition_contract]
import ../context/[store_contract, evidence]
import ../controls/declarations
import ../cognition/catalog
import ./research_cognition
export research_cognition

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
    cognition: ResearchCognition
    sessionId: string
    agentBusy: bool
    followAgentProvider: bool
    defaultPolicy: ResearchCognition
  ResearchProviderBinding = ref object of ControlBinding
    provider: LLMProvider

const
  ResearchFact = "_nimagent.research.web.v1"
  DefaultResearchSearchEndpoint* = "http://127.0.0.1:8080/search"
  ResearchSearchEndpointEnv* = "NIMAGENT_SEARCH_ENDPOINT"

proc configuredResearchProvider(a: Agent): LLMProvider =
  ## Read the complete host configuration, not installation order.
  if a.config.control.isSome:
    for module in a.config.control.get.modules:
      if module.binding of ResearchProviderBinding:
        if result != nil:
          raise newException(ValueError,"Duplicate research provider configuration")
        result = ResearchProviderBinding(module.binding).provider

method install(binding: ResearchProviderBinding, agent: Agent): seq[ControlDeclaration] =
  discard configuredResearchProvider(agent)
  @[]

proc deepResearchProvider*(provider: LLMProvider): ControlModule =
  ## An inert, agent-local provider override, not a global setter or tool grant.
  if provider == nil or provider.modelSelectionId().len == 0:
    raise newException(ValueError,"Configured research provider requires stable model identity")
  ControlModule(binding: ResearchProviderBinding(provider:provider))

proc defaultSearchBackend(): WebSearchBackend =
  ## The standard route is a local SearXNG service, not an implicit public
  ## third-party search account. A host environment override may use a public
  ## endpoint. The only implicit private destination is literal IPv4 loopback.
  let endpoint = getEnv(ResearchSearchEndpointEnv, DefaultResearchSearchEndpoint)
  let parsed = parseUri(endpoint)
  searxngWebSearchBackend(endpoint,
    allowPrivateNetworks = parsed.scheme == "http" and parsed.hostname == "127.0.0.1")

proc resolveDeepPolicy(templatePolicy: ResearchCognition, provider: LLMProvider): ResearchCognition =
  if provider == nil:
    raise newException(ValueError,"Deep research needs the agent provider or deepResearchProvider")
  let known = provider.knownContextTokens()
  let window = if templatePolicy.contextTokens == 0:
      (if known > 0: min(8192,known) else: 8192)
    else: templatePolicy.contextTokens
  let output = if templatePolicy.outputTokens == 0: min(1536,window div 2)
               else: templatePolicy.outputTokens
  researchCognition(provider, maxDecisions=templatePolicy.maxDecisions,
    contextTokens=window, outputTokens=output, tokenBudget=templatePolicy.tokenBudget,
    passageReads=templatePolicy.passageReads)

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


proc boundedText(n:JsonNode, maxBytes:int):bool =
  n!=nil and n.kind==JString and n.getStr().strip().len>0 and
    n.getStr().len<=maxBytes and validateUtf8(n.getStr())<0

proc citationRead(m:ResearchModuleState,state,citation:JsonNode):FragmentReadResult =
  ## Exact passage only, from this investigation, not arbitrary store entries.
  let frag=citation{"fragmentId"}.getStr()
  let rev=citation{"revision"}.getStr()
  let lo=citation{"startLine"}.getInt()
  let hi=citation{"endLine"}.getInt()
  if lo<1 or hi<lo or hi-lo>=60 or not boundedText(citation{"quote"},4096): return FragmentReadResult(status:frsNotFound)
  var found=false
  var source,digest:string
  for row in state["sources"]:
    if row{"fragmentId"}.getStr()==frag and row{"revision"}.getStr()==rev and
        lo>=row{"startLine"}.getInt() and hi<=row{"endLine"}.getInt() and m.verified(row):
      found=true
      source=row["source"].getStr()
      digest=row["contentSha256"].getStr()
      break
  if not found: return FragmentReadResult(status:frsNotFound)
  let got=m.store.getFragment(frag,rev,@[m.scope],startLine=lo,maxLines=hi-lo+1,maxBytes=MaxWebExcerptBytes)
  if got.status!=frsOk or got.meta.sourceUri!=source or got.meta.contentSha256!=digest or
      got.returnedRange.startLine!=lo or got.returnedRange.endLine!=hi or
      got.returnedRange.lastLineTruncated or citation["quote"].getStr() notin got.content:
    return FragmentReadResult(status:frsNotFound)
  got

proc currentFindings(m:ResearchModuleState,state:JsonNode):JsonNode =
  ## Revalidate every material claim against current source revisions.
  ## The ledger records proof dependencies, not semantic truth.
  result=newJArray()
  let findings=state{"findings"}
  if findings==nil or findings.kind!=JArray: return
  let ledger=newEvidenceLedger()
  for row in findings:
    var item=copy(row)
    var deps:seq[EvidenceDependency]
    var metas:seq[EvidenceFragmentMeta]
    var stale=false
    for cit in row["citations"]:
      let got=m.citationRead(state,cit)
      if got.status!=frsOk:
        stale=true
      else:
        discard ledger.observeSourceRevision(got.meta)
        deps.add(EvidenceDependency(fragmentId:got.meta.fragmentId,sourceUri:got.meta.sourceUri,
          requiredRevision:got.meta.revision))
        metas.add(got.meta)
    let facet=row["facet"].getInt()
    let status=row["status"].getStr()
    if stale:
      item["status"] = %"needs_reverification"
      item["statement"] = %"Previous finding withheld: cited evidence is unavailable or revised."
    else:
      if status=="contested" and metas.len>=2:
        var other = -1
        for i in 1..<metas.len:
          if metas[i].fragmentId!=metas[0].fragmentId and metas[i].contentSha256!=metas[0].contentSha256:
            other=i
            break
        if other>=0:
          discard ledger.openContradiction(ContradictionEntry(contradictionId:"research_conflict_" & $facet,
            topic: $facet,leftFragmentId:metas[0].fragmentId,leftSourceUri:metas[0].sourceUri,
            leftRevision:metas[0].revision,rightFragmentId:metas[other].fragmentId,
            rightSourceUri:metas[other].sourceUri,rightRevision:metas[other].revision,
            summary:row["statement"].getStr()))
      let c=ledger.recordConclusion(EvidenceConclusion(conclusionId:"research_facet_" & $facet,
        criterion: $facet,statement:item["statement"].getStr(),dependencies:deps,
        status:(if status=="supported":csSupported elif status=="contested":csContradicted else:csInsufficientEvidence)))
      item["dependencyStatus"] = %($c.status)
      # A contradiction may affect a previously supported claim.
    result.add(item)
  # Recompute after all contradictions have been registered.
  for row in result:
    let id="research_facet_" & $row["facet"].getInt()
    if ledger.conclusions.hasKey(id):
      let c=ledger.conclusions[id]
      row["dependencyStatus"] = %($c.status)
      if c.status==csContradicted and row["status"].getStr()=="supported":
        row["status"] = %"contested"
        row["statement"] = %"Evidence also participates in an open contradiction; review this finding."
  
proc synthesis(m:ResearchModuleState,state:JsonNode):JsonNode =
  let findings=m.currentFindings(state)
  var markdown="# Research findings\n\n"
  var covered=0
  var contested=0
  for i in 0..<state["facets"].len:
    let facet=state["facets"][i]
    markdown.add("## " & facet["question"].getStr() & "\n\n")
    var present=false
    for row in findings:
      if row["facet"].getInt()!=i: continue
      present=true
      let status=row["status"].getStr()
      if status=="supported": inc covered
      if status=="contested": inc contested
      markdown.add("**" & status & "**: " & row["statement"].getStr() & "\n\n")
      if status!="needs_reverification":
        for cit in row["citations"]:
          let got=m.citationRead(state,cit)
          if got.status==frsOk:
            markdown.add("- " & got.meta.sourceUri & " (revision " & got.meta.revision &
              ", lines " & $cit["startLine"].getInt() & "-" & $cit["endLine"].getInt() & "): " &
              cit["quote"].getStr() & "\n")
        markdown.add("\n")
    if not present: markdown.add("**unknown**: no validated assessment.\n\n")
  markdown.add("Outcome: " & state["outcome"].getStr() &
    ". Semantic assessments are model judgments; exact citations establish provenance, not truth.\n")
  %*{"findings":findings,"supportedFacets":covered,"contestedFacets":contested,
    "totalFacets":state["facets"].len,"markdown":markdown}

proc acceptFindings(m:ResearchModuleState,state:JsonNode,d:ResearchDecision):bool =
  let rows=d.data{"findings"}
  if rows==nil or rows.kind!=JArray or rows.len!=state["facets"].len: return false
  var seen:seq[int]
  for row in rows:
    if row.kind!=JObject or row{"facet"}==nil or row["facet"].kind!=JInt or
        not boundedText(row{"statement"},4096): return false
    let idx=row["facet"].getInt()
    if idx<0 or idx>=state["facets"].len or idx in seen: return false
    seen.add(idx)
    let status=row{"status"}.getStr()
    let cites=row{"citations"}
    if status notin ["supported","contested","unknown"] or cites==nil or
        cites.kind!=JArray or cites.len>8: return false
    if status=="unknown" and cites.len!=0: return false
    if status!="unknown" and cites.len==0: return false
    var hashes:seq[string]
    for cit in cites:
      if cit.kind!=JObject: return false
      let got=m.citationRead(state,cit)
      if got.status!=frsOk: return false
      var admitted=false
      for admittedRef in d.manifest.includedFragments:
        if admittedRef.fragmentId==got.meta.fragmentId and admittedRef.revision==got.meta.revision and
            admittedRef.sourceUri==got.meta.sourceUri and admittedRef.scope==m.scope and admittedRef.completeLines and
            admittedRef.startLine<=cit["startLine"].getInt() and admittedRef.endLine>=cit["endLine"].getInt():
          admitted=true
      if not admitted: return false
      if got.meta.contentSha256 notin hashes: hashes.add(got.meta.contentSha256)
    if status=="contested" and hashes.len<2: return false
  state["findings"]=copy(rows)
  true

proc addTargetedPassage(m:ResearchModuleState,state,next:JsonNode):bool =
  let frag=next{"fragmentId"}.getStr()
  let rev=next{"revision"}.getStr()
  let lo=next{"startLine"}.getInt()
  let count=next{"maxLines"}.getInt()
  if lo<1 or lo>high(int)-100 or count notin 1..60: return false
  var origin:JsonNode
  for row in state["sources"]:
    if row{"fragmentId"}.getStr()==frag and row{"revision"}.getStr()==rev and m.verified(row):
      if origin==nil: origin=row
      if lo>=row["startLine"].getInt() and lo+count-1<=row["endLine"].getInt(): return false
  if origin==nil: return false
  let got=m.store.getFragment(frag,rev,@[m.scope],startLine=lo,maxLines=count,maxBytes=MaxWebExcerptBytes)
  if got.status!=frsOk or got.returnedRange.lastLineTruncated or
      got.returnedRange.startLine!=lo or got.returnedRange.endLine<lo or got.content.strip().len==0:
    return false
  var row=copy(origin)
  row["startLine"] = %lo
  row["endLine"] = %got.returnedRange.endLine
  row["excerpt"] = %got.content.strip()
  if not m.verified(row): return false
  state["sources"].add(row)
  true
 
proc dossier(m:ResearchModuleState, state:JsonNode):JsonNode =
  result = copy(state)
  var hashes,seenSources:seq[string]
  var count=0
  for row in result["sources"]:
    let ok = m.verified(row)
    row["verified"] = %ok
    let digest = row{"contentSha256"}.getStr()
    let source=row{"source"}.getStr()
    let repeated=ok and source in seenSources
    let duplicate = ok and not repeated and digest in hashes
    row["mirror"] = %duplicate
    row["additionalPassage"] = %repeated
    if ok:
      if not repeated: seenSources.add(source)
      if digest notin hashes:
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
  if state{"mode"}.getStr()=="deep":
    let report=m.synthesis(state)
    result["synthesis"]=report
    result["findings"]=report["findings"]
    result["semanticConclusion"] = %"model_assessed_with_verified_citations"
    result["coverage"] = %"facet_assessment"
    if report["supportedFacets"].getInt()!=report["totalFacets"].getInt() or stale:
      result["coverage"] = %"partial_or_contested"
    if report["findings"].len==0:
      result["semanticConclusion"] = %"not_assessed"
      result["coverage"] = %"partial_or_contested"
    if stale and result["outcome"].getStr()=="model_assessed_complete":
      result["outcome"] = %"needs_reverification"

proc save(a:Agent,state:JsonNode) =
  a.session.setFact(ResearchFact,$state)

proc load(a:Agent):JsonNode =
  let raw = a.session.getFact(ResearchFact)
  if raw.len==0: return nil
  result=parseJson(raw)
  if result.kind!=JObject or result{"version"}.getInt()!=1 or
      result{"session"}.getStr()!=a.session.sessionId:
    raise newException(ValueError,"Invalid research checkpoint")

proc dispatchResearch(a:Agent, state:JsonNode, name:string, args:JsonNode,
    child:ChildDispatch=nil):Future[JsonNode] {.async.} =
  # Never silently invoke a paid cognitive supervisor. Respect its policy by
  # refusing rather than lowering the security level.
  if a.getToolSecurity(name)==secCognitif:
    return %*{"status":"cognitive_supervisor_requires_explicit_host_workflow"}
  let id = a.journal.newActionId("research")
  state["pending"] = %*{"id":id,"tool":name,"arguments":args}
  a.save(state) # write-ahead; an interrupted operation is never replayed
  if child!=nil:
    # A model-triggered investigation MUST use the parent's governed composition
    # dispatch. It does not acquire a second lock or call raw tool actions.
    try:
      let receipt=await child(name,args)
      if not receipt.ok:
        return %*{"status":"child_not_completed"}
      try:
        return %*{"status":"ok","data":parseJson(receipt.output)}
      except CatchableError:
        return %*{"status":"invalid_receipt"}
    except ToolOutcomeUnknownError:
      state["outcome"] = %"unresolved_operation"
      a.save(state)
      return %*{"status":"unresolved_operation"}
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

proc acquisitionCapacity(m:ResearchModuleState,state:JsonNode):int =
  min(m.limits.acquisitions-state["acquisitions"].getInt(),
    (m.limits.totalSourceBytes-state["reservedSourceBytes"].getInt()) div m.limits.maxSourceBytes)

proc rejectProposal(a:Agent,state:JsonNode,reason:string):bool =
  ## A bounded new decision, not a replay of the failed action. Preserve
  ## findings already validated in this turn. All normal budgets still apply.
  let count=state{"consecutiveRejectedProposals"}.getInt()+1
  state["consecutiveRejectedProposals"] = %count
  state["lastRejectedProposal"] = %*{"code":reason,"decision":state["decisions"]}
  state["decisionsLog"][^1]["disposition"] = %"rejected"
  state["decisionsLog"][^1]["rejection"] = %reason
  if count>=2:
    state["outcome"] = %"strategy_stalled"
  a.save(state)
  count<2

proc cognitiveStep(m:ResearchModuleState,a:Agent,state:JsonNode,deadline:MonoTime,
    activeParentRunId=""):Future[bool] {.async.} =
  ## Each model call reserves its full window before dispatch, regardless of
  ## reported usage. The existing session inference/HTTP budgets also apply.
  let c=m.cognition
  # The investigation shares session ceilings. Leave one available reservation
  # for the outer response when a finite ceiling exists. This is a conservative
  # reservation check, not a guarantee of successful final HTTP delivery.
  if activeParentRunId.len>0:
    let sends=a.session.providerSends
    let posts=a.session.providerPosts
    if (sends!=nil and sends.maxPosts>0 and sends.reservedCount()>=sends.maxPosts-1) or
        (posts!=nil and posts.maxPosts>0 and posts.reservedCount()>=posts.maxPosts-1):
      state["outcome"] = %"parent_inference_reserve"
      return false
  if state["decisions"].getInt()>=c.maxDecisions or
      state["reservedTokens"].getInt()>c.tokenBudget-c.contextTokens:
    state["outcome"] = %"cognitive_budget"
    return false
  let remaining=max(0'i64,state["deadlineMs"].getBiggestInt()-nowUnixMs())
  if remaining<=0 or getMonoTime()>=deadline:
    state["outcome"] = %"elapsed_limit"
    return false
  let planning=state["facets"].len==0
  state["decisions"] = %(state["decisions"].getInt()+1)
  state["reservedTokens"] = %(state["reservedTokens"].getInt()+c.contextTokens)
  state["pending"] = %*{"tool":"research_inference","decision":state["decisions"]}
  a.save(state)
  let decisionState=copy(state)
  decisionState["findings"]=m.currentFindings(state)
  let d=await c.decideResearch(a,m.store,decisionState,m.scope,planning,int(remaining),activeParentRunId)
  if state{"inferenceReceipts"}==nil: state["inferenceReceipts"]=newJArray()
  state["inferenceReceipts"].add(%*{"decision":state["decisions"],
    "phase":(if planning:"plan" else:"assess"),"manifestId":d.manifest.manifestId,
    "estimatedInputTokens":d.manifest.estimatedPromptTokens,"elapsedMs":d.elapsedMs,
    "replyReceived":d.replyReceived,"usage":(if d.usage==nil:newJNull() else:d.usage),
    "failure":d.failure})
  state["pending"]=newJNull()
  if d.failure.len>0:
    state["outcome"] = %d.failure
    a.save(state)
    return false
  if planning:
    let facets=d.data{"facets"}
    if facets==nil or facets.kind!=JArray or facets.len notin 1..min(8,m.limits.queries):
      state["outcome"] = %"invalid_research_plan"
      return false
    var questions,queries:seq[string]
    for facet in facets:
      if facet.kind!=JObject or not boundedText(facet{"question"},1024) or
          not boundedText(facet{"query"},MaxWebQueryBytes) or
          facet["question"].getStr().toLowerAscii() in questions or
          facet["query"].getStr().toLowerAscii() in queries:
        state["outcome"] = %"invalid_research_plan"
        return false
      questions.add(facet["question"].getStr().toLowerAscii())
      queries.add(facet["query"].getStr().toLowerAscii())
    state["facets"]=copy(facets)
    for facet in facets: state.queueQuery(facet["query"].getStr(),m.limits)
    a.save(state)
    return true
  if not m.acceptFindings(state,d):
    state["outcome"] = %"invalid_or_unadmitted_citation"
    return false
  let next=d.data{"next"}
  if next==nil or next.kind!=JObject or not boundedText(next{"reason"},2048):
    state["outcome"] = %"invalid_research_next"
    return false
  let kind=next{"kind"}.getStr()
  state["decisionsLog"].add(%*{"kind":kind,"reason":next["reason"],
    "manifestId":d.manifest.manifestId,"proposal":next})
  if kind=="finish":
    state["decisionsLog"][^1]["disposition"] = %"accepted"
    let report=m.synthesis(state)
    state["outcome"] = %(if report["supportedFacets"].getInt()==state["facets"].len:
      "model_assessed_complete" else: "partial_or_contested")
    return false
  let idx=next{"facet"}.getInt(-1)
  if idx<0 or idx>=state["facets"].len:
    state["outcome"] = %"invalid_research_next"
    return false
  case kind
  of "search":
    if m.acquisitionCapacity(state)<=0:
      return rejectProposal(a,state,"acquisition_budget")
    if state["queries"].len>=m.limits.queries:
      return rejectProposal(a,state,"query_budget")
    let before=state["queries"].len
    state.queueQuery(next{"query"}.getStr(),m.limits)
    if state["queries"].len==before:
      return rejectProposal(a,state,"duplicate_or_invalid_query")
  of "passage":
    if state["passageReads"].getInt()>=c.passageReads:
      return rejectProposal(a,state,"passage_budget")
    state["passageReads"] = %(state["passageReads"].getInt()+1)
    if not m.addTargetedPassage(state,next):
      return rejectProposal(a,state,"invalid_or_repeated_passage")
  of "acquire":
    if m.acquisitionCapacity(state)<=0:
      return rejectProposal(a,state,"acquisition_budget")
    if next{"candidate"}==nil or next["candidate"].kind!=JInt:
      return rejectProposal(a,state,"invalid_candidate")
    let index=next["candidate"].getInt(-1)
    if index notin d.visibleCandidates or index<0 or index>=state["candidates"].len or
        state["candidates"][index]["status"].getStr()!="deferred":
      return rejectProposal(a,state,"candidate_not_offered")
    state["candidates"][index]["status"] = %"pending"
  else:
    state["outcome"] = %"invalid_research_next"
    return false
  state["decisionsLog"][^1]["disposition"] = %"accepted"
  state["consecutiveRejectedProposals"] = %0
  state["lastRejectedProposal"] = newJNull()
  a.save(state)
  true

proc researchRun(m:ResearchModuleState,a:Agent,question:string,resume:bool,deep=false,
    parentRunId="",child:ChildDispatch=nil):Future[string] {.async.} =
  let nested=child!=nil
  if nested:
    if parentRunId.len==0 or resume or not deep or not a.session.isSessionRunBusy:
      raise newException(ValueError,"Research requires an active parent ReAct composition")
  else:
    a.requireModuleIdle()
  if a.session.sessionId!=m.sessionId: raise newException(ValueError,"Research session changed; reassemble module")
  let owner=if nested:parentRunId else:a.journal.newRunId()
  if not nested and not a.session.tryAcquireSessionRun(owner):
    raise newException(ValueError,"Research session busy")
  defer:
    if not nested: a.session.releaseSessionRun(owner)
  if m.followAgentProvider:
    m.cognition=resolveDeepPolicy(m.defaultPolicy,a.provider)
  var state=a.load()
  m.store.rebuildIndex()
  if resume:
    if state==nil: raise newException(ValueError,"No research checkpoint")
    if state["limits"]!=limitsJson(m.limits) or state["scope"].getStr()!=m.scope:
      raise newException(ValueError,"Research policy changed; checkpoint refused")
    if state{"mode"}.getStr()=="deep" and state{"cognition"}!=m.cognition.cognitionIdentity():
      raise newException(ValueError,"Research model or cognitive budget changed; checkpoint refused")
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
    if nested: state["parentRunId"] = %parentRunId
    if deep:
      if m.cognition.provider==nil: raise newException(ValueError,"Deep research needs explicit cognition")
      state["mode"] = %"deep"
      state["cognition"]=m.cognition.cognitionIdentity()
      state["facets"]=newJArray()
      state["findings"]=newJArray()
      state["decisionsLog"]=newJArray()
      state["inferenceReceipts"]=newJArray()
      state["decisions"] = %0
      state["reservedTokens"] = %0
      state["passageReads"] = %0
      state["consecutiveRejectedProposals"] = %0
      state["lastRejectedProposal"] = newJNull()
    else:
      state["mode"] = %"collect"
      state.queueQuery(question,m.limits)
    a.save(state)
  let remaining=max(0'i64,state["deadlineMs"].getBiggestInt()-nowUnixMs())
  let deadline=getMonoTime()+initDuration(milliseconds=min(remaining,int64(m.limits.elapsedMs)))
  # Session hooks, if present, must acquire/reuse our run owner. Their policy is
  # the host's, not invented by research; normal dispatch still governs tools.
  if not nested: await a.ensureSessionStarted(lockOwner=owner)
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
        if state{"mode"}.getStr()=="deep":
          for row in state["candidates"]:
            if row["status"].getStr()=="pending": row["status"] = %"acquisition_budget"
          a.save(state)
          continue
        state["outcome"] = %"acquisition_budget"
        break
      let row=state["candidates"][next]
      state["acquisitions"] = %(state["acquisitions"].getInt()+1)
      state["reservedSourceBytes"] = %(state["reservedSourceBytes"].getInt()+m.limits.maxSourceBytes)
      row["status"] = %"attempted"
      let initialLines=if state{"mode"}.getStr()=="deep":12 else:100
      let receipt=await dispatchResearch(a,state,"webAcquire",%*{"url":row["url"].getStr(),"startLine":1,"maxLines":initialLines},child)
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
      if state{"mode"}.getStr()=="deep":
        if not (await m.cognitiveStep(a,state,deadline,parentRunId)): break
        continue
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
      %*{"query":row["query"].getStr(),"limit":m.limits.candidatesPerQuery},child)
    if receipt["status"].getStr()=="unresolved_operation": break
    if receipt["status"].getStr()=="ok" and receipt["data"]{"candidates"}!=nil and
        receipt["data"]["candidates"].kind==JArray and receipt["data"]{"evidence"}!=nil and
        receipt["data"]["evidence"].kind==JBool and
        not receipt["data"]["evidence"].getBool():
      row["status"] = %(if receipt["data"]["candidates"].len==0: "empty" else: "searched")
      var fresh=0
      var duplicates=0
      var automatic=0
      let deepMode=state{"mode"}.getStr()=="deep"
      # Reserve one slot from the initial discovery stage when capacity permits.
      # Subsequent refinement queries may spend the reserve. Limit eager reads
      # to two per query; all remaining candidates can be selected explicitly.
      let capacity=m.acquisitionCapacity(state)
      let totalCapacity=min(m.limits.acquisitions,m.limits.totalSourceBytes div m.limits.maxSourceBytes)
      let initialStage=deepMode and state["decisionsLog"].len==0
      let reserve=if initialStage and totalCapacity>1:1 else:0
      # Distribute initial reads across planned facets, not just the first query.
      let remainingInitial=if initialStage:state["queries"].len-queryIdx else:1
      let allowance=if deepMode:
        min(2,max(0,capacity-reserve) div max(1,remainingInitial)) else:m.limits.candidatesPerQuery
      for candidate in receipt["data"]["candidates"]:
        let url=candidate{"url"}.getStr()
        let identity=canonicalUrl(url)
        var duplicate=false
        for prior in state["candidates"]:
          if prior["canonical"].getStr()==identity: duplicate=true
        if duplicate:
          inc duplicates
        else:
          inc fresh
          let eager=not deepMode or automatic<allowance
          if eager: inc automatic
          state["candidates"].add(%*{"url":url,"canonical":identity,"query":row["query"],
            "title":candidate{"title"}.getStr(),"status":(if eager:"pending" else:"deferred")})
      row["newCandidates"] = %fresh
      row["duplicateCandidates"] = %duplicates
      row["automaticAcquisitions"] = %automatic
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

const AgentResearchTool* = "researchDeep"

proc activeResearchParent(a:Agent,runId:string):bool =
  # Deliberately only ordinary ReAct. TaskPolicy runs have separate inference
  # budgets and cannot use this binding until those budgets are composed.
  if runId.len==0 or not a.session.isSessionRunBusy: return false
  for i in countdown(a.journal.events.high,0):
    let ev=a.journal.events[i]
    if ev.runId!=runId: continue
    if ev.kind in {jekRunCompleted,jekRunFailed,jekTaskSuspended}: return false
    if ev.kind==jekRunStarted:
      return ev.attributes!=nil and ev.attributes{"mode"}.getStr()=="emReAct"

proc installAgentResearch(m:ResearchModuleState,a:Agent) =
  let schema = %*{"type":"object","required":["question"],"additionalProperties":false,
    "properties":{"question":{"type":"string","minLength":1,"maxLength":MaxWebQueryBytes}}}
  let description = "Investigate a bounded question using actual web search, acquired sources and a dedicated research model. " &
    "Requires host approval; at most one investigation in this ReAct run. Use the resulting coverage, findings and citations; partial is not complete."
  # This native owner is an approval gate only. It must run through the ordinary
  # dispatcher before the composition can spend inference or acquisition budget.
  a.tools.register(Tool(name:AgentResearchTool,owner:"web_research",description:description,
    schema:schema.copy(),securityLevel:secStandard,
    permissions:{tpReadOnly,tpNoNetwork,tpRequiresConfirmation},mandatoryConfirmation:true,
    requiresResolvedActions:true,
    authorizeArgs:proc(args:JsonNode):string =
      if not validQuery(args{"question"}.getStr()): return "Invalid research question"
      if a.hasCognition and not a.cognitiveMethodAllowed(cgmResearch):
        return "Research method denied by cognitive policy"
      "",
    action:proc(args:JsonNode):Future[string] {.async.} =
      return $(%*{"approved":true})))
  let invoke=proc(sessionId,runId:string,args:JsonNode,call:ChildDispatch):Future[JsonNode] {.async.} =
    if sessionId!=m.sessionId or not activeResearchParent(a,runId):
      return %*{"status":"invalid_start","reason":"active_react_required"}
    if m.agentBusy: return %*{"status":"busy"}
    if a.hasCognition and not a.cognitiveMethodAllowed(cgmResearch):
      return %*{"status":"invalid_start","reason":"cognitive_policy_denied"}
    if a.getToolSecurity(AgentResearchTool)==secCognitif or
        a.getToolSecurity("webSearch")==secCognitif or a.getToolSecurity("webAcquire")==secCognitif:
      return %*{"status":"invalid_start","reason":"cognitive_supervisor_requires_explicit_host_workflow"}
    let previous=a.load()
    if previous!=nil:
      if previous{"parentRunId"}.getStr()==runId:
        return %*{"status":"invalid_start","reason":"research_already_invoked_in_run"}
      if previous["pending"].kind!=JNull or previous["outcome"].getStr() in ["running","cancelled"]:
        return %*{"status":"invalid_start","reason":"research_checkpoint_requires_host_resume"}
    m.agentBusy=true
    defer: m.agentBusy=false
    let gate=await call(AgentResearchTool,args)
    if not gate.ok:
      return %*{"status":"step_failed","reason":"research_approval_denied","ownerCompleted":false}
    let question=args["question"].getStr()
    let dossier=parseJson(await m.researchRun(a,question,false,deep=true,parentRunId=runId,child=call))
    if dossier["outcome"].getStr()=="unresolved_operation":
      raise newException(ToolOutcomeUnknownError,"Research operation requires reconciliation")
    # Keep the standard composition projection: large raw dossiers may be
    # externalized; compact outcome/coverage survive in the public envelope.
    return %*{"status":"completed","ownerCompleted":true,
      "researchOutcome":dossier["outcome"],"coverage":dossier["coverage"],
      "parentRunId":runId,"decisions":dossier["decisions"],"results":[dossier]}
  a.metaBindings.add(MetaBinding(name:"agent_deep_research",owner:AgentResearchTool,
    description:description,schema:schema,invoke:invoke))

proc researchModuleImpl(search:WebSearchBackend, acquisition:WebAcquireBackend,
    scope:string, limits:ResearchLimits, refiner:ResearchRefiner,
    channels:set[ControlMode], cognition:ResearchCognition, agentCallable:bool,
    standardDeep=false):ControlModule =
  ## Explicit opt-in; fresh store over the existing agent backend per assembly.
  ## With search alone only /research is declared. No interface dependency.
  limits.validate()
  if not standardDeep and agentCallable and (cognition.provider==nil or acquisition==nil):
    raise newException(ValueError,"Agent-callable research requires explicit cognitive provider and acquisition")
  if (not standardDeep and search==nil) or scope.strip().len==0: raise newException(ValueError,"Research backend/scope required")
  if not standardDeep and cognition.provider!=nil:
    if acquisition==nil or refiner!=nil:
      raise newException(ValueError,"Deep research requires acquisition and its own cognitive policy")
    discard researchCognition(cognition.provider,cognition.maxDecisions,cognition.contextTokens,
      cognition.outputTokens,cognition.tokenBudget,cognition.passageReads)
  operatorModule(proc():ModuleInstance =
    let m=ResearchModuleState(scope:scope,limits:limits,refiner:refiner,cognition:cognition)
    result.attach=proc(a:Agent) =
      let actualSearch=if standardDeep and search==nil: defaultSearchBackend() else: search
      let actualAcquire=if standardDeep and acquisition==nil:
          httpWebAcquireBackend(maxBytes=limits.maxSourceBytes)
        else: acquisition
      if standardDeep:
        let configured=configuredResearchProvider(a)
        if cognition.provider!=nil and configured!=nil:
          raise newException(ValueError,"Choose either direct research provider or deepResearchProvider, not both")
        let selected=if cognition.provider!=nil: cognition.provider
                     elif configured!=nil: configured
                     else: a.provider
        m.defaultPolicy=cognition
        m.followAgentProvider=cognition.provider==nil and configured==nil
        m.cognition=resolveDeepPolicy(cognition,selected)
      if a.tools.hasTool("webSearch") or (actualAcquire!=nil and a.tools.hasTool("webAcquire")) or
          (agentCallable and a.tools.hasTool(AgentResearchTool)):
        raise newException(ValueError,"Research tool name already registered")
      m.sessionId=a.session.sessionId
      m.store=newAutonomousContextStore(storage=a.storage,defaultSessionId=m.sessionId)
      m.store.rebuildIndex()
      a.tools.register(webSearchTool(actualSearch))
      if actualAcquire!=nil:
        a.tools.register(webAcquireTool(actualAcquire,m.store,proc():int64=nowUnixMs(),scope,
          maxBodyBytes=limits.maxSourceBytes))
      if agentCallable: m.installAgentResearch(a)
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
    if standardDeep or acquisition!=nil:
      result.commands.add(declareControl[string]("research-collect","Collect and verify web evidence (no semantic synthesis)",channels,
        proc(a:Agent,q:string,ch:ControlMode):Future[string] {.async.} =
          return await m.researchRun(a,q,false),accepts=validQuery))
      if standardDeep or cognition.provider!=nil:
        result.commands.add(declareControl[string]("research-deep","Evidence-driven cognitive investigation with sourced findings",channels,
          proc(a:Agent,q:string,ch:ControlMode):Future[string] {.async.} =
            return await m.researchRun(a,q,false,deep=true),accepts=validQuery))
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


proc researchModule*(search:WebSearchBackend, acquisition:WebAcquireBackend = nil,
    scope="web-research", limits=defaultResearchLimits(), refiner:ResearchRefiner=nil,
    channels=operatorChannels, cognition=ResearchCognition(), agentCallable=false):ControlModule =
  researchModuleImpl(search,acquisition,scope,limits,refiner,channels,cognition,agentCallable)

proc deepResearchModule*(search: WebSearchBackend = nil, acquisition: WebAcquireBackend = nil,
    provider: LLMProvider = nil, scope = "web-research", limits = defaultResearchLimits(),
    channels = operatorChannels, agentCallable = true,
    maxDecisions = 8, contextTokens = 0, outputTokens = 0,
    tokenBudget = 65536, passageReads = 12): ControlModule =
  ## Standard composition. All omitted resources use the local/default policy.
  ## No network or provider call at construction. Explicit provider or separate
  ## deepResearchProvider overrides the enclosing agent's active provider.
  if maxDecisions notin 2..32 or
      (contextTokens != 0 and contextTokens notin 2048..131072) or
      (outputTokens != 0 and outputTokens notin 256..8192) or
      tokenBudget notin 2048..4_194_304 or passageReads notin 1..64 or
      (contextTokens>0 and (tokenBudget<contextTokens or outputTokens>contextTokens div 2)):
    raise newException(ValueError,"Invalid research cognition policy")
  let policy=ResearchCognition(provider:provider,maxDecisions:maxDecisions,
    contextTokens:contextTokens,outputTokens:outputTokens,tokenBudget:tokenBudget,
    passageReads:passageReads)
  if provider!=nil: discard resolveDeepPolicy(policy,provider)
  researchModuleImpl(search,acquisition,scope,limits,nil,channels,policy,agentCallable,
    standardDeep=true)
