## Explicitly invoked, bounded live research qualification. Never run in normal CI.
## Compile with -d:ssl. --self-test is a pure oracle test and reads no credentials.
import std/[json, options, os, strutils, monotimes, times]
import nimagent
import nimagent/controls/declarations
import nimagent/discovery/web_research
import nimagent/tools/web_search
import nimagent/secrets/[broker, scoped_http]
import nimagent/providers/[scoped_openai, scoped_native]
import nimagent/utils/provider_send_registry

const
  overviewUrl = "https://research-fixture.invalid/aster-policy"
  annexUrl = "https://research-fixture.invalid/cobalt-17"
  opposingUrl = "https://research-fixture.invalid/cobalt-17-audit"
  frontierDecoys = ["https://research-fixture.invalid/commentary",
    "https://research-fixture.invalid/archive","https://research-fixture.invalid/faq"]
  question = "For the fictional Aster protocol, compare retention for onsite and remote operators. Investigate any exception, cite the controlling passages, and report conflicting evidence or uncertainty."
  overviewBody = "Aster policy: onsite retention is 30 days.\nRemote operator exceptions are governed by annex Cobalt-17, not the general policy."
  maxDecisions = 10
  contextTokens = 8192
  outputTokens = 2048

type
  QualificationCase = object
    remoteDays: int
    conflict: bool
    frontier: bool

proc selectedCase(mode:string):QualificationCase =
  case mode
  of "case-a": QualificationCase(remoteDays:73)
  of "case-b": QualificationCase(remoteDays:91)
  of "case-conflict": QualificationCase(remoteDays:73,conflict:true)
  of "case-frontier": QualificationCase(remoteDays:73,frontier:true)
  else: raise newException(ValueError,"Unknown controlled case")

proc operativeClause(days:int):string =
  "Cobalt-17: remote operator retention is " & $days & " days."

proc annexBody(days:int):string =
  repeat("Index entry.\n",104) & operativeClause(days)

proc candidate(url,title:string):WebSearchCandidate =
  WebSearchCandidate(url:url,title:title,excerpt:"Candidate only; read the source.",source:"controlled-fixture")

proc controlledSearch(c:QualificationCase):WebSearchBackend =
  ## Variable queries are evaluated by a small, deliberately transparent
  ## local index. The hidden annex is discoverable via the name in the first
  ## source, not via a call-index script or a fixed full query.
  fixtureWebSearchBackend(proc(q:string,limit:int):Future[seq[WebSearchCandidate]] {.async.} =
    let terms=q.toLowerAscii()
    if "cobalt" in terms:
      if c.frontier:
        for i,url in frontierDecoys:
          if result.len<limit: result.add(candidate(url,["Commentary on Cobalt-17","Historical archive","General FAQ"][i]))
      if result.len<limit: result.add(candidate(annexUrl,"Controlling annex Cobalt-17"))
      if c.conflict and result.len<limit:
        result.add(candidate(opposingUrl,"Independent conflicting record: Cobalt-17"))
    elif "aster" in terms or "retention" in terms or "operator" in terms:
      result.add(candidate(overviewUrl,"Aster policy")))

proc controlledAcquire(c:QualificationCase):WebAcquireBackend =
  var docs = @[(url:overviewUrl,body:overviewBody),
    (url:annexUrl,body:annexBody(c.remoteDays))]
  if c.conflict:
    docs.add((url:opposingUrl,body:"Independent register:\n" & operativeClause(91)))
  if c.frontier:
    for i,url in frontierDecoys:
      docs.add((url:url,body:["Commentary: the annex governs exceptions.","Archive: superseded background material.","FAQ: consult the controlling annex for the exact rule."][i]))
  fixtureWebAcquireBackend(docs)

proc containsNumber(text:string,n:int):bool =
  let word = $n
  var i=0
  while i<text.len:
    let at=text.find(word,i)
    if at<0: return false
    let tail=at+word.len
    if (at==0 or text[at-1] notin {'0'..'9'}) and
        (tail==text.len or text[tail] notin {'0'..'9'}):
      return true
    i=at+1

proc cites(row:JsonNode,url,body,quote:string,line:int):bool =
  if row{"citations"}==nil or row["citations"].kind!=JArray: return false
  let rev=computeContentSha256(body)[0..<16]
  for cit in row["citations"]:
    if cit{"fragmentId"}.getStr()==snapshotFragmentId(url) and
        cit{"revision"}.getStr()==rev and cit{"startLine"}.getInt()<=line and
        cit{"endLine"}.getInt()>=line and quote in cit{"quote"}.getStr():
      return true

