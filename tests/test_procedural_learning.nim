import std/[json, options, os, strutils, tempfiles, unittest]
import nimagent
import nimagent/core/goal
import nimagent/core/execution
import nimagent/memory/procedural
import nimagent/memory/procedural_compiler
import nimagent/memory/procedural_events
import nimagent/state_machine/procedural_traces

type Learner = ref object of LLMProvider
  calls:int

method generate(p:Learner,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  case (p.calls-1) mod 3
  of 0: return assistantMsg("",@[ToolCall(id:"locate-" & $p.calls,name:"locate",arguments:"{}")])
  of 1: return assistantMsg("",@[ToolCall(id:"inspect-" & $p.calls,name:"inspect",arguments:"{}")])
  else: return assistantMsg("observed")

proc localTool(name:string,seen:ref int):Tool =
  Tool(name:name,owner:"fixture",description:"Read a fixture",
    schema: %*{"type":"object","properties":{},"additionalProperties":false},
    securityLevel:secStandard,permissions:{tpReadOnly,tpNoNetwork},
    action:proc(args:JsonNode):Future[string] {.async.} =
      inc seen[]
      return "fixture observation")

proc state(environment="fixture-v1",ready=true):ProcedureContext =
  ProcedureContext(family:"document lookup",environment:environment,
    facts: @[("ready", $ready)])

proc capture(a:Agent,seen:ref int,label:string):ProcedureEpisode =
  let before=seen[]
  var start=defaultGoalStartOptions()
  start.verifier=proc(g:GoalRecord,host:Agent):GoalCheckOutcome =
    GoalCheckOutcome(passed:seen[]==before+2,detail:"independently observed both reads",
      proofRefs: @[label & "-native-count-" & $seen[]])
  let progress=a.runTowardGoalSync("Find document " & label,start)
  check progress.attainment==gaVerifiedSuccess
  captureProcedureEpisode(a,progress.goalId,progress.run.runId,state())

suite "Scoped procedural learning":
  test "induce, hold-out qualify, progressive recall, reopen and withdraw":
    let dir=createTempDir("nimagent-procedure-","")
    defer: removeDir(dir)
    let scope=projectMemoryScope("fixture")
    let m=openProceduralMemory(dir,scope)
    var seen:ref int
    new(seen)
    let p=Learner(options:defaultGenerationOptions())
    let a=newAgent("learn",provider=p,tools=[localTool("locate",seen),localTool("inspect",seen)])
    let first=capture(a,seen,"one")
    let firstRef=m.recordProcedureEpisode(first)
    let e1=openProceduralMemory(dir,scope).loadProcedureEpisode(firstRef)
    let e2=capture(a,seen,"two")
    check p.calls==6
    expect ValueError: discard m.induceProcedure(e1,e1,"document lookup","observed")
    expect ValueError: discard m.induceProcedure(e1,e2,"document lookup","observed",@[("ready","false")])
    let saved=m.induceProcedure(e1,e2,"locate document and inspect it","verify document observation",@[("ready","true")])
    check saved.status==mwsApplied
    let id=saved.card.get().id
    let rev=saved.currentRevision
    check m.findProcedures(a,state(),"document").len==0
    let candidate=m.inspectProcedure(id).get()
    check candidate.state==psCandidate and candidate.steps.len==2
    check candidate.steps[0].tool=="locate" and candidate.steps[1].tool=="inspect"
    check m.induceProcedure(e2,e1,"locate document and inspect it","verify document observation",@[("ready","true")]).status==mwsAlreadyExists
    let cases= @[ProcedureValidationCase(id:"held-out-a",context:state(),expectApplicable:true),
      ProcedureValidationCase(id:"held-out-b",context:state(),expectApplicable:true),
      ProcedureValidationCase(id:"negative",context:state(ready=false),expectApplicable:false)]
    # Deterministic evaluator fixture: this validates the lifecycle contract,
    # not a measured improvement of a real model.
    var evaluations=0
    let evaluate:ProcedureEvaluator=proc(skill:LearnedProcedure,c:ProcedureValidationCase,
        withProcedure:bool):ProcedureTrial =
      inc evaluations
      ProcedureTrial(passed:true,verified:true,actions:(if withProcedure:2 else:4),
        tokens:(if withProcedure:10 else:20),proofRef:c.id & "-" & $withProcedure)
    var wrong=cases
    wrong[2].context=state()
    expect ValueError: discard m.qualifyProcedure(a,id,rev,wrong,evaluate)
    check evaluations==0
    let promoted=m.qualifyProcedure(a,id,rev,cases,evaluate)
    check promoted.status==mwsApplied and evaluations==4
    check m.readApplicableProcedure(a,state(),id,rev).isNone
    let reopened=openProceduralMemory(dir,scope)
    let hits=reopened.findProcedures(a,state(),"document")
    check hits.len==1 and hits[0].id==id and hits[0].revision==promoted.currentRevision
    check reopened.findProcedures(a,state("fixture-v2"),"document").len==0
    check reopened.findProcedures(a,state(ready=false),"document").len==0
    check reopened.findProcedures(a,state(),"unrelated").len==0
    check openProceduralMemory(dir,projectMemoryScope("other")).findProcedures(a,state(),"document").len==0
    let consumer=newAgent("consumer",offline=true,tools=[localTool("locate",seen),localTool("inspect",seen)],
      config=buildConfig(interfaceEnabled=false,workspaceTools=false,
        modules=[proceduralLearningModule(reopened,proc(host:Agent):ProcedureContext = state())]))
    let lookup=waitFor consumer.dispatchToolCall(ToolCall(id:"lookup",name:ProcedureFindTool,
      arguments: $(%*{"query":"document"})),"lookup","host")
    check lookup.state==asCompleted and id in lookup.rawOutput
    check "verify document observation" notin lookup.rawOutput
    let read=waitFor consumer.dispatchToolCall(ToolCall(id:"read",name:ProcedureReadTool,
      arguments: $(%*{"id":id,"revision":promoted.currentRevision})),"read","host")
    check read.state==asCompleted and "verify document observation" in read.rawOutput
    check reopened.withdrawProcedure(id,rev,"stale request").status==mwsStaleRevision
    reopened.revokeProcedureEpisode(firstRef,"source proof invalidated")
    check reopened.findProcedures(a,state(),"document").len==0
    expect ValueError: discard reopened.loadProcedureEpisode(firstRef)
    expect ValueError: discard reopened.recordProcedureEpisode(e1)
    check reopened.withdrawProcedure(id,promoted.currentRevision,"obsolete").status==mwsApplied
    check reopened.findProcedures(a,state(),"document").len==0
    check p.calls==6

  test "an ordinary completed answer without a host oracle is not an episode":
    var seen:ref int
    new(seen)
    let p=Learner(options:defaultGenerationOptions())
    let a=newAgent(provider=p,tools=[localTool("locate",seen),localTool("inspect",seen)])
    let progress=a.runTowardGoalSync("Find document")
    expect ValueError: discard captureProcedureEpisode(a,progress.goalId,progress.run.runId,state())


type RelationLearner = ref object of LLMProvider
  calls:int
  value:string
  different:bool
  recover:bool
  derived:bool

method generate(p:RelationLearner,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  var tool=""
  var value=p.value
  if p.recover:
    case p.calls
    of 1: tool="locate"
    of 2: tool="broken"
    of 3: tool="locate"
    of 4: tool="inspect"
    else: return assistantMsg("observed")
  else:
    case p.calls
    of 1: tool="locate"
    of 2: tool="inspect"
    else: return assistantMsg("observed")
  if tool=="inspect" and p.derived: value="id:" & value
  if tool=="inspect" and p.different: value="another-object"
  return assistantMsg("",@[ToolCall(id:"rel-" & $p.calls,name:tool,
    arguments: $(%*{"object":value}))])

proc relationTool(name:string,seen:ref int,derived=false):Tool =
  Tool(name:name,owner:"fixture",description:"Read a fixture",
    schema: %*{"type":"object","properties":{"object":{"type":"string"}},
      "required":["object"],"additionalProperties":false},
    securityLevel:secStandard,permissions:{tpReadOnly,tpNoNetwork},
    action:proc(args:JsonNode):Future[string] {.async.} =
      if name=="broken": raise newException(IOError,"controlled read failure")
      inc seen[]
      let value=args["object"].getStr()
      let found=if name=="locate" and derived: "id:" & value else: value
      return $(%*{"found":found}))

proc relationEpisode(value:string,different=false,recover=false,derived=false):ProcedureEpisode =
  var seen:ref int
  new(seen)
  let p=RelationLearner(value:value,different:different,recover:recover,derived:derived,
    options:defaultGenerationOptions())
  let a=newAgent("relations",provider=p,tools=[relationTool("locate",seen,derived),
    relationTool("inspect",seen,derived),relationTool("broken",seen,derived)])
  let context=state(if derived: "derived-v1" else: "fixture-v1")
  var start=defaultGoalStartOptions()
  start.verifier=proc(g:GoalRecord,host:Agent):GoalCheckOutcome =
    GoalCheckOutcome(passed:seen[]==(if recover:3 else:2),
      proofRefs: @["fixture-native-" & $seen[]],detail:"independent read count")
  let g=a.runTowardGoalSync("Find object",start)
  check g.attainment==gaVerifiedSuccess
  if recover:
    expect ValueError: discard captureProcedureEpisode(a,g.goalId,g.run.runId,context)
  captureProcedureEpisode(a,g.goalId,g.run.runId,context,
    argumentFields= @[("locate","object"),("inspect","object")],
    allowRecoveredReadFailures=recover,outputFields= @[("locate","found")])

suite "Procedural parameter induction":
  test "same parameter across independently varied objects, no saved values":
    let dir=createTempDir("nimagent-relation-","")
    defer: removeDir(dir)
    let scope=projectMemoryScope("relations")
    let m=openProceduralMemory(dir,scope)
    let e1=relationEpisode("FIRST_PRIVATE_OBJECT")
    let e2=relationEpisode("SECOND_PRIVATE_OBJECT")
    let e3=relationEpisode("THIRD_PRIVATE_OBJECT")
    let receipt=m.recordProcedureEpisode(e1)
    let reopened=openProceduralMemory(dir,scope)
    let saved=reopened.induceProcedure([e3,reopened.loadProcedureEpisode(receipt),e2],
      "locate then inspect","verified read",inferSharedFacts=true)
    check saved.status==mwsApplied
    let skill=reopened.inspectProcedure(saved.card.get().id).get()
    check skill.sourceEpisodes.len==3
    check skill.preconditions== @[("ready","true")]
    check skill.bindings.len==2
    check skill.bindings[0].parameter==skill.bindings[1].parameter
    check skill.bindings[0].field=="object"
    check skill.outputBindings.len==1
    check skill.outputBindings[0].sourceStep==1 and skill.outputBindings[0].targetStep==2
    check skill.outputBindings[0].sourceField=="found" and skill.outputBindings[0].targetField=="object"
    check skill.bindings[0].kind=="JString"
    check "PRIVATE_OBJECT" notin saved.card.get().text
    check reopened.induceProcedure([e2,e1,e3],"locate then inspect","verified read",
      inferSharedFacts=true).status==mwsAlreadyExists
    let different=relationEpisode("FOURTH_PRIVATE_OBJECT",different=true)
    let revised=reopened.induceProcedure([e1,e2,different],"locate then inspect","verified read")
    let uncertain=reopened.inspectProcedure(revised.card.get().id).get()
    check uncertain.bindings.len==2
    check uncertain.bindings[0].parameter!=uncertain.bindings[1].parameter
    check uncertain.outputBindings.len==0

  test "a recovered native read failure splits the successful subsequences":
    let dir=createTempDir("nimagent-recovered-","")
    defer: removeDir(dir)
    let m=openProceduralMemory(dir,projectMemoryScope("recovered"))
    let e1=relationEpisode("one",recover=true)
    let e2=relationEpisode("two",recover=true)
    let failures=e1.recoveredReadFailures()
    check failures.len==1 and failures[0].tool=="broken" and failures[0].afterSteps==1
    let first=m.loadProcedureEpisode(m.recordProcedureEpisode(e1))
    let saved=m.induceProcedure([first,e2],"locate then inspect","verified read")
    let skill=m.inspectProcedure(saved.card.get().id).get()
    check skill.steps.len==2
    check skill.steps[0].tool=="locate" and skill.steps[1].tool=="inspect"
    check skill.bindings.len==2
    check skill.bindings[0].parameter==skill.bindings[1].parameter


type SemanticLearner = ref object of LLMProvider
  calls:int
  mode:string
  captured:string
method modelSelectionId(p:SemanticLearner):string = "semantic-fixture-v1"
method resolvedModel(p:SemanticLearner):string = "semantic-fixture"
method knownContextTokens(p:SemanticLearner):int = 8192
method generate(p:SemanticLearner,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  check toolsSchema==nil and forceJson
  check requestOptions.maxRetries==0 and requestOptions.sendRegistry.maxPosts==1
  for msg in messages: p.captured.add(msg.content)
  if p.mode=="invent":
    return assistantMsg("{\"description\":\"lookup\",\"postcondition\":\"verify\",\"conditions\":[99],\"cautions\":[]}")
  return assistantMsg("{\"description\":\"Find then inspect a document\",\"postcondition\":\"Object is independently verified\",\"conditions\":[1],\"cautions\":[\"A completed tool chain does not prove the target was found\"]}",
    usage=TokenUsage(isReported:true,promptTokens:10,completionTokens:5,totalTokens:15))

proc failedRelationEpisode():ProcedureEpisode =
  var seen:ref int
  new(seen)
  let p=RelationLearner(value:"NEGATIVE_PRIVATE_OBJECT",options:defaultGenerationOptions())
  let a=newAgent("negative",provider=p,tools=[relationTool("locate",seen),
    relationTool("inspect",seen)])
  let goal=a.startGoal("Verify a document")
  let adv=GoalAdvanceOptions(verifier:proc(g:GoalRecord,host:Agent):GoalCheckOutcome =
    GoalCheckOutcome(passed:false,detail:"Independent target check failed",
      proofRefs: @["negative-oracle"]))
  let g=a.advanceGoalSync(goal.id,adv)
  check g.attainment==gaProgressObserved
  expect ValueError: discard captureProcedureEpisode(a,g.goalId,g.run.runId,state())
  captureNegativeProcedureEpisode(a,g.goalId,g.run.runId,state(),
    argumentFields= @[("locate","object"),("inspect","object")],
    outputFields= @[("locate","found")])

suite "Semantic induction and contrast evidence":
  test "one explicit isolated inference creates only an unpromoted candidate":
    let dir=createTempDir("nimagent-semantic-","")
    defer: removeDir(dir)
    let m=openProceduralMemory(dir,projectMemoryScope("semantic"))
    let e1=relationEpisode("FIRST_PRIVATE_OBJECT")
    let e2=relationEpisode("SECOND_PRIVATE_OBJECT")
    let neg=failedRelationEpisode()
    check neg.isNegativeEpisode
    let negRef=m.recordProcedureEpisode(neg)
    let negative=m.loadProcedureEpisode(negRef)
    check negative.isNegativeEpisode
    expect ValueError: discard m.induceProcedure([e1,negative],"lookup","verify")
    let p=SemanticLearner(options:defaultGenerationOptions())
    var seen:ref int
    new(seen)
    var cfg=defaultConfig()
    cfg.maxProviderSends=2
    let a=newAgent("semantic",provider=p,config=cfg,
      tools=[relationTool("locate",seen),relationTool("inspect",seen)])
    check p.calls==0
    let r=waitFor m.induceSemanticProcedure(a,@[e1,e2],"Document lookup",@[negative])
    check r.status=="applied"
    check p.calls==1 and r.usage.totalTokens==15 and a.totalUsage.totalTokens==15
    check a.session.providerSends.reservedCount()==1
    check "PRIVATE_OBJECT" notin p.captured
    check "host_verified_failure" in p.captured
    check a.session.entries.len==0
    let candidate=m.inspectProcedure(r.write.card.get().id).get()
    check candidate.state==psCandidate and candidate.cautions.len==1
    check candidate.contrastEpisodes.len==1 and candidate.outputBindings.len==1
    check m.findProcedures(a,state(),"document").len==0
    p.mode="invent"
    let bad=waitFor m.induceSemanticProcedure(a,@[e1,e2],"Document lookup")
    check bad.status=="refused" and bad.reason=="invalid_semantic_proposal"
    check p.calls==2
    let exhausted=waitFor m.induceSemanticProcedure(a,@[e1,e2],"Document lookup")
    check exhausted.status=="refused" and p.calls==2
    m.revokeProcedureEpisode(negRef,"negative oracle revoked")
    check m.inspectProcedure(candidate.id).isNone


type UsageLearner = ref object of LLMProvider
  calls:int
  skillId,revision:string
  useSteps:bool

method generate(p:UsageLearner,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  if p.calls==1:
    return assistantMsg("",@[ToolCall(id:"skill-read",name:ProcedureReadTool,
      arguments: $(%*{"id":p.skillId,"revision":p.revision}))])
  if p.useSteps and p.calls in 2..3:
    return assistantMsg("",@[ToolCall(id:"step-" & $p.calls,
      name:(if p.calls==2:"locate" else:"inspect"),arguments:"{\"object\":\"new-value\"}")])
  return assistantMsg("finished",usage=TokenUsage(isReported:true,promptTokens:10,
    completionTokens:5,totalTokens:15))

proc utilityAgent(m:ProceduralMemory,id,revision:string,useSteps:bool,
    seen:ref int,policy:ProcedureUtilityPolicy):Agent =
  let p=UsageLearner(skillId:id,revision:revision,useSteps:useSteps,options:defaultGenerationOptions())
  newAgent("use",provider=p,tools=[relationTool("locate",seen),relationTool("inspect",seen)],
    config=buildConfig(interfaceEnabled=false,workspaceTools=false,
      modules=[proceduralLearningModule(m,proc(host:Agent):ProcedureContext = state(),utility=policy)]))

proc observedUse(a:Agent,passed:bool,label:string):tuple[goalId,runId,readId:string] =
  let g=a.startGoal("Verify a document")
  let adv=GoalAdvanceOptions(verifier:proc(goal:GoalRecord,host:Agent):GoalCheckOutcome =
    GoalCheckOutcome(passed:passed,detail:"fixture independent verdict",proofRefs: @[label]))
  let r=a.advanceGoalSync(g.id,adv)
  check r.attainment==(if passed:gaVerifiedSuccess else:gaProgressObserved)
  result.goalId=r.goalId
  result.runId=r.run.runId
  for ev in a.journal.events:
    if ev.runId==result.runId and ev.kind==jekToolCompleted and
        ev.attributes{"toolName"}.getStr()==ProcedureReadTool:
      result.readId=ev.actionId

suite "Procedural utility and curation":
  test "consultation is not use; immutable verified feedback suppresses bad revisions":
    let dir=createTempDir("nimagent-utility-","")
    defer: removeDir(dir)
    let scope=projectMemoryScope("utility")
    let m=openProceduralMemory(dir,scope)
    let e1=relationEpisode("one")
    let e2=relationEpisode("two")
    let saved=m.induceProcedure([e1,e2],"locate document and inspect","verified read",
      preconditions= @[("ready","true")])
    let id=saved.card.get().id
    var seen:ref int
    new(seen)
    let host=newAgent("host",offline=true,tools=[relationTool("locate",seen),relationTool("inspect",seen)])
    let cases= @[ProcedureValidationCase(id:"positive-1",context:state(),expectApplicable:true),
      ProcedureValidationCase(id:"positive-2",context:state(),expectApplicable:true),
      ProcedureValidationCase(id:"negative-1",context:state(ready=false),expectApplicable:false)]
    let evaluate:ProcedureEvaluator=proc(skill:LearnedProcedure,c:ProcedureValidationCase,
        withProcedure:bool):ProcedureTrial =
      ProcedureTrial(passed:true,verified:true,actions:(if withProcedure:2 else:4),
        tokens:(if withProcedure:10 else:20),proofRef:c.id & "-" & $withProcedure)
    let promoted=m.qualifyProcedure(host,id,saved.currentRevision,cases,evaluate)
    let rev=promoted.currentRevision
    var policy=defaultProcedureUtilityPolicy()
    policy.minUses=2
    let justRead=utilityAgent(m,id,rev,false,seen,policy)
    let consultation=observedUse(justRead,true,"consultation-proof")
    expect ValueError:
      discard m.recordProcedureFeedback(justRead,consultation.goalId,consultation.runId,
        consultation.readId,true)
    discard m.recordProcedureFeedback(justRead,consultation.goalId,consultation.runId,
      consultation.readId,false)
    check m.procedureUtility(id,rev,policy).uses==0
    check m.procedureUtility(id,rev,policy).consultations==1
    let first=utilityAgent(m,id,rev,true,seen,policy)
    let a=observedUse(first,false,"first-failure")
    let baseline=some(ProcedureTrial(passed:true,verified:true,actions:3,tokens:50,
      proofRef:"first-baseline"))
    let ref1=m.recordProcedureFeedback(first,a.goalId,a.runId,a.readId,true,baseline)
    check m.recordProcedureFeedback(first,a.goalId,a.runId,a.readId,true,baseline)==ref1
    expect ValueError: discard m.recordProcedureFeedback(first,a.goalId,a.runId,a.readId,false)
    check m.findProcedures(host,state(),"document",utility=policy).len==1
    let second=utilityAgent(m,id,rev,true,seen,policy)
    let b=observedUse(second,false,"second-failure")
    let ref2=m.recordProcedureFeedback(second,b.goalId,b.runId,b.readId,true)
    let reopened=openProceduralMemory(dir,scope)
    let stats=reopened.procedureUtility(id,rev,policy)
    check stats.consultations==3 and stats.uses==2 and stats.failures==2
    check stats.paired==1 and stats.regressions==1
    check stats.tokenSamples==0 # Some fixture replies omit usage, never zero-filled.
    check needsReview(stats,policy)
    check reopened.findProcedures(host,state(),"document",utility=policy).len==0
    check reopened.readApplicableProcedure(host,state(),id,rev,utility=policy).isNone
    var adaptive=policy
    adaptive.plasticity=some(defaultPlasticityPolicy())
    let weighted=reopened.procedureUtility(id,rev,adaptive)
    check weighted.plasticity.isSome
    check weighted.plasticity.get().observations==2
    var unavailable=policy
    unavailable.maxFeedback=1
    check reopened.findProcedures(host,state(),"document",utility=unavailable).len==0
    check reopened.readApplicableProcedure(host,state(),id,rev,utility=unavailable).isNone
    var disabled=unavailable
    disabled.enabled=false
    check reopened.findProcedures(host,state(),"document",utility=disabled).len==1
    check reopened.readApplicableProcedure(host,state(),id,rev,utility=disabled).isSome
    check reopened.readApplicableProcedure(host,state(ready=false),id,rev,utility=disabled).isNone
    reopened.revokeProcedureFeedback(ref2,"oracle invalidated")
    check reopened.findProcedures(host,state(),"document",utility=policy).len==1
    expect ValueError: discard reopened.recordProcedureFeedback(second,b.goalId,b.runId,b.readId,true)
    let revised=reopened.reviseProcedure(id,rev,"refine method",[e1,e2],
      "locate document and verify observation","verified read",preconditions= @[("ready","true")])
    check revised.status==mwsApplied and revised.currentRevision!=rev
    check reopened.inspectProcedure(id).get().state==psCandidate
    check reopened.procedureUtility(id,revised.currentRevision,policy).uses==0
    check reopened.findProcedures(host,state(),"document",utility=policy).len==0
    check reopened.reviseProcedure(id,rev,"stale revision",[e1,e2],
      "locate and inspect","verified read").status==mwsStaleRevision

  test "consolidation reinduces over all parent episodes and leaves parents intact":
    let dir=createTempDir("nimagent-consolidate-","")
    defer: removeDir(dir)
    let m=openProceduralMemory(dir,projectMemoryScope("consolidation"))
    let e1=relationEpisode("one")
    let e2=relationEpisode("two")
    let e3=relationEpisode("three")
    let a=m.induceProcedure([e1,e2],"find document","verified read")
    let b=m.induceProcedure([e2,e3],"inspect document","verified read")
    let p1=(a.card.get().id,a.currentRevision)
    let p2=(b.card.get().id,b.currentRevision)
    expect ValueError:
      discard m.proposeProcedureConsolidation([p1,p2],[e1,e2],"combined","verified read")
    let combined=m.proposeProcedureConsolidation([p1,p2],[e1,e2,e3],"combined","verified read")
    check combined.status==mwsApplied
    let skill=m.inspectProcedure(combined.card.get().id).get()
    check skill.sourceEpisodes.len==3 and skill.state==psCandidate
    check m.inspectProcedure(p1[0]).isSome and m.inspectProcedure(p2[0]).isSome


suite "Optional settlement-driven procedural learning":
  test "verified events capture and induce across fresh agent instances without extra calls":
    let dir=createTempDir("nimagent-event-learning-","")
    defer: removeDir(dir)
    let scope=projectMemoryScope("events")
    var outcomes:seq[ProcedureLearningOutcome]
    var policy=defaultProcedureLearningEventPolicy()
    policy.minPositive=2
    policy.induceEvery=2
    let describe:ProcedureLearningSpecReader=proc(host:Agent,event:GoalSettlementEvent):
        Option[ProcedureLearningSpec] =
      check not host.session.advancingGoal and not host.session.isSessionRunBusy
      some(ProcedureLearningSpec(context:state(),description:"locate and inspect document",
        postcondition:"verify observation",inferSharedFacts:true,
        argumentFields: @[("locate","object"),("inspect","object")],
        outputFields: @[("locate","found")]))
    for i in 1..2:
      let m=openProceduralMemory(dir,scope)
      var seen:ref int
      new(seen)
      let provider=RelationLearner(value:"object-" & $i,options:defaultGenerationOptions())
      let a=newAgent("event",provider=provider,
        tools=[relationTool("locate",seen),relationTool("inspect",seen)],
        config=buildConfig(interfaceEnabled=false,workspaceTools=false,
          modules=[proceduralEventLearningModule(m,describe,policy,
            proc(o:ProcedureLearningOutcome) = outcomes.add(o))]))
      let g=a.startGoal("Verify document " & $i)
      let adv=GoalAdvanceOptions(verifier:proc(goal:GoalRecord,host:Agent):GoalCheckOutcome =
        GoalCheckOutcome(passed:seen[]==2,detail:"independent read count",
          proofRefs: @["event-oracle-" & $i]))
      let progress=a.advanceGoalSync(g.id,adv)
      check progress.attainment==gaVerifiedSuccess and provider.calls==3
      check not a.tools.hasTool(ProcedureReadTool)
      check a.advanceGoalSync(g.id,adv).attainment==gaVerifiedSuccess
      check provider.calls==3 and outcomes.len==i
    check outcomes[0].kind==ploCaptured
    check outcomes[1].kind==ploCandidateCreated
    let m=openProceduralMemory(dir,scope)
    let candidate=m.inspectProcedure(outcomes[1].candidateId).get()
    check candidate.state==psCandidate and candidate.sourceEpisodes.len==2
    check candidate.outputBindings.len==1
    check m.listProcedureEpisodes(state()).len==2
    m.revokeProcedureEpisode(outcomes[0].episodeRef,"invalidated source")
    check m.listProcedureEpisodes(state()).len==1
    check m.inspectProcedure(candidate.id).isNone

  test "unverified runs and disabled learning do not capture; observer errors do not change success":
    let dir=createTempDir("nimagent-event-isolation-","")
    defer: removeDir(dir)
    let m=openProceduralMemory(dir,projectMemoryScope("isolation"))
    var calls=0
    let describe:ProcedureLearningSpecReader=proc(host:Agent,event:GoalSettlementEvent):
        Option[ProcedureLearningSpec] =
      inc calls
      raise newException(IOError,"controlled optional failure")
    var policy=defaultProcedureLearningEventPolicy()
    for enabled in [false,true]:
      policy.enabled=enabled
      var seen:ref int
      new(seen)
      let p=RelationLearner(value:"x",options:defaultGenerationOptions())
      let a=newAgent("isolation",provider=p,tools=[relationTool("locate",seen),
        relationTool("inspect",seen)],config=buildConfig(interfaceEnabled=false,workspaceTools=false,
          modules=[proceduralEventLearningModule(m,describe,policy)]))
      let g=a.startGoal("Verify document")
      let adv=GoalAdvanceOptions(verifier:proc(goal:GoalRecord,host:Agent):GoalCheckOutcome =
        GoalCheckOutcome(passed:true,proofRefs: @["isolation-oracle"]))
      check a.advanceGoalSync(g.id,adv).attainment==gaVerifiedSuccess
      check p.calls==3
    check calls==1 and m.listProcedureEpisodes(state()).len==0
    var seen:ref int
    new(seen)
    let p=RelationLearner(value:"unverified",options:defaultGenerationOptions())
    let a=newAgent("unverified",provider=p,tools=[relationTool("locate",seen),
      relationTool("inspect",seen)],config=buildConfig(interfaceEnabled=false,workspaceTools=false,
        modules=[proceduralEventLearningModule(m,describe)]))
    check a.runTowardGoalSync("Unverified document").attainment==gaFinalAnswerReceived
    check calls==1 and p.calls==3

  test "negative verification is captured separately and never induces alone":
    let dir=createTempDir("nimagent-event-negative-","")
    defer: removeDir(dir)
    let m=openProceduralMemory(dir,projectMemoryScope("negative"))
    var seen:ref int
    new(seen)
    var outcomes:seq[ProcedureLearningOutcome]
    let describe:ProcedureLearningSpecReader=proc(host:Agent,event:GoalSettlementEvent):
        Option[ProcedureLearningSpec] =
      some(ProcedureLearningSpec(context:state(),description:"lookup",postcondition:"verify"))
    let p=RelationLearner(value:"x",options:defaultGenerationOptions())
    let a=newAgent("negative-event",provider=p,tools=[relationTool("locate",seen),
      relationTool("inspect",seen)],config=buildConfig(interfaceEnabled=false,workspaceTools=false,
        modules=[proceduralEventLearningModule(m,describe,onOutcome=proc(o:ProcedureLearningOutcome) =
          outcomes.add(o))]))
    let g=a.startGoal("Verify document")
    let adv=GoalAdvanceOptions(verifier:proc(goal:GoalRecord,host:Agent):GoalCheckOutcome =
      GoalCheckOutcome(passed:false,detail:"independent negative",proofRefs: @["negative-oracle"]))
    check a.advanceGoalSync(g.id,adv).attainment==gaProgressObserved
    check p.calls==3 and outcomes.len==1 and outcomes[0].kind==ploCaptured
    let rows=m.listProcedureEpisodes(state())
    check rows.len==1 and rows[0].episode.isNegativeEpisode()


suite "Procedural evidence to automaton bridge":
  test "verified episodes retain their structural alphabet and recovered-failure order":
    let dir=createTempDir("nimagent-automaton-","")
    defer: removeDir(dir)
    let m=openProceduralMemory(dir,projectMemoryScope("automata"))
    let positive=relationEpisode("PRIVATE_POSITIVE",recover=true)
    let negative=failedRelationEpisode()
    let view=procedureTraceView(positive)
    check view.actions.len==4
    check view.actions[0].tool=="locate" and view.actions[0].completed
    check view.actions[1].tool=="broken" and not view.actions[1].completed
    check view.actions[2].tool=="locate" and view.actions[3].tool=="inspect"
    let pos=m.recordProcedureEpisode(positive)
    let neg=m.recordProcedureEpisode(negative)
    let c=m.induceProceduralAutomaton("document-monitor",@[pos,neg])
    check c.proceduralAutomatonSummary().trainingTraces==2
    let symbols=c.proceduralAutomatonSymbols()
    var sawFailure=false
    for symbol in symbols:
      check "PRIVATE_" notin symbol.event
      if symbol.tool=="broken" and not symbol.completed: sawFailure=true
    check sawFailure
    m.revokeProcedureEpisode(pos,"source invalidated")
    expect ValueError: discard m.induceProceduralAutomaton("document-monitor",@[pos,neg])
    expect ValueError: discard m.qualifyProceduralAutomaton(c,@[pos,neg])


type FlowBaselineProvider = ref object of LLMProvider
  calls:int
  value:string
method generate(p:FlowBaselineProvider,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  # The fixture follows the same observable short/long paths, not a real LLM.
  if p.calls==1 or (p.value!="short" and p.calls==2):
    return assistantMsg("",@[ToolCall(id:"flow-base-" & $p.calls,name:"locate",
      arguments: $(%*{"object":p.value}))])
  if p.value!="short" and p.calls==3:
    return assistantMsg("",@[ToolCall(id:"flow-base-inspect",name:"inspect",
      arguments: $(%*{"object":p.value}))])
  return assistantMsg("verified observation")

suite "Qualified procedural compilation through existing TaskRuntime":
  test "read-only compiled routine runs native steps, verifies results, and refuses stale evidence":
    for derived in [false,true]:
      proc context(ready=true):ProcedureContext =
        state(if derived: "derived-v1" else: "fixture-v1",ready=ready)
      let dir=createTempDir("nimagent-compiled-","")
      defer: removeDir(dir)
      let m=openProceduralMemory(dir,projectMemoryScope("compiled"))
      let first=relationEpisode("training-one",derived=derived)
      let second=relationEpisode("training-two",derived=derived)
      let firstRef=m.recordProcedureEpisode(first)
      let saved=m.induceProcedure([first,second],"locate document and inspect",
        "verified document",preconditions= @[("ready","true")])
      let id=saved.card.get().id
      var native:ref int
      new(native)
      proc fresh():Agent =
        newAgent("compiled-fixture",offline=true,
          tools=[relationTool("locate",native,derived),relationTool("inspect",native,derived)])
      let host=fresh()
      let cases= @[ProcedureValidationCase(id:"skill-positive-1",context:context(),expectApplicable:true),
        ProcedureValidationCase(id:"skill-positive-2",context:context(),expectApplicable:true),
        ProcedureValidationCase(id:"skill-negative",context:context(ready=false),expectApplicable:false)]
      let evaluate:ProcedureEvaluator=proc(skill:LearnedProcedure,c:ProcedureValidationCase,
          withProcedure:bool):ProcedureTrial =
        ProcedureTrial(passed:true,verified:true,actions:(if withProcedure:2 else:4),
          tokens:(if withProcedure:10 else:20),proofRef:c.id & "-" & $withProcedure)
      let promoted=m.qualifyProcedure(host,id,saved.currentRevision,cases,evaluate)
      let rev=promoted.currentRevision
      let registryDir=createTempDir("nimagent-qualifications-","")
      defer: removeDir(registryDir)
      let registry=openCompilationRegistry(registryDir,projectMemoryScope("compiled"))
      var revokeOnStep=""
      let contract=CompilationContract(id:"fixture-oracles-v1",useObservedOutputs:true,
        step:proc(a:Agent,index:int,v:TaskStateView,attempt:StepAttemptRecord):StepCheckOutcome =
          let output=parseJson(attempt.rawOutput)
          let args=parseJson(attempt.arguments)
          let found=output{"found"}.getStr()
          if found.len==0 or (index==2 and found!=args{"object"}.getStr()) or
              (derived and index==1 and not found.startsWith("id:")):
            return failCheckOutcome("unexpected output")
          if revokeOnStep.len>0 and index==1:
            check registry.revokeCompilationQualification(revokeOnStep,"controlled live revocation")
          passOutcome(proofRef=a.session.sessionId & "-step-" & $index),
        final:proc(a:Agent,v:TaskStateView):StepCheckOutcome =
          if v.verifiedSteps.len!=2 or v.stepAttempts.len!=2:
            return failCheckOutcome("incomplete")
          let requested=parseJson(v.stepAttempts[0].arguments)["object"].getStr()
          let expected=if derived: "id:" & requested else: requested
          if parseJson(v.stepAttempts[1].arguments)["object"].getStr()!=expected or
              parseJson(v.stepAttempts[1].rawOutput)["found"].getStr()!=expected:
            return failCheckOutcome("wrong resolved object")
          passOutcome(proofRef=a.session.sessionId & "-independent-final"))
      let c=m.compileProcedureCandidate(host,context(),id,rev,contract)
      check c.compiledInputs().len==1
      var withoutLinks=contract
      withoutLinks.useObservedOutputs=false
      let unlinked=m.compileProcedureCandidate(host,context(),id,rev,withoutLinks)
      check unlinked.compiledInputs().len==(if derived:2 else:1)
      let key=c.compiledInputs()[0].parameter
      proc inputs(value:string):JsonNode =
        result=newJObject()
        result[key]= %value
      var heldOut:seq[CompilationCase]
      for i in 1..2:
        let value="held-out-" & $i
        # Real baseline fixture ReAct execution, not a fabricated cost counter.
        let provider=RelationLearner(value:value,derived:derived,options:defaultGenerationOptions())
        var baselineSeen:ref int
        new(baselineSeen)
        let a=newAgent("baseline",provider=provider,
          tools=[relationTool("locate",baselineSeen,derived),relationTool("inspect",baselineSeen,derived)])
        let g=a.startGoal("Verify document " & value)
        let adv=GoalAdvanceOptions(verifier:proc(goal:GoalRecord,host:Agent):GoalCheckOutcome =
          GoalCheckOutcome(passed:baselineSeen[]==2,proofRefs: @["baseline-" & value]))
        check a.advanceGoalSync(g.id,adv).attainment==gaVerifiedSuccess
        check provider.calls==3 and baselineSeen[]==2
        heldOut.add(CompilationCase(id:"compiled-positive-" & $i,context:context(),
          inputs:inputs(value),expectApplicable:true,
          baseline:CompilationBaseline(trial:ProcedureTrial(passed:true,verified:true,
            actions:baselineSeen[],tokens: -1,proofRef:"baseline-" & value),
            inferenceAttempts:provider.calls)))
      heldOut.add(CompilationCase(id:"compiled-negative",context:context(ready=false),
        inputs:inputs("not-applicable"),expectApplicable:false))
      let q=waitFor qualifyCompiledProcedure(c,heldOut,proc(item:CompilationCase):Agent = fresh())
      let report=q.compilationReport()
      check report.completed==2 and report.improved==2
      check report.baselineInferences==6 and report.compiledInferences==0
      check native[]==4
      let run=waitFor q.runQualifiedCompiledProcedure(fresh(),inputs("new-object"),
        proc(a:Agent):ProcedureContext = context())
      check run.status==crCompleted and run.task.status==tosCompleted
      check run.task.state.budget.toolCallsUsed==2 and run.task.state.budget.inferenceAttempts==0
      check native[]==6
      let actual=parseJson(run.task.state.stepAttempts[1].arguments)["object"].getStr()
      check actual==(if derived:"id:new-object" else:"new-object")
      let refused=waitFor q.runQualifiedCompiledProcedure(fresh(),inputs("new-object"),
        proc(a:Agent):ProcedureContext = context(ready=false))
      check refused.status==crRefused and not refused.hasRun and native[]==6
      let invalid=waitFor q.runQualifiedCompiledProcedure(fresh(),newJObject(),
        proc(a:Agent):ProcedureContext = context())
      check invalid.status==crRefused and not invalid.hasRun and native[]==6
      var driftReads=0
      var unexpected=relationTool("locate",native,derived)
      unexpected.action=proc(args:JsonNode):Future[string] {.async.} =
        inc driftReads
        return $(%*{"found":"different-object"})
      let driftAgent=newAgent("drift",offline=true,
        tools=[unexpected,relationTool("inspect",native,derived)])
      let drifted=waitFor q.runQualifiedCompiledProcedure(driftAgent,inputs("fresh-object"),
        proc(a:Agent):ProcedureContext = context())
      check drifted.status==crStopped and drifted.hasRun
      check driftReads==1 and native[]==6
      if not derived:
        let refId=registry.publishCompilationQualification(q)
        check q.qualificationReference()==refId
        let reopenedRegistry=openCompilationRegistry(registryDir,projectMemoryScope("compiled"))
        let reopenedMemory=openProceduralMemory(dir,projectMemoryScope("compiled"))
        let rebuilt=reopenedMemory.compileProcedureCandidate(host,context(),id,rev,contract)
        let restored=reopenedRegistry.restoreCompilationQualification(rebuilt,refId)
        check restored.compilationReport()==report
        var persistedReads:ref int
        new(persistedReads)
        proc persistentAgent(storage:StorageBackend=nil):Agent =
          newAgent("persistent-compiled",offline=true,storage=storage,
            tools=[relationTool("locate",persistedReads),relationTool("inspect",persistedReads)])
        let restoredRun=waitFor restored.runQualifiedCompiledProcedure(persistentAgent(),
          inputs("restored"),proc(a:Agent):ProcedureContext = context())
        check restoredRun.status==crCompleted and persistedReads[]==2
        let executionDir=createTempDir("nimagent-compiled-resume-","")
        defer: removeDir(executionDir)
        let firstStore=newFileStorageBackend(executionDir,"compiled-resume",syncPolicy=sspFsync)
        let pause=waitFor restored.runQualifiedCompiledProcedure(persistentAgent(firstStore),
          inputs("paused-object"),proc(a:Agent):ProcedureContext = context(),
          control=CompiledRunControl(executionId:"linear-1",stopAfterActions:1))
        require pause.hasRun and pause.task.state!=nil
        check pause.status==crStopped and pause.task.status==tosSuspended
        check pause.task.state.verifiedSteps== @["compiled_1"]
        check pause.task.state.budget.toolCallsUsed==1 and persistedReads[]==3
        firstStore.close()
        let nextStore=newFileStorageBackend(executionDir,"compiled-resume",syncPolicy=sspFsync)
        defer: nextStore.close()
        let resumedAgent=persistentAgent(nextStore)
        let wrong=waitFor restored.runQualifiedCompiledProcedure(resumedAgent,
          inputs("different-object"),proc(a:Agent):ProcedureContext = context(),
          control=CompiledRunControl(executionId:"linear-1",resume:true))
        check wrong.status==crRefused and persistedReads[]==3
        let resumed=waitFor restored.runQualifiedCompiledProcedure(resumedAgent,
          inputs("paused-object"),proc(a:Agent):ProcedureContext = context(),
          control=CompiledRunControl(executionId:"linear-1",resume:true))
        checkpoint "Controlled linear resume: " & resumed.reason
        require resumed.hasRun and resumed.task.state!=nil
        check resumed.status==crCompleted and resumed.task.taskId==pause.task.taskId
        check resumed.task.state.budget.toolCallsUsed==2 and persistedReads[]==4
        check resumed.task.state.budget.stepsUsed==4 and resumed.task.state.budget.inferenceAttempts==0
        for retry in [false,true]:
          let replay=waitFor restored.runQualifiedCompiledProcedure(resumedAgent,
            inputs("paused-object"),proc(a:Agent):ProcedureContext = context(),
            control=CompiledRunControl(executionId:"linear-1",resume:retry))
          check replay.status==crRefused and persistedReads[]==4
        var changedContract=contract
        changedContract.id="other-oracle"
        let changed=reopenedMemory.compileProcedureCandidate(host,context(),id,rev,changedContract)
        expect ValueError: discard reopenedRegistry.restoreCompilationQualification(changed,refId)
        let foreign=openCompilationRegistry(registryDir,projectMemoryScope("other-scope"))
        expect ValueError: discard foreign.restoreCompilationQualification(rebuilt,refId)
        revokeOnStep=refId
        let stopped=waitFor restored.runQualifiedCompiledProcedure(persistentAgent(),
          inputs("live-revocation"),proc(a:Agent):ProcedureContext = context())
        revokeOnStep=""
        check stopped.status==crStopped and persistedReads[]==5
        expect ValueError: discard reopenedRegistry.restoreCompilationQualification(rebuilt,refId)
        let denied=waitFor q.runQualifiedCompiledProcedure(persistentAgent(),
          inputs("after-revocation"),proc(a:Agent):ProcedureContext = context())
        check denied.status==crRefused and not denied.hasRun and persistedReads[]==5
        expect ValueError: discard registry.publishCompilationQualification(q)
      # Separate guarded flow qualification: exact same learned templates;
      # verified output chooses an early terminal or a bounded repetition.
      if not derived:
        var flowReads=0
        proc flowFixture(provider:LLMProvider=nil,storage:StorageBackend=nil):Agent =
          var locate=relationTool("locate",native)
          var inspect=relationTool("inspect",native)
          var visits=0
          locate.action=proc(args:JsonNode):Future[string] {.async.} =
            inc visits
            inc flowReads
            let value=args["object"].getStr()
            if value=="missing": return $(%*{"found":value})
            if value=="wrong-type": return $(%*{"found":value,"next":true})
            let next=if value=="short": "finish"
              elif value=="forever": "repeat"
              elif value=="unknown": "unknown"
              elif visits==1: "repeat" else: "inspect"
            return $(%*{"found":value,"next":next})
          inspect.action=proc(args:JsonNode):Future[string] {.async.} =
            inc flowReads
            return $(%*{"found":args["object"].getStr()})
          newAgent("flow-fixture",offline=provider==nil,provider=provider,storage=storage,tools=[locate,inspect])
        var flowContract=contract
        flowContract.id="flow-oracle-v1"
        flowContract.final=proc(a:Agent,v:TaskStateView):StepCheckOutcome =
          if v.verifiedSteps.len==0 or v.stepAttempts.len!=v.verifiedSteps.len:
            return failCheckOutcome("incomplete")
          let firstArgs=parseJson(v.stepAttempts[0].arguments)
          let value=firstArgs["object"].getStr()
          if value=="short":
            if v.stepAttempts.len!=1: return failCheckOutcome("wrong branch")
          elif v.stepAttempts.len!=3 or v.stepAttempts[^1].toolName!="inspect":
            return failCheckOutcome("wrong loop path")
          passOutcome(proofRef=a.session.sessionId & "-flow-final")
        let linear=m.compileProcedureCandidate(host,context(),id,rev,flowContract)
        let flow=compileGuardedFlow(linear,FlowSpec(id:"flow-v1",maxActions:4,
          edges: @[
            FlowEdge(id:"early",source:1,target:0,field:"next",kind:"JString",equals: %"finish"),
            FlowEdge(id:"repeat",source:1,target:1,field:"next",kind:"JString",equals: %"repeat"),
            FlowEdge(id:"inspect",source:1,target:2,field:"next",kind:"JString",equals: %"inspect"),
            FlowEdge(id:"done",source:2,target:0)]))
        proc flowCase(value:string,status:CompiledRunStatus,actions:int,why=""):FlowCase =
          var baseline=CompilationBaseline(inferenceAttempts: -1)
          if status==crCompleted:
            let provider=FlowBaselineProvider(value:value,options:defaultGenerationOptions())
            let a=flowFixture(provider)
            let before=flowReads
            let goal=a.startGoal("Verify document " & value)
            let adv=GoalAdvanceOptions(verifier:proc(g:GoalRecord,host:Agent):GoalCheckOutcome =
              GoalCheckOutcome(passed:flowReads-before==actions,
                proofRefs: @["flow-baseline-" & value]))
            check a.advanceGoalSync(goal.id,adv).attainment==gaVerifiedSuccess
            check flowReads-before==actions and provider.calls==actions+1
            baseline=CompilationBaseline(trial:ProcedureTrial(passed:true,verified:true,
              actions:flowReads-before,tokens: -1,proofRef:"flow-baseline-" & value),
              inferenceAttempts:provider.calls)
          FlowCase(caseData:CompilationCase(id:"flow-" & value,
            context:context(ready=status!=crRefused),inputs:inputs(value),
            expectApplicable:status!=crRefused,baseline:baseline),
            expected:status,expectedActions:actions,expectedStop:why)
        let flowCases= @[flowCase("short",crCompleted,1),
          flowCase("long",crCompleted,3),flowCase("denied",crRefused,0),
          flowCase("forever",crStopped,4,"flow_action_limit"),
          flowCase("unknown",crStopped,1,"flow_guard_unmatched"),
          flowCase("missing",crStopped,1,"flow_guard_unavailable"),
          flowCase("wrong-type",crStopped,1,"flow_guard_unavailable")]
        check flowReads==4
        let qualified=waitFor qualifyCompiledFlow(flow,flowCases,
          proc(item:CompilationCase):Agent = flowFixture())
        let summary=qualified.flowQualificationReport()
        check summary.completed==2 and summary.refused==1 and summary.stopped==4
        check summary.coveredTransitions.len==4 and flowReads==15
        let actual=waitFor qualified.runQualifiedCompiledFlow(flowFixture(),inputs("fresh"),
          proc(a:Agent):ProcedureContext = context())
        check actual.run.status==crCompleted and actual.transitions== @["repeat","inspect","done"]
        check actual.run.task.state.budget.inferenceAttempts==0 and flowReads==18
        let flowRef=registry.publishCompilationQualification(qualified)
        let reopenedRegistry=openCompilationRegistry(registryDir,projectMemoryScope("compiled"))
        let restoredFlow=reopenedRegistry.restoreCompilationQualification(flow,flowRef)
        check restoredFlow.flowQualificationReport()==summary
        let flowDir=createTempDir("nimagent-flow-resume-","")
        defer: removeDir(flowDir)
        let flowStore=newFileStorageBackend(flowDir,"flow-resume",syncPolicy=sspFsync)
        let flowPause=waitFor restoredFlow.runQualifiedCompiledFlow(flowFixture(storage=flowStore),
          inputs("resume-flow"),proc(a:Agent):ProcedureContext = context(),
          control=CompiledRunControl(executionId:"flow-1",stopAfterActions:2))
        require flowPause.run.hasRun and flowPause.run.task.state!=nil
        check flowPause.run.status==crStopped and flowPause.run.task.status==tosSuspended
        check flowPause.transitions== @["repeat","inspect"] and flowReads==20
        flowStore.close()
        let flowReopened=newFileStorageBackend(flowDir,"flow-resume",syncPolicy=sspFsync)
        defer: flowReopened.close()
        let flowAgent=flowFixture(storage=flowReopened)
        let flowResumed=waitFor restoredFlow.runQualifiedCompiledFlow(flowAgent,
          inputs("resume-flow"),proc(a:Agent):ProcedureContext = context(),
          control=CompiledRunControl(executionId:"flow-1",resume:true))
        checkpoint "Controlled flow resume: " & flowResumed.stopCode
        require flowResumed.run.hasRun and flowResumed.run.task.state!=nil
        check flowResumed.run.status==crCompleted and flowResumed.transitions== @["repeat","inspect","done"]
        check flowResumed.run.task.taskId==flowPause.run.task.taskId
        check flowResumed.run.task.state.budget.toolCallsUsed==3 and flowReads==21
        let flowReplay=waitFor restoredFlow.runQualifiedCompiledFlow(flowAgent,
          inputs("resume-flow"),proc(a:Agent):ProcedureContext = context(),
          control=CompiledRunControl(executionId:"flow-1",resume:true))
        check flowReplay.run.status==crRefused and flowReads==21
        expect ValueError: discard reopenedRegistry.restoreCompilationQualification(linear,flowRef)
        check reopenedRegistry.revokeCompilationQualification(flowRef,"flow oracle superseded")
        let rejected=waitFor restoredFlow.runQualifiedCompiledFlow(flowFixture(),inputs("fresh"),
          proc(a:Agent):ProcedureContext = context())
        check rejected.run.status==crRefused and not rejected.run.hasRun and flowReads==21
      m.revokeProcedureEpisode(firstRef,"qualification source revoked")
      let revoked=waitFor q.runQualifiedCompiledProcedure(fresh(),inputs("another"),
        proc(a:Agent):ProcedureContext = context())
      check revoked.status==crRefused and not revoked.hasRun and native[]==6
