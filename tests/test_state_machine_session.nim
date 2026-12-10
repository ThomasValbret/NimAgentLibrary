import std/[json, options, os, strutils, tempfiles, unittest]
import nimagent
import nimagent/state_machine/session_binding
import nimagent/state_machine/agent_events
import nimagent/state_machine/plasticity_events
import nimagent/memory/plasticity

proc machineDefinition(version="1"):MachineDefinition =
  MachineDefinition(id:"lifecycle",version:version,
    regions: @[MachineRegion(id:"work",initial:"idle"),
      MachineRegion(id:"skill",initial:"ready")],
    states: @[MachineState(id:"idle",region:"work"),MachineState(id:"done",region:"work"),
      MachineState(id:"failed",region:"work"),MachineState(id:"ready",region:"skill"),
      MachineState(id:"review",region:"skill"),MachineState(id:"dormant",region:"skill")],
    transitions: @[
      MachineTransition(id:"complete",source:"idle",target:"done",event:"goal.verified",
        intentions: @["consider-next-goal"]),
      MachineTransition(id:"reject",source:"idle",target:"failed",event:"goal.rejected"),
      MachineTransition(id:"review-skill",source:"ready",target:"review",event:"plasticity.review",
        intentions: @["consider-requalification"]),
      MachineTransition(id:"sleep-skill",source:"ready",target:"dormant",event:"plasticity.dormant")])

type AnswerProvider = ref object of LLMProvider
  calls:int

