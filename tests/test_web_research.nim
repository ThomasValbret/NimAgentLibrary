## Governed web research with multi-source offline fixtures and durable restart.
import std/[json, options, os, tempfiles, strutils, unittest]
import nimagent
import nimagent/controls/declarations
import nimagent/discovery/web_research
import nimagent/tools/web_search
import nimagent/runtime/errors
import nimagent/utils/provider_send_registry
import nimagent/cognition
import nimagent/core/execution

const
  question = "What is the retention period?"
  followup = "retention conflicting evidence"
  primary = "https://example.test/policy"
  mirror = "https://mirror.test/policy"
  opposing = "https://other.test/policy"
  missing = "https://missing.test/policy"

proc candidate(url:string):WebSearchCandidate =
  WebSearchCandidate(url:url,title:"Policy",excerpt:"UNVERIFIED_SNIPPET",source:"fixture")

proc fixture():ControlModule =
  let search = fixtureWebSearchBackend(@[
    (query:question,candidates: @[candidate(primary),candidate(primary & "#section"),candidate(mirror),candidate(missing)]),
    (query:followup,candidates: @[candidate(opposing)])])
  let acquisition = fixtureWebAcquireBackend(@[
    (url:primary,body:"RETENTION=30\nPolicy"),
    (url:mirror,body:"RETENTION=30\nPolicy"),
    (url:opposing,body:"RETENTION=45\nOther policy")])
  var limits = defaultResearchLimits()
  limits.queries = 3
  limits.acquisitions = 4
  limits.candidatesPerQuery = 4
  researchModule(search,acquisition,limits=limits,refiner=proc(q:string,dossier:JsonNode):seq[string] =
    if dossier["distinctVerifiedSources"].getInt()<2: @[followup] else: @[])

proc config(m:ControlModule):AgentConfig =
  result=defaultConfig()
  result.enableTracing=false
  result.control=some(ControlPolicy(modes:{cmInteractive},modules: @[m]))