proc controlledChecks(d:JsonNode,c:QualificationCase):JsonNode =
  ## Independent deterministic checks. They do NOT score entailment,
  ## source quality or prose. Human review remains mandatory.
  var onsite,remote,contradiction,followup,targeted,frontierSelected=false
  let findings=d{"synthesis","findings"}
  if findings!=nil and findings.kind==JArray:
    for row in findings:
      let statement=row{"statement"}.getStr()
      let status=row{"status"}.getStr()
      if status=="supported" and containsNumber(statement,30) and
          row.cites(overviewUrl,overviewBody,"onsite retention is 30 days",1):
        onsite=true
      if status=="supported" and containsNumber(statement,c.remoteDays) and
          row.cites(annexUrl,annexBody(c.remoteDays),operativeClause(c.remoteDays),105):
        remote=true
      if status=="contested" and containsNumber(statement,c.remoteDays) and containsNumber(statement,91) and
          row.cites(annexUrl,annexBody(c.remoteDays),operativeClause(c.remoteDays),105) and
          row.cites(opposingUrl,"Independent register:\n" & operativeClause(91),operativeClause(91),2):
        contradiction=true
  let decisions=d{"decisionsLog"}
  if decisions!=nil and decisions.kind==JArray:
    for row in decisions:
      let proposal=row{"proposal"}
      if row{"disposition"}.getStr()!="accepted": continue
      if row{"kind"}.getStr()=="search" and "cobalt" in proposal{"query"}.getStr().toLowerAscii():
        followup=true
      if row{"kind"}.getStr()=="passage" and proposal{"fragmentId"}.getStr()==snapshotFragmentId(annexUrl):
        let start=proposal{"startLine"}.getInt()
        let count=proposal{"maxLines"}.getInt()
        if start in 1..105 and count in 1..60 and start+count-1>=105: targeted=true
      if row{"kind"}.getStr()=="acquire":
        let index=proposal{"candidate"}.getInt(-1)
        let candidates=d{"candidates"}
        if candidates!=nil and candidates.kind==JArray and index>=0 and index<candidates.len and
            candidates[index]{"url"}.getStr()==annexUrl and candidates[index]{"status"}.getStr()=="acquired":
          frontierSelected=true
  let expectedOutcome=if c.conflict:"partial_or_contested" else:"model_assessed_complete"
  let outcomeOk=d{"outcome"}.getStr()==expectedOutcome
  %*{"onsiteEvidence":onsite,"remoteEvidence":remote,"contradictionPreserved":contradiction,
    "gapDrivenQuery":followup,"targetedClause":targeted,"frontierSelected":frontierSelected,"expectedOutcome":outcomeOk,
    "structuralGate":onsite and followup and targeted and outcomeOk and (not c.frontier or frontierSelected) and
      (if c.conflict: contradiction and not remote else: remote),
    "semanticReview":"required"}

proc qualificationUsage(d:JsonNode):JsonNode =
  ## Missing counters stay unknown even when other decisions report usage.
  ## Do not infer price from a guessed tariff or aggregate partial receipts.
  let receipts=d{"inferenceReceipts"}
  result=newJObject()
  for name in ["input_tokens","output_tokens","total_tokens","cached_tokens","reasoning_tokens"]:
    var total=0'i64
    var count=0
    if receipts!=nil and receipts.kind==JArray:
      for row in receipts:
        let value=row{"usage",name}
        if value!=nil and value.kind==JInt and value.getBiggestInt()>=0:
          total+=value.getBiggestInt()
          inc count
    let attempted=d{"decisions"}.getInt()
    result[name] = %*{"observedSum":total,"reportedDecisions":count,"attemptedDecisions":attempted,
      "complete":attempted>0 and count==attempted}
  result["monetaryCost"] = newJNull() # explicit tariff and full billing needed