method generate(p:AnswerProvider,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  return assistantMsg("fixture observation")

type RefusingStorage = ref object of MemoryStorageBackend
  refuse:bool
method appendRecord(b:RefusingStorage,kind:StoredRecordKind,recordId:string,
    payload:JsonNode,timestampMs:int64=0):StoredRecord =
  if b.refuse: raise newException(StorageError,"controlled persistence failure")
  procCall appendRecord(MemoryStorageBackend(b),kind,recordId,payload,timestampMs)

suite "Optional state-machine session integration":
  test "durable checkpoint and receipt are recovered together without replay":
    let dir=createTempDir("nimagent-machine-session-","")
    defer: removeDir(dir)
    let m=compileStateMachine(machineDefinition())
    let store=newFileStorageBackend(dir,"fsm-test",syncPolicy=sspFsync)
    let s=newSession(sessionId="fsm-test",storage=store)
    let b=openSessionMachine(m,s,"worker")
    check store.listRecords().len==0
    check b.readSessionMachine().snapshot.revision==0
    let event=MachineEvent(id:"verified-1",kind:"goal.verified")
    let first=b.planSessionMachine(event)
    let stale=b.planSessionMachine(MachineEvent(id:"other",kind:"goal.rejected"))
    let foreign=newSession(sessionId="foreign")
    let foreignBinding=openSessionMachine(m,foreign,"worker")
    expect ValueError: discard foreignBinding.commitSessionMachine(first)
    check foreignBinding.readSessionMachine().snapshot.revision==0
    let applied=b.commitSessionMachine(first)
    check applied.status==msAdvanced and applied.receipt.isSome
    check applied.receipt.get().intentions.len==1
    let intent=applied.receipt.get().intentions[0]
    check intent.symbol=="consider-next-goal"
    check store.listRecords({srkWorkingMemory}).len==1
    check b.commitSessionMachine(stale).status==msStale
    check b.advanceSessionMachine(event).status==msDuplicate
    check b.advanceSessionMachine(event).receipt.isNone
    check b.advanceSessionMachine(MachineEvent(id:"verified-1",kind:"goal.rejected")).status==msConflict
    check store.listRecords({srkWorkingMemory}).len==1
    check "_nimagent.stateMachine" notin s.workingMemory.formatWorkingMemoryBlock()
    store.close()
    let reopened=newFileStorageBackend(dir,"fsm-test",syncPolicy=sspFsync)
    defer: reopened.close()
    let recovered=recoverSession(reopened)
    let next=openSessionMachine(m,recovered,"worker")
    let view=next.readSessionMachine()
    check view.snapshot.revision==1 and view.lastReceipt.isSome
    check view.lastReceipt.get().intentions[0].id==intent.id
    check next.advanceSessionMachine(event).receipt.isNone
    check openSessionMachine(m,recovered,"other-worker").readSessionMachine().snapshot.revision==0
    let changed=compileStateMachine(machineDefinition("2"))
    expect ValueError: discard openSessionMachine(changed,recovered,"worker").readSessionMachine()

  test "failed persistence and session ownership do not report fresh intentions":
    let m=compileStateMachine(machineDefinition())
    let store=RefusingStorage(refuse:true)
    let s=newSession(sessionId="failure",storage=store)
    let b=openSessionMachine(m,s,"worker")
    let event=MachineEvent(id:"first",kind:"goal.verified")
    expect StorageError: discard b.advanceSessionMachine(event)
    check s.getFact(m.sessionMachineKey("worker")).len==0
    expect ValueError: discard b.advanceSessionMachine(event)
    check not s.isSessionRunBusy
    let other=newSession(sessionId="busy")
    let second=openSessionMachine(m,other,"worker")
    check other.tryAcquireSessionRun("running")
    expect ValueError: discard second.advanceSessionMachine(event)
    other.releaseSessionRun("running")
    check second.readSessionMachine().snapshot.revision==0

  test "generic goal module updates only settled goals, independently of learning":
    let m=compileStateMachine(machineDefinition())
    let p=AnswerProvider(options:defaultGenerationOptions())
    var outcomes:seq[MachineSessionUpdate]
    let a=newAgent("fsm",provider=p,config=buildConfig(interfaceEnabled=false,workspaceTools=false,
      modules=[stateMachineGoalModule(m,"worker",onUpdate=proc(host:Agent,event:GoalSettlementEvent,
        update:MachineSessionUpdate) = outcomes.add(update))]))
    let g=a.startGoal("Verify observation")
    let adv=GoalAdvanceOptions(verifier:proc(goal:GoalRecord,host:Agent):GoalCheckOutcome =
      GoalCheckOutcome(passed:true,proofRefs: @["fixture-proof"]))
    check a.advanceGoalSync(g.id,adv).attainment==gaVerifiedSuccess
    check p.calls==1 and outcomes.len==1 and outcomes[0].status==msAdvanced
    check a.advanceGoalSync(g.id,adv).attainment==gaVerifiedSuccess
    check p.calls==1 and outcomes.len==1
    let b=openSessionMachine(m,a.session,"worker")
    check b.readSessionMachine().snapshot.active[1].leaf=="done"
    let plain=a.startGoal("Unverified observation")
    check a.advanceGoalSync(plain.id).attainment==gaFinalAnswerReceived
    check outcomes.len==1 and p.calls==2
    check not a.tools.hasTool("procedureRead")

  test "optional bridge failure does not invalidate a verified goal":
    let m=compileStateMachine(machineDefinition())
    let p=AnswerProvider(options:defaultGenerationOptions())
    let a=newAgent("fsm",provider=p,config=buildConfig(interfaceEnabled=false,workspaceTools=false,
      modules=[stateMachineGoalModule(m,"worker",facts=proc(host:Agent,event:GoalSettlementEvent):
        Option[seq[MachineFact]] = raise newException(IOError,"controlled optional failure"))]))
    let g=a.startGoal("Verify observation")
    let adv=GoalAdvanceOptions(verifier:proc(goal:GoalRecord,host:Agent):GoalCheckOutcome =
      GoalCheckOutcome(passed:true,proofRefs: @["fixture-proof"]))
    check a.advanceGoalSync(g.id,adv).attainment==gaVerifiedSuccess
    check p.calls==1
    check openSessionMachine(m,a.session,"worker").readSessionMachine().snapshot.revision==0

  test "plasticity event is explicit and orthogonal to the work region":
    let m=compileStateMachine(machineDefinition())
    let s=newSession(sessionId="plastic")
    let b=openSessionMachine(m,s,"worker")
    let assessment=PlasticityAssessment(signal:plsReview,drift:true)
    let e=plasticityMachineEvent(assessment,"assessment-1","skill-id","r1")
    check e.kind=="plasticity.review"
    let update=b.advanceSessionMachine(e)
    check update.status==msAdvanced
    check update.view.snapshot.active== @[("skill","review"),("work","idle")]
    check update.receipt.get().intentions[0].symbol=="consider-requalification"
    check b.advanceSessionMachine(e).status==msDuplicate
    let contradictory=plasticityMachineEvent(PlasticityAssessment(signal:plsDormant),
      "assessment-1","skill-id","r1")
    check b.advanceSessionMachine(contradictory).status==msConflict