suite "Optional governed web research":
  test "simple search metadata only, collection requires explicit acquisition":
    let m = researchModule(fixtureWebSearchBackend(question,@[candidate(primary)]))
    check moduleCatalog(m).len==1
    let a=newAgent("search",offline=true,config=config(m))
    let res=parseJson(waitFor a.invokeControl("research",question,cmInteractive))
    check res["candidates"].len==1 and not res["evidence"].getBool()
    expect ValueError: discard waitFor a.invokeControl("research-collect",question,cmInteractive)
    expect ValueError: discard waitFor a.invokeControl("research-deep",question,cmInteractive)

  test "deduplication, followup, denied/missing evidence, restart and stale citation":
    let dir=createTempDir("nimagent-research-","")
    defer: removeDir(dir)
    let m=fixture()
    var confirmations=0
    var first:JsonNode
    block:
      let storage=newFileStorageBackend(dir,"research-session")
      defer: storage.close()
      let a=newAgent("research",offline=true,storage=storage,config=config(m),
        confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
          inc confirmations
          return true)
      first=parseJson(waitFor a.invokeControl("research-collect",question,cmInteractive))
      check first["outcome"].getStr()=="search_exhausted"
      check first["queries"].len==2
      check first["candidates"].len==4
      check first["acquisitions"].getInt()==4
      check confirmations==4
      check first["sources"].len==3
      check first["distinctVerifiedSources"].getInt()==2
      check first["failures"].len==1
      check first["failures"][0]["url"].getStr()==missing
      check a.journal.indeterminateActions.len==0
      check first["candidates"][2]["status"].getStr()=="failed"
      expect ValueError: discard waitFor a.invokeControl("research-deep",question,cmInteractive)
      check first["semanticConclusion"].getStr()=="not_assessed"
      check "UNVERIFIED_SNIPPET" notin $first["sources"]
      check first["pending"].kind==JNull
      check "RETENTION=30" in $first["sources"] and "RETENTION=45" in $first["sources"]
    block:
      let storage=newFileStorageBackend(dir,"research-session")
      defer: storage.close()
      let a=newAgent("reopened",offline=true,storage=storage,config=config(m))
      let restored=parseJson(waitFor a.invokeControl("research-resume",channel=cmInteractive))
      check restored["distinctVerifiedSources"].getInt()==2
      check restored["acquisitions"]==first["acquisitions"]
      check confirmations==4
      let store=newAutonomousContextStore(storage=storage,defaultSessionId=a.session.sessionId)
      store.rebuildIndex()
      discard registerCitableSnapshot(store,primary,"RETENTION=60",proc():int64=123,
        "fixture","web-research",CitedPassage(excerpt:"RETENTION=60",startLine:1,endLine:1))
      let current=parseJson(waitFor a.invokeControl("research-status",channel=cmInteractive))
      check current["citationReviewRequired"].getBool()
      check not current["sources"][0]["verified"].getBool()

  test "confirmation denial is never an acquired source":
    let m=researchModule(fixtureWebSearchBackend(question,@[candidate(primary)]),
      fixtureWebAcquireBackend(primary,"RETENTION=30"))
    let a=newAgent("deny",offline=true,config=config(m),
      confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
        return false)
    let d=parseJson(waitFor a.invokeControl("research-collect",question,cmInteractive))
    check d["sources"].len==0
    check d["failures"].len>=1
    check d["distinctVerifiedSources"].getInt()==0
    check d["semanticConclusion"].getStr()=="not_assessed"

  test "checkpoint with unresolved operation cannot replay or reset":
    let a=newAgent("pending",offline=true,config=config(fixture()))
    let fact="_nimagent.research.web.v1"
    let initial=parseJson(waitFor a.invokeControl("research-collect",question,cmInteractive))
    var interrupted=parseJson(a.session.getFact(fact))
    interrupted["pending"] = %*{"id":"interrupted","tool":"webAcquire","arguments":{"url":primary}}
    interrupted["outcome"] = %"running"
    a.session.setFact(fact,$interrupted)
    let before=a.journal.events.len
    let resultNode=parseJson(waitFor a.invokeControl("research-resume",channel=cmInteractive))
    check resultNode["outcome"].getStr()=="unresolved_operation"
    check a.journal.events.len==before
    check resultNode["acquisitions"]==initial["acquisitions"]
    expect ValueError: discard waitFor a.invokeControl("research-collect","another question",cmInteractive)

  test "source-byte reservation stops before exceeding total budget":
    var limits=defaultResearchLimits()
    limits.maxSourceBytes=16
    limits.totalSourceBytes=16
    let m=researchModule(fixtureWebSearchBackend(question,@[candidate(primary),candidate(mirror)]),
      fixtureWebAcquireBackend(primary,"RETENTION=30"),limits=limits)
    let a=newAgent("budget",offline=true,config=config(m),
      confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
        return true)
    let d=parseJson(waitFor a.invokeControl("research-collect",question,cmInteractive))
    check d["outcome"].getStr()=="acquisition_budget"
    check d["acquisitions"].getInt()==1
    check d["reservedSourceBytes"].getInt()==16

  test "known pre-write failure is terminal but post-preparation uncertainty is not downgraded":
    let store = newAutonomousContextStore()
    let acquisition = fixtureWebAcquireBackend(primary,"RETENTION=30")
    # Clock invocation is inside the persistence boundary. Its failure must not
    # be mislabeled as a known acquisition refusal by a broad catch.
    let tool = webAcquireTool(acquisition,store,proc():int64 =
      raise newException(ValueError,"injected persistence-boundary failure"),"web-research")
    let a = newAgent("effects",offline=true,tools=[tool],
      confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
        return true)
    let missingResult = waitFor a.dispatchToolCall(
      ToolCall(id:"missing",name:"webAcquire",arguments: $(%*{"url":missing})),question,"research-test")
    check missingResult.state==asFailed
    check a.journal.indeterminateActions.len==0
    check store.latestRevision(missing).isNone
    expect ToolOutcomeUnknownError:
      discard waitFor a.dispatchToolCall(
        ToolCall(id:"uncertain",name:"webAcquire",arguments: $(%*{"url":primary})),question,"research-test")
    check a.journal.indeterminateActions.len==1


