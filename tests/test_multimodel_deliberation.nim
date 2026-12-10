## Deterministic receipt and isolation tests; no external model or network.
import std/[json, strutils, unittest]
import nimagent
import nimagent/cognition/deliberation
import nimagent/core/execution
import nimagent/runtime/journal
import nimagent/utils/provider_send_registry

type
  Caller = ref object of LLMProvider
    mode: string
    calls: int
    repeated: bool
    visible: string
  Specialist = ref object of LLMProvider
    identity: string
    replies: seq[string]
    prompts: seq[string]
    calls: int
    invalidTool, reserveHttp: bool
    posts: int

method modelSelectionId(p:Caller):string = "deliberation-parent-fixture"
method resolvedModel(p:Caller):string = "parent"
method knownContextTokens(p:Caller):int = 8192
method modelSelectionId(p:Specialist):string = p.identity
method resolvedModel(p:Specialist):string = p.identity
method knownContextTokens(p:Specialist):int = 8192

proc usage():TokenUsage =
  TokenUsage(isReported:true,promptTokens:10,completionTokens:5,totalTokens:15)

method generate(p:Caller,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  if p.calls==1:
    check DeliberationToolName in $toolsSchema
    var args= %*{"question":"Find a solution to the controlled problem","mode":p.mode}
    if p.mode=="critique": args["proposal"]= %"original candidate"
    var calls= @[ToolCall(id:"delib-1",name:DeliberationToolName,arguments: $args)]
    if p.repeated: calls.add(ToolCall(id:"delib-2",name:DeliberationToolName,arguments: $args))
    return assistantMsg("",calls,usage())
  for msg in messages:
    if msg.role==Role.Tool: p.visible.add(msg.content)
  return assistantMsg("parent conclusion",usage=usage())

method generate(p:Specialist,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  check toolsSchema==nil or toolsSchema.kind==JNull
  check requestOptions.maxRetries==0
  check requestOptions.sendRegistry!=nil and requestOptions.sendRegistry.maxPosts==1
  var body=""
  for msg in messages:
    check msg.role in {Role.System,Role.User}
    body.add(msg.content)
  p.prompts.add(body)
  inc p.calls
  if p.reserveHttp:
    requestOptions.sendRegistry.raiseIfNotReservable("fixture-" & p.identity & "-" & $p.calls)
    inc p.posts
  if p.invalidTool:
    return assistantMsg("",@[ToolCall(id:"illegal",name:"write",arguments:"{}")],usage())
  check p.calls<=p.replies.len
  return assistantMsg(p.replies[p.calls-1],usage=usage())

proc specialist(id:string,replies:seq[string]):Specialist =
  Specialist(identity:id,replies:replies,options:defaultGenerationOptions())

proc setup(main:Caller,p,q,j:Specialist,ceiling=10):AgentConfig =
  let providers:seq[NamedProvider]= @[("main",LLMProvider(main)),
    ("p",LLMProvider(p)),("q",LLMProvider(q)),("judge",LLMProvider(j))]
  var policy=defaultDeliberationPolicy()
  policy.participantNames= @["p","q"]
  policy.arbiterName="judge"
  result=buildConfig(interfaceEnabled=false,workspaceTools=false,providers=providers,
    providerName="main",modules=[deliberationModule(policy)])
  result.maxProviderSends=ceiling

proc allow(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
  return true

suite "Governed optional multimodel deliberation":
  test "all four protocols, blind first layer, exact Best-of-N selection, shared usage":
    for mode in ["critique","best_of_n","debate","mixture"]:
      let main=Caller(mode:mode,options:defaultGenerationOptions(),repeated:true)
      let p=specialist("p",@["P first answer","P second answer"])
      let q=specialist("q",@["Q first answer","Q second answer"])
      let j=specialist("judge",@[if mode=="best_of_n":
        "{\"selected\":2,\"limitations\":\"no independent proof\"}"
        else: "{\"answer\":\"synthesized answer\",\"limitations\":\"no independent proof\"}"])
      let a=newAgent("deliberation",config=setup(main,p,q,j),confirmationHandler=allow)
      check main.calls==0 and p.calls==0 and q.calls==0 and j.calls==0
      let r=a.runSync("PARENT_PRIVATE_HISTORY_SENTINEL: reason about the controlled problem")
      check r.status==rsCompleted
      let n=if mode=="critique":2 elif mode=="best_of_n":3 else:5
      check main.calls==2
      check p.calls+q.calls+j.calls==n
      check a.session.providerSends.reservedCount()==n+2
      check r.usage.totalTokens==15*(n+2)
      check a.totalUsage.totalTokens==r.usage.totalTokens
      check a.provider==main
      check "advisory_complete" in main.visible
      check "independentVerification" in main.visible
      if mode=="best_of_n": check "Q first answer" in main.visible
      else: check "synthesized answer" in main.visible
      for participant in [p,q,j]:
        for prompt in participant.prompts:
          check "PARENT_PRIVATE_HISTORY_SENTINEL" notin prompt
      if mode!="critique":
        check "Q first answer" notin p.prompts[0]
        check "P first answer" notin q.prompts[0]
      if mode in ["debate","mixture"]:
        check "P first answer" in q.prompts[1]
        check "Q first answer" in p.prompts[1]
        check "P second answer" notin q.prompts[1]
      var completed=0
      var starts=0
      for ev in a.journal.events:
        if ev.runId==r.runId and ev.kind==jekInferenceCompleted and
            ev.attributes!=nil and ev.attributes{"auxiliaryToolInference"}.getBool(): inc completed
        if ev.runId==r.runId and ev.kind==jekPolicyDecision and ev.attributes!=nil and
            ev.attributes{"deliberation"}.getStr()=="started": inc starts
      check completed==n and starts==1

  test "confirmation denial and budget preserve final parent inference":
    for deny in [true,false]:
      let main=Caller(mode:"best_of_n",options:defaultGenerationOptions())
      let p=specialist("p",@["P"]);let q=specialist("q",@["Q"])
      let j=specialist("judge",@["{\"selected\":1,\"limitations\":\"unknown\"}"])
      let a=newAgent("limited",config=setup(main,p,q,j,ceiling=3),
        confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
          return not deny)
      check a.runSync("Compare alternatives").status==rsCompleted
      check p.calls==(if deny:0 else:1)
      check q.calls==0 and j.calls==0 and main.calls==2
      check a.session.providerSends.reservedCount()==(if deny:2 else:3)
      if not deny: check "parent_inference_reserve" in main.visible

  test "unowned dispatch, invalid mode or tool-producing advisor cannot execute anything":
    let main=Caller(mode:"best_of_n",options:defaultGenerationOptions())
    let p=specialist("p",@["P"]);p.invalidTool=true
    let q=specialist("q",@["Q"])
    let j=specialist("judge",@["{\"selected\":1,\"limitations\":\"unknown\"}"])
    let a=newAgent("unowned",config=setup(main,p,q,j),confirmationHandler=allow)
    let refused=waitFor a.dispatchToolCall(ToolCall(id:"fake",name:DeliberationToolName,
      arguments: $(%*{"mode":"best_of_n","question":"test"})),"test","not-a-run")
    check refused.state==asDenied
    check p.calls==0
    check a.runSync("Compare alternatives").status==rsCompleted
    check p.calls==1 and q.calls==0 and j.calls==0
    check "invalid_participant_reply" in main.visible

  test "invalid assembly and plain agent do not call providers":
    let main=Caller(mode:"critique",options:defaultGenerationOptions())
    let plain=newAgent("plain",provider=main,config=buildConfig(workspaceTools=false))
    check not plain.tools.hasTool(DeliberationToolName)
    var policy=defaultDeliberationPolicy()
    policy.participantNames= @["missing","missing"]
    expect ValueError:
      discard newAgent("unknown",provider=main,config=buildConfig(workspaceTools=false,
        modules=[deliberationModule(policy)]))
    check main.calls==0

  test "session and disjoint auxiliary POST ledgers both reserve before send":
    for exhausted in [false,true]:
      let main=Caller(mode:"best_of_n",options:defaultGenerationOptions())
      let p=specialist("p",@["P"])
      let q=specialist("q",@["Q"])
      let j=specialist("judge",@["{\"selected\":1,\"limitations\":\"unknown\"}"])
      p.reserveHttp=true
      q.reserveHttp=true
      j.reserveHttp=true
      p.sendRegistry=newProviderSendRegistry(1)
      if exhausted: p.sendRegistry.raiseIfNotReservable("existing")
      var cfg=setup(main,p,q,j)
      cfg.maxProviderPosts=8
      let a=newAgent("post-ledgers",config=cfg,confirmationHandler=allow)
      check a.runSync("Compare alternatives").status==rsCompleted
      check p.sendRegistry.reservedCount()==1
      if exhausted:
        check p.posts==0 and q.posts==0 and j.posts==0
        check a.session.providerPosts.reservedCount()==1
        check "provider_budget_exhausted" in main.visible
      else:
        check p.posts==1 and q.posts==1 and j.posts==1
        check a.session.providerPosts.reservedCount()==3
        check "advisory_complete" in main.visible

  test "arbiter cannot invent a winning slot":
    let main=Caller(mode:"best_of_n",options:defaultGenerationOptions())
    let p=specialist("p",@["P"]);let q=specialist("q",@["Q"])
    let j=specialist("judge",@["{\"selected\":3,\"limitations\":\"unknown\"}"])
    let a=newAgent("invalid-winner",config=setup(main,p,q,j),confirmationHandler=allow)
    check a.runSync("Compare alternatives").status==rsCompleted
    check "invalid_arbiter_selection" in main.visible
    check "advisory_complete" notin main.visible

type UnifiedFixture = ref object of LLMProvider
  primaryCalls, auxiliaryCalls:int
  invokeDeliberation:bool
  visible:string

method modelSelectionId(p:UnifiedFixture):string = "unified-fixture"
method resolvedModel(p:UnifiedFixture):string = "unified"
method knownContextTokens(p:UnifiedFixture):int = 8192

method generate(p:UnifiedFixture,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  if toolsSchema!=nil and DeliberationToolName in $toolsSchema:
    inc p.primaryCalls
    if p.primaryCalls==1 and p.invokeDeliberation:
      return assistantMsg("",@[ToolCall(id:"solo",name:DeliberationToolName,
        arguments: $(%*{"mode":"best_of_n","question":"Compare alternatives"}))],usage())
    for msg in messages:
      if msg.role==Role.Tool: p.visible.add(msg.content)
    return assistantMsg("parent conclusion",usage=usage())
  inc p.auxiliaryCalls
  if forceJson:
    return assistantMsg("{\"selected\":1,\"limitations\":\"same model; no independent proof\"}",usage=usage())
  return assistantMsg("sample " & $p.auxiliaryCalls,usage=usage())

suite "Default single-provider composition":
  test "zero argument module uses the active provider only when called":
    for enabled in [false,true]:
      let p=UnifiedFixture(invokeDeliberation:enabled,options:defaultGenerationOptions())
      let a=newAgent("default-deliberation",provider=p,config=buildConfig(
        interfaceEnabled=false,workspaceTools=false,modules=[deliberationModule()]),
        confirmationHandler=allow)
      check p.primaryCalls==0 and p.auxiliaryCalls==0
      check a.runSync("A problem to solve").status==rsCompleted
      if enabled:
        check p.primaryCalls==2 and p.auxiliaryCalls==3
        check "advisory_complete" in p.visible
        check "sample 1" in p.visible
        check a.session.providerSends.reservedCount()==5
      else:
        check p.primaryCalls==1 and p.auxiliaryCalls==0
        check a.session.providerSends.reservedCount()==1