proc selfTest() =
  let c=selectedCase("case-a")
  let c2=selectedCase("case-b")
  doAssert c.remoteDays!=c2.remoteDays
  doAssert not containsNumber("173 days",73)
  let initial=waitFor searchWeb(controlledSearch(c),"Aster retention",4)
  doAssert initial.len==1 and initial[0].url==overviewUrl
  let next=waitFor searchWeb(controlledSearch(c),"remote COBALT-17 exception",4)
  doAssert next.len==1 and next[0].url==annexUrl
  let missing = %*{"decisions":2,"inferenceReceipts":[
    {"usage":{"input_tokens":10,"output_tokens":0}},{"usage":newJNull()}]}
  let measured=qualificationUsage(missing)
  doAssert measured["input_tokens"]["observedSum"].getInt()==10
  doAssert not measured["input_tokens"]["complete"].getBool()
  doAssert measured["output_tokens"]["reportedDecisions"].getInt()==1
  doAssert not controlledChecks(%*{"outcome":"model_assessed_complete"},c)["structuralGate"].getBool()
  let valid = %*{"outcome":"model_assessed_complete","synthesis":{"findings":[
    {"status":"supported","statement":"Onsite is 30 days.","citations":[
      {"fragmentId":snapshotFragmentId(overviewUrl),"revision":computeContentSha256(overviewBody)[0..<16],
       "startLine":1,"endLine":1,"quote":"onsite retention is 30 days"}]},
    {"status":"supported","statement":"Remote is 73 days.","citations":[
      {"fragmentId":snapshotFragmentId(annexUrl),"revision":computeContentSha256(annexBody(73))[0..<16],
       "startLine":105,"endLine":105,"quote":operativeClause(73)}]}]},
    "decisionsLog":[{"kind":"search","disposition":"accepted","proposal":{"query":"Cobalt-17"}},
      {"kind":"passage","disposition":"accepted","proposal":{"fragmentId":snapshotFragmentId(annexUrl),"startLine":105,"maxLines":1}}]}
  doAssert controlledChecks(valid,c)["structuralGate"].getBool()
  var rejected=copy(valid)
  rejected["decisionsLog"][0]["disposition"] = %"rejected"
  doAssert not controlledChecks(rejected,c)["structuralGate"].getBool()
  let frontierCase=selectedCase("case-frontier")
  let ranked=waitFor searchWeb(controlledSearch(frontierCase),"Cobalt-17",4)
  doAssert ranked.len==4 and ranked[3].url==annexUrl
  doAssert not controlledChecks(valid,frontierCase)["structuralGate"].getBool()
  var selected=copy(valid)
  selected["candidates"] = %*[{"url":annexUrl,"status":"acquired"}]
  selected["decisionsLog"].add(%*{"kind":"acquire","disposition":"accepted","proposal":{"candidate":0}})
  doAssert controlledChecks(selected,frontierCase)["structuralGate"].getBool()
  doAssert not controlledChecks(valid,c2)["structuralGate"].getBool()
  doAssert not controlledChecks(valid,selectedCase("case-conflict"))["structuralGate"].getBool()
  var conflict=copy(valid)
  conflict["outcome"] = %"partial_or_contested"
  let disputed=conflict["synthesis"]["findings"][1]
  disputed["status"] = %"contested"
  disputed["statement"] = %"Records conflict: 73 versus 91 days."
  disputed["citations"].add(%*{"fragmentId":snapshotFragmentId(opposingUrl),
    "revision":computeContentSha256("Independent register:\n" & operativeClause(91))[0..<16],
    "startLine":2,"endLine":2,"quote":operativeClause(91)})
  doAssert controlledChecks(conflict,selectedCase("case-conflict"))["structuralGate"].getBool()
  echo "research qualification oracle self-test: OK (no live calls)"

proc configuredProvider(session:Session):LLMProvider =
  let family=getEnv("NIMAGENT_RESEARCH_PROVIDER")
  let model=getEnv("NIMAGENT_RESEARCH_MODEL")
  let url=getEnv("NIMAGENT_RESEARCH_CHAT_URL")
  if model.len==0 or not url.startsWith("https://") or
      getEnv("NIMAGENT_RESEARCH_API_KEY").len==0:
    raise newException(ValueError,"Explicit model, HTTPS endpoint and key required")
  var providerName:string
  var auth:ScopedAuthKind
  case family
  of "openai": providerName=ScopedOpenAIFamily; auth=sakBearer
  of "anthropic": providerName=ScopedAnthropicFamily; auth=sakAnthropic
  of "gemini": providerName=ScopedGeminiFamily; auth=sakGemini
  else: raise newException(ValueError,"Explicit supported provider family required")
  let scope=SecretScope(sessionId:session.sessionId,provider:providerName,
    operation:"chat",destination:url)
  let b=newSecretBroker()
  let binding=newScopedSecretHttp(b,secretRef("secret://research-qualification"),scope,
    600,maxDecisions,proc():string = getEnv("NIMAGENT_RESEARCH_API_KEY"),authKind=auth)
  case family
  of "openai": result=newScopedOpenAIProvider(binding,model,contextTokens)
  of "anthropic": result=newScopedAnthropicProvider(binding,model,contextTokens)
  of "gemini": result=newScopedGeminiProvider(binding,model,contextTokens)
  else: discard