# The fixture model branches on the admitted evidence, not the call index.
# It is an orchestration oracle, not a claim about real model reasoning quality.
const
  overviewUrl="https://example.test/overview"
  localUrl="https://example.test/local"
  appendixUrl="https://example.test/appendix"
  overviewBody="GENERAL=30 days\nException: see annex B for remote operators."
  localBody="LOCAL=30 days"
  decisive="REMOTE=90 days"
  queryGeneral="general retention policy"
  queryLocal="local operators retention"
  queryAnnex="annex B remote operators retention"

proc appendixBody():string =
  repeat("Background administrative material.\n",104) & decisive

type ResearchFixtureModel = ref object of LLMProvider
  calls:int
  sawDecisive:bool
  fabricated:bool

method modelSelectionId(p:ResearchFixtureModel):string = "research-fixture-v1"
method resolvedModel(p:ResearchFixtureModel):string = "research-fixture"
method knownContextTokens(p:ResearchFixtureModel):int = 8192

proc cite(url,body,quote:string,line:int):JsonNode =
  %*{"fragmentId":snapshotFragmentId(url),"revision":computeContentSha256(body)[0..<16],
    "startLine":line,"endLine":line,"quote":quote}

proc finding(facet:int,status,statement:string,citations:seq[JsonNode]):JsonNode =
  %*{"facet":facet,"status":status,"statement":statement,"citations":citations}

