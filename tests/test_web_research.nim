## Governed web research with multi-source offline fixtures and durable restart.
import std/[json, options, os, tempfiles, strutils, unittest]
import nimagent
import nimagent/controls/declarations
import nimagent/discovery/web_research
import nimagent/tools/web_search
import nimagent/runtime/errors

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
