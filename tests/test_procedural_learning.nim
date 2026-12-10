import std/[json, options, os, strutils, tempfiles, unittest]
import nimagent
import nimagent/core/goal
import nimagent/core/execution
import nimagent/memory/procedural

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
      arguments: "{\"query\":\"document\"}"}),"lookup","host")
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