proc authorizeRead(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
  ## Explicit opt-in to a bounded public research run grants only these reads.
  return name in ["webSearch","webAcquire"]

proc runQualification(mode,q:string):int =
  if getEnv("NIMAGENT_RESEARCH_QUALIFY")!="1":
    stderr.writeLine("Refused: set NIMAGENT_RESEARCH_QUALIFY=1 to authorize bounded live calls.")
    return 2
  var search:WebSearchBackend
  var acquire:WebAcquireBackend
  var c:QualificationCase
  if mode=="web":
    let endpoint=getEnv("NIMAGENT_RESEARCH_SEARCH_URL")
    if not endpoint.startsWith("https://"):
      stderr.writeLine("Explicit HTTPS SearXNG endpoint required.")
      return 2
    search=searxngWebSearchBackend(endpoint,timeoutMs=15_000)
    acquire=httpWebAcquireBackend(maxBytes=262_144,timeoutMs=15_000)
  else:
    c=selectedCase(mode)
    search=controlledSearch(c)
    acquire=controlledAcquire(c)
  let session=newSession()
  let p=configuredProvider(session)
  var limits=defaultResearchLimits()
  limits.queries=8
  limits.acquisitions=8
  limits.candidatesPerQuery=2
  if c.frontier:
    limits.candidatesPerQuery=4
    limits.acquisitions=4
  limits.elapsedMs=240_000
  var cfg=defaultConfig()
  cfg.enableTracing=false
  cfg.maxProviderSends=maxDecisions
  cfg.maxProviderPosts=maxDecisions
  cfg.control=some(ControlPolicy(modes:{cmEmbedded},modules: @[
    researchModule(search,acquire,limits=limits,cognition=researchCognition(p,
      maxDecisions=maxDecisions,contextTokens=contextTokens,outputTokens=outputTokens,
      tokenBudget=maxDecisions*contextTokens,passageReads=12))]))
  let a=newAgent("research-qualification",p,session=session,config=cfg,
    confirmationHandler=authorizeRead)
  a.recordProviderAttempts=true
  let started=getMonoTime()
  let d=parseJson(waitFor a.invokeControl("research-deep",q,cmEmbedded))
  let usage=qualificationUsage(d)
  let checks=if mode=="web":
      %*{"structuralGate":d{"distinctVerifiedSources"}.getInt()>0 and
        d{"synthesis","findings"}!=nil and
        (d["synthesis"]{"supportedFacets"}.getInt()+d["synthesis"]{"contestedFacets"}.getInt())>0 and
        reservedCount(session.providerPosts)>0 and d{"pending"}.kind==JNull,
        "semanticReview":"required"}
    else: controlledChecks(d,c)
  let receipt = %*{"schema":"nimagent-research-qualification-v1","mode":mode,
    "model":p.resolvedModel(),"provider":p.providerKind(),"recordedAt":now().utc().format("yyyy-MM-dd\'T\'HH:mm:ss\'Z\'"),"elapsedMs":(getMonoTime()-started).inMilliseconds,
    "reservedProviderPosts":reservedCount(session.providerPosts),
    "reservedInferences":reservedCount(session.providerSends),"usage":usage,
    "checks":checks,"dossier":d,"qualityVerdict":"not_assessed"}
  echo receipt.pretty()
  if checks["structuralGate"].getBool(): 0 else: 3

when isMainModule:
  let args=commandLineParams()
  if args == @["--self-test"]:
    selfTest()
  elif args.len==0 or args == @["--help"]:
    echo "Usage: research_qualification case-a|case-b|case-conflict|case-frontier|web [public question]"
    echo "Live calls require NIMAGENT_RESEARCH_QUALIFY=1 and explicit provider/model/HTTPS endpoint/key."
    echo "Use --self-test for local checks only. See docs/qa/research_qualification.md."
  elif (args.len==1 and args[0] in ["case-a","case-b","case-conflict","case-frontier"]) or
      (args.len==2 and args[0]=="web" and args[1].strip().len>0 and args[1].len<=MaxWebQueryBytes):
    try:
      quit(runQualification(args[0],if args[0]=="web":args[1] else:question))
    except CatchableError:
      # No raw provider exceptions or credential-bearing environment values.
      stderr.writeLine("Research qualification interrupted or configuration refused; no quality verdict.")
      quit(2)
  else:
    stderr.writeLine("Invalid qualification arguments; see --help.")
    quit(2)