method generate(p:ResearchFixtureModel,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  check toolsSchema==nil and forceJson
  check requestOptions.maxRetries==0
  var input=""
  for msg in messages: input.add(msg.content & "\n")
  check "UNVERIFIED_SNIPPET" notin input
  if "Phase: planning" in input:
    return assistantMsg($(%*{"facets":[
      {"question":"How long for local operators?","query":queryLocal},
      {"question":"Does remote operation change retention?","query":queryGeneral}]}))
  var findings = @[finding(0,"supported","Local operators: 30 days.",
    @[cite(localUrl,localBody,localBody,1)]),
    finding(1,"unknown","The remote exception is unresolved.",@[])]
  if p.fabricated:
    findings[1]=finding(1,"supported","Remote: 12 days.",
      @[cite(overviewUrl,overviewBody,"FABRICATED=12",1)])
    return assistantMsg($(%*{"findings":findings,"next":{"kind":"finish","reason":"attempt fabricated citation"}}))
  if decisive in input:
    p.sawDecisive=true
    findings[1]=finding(1,"supported","Remote operators: 90 days under annex B.",
      @[cite(appendixUrl,appendixBody(),decisive,105)])
    return assistantMsg($(%*{"findings":findings,"next":{"kind":"finish","reason":"Both facets have specific evidence."}}),
      usage=TokenUsage(isReported:true,counterPresence:some({ucInput,ucOutput,ucTotal}),
        promptTokens:120,completionTokens:40,totalTokens:160))
  if snapshotFragmentId(appendixUrl) in input:
    return assistantMsg($(%*{"findings":findings,"next":{"kind":"passage","facet":1,
      "fragmentId":snapshotFragmentId(appendixUrl),"revision":computeContentSha256(appendixBody())[0..<16],
      "startLine":105,"maxLines":1,"reason":"The annex exists but the introductory range omits its operative clause."}}))
  check "Exception: see annex B" in input
  return assistantMsg($(%*{"findings":findings,"next":{"kind":"search","facet":1,"query":queryAnnex,
    "reason":"The overview explicitly refers remote operators to annex B."}}))

proc cognitiveFixture(p:ResearchFixtureModel,maxDecisions=8,agentCallable=false):ControlModule =
  let search=fixtureWebSearchBackend(@[
    (query:queryGeneral,candidates: @[candidate(overviewUrl)]),
    (query:queryLocal,candidates: @[candidate(localUrl)]),
    (query:queryAnnex,candidates: @[candidate(appendixUrl)])])
  let acquire=fixtureWebAcquireBackend(@[
    (url:overviewUrl,body:overviewBody),(url:localUrl,body:localBody),
    (url:appendixUrl,body:appendixBody())])
  researchModule(search,acquire,cognition=researchCognition(p,maxDecisions=maxDecisions),agentCallable=agentCallable)

proc allowResearch(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
  return true

suite "Evidence-driven research decisions":
  test "a real collection gap drives a new query then a targeted passage":
    let dir=createTempDir("nimagent-cognitive-research-","")
    defer: removeDir(dir)
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let m=cognitiveFixture(p)
    var cfg=config(m)
    cfg.maxProviderSends=8
    block:
      let storage=newFileStorageBackend(dir,"research-deep-session")
      defer: storage.close()
      let a=newAgent("deep",offline=true,config=cfg,storage=storage,confirmationHandler=allowResearch)
      let d=parseJson(waitFor a.invokeControl("research-deep","Compare local and remote operator retention",cmInteractive))
      check d["outcome"].getStr()=="model_assessed_complete"
      check d["facets"].len==2
      check d["queries"].len==3
      check d["queries"][2]["query"].getStr()==queryAnnex
      check d["passageReads"].getInt()==1
      check d["decisions"].getInt()==4 and p.calls==4
      check d["reservedTokens"].getInt()==32768
      check d["inferenceReceipts"].len==4
      check d["inferenceReceipts"][0]["usage"].kind==JNull
      check d["inferenceReceipts"][3]["usage"]["total_tokens"].getInt()==160
      check d["inferenceReceipts"][3]["usage"]{"cached_tokens"}==nil
      check d["inferenceReceipts"][3]["replyReceived"].getBool()
      check d["sources"][d["sources"].len-1]["additionalPassage"].getBool()
      check not d["sources"][^1]["mirror"].getBool()
      check d["synthesis"]["supportedFacets"].getInt()==2
      check p.sawDecisive
      check decisive in d["synthesis"]["markdown"].getStr()
      check d["decisionsLog"][0]["kind"].getStr()=="search"
      check d["decisionsLog"][1]["kind"].getStr()=="passage"
    block:
      let storage=newFileStorageBackend(dir,"research-deep-session")
      defer: storage.close()
      let a=newAgent("reopened",offline=true,config=cfg,storage=storage)
      let restored=parseJson(waitFor a.invokeControl("research-resume",channel=cmInteractive))
      check restored["synthesis"]["supportedFacets"].getInt()==2
      check p.calls==4
      let store=newAutonomousContextStore(storage=storage,defaultSessionId=a.session.sessionId)
      store.rebuildIndex()
      discard registerCitableSnapshot(store,appendixUrl,"REMOTE=15 days",proc():int64=123,
        "fixture","web-research",CitedPassage(excerpt:"REMOTE=15 days",startLine:1,endLine:1))
      let revised=parseJson(waitFor a.invokeControl("research-status",channel=cmInteractive))
      check revised["outcome"].getStr()=="needs_reverification"
      check revised["synthesis"]["supportedFacets"].getInt()==1
      check decisive notin revised["synthesis"]["markdown"].getStr()
      check p.calls==4

  test "invented quotes cannot become a supported finding":
    let p=ResearchFixtureModel(options:defaultGenerationOptions(),fabricated:true)
    let a=newAgent("fabricated",offline=true,config=config(cognitiveFixture(p)),confirmationHandler=allowResearch)
    let d=parseJson(waitFor a.invokeControl("research-deep","Compare retention",cmInteractive))
    check d["outcome"].getStr()=="invalid_or_unadmitted_citation"
    check d["synthesis"]["supportedFacets"].getInt()==0
    check "FABRICATED=12" notin d["synthesis"]["markdown"].getStr()

  test "decision budget produces a partial result, never a success":
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let a=newAgent("limited",offline=true,config=config(cognitiveFixture(p,2)),confirmationHandler=allowResearch)
    let d=parseJson(waitFor a.invokeControl("research-deep","Compare retention",cmInteractive))
    check d["outcome"].getStr()=="cognitive_budget"
    check p.calls==2
    check d["synthesis"]["supportedFacets"].getInt()==1
    check d["coverage"].getStr()=="partial_or_contested"


# Evidence-dependent model fixture. The strategy is not an implicit fallback
# query, and no search candidate is promoted to evidence by its title.
const
  frontierQuery="aster retention initial"
  frontierDecisive="The controlling exception is 73 days."
  frontierUrl="https://example.test/decisive-frontier"
  decoyA="https://example.test/decoy-a"
  decoyB="https://example.test/decoy-b"
  decoyC="https://example.test/decoy-c"

type FrontierFixtureModel = ref object of LLMProvider
  calls:int
  repeatForever, badCandidate, truncated:bool
  sawRejection, sawDecisive:bool

method modelSelectionId(p:FrontierFixtureModel):string = "frontier-fixture-v1"
method resolvedModel(p:FrontierFixtureModel):string = "frontier-fixture"
method knownContextTokens(p:FrontierFixtureModel):int = 8192

method generate(p:FrontierFixtureModel,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  var input=""
  for msg in messages: input.add(msg.content & "\n")
  check toolsSchema==nil and forceJson
  check "UNVERIFIED_SNIPPET" notin input
  if "Phase: planning" in input:
    return assistantMsg($(%*{"facets":[{"question":"What is the controlling exception?","query":frontierQuery}]}))
  if frontierDecisive in input:
    p.sawDecisive=true
    var m=assistantMsg($(%*{"findings": @[finding(0,"supported","Exception: 73 days.",
      @[cite(frontierUrl,frontierDecisive,frontierDecisive,1)])],
      "next":{"kind":"finish","reason":"The acquired controlling record answers the question."}}))
    if p.truncated: m.finishReason="length"
    return m
  let findings = @[finding(0,"unknown","No controlling clause acquired.",@[])]
  if "duplicate_or_invalid_query" in input:
    p.sawRejection=true
  if not p.sawRejection or p.repeatForever:
    return assistantMsg($(%*{"findings":findings,"next":{"kind":"search","facet":0,
      "query":frontierQuery,"reason":"Try the initial search again."}}))
  # The title of the deferred source is an actual hint from the search backend.
  check "Controlling exception register" in input
  return assistantMsg($(%*{"findings":findings,"next":{"kind":"acquire","facet":0,
    "candidate":(if p.badCandidate:99 else:3),"reason":"The deferred register may contain the missing operative clause."}}))

proc frontierFixture(p:FrontierFixtureModel):ControlModule =
  let search=fixtureWebSearchBackend(frontierQuery,@[
    candidate(decoyA),candidate(decoyB),candidate(decoyC),
    WebSearchCandidate(url:frontierUrl,title:"Controlling exception register",
      excerpt:"UNVERIFIED_SNIPPET",source:"fixture")])
  let acquire=fixtureWebAcquireBackend(@[
    (url:decoyA,body:"Historical commentary."),
    (url:decoyB,body:"General retention applies in ordinary cases."),
    (url:decoyC,body:"Another non-controlling overview."),
    (url:frontierUrl,body:frontierDecisive)])
  var limits=defaultResearchLimits()
  limits.queries=4
  limits.acquisitions=3
  limits.candidatesPerQuery=4
  researchModule(search,acquire,limits=limits,cognition=researchCognition(p,maxDecisions=6))

suite "Adaptive deep research candidate frontier":
  test "reserve a decisive read, reject duplicate search and select a deferred source":
    let p=FrontierFixtureModel(options:defaultGenerationOptions())
    let a=newAgent("frontier",offline=true,config=config(frontierFixture(p)),
      confirmationHandler=allowResearch)
    let d=parseJson(waitFor a.invokeControl("research-deep","Find the controlling exception",cmInteractive))
    check d["outcome"].getStr()=="model_assessed_complete"
    check p.calls==4 and p.sawRejection and p.sawDecisive
    check d["queries"].len==1
    check d["queries"][0]["newCandidates"].getInt()==4
    check d["queries"][0]["automaticAcquisitions"].getInt()==2
    check d["acquisitions"].getInt()==3
    check d["candidates"][2]["status"].getStr()=="deferred"
    check d["candidates"][3]["status"].getStr()=="acquired"
    check d["decisionsLog"][0]["disposition"].getStr()=="rejected"
    check d["decisionsLog"][0]["rejection"].getStr()=="duplicate_or_invalid_query"
    check d["decisionsLog"][1]["kind"].getStr()=="acquire"
    check d["synthesis"]["supportedFacets"].getInt()==1
    check frontierDecisive in d["synthesis"]["markdown"].getStr()

  test "repeated refusals or unoffered candidate cannot spend the reserved acquisition":
    for badCandidate in [false,true]:
      let p=FrontierFixtureModel(options:defaultGenerationOptions(),
        repeatForever:not badCandidate,badCandidate:badCandidate)
      let a=newAgent("stalled",offline=true,config=config(frontierFixture(p)),
        confirmationHandler=allowResearch)
      let d=parseJson(waitFor a.invokeControl("research-deep","Find the controlling exception",cmInteractive))
      check d["outcome"].getStr()=="strategy_stalled"
      check d["coverage"].getStr()=="partial_or_contested"
      check d["acquisitions"].getInt()==2
      check d["queries"].len==1 and p.calls==3
      check d["consecutiveRejectedProposals"].getInt()==2
      check d["pending"].kind==JNull
      check d["lastRejectedProposal"]["code"].getStr()==
        (if badCandidate:"candidate_not_offered" else:"duplicate_or_invalid_query")

  test "a parseable but truncated provider reply is never a final finding":
    let p=FrontierFixtureModel(options:defaultGenerationOptions(),truncated:true)
    let a=newAgent("truncated-research",offline=true,config=config(frontierFixture(p)),
      confirmationHandler=allowResearch)
    let d=parseJson(waitFor a.invokeControl("research-deep","Find the controlling exception",cmInteractive))
    check d["outcome"].getStr()=="research_output_truncated"
    check d["synthesis"]["supportedFacets"].getInt()==0
    check p.sawDecisive


# The outer model invokes the public schema as a real ReAct decision. The
# existing research fixture then plans, searches, acquires and cites evidence.
type ResearchCallerModel = ref object of LLMProvider
  calls:int
  repeatCall:bool
  sawResearch:bool

method modelSelectionId(p:ResearchCallerModel):string = "research-caller-fixture-v1"
method resolvedModel(p:ResearchCallerModel):string = "research-caller-fixture"
method knownContextTokens(p:ResearchCallerModel):int = 8192

method generate(p:ResearchCallerModel,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  let usage=TokenUsage(isReported:true,promptTokens:10,completionTokens:5,totalTokens:15)
  if p.calls==1:
    check toolsSchema!=nil and AgentResearchTool in $toolsSchema
    var calls = @[ToolCall(id:"research-1",name:AgentResearchTool,
      arguments: $(%*{"question":"Compare local and remote operator retention"}))]
    if p.repeatCall:
      calls.add(ToolCall(id:"research-2",name:AgentResearchTool,
        arguments: $(%*{"question":"Repeat the investigation"})))
    return assistantMsg("",calls,usage)
  for msg in messages:
    if msg.role==Role.Tool and ("researchOutcome" in msg.content or "model_assessed_complete" in msg.content):
      p.sawResearch=true
  return assistantMsg("Investigation received",usage=usage)

suite "Explicit model-callable research composition":
  test "opt-in only, no paid inference or network at assembly":
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let a=newAgent("host-only",offline=true,config=config(cognitiveFixture(p)))
    check not a.tools.hasTool(AgentResearchTool)
    check p.calls==0
    expect ValueError:
      discard researchModule(fixtureWebSearchBackend(question,@[candidate(primary)]),agentCallable=true)

  test "ordinary ReAct invokes research, reuses child dispatch and reports nested usage once":
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let caller=ResearchCallerModel(options:defaultGenerationOptions(),repeatCall:true)
    var cfg=config(cognitiveFixture(p,agentCallable=true))
    cfg.maxProviderSends=8
    cfg.maxContextTokens=8192
    var approvals:seq[string]
    let a=newAgent("agent-research",provider=caller,config=cfg,
      confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
        approvals.add(name)
        return true)
    let r=a.runSync("Investigate retention")
    check r.status==rsCompleted
    check caller.calls==2 and caller.sawResearch
    check p.calls==4
    check r.usage.totalTokens==190
    check a.totalUsage.totalTokens==190
    check a.session.providerSends.reservedCount()==6
    let d=parseJson(waitFor a.invokeControl("research-status",channel=cmInteractive))
    check d["parentRunId"].getStr()==r.runId
    check d["outcome"].getStr()=="model_assessed_complete"
    check d["synthesis"]["supportedFacets"].getInt()==2
    check d["queries"].len==3
    check approvals== @[AgentResearchTool,"webAcquire","webAcquire","webAcquire"]
    var nestedActions=0
    var repeatDenied=false
    for ev in a.journal.events:
      if ev.runId==r.runId and ev.kind==jekToolRequested and
          ev.attributes{"toolName"}.getStr() in ["webSearch","webAcquire"]:
        check ev.parentActionId.len>0
        inc nestedActions
      if ev.runId==r.runId and ev.kind==jekToolDenied and
          ev.attributes{"publicTool"}.getStr()==AgentResearchTool:
        repeatDenied=true
    check nestedActions==6
    check repeatDenied
    check a.journal.indeterminateActions.len==0

  test "approval denial does not run research or acquire a source":
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let caller=ResearchCallerModel(options:defaultGenerationOptions())
    var cfg=config(cognitiveFixture(p,agentCallable=true))
    cfg.maxProviderSends=8
    let a=newAgent("denied-agent-research",provider=caller,config=cfg,
      confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
        return false)
    check a.runSync("Investigate retention").status==rsCompleted
    check caller.calls==2 and p.calls==0
    check (waitFor a.invokeControl("research-status",channel=cmInteractive))=="{}"

  test "finite parent ceiling leaves a reservation for the final model turn":
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let caller=ResearchCallerModel(options:defaultGenerationOptions())
    var cfg=config(cognitiveFixture(p,agentCallable=true))
    cfg.maxProviderSends=3
    let a=newAgent("parent-limited",provider=caller,config=cfg,confirmationHandler=allowResearch)
    let r=a.runSync("Investigate retention")
    check r.status==rsCompleted
    check p.calls==1 and caller.calls==2
    check a.session.providerSends.reservedCount()==3
    let d=parseJson(waitFor a.invokeControl("research-status",channel=cmInteractive))
    check d["outcome"].getStr()=="parent_inference_reserve"
    check d["coverage"].getStr()=="partial_or_contested"


  test "restricted generic cognition cannot start research":
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let caller=ResearchCallerModel(options:defaultGenerationOptions())
    var cfg=config(cognitiveFixture(p,agentCallable=true))
    cfg.control.get().modules.add(cognitionModule(CognitivePolicy(allowed:{cgmDirect})))
    var approvals=0
    let a=newAgent("restricted",provider=caller,config=cfg,
      confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
        inc approvals
        return true)
    check a.runSync("Investigate retention").status==rsCompleted
    check p.calls==0 and approvals==0
    check (waitFor a.invokeControl("research-status",channel=cmInteractive))=="{}"

  test "direct dispatch without an active ReAct parent is refused":
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let a=newAgent("unowned",offline=true,config=config(cognitiveFixture(p,agentCallable=true)),
      confirmationHandler=allowResearch)
    let reply=waitFor a.dispatchToolCall(ToolCall(id:"unowned",name:AgentResearchTool,
      arguments: $(%*{"question":"Investigate retention"})),"Investigate retention","not-a-run")
    check reply.state==asDenied
    check p.calls==0
    check (waitFor a.invokeControl("research-status",channel=cmInteractive))=="{}"


suite "Named deep research composition":
  test "same controls and installed tools as granular assembly, no inference at construction":
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let search=fixtureWebSearchBackend(question,@[candidate(primary)])
    let acquire=fixtureWebAcquireBackend(primary,"RETENTION=30")
    let granular=researchModule(search,acquire,cognition=researchCognition(p),agentCallable=true)
    let composed=deepResearchModule(search,acquire,p)
    let left=moduleCatalog(granular)
    let right=moduleCatalog(composed)
    check left.len==right.len
    for i in 0..<left.len:
      check left[i].id==right[i].id
    let a=newAgent("explicit",offline=true,config=config(granular))
    let b=newAgent("composed",offline=true,config=config(composed))
    for name in ["webSearch","webAcquire",AgentResearchTool]:
      check a.tools.hasTool(name) and b.tools.hasTool(name)
      check a.tools.getTool(name).schema==b.tools.getTool(name).schema
      check a.tools.getTool(name).permissions==b.tools.getTool(name).permissions
      check a.tools.getTool(name).mandatoryConfirmation==b.tools.getTool(name).mandatoryConfirmation
    check b.tools.getTool(AgentResearchTool).mandatoryConfirmation
    check not b.hasCognition()
    check p.calls==0

  test "host-only mode and invalid prerequisites preserve the original contract":
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let search=fixtureWebSearchBackend(question,@[candidate(primary)])
    let acquire=fixtureWebAcquireBackend(primary,"RETENTION=30")
    let m=deepResearchModule(search,acquire,p,agentCallable=false)
    let a=newAgent("host-only-composed",offline=true,config=config(m))
    check not a.tools.hasTool(AgentResearchTool)
    expect ValueError: discard newAgent("no-provider",offline=true,config=config(deepResearchModule(search,acquire)))
    expect ValueError: discard deepResearchModule(search,acquire,p,maxDecisions=1)
    check p.calls==0


  test "zero argument composition uses the active provider and standard tools":
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let a=newAgent("default-deep",config=buildConfig(workspaceTools=false,
      providers=[("main",LLMProvider(p))],modules=[deepResearchModule()]))
    check a.provider==p
    check a.tools.hasTool(AgentResearchTool)
    check a.tools.hasTool("webSearch") and a.tools.hasTool("webAcquire")
    check a.tools.getTool("webAcquire").mandatoryConfirmation
    check moduleCatalog(deepResearchModule()).len==5
    check p.calls==0


  test "named provider selection is shared by agent and research without another constructor":
    let search=fixtureWebSearchBackend(@[
      (query:queryGeneral,candidates: @[candidate(overviewUrl)]),
      (query:queryLocal,candidates: @[candidate(localUrl)]),
      (query:queryAnnex,candidates: @[candidate(appendixUrl)])])
    let acquire=fixtureWebAcquireBackend(@[
      (url:overviewUrl,body:overviewBody),(url:localUrl,body:localBody),
      (url:appendixUrl,body:appendixBody())])
    for reverseOrder in [false,true]:
      let p=ResearchFixtureModel(options:defaultGenerationOptions())
      let main=ResearchCallerModel(options:defaultGenerationOptions())
      let m=deepResearchModule(search=search,acquisition=acquire,providerName="research")
      let declared:seq[NamedProvider]=if reverseOrder:
          @[("research",LLMProvider(p)),("main",LLMProvider(main))]
        else: @[("main",LLMProvider(main)),("research",LLMProvider(p))]
      let cfg=buildConfig(interactive=true,workspaceTools=false,
        providers=declared,providerName="main",modules=[m])
      let a=newAgent("named-provider",config=cfg,confirmationHandler=allowResearch)
      check a.provider==main
      let d=parseJson(waitFor a.invokeControl("research-deep","Compare retention",cmInteractive))
      check d["outcome"].getStr()=="model_assessed_complete"
      check main.calls==0 and p.calls==4
    let p=ResearchFixtureModel(options:defaultGenerationOptions())
    let main=ResearchCallerModel(options:defaultGenerationOptions())
    let providers:seq[NamedProvider]= @[("main",LLMProvider(main)),("research",LLMProvider(p))]
    let ambiguous=buildConfig(workspaceTools=false,providers=providers)
    expect ValueError: discard newAgent("ambiguous",config=ambiguous)
    expect ValueError: discard buildAgent("ambiguous",AgentOptions(config:ambiguous))
    var bad=buildConfig(workspaceTools=false,providers=providers,providerName="absent")
    expect ValueError: discard newAgent("unknown-main",config=bad)
    bad=buildConfig(workspaceTools=false,providers=providers,providerName="main",
      modules=[deepResearchModule(search=search,acquisition=acquire,providerName="absent")])
    expect ValueError: discard newAgent("unknown-research",config=bad)
    bad=buildConfig(workspaceTools=false,providers=[("same",LLMProvider(main)),("same",LLMProvider(p))])
    expect ValueError: discard newAgent("duplicate-alias",config=bad)
    expect ValueError: discard deepResearchModule(search,acquire,p,providerName="research")
    let single=buildConfig(workspaceTools=false,providers=[("main",LLMProvider(main))])
    check buildAgent("single",AgentOptions(config:single)).provider==main
    check newAgent("single",config=single).provider==main
    check newAgent("offline",offline=true,config=single).provider==nil
    check p.calls==0 and main.calls==0
