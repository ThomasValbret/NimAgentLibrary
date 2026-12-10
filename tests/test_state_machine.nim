import std/[json, unittest]
import nimagent/state_machine

proc definition():MachineDefinition =
  MachineDefinition(id:"agent-lifecycle",version:"1",
    regions: @[MachineRegion(id:"work",initial:"idle"),
      MachineRegion(id:"memory",initial:"ready")],
    states: @[MachineState(id:"idle",region:"work"),
      MachineState(id:"active",region:"work",initial:"planning"),
      MachineState(id:"planning",region:"work",parent:"active"),
      MachineState(id:"executing",region:"work",parent:"active"),
      MachineState(id:"paused",region:"work"),
      MachineState(id:"ready",region:"memory"),
      MachineState(id:"review",region:"memory")],
    transitions: @[
      MachineTransition(id:"start",source:"idle",target:"active",event:"start",
        intentions: @["prepare"]),
      MachineTransition(id:"execute",source:"planning",target:"executing",event:"plan-ready",
        guards: @[MachineGuard(source:mgsFact,key:"verified",value:"yes")]),
      MachineTransition(id:"pause-parent",source:"active",target:"paused",event:"pause"),
      MachineTransition(id:"pause-child",source:"executing",target:"planning",event:"pause"),
      MachineTransition(id:"review",source:"ready",target:"review",event:"start",
        guards: @[MachineGuard(source:mgsActiveLeaf,key:"work",value:"idle")],
        intentions: @["inspect-memory"]),
      MachineTransition(id:"reenter",source:"active",target:"active",event:"reset")])

proc event(id,kind:string):MachineEvent = MachineEvent(id:id,kind:kind)

suite "Pure hierarchical state machine":
  test "orthogonal regions observe one pre-state, and parent/child hierarchy works":
    let m=compileStateMachine(definition())
    var s=m.initialSnapshot("one")
    check s.active== @[("memory","ready"),("work","idle")]
    let plan=m.planMachineEvent(s,event("1","start"))
    check plan.status==msAdvanced and plan.selections.len==2
    check plan.selections[0].intentions== @["inspect-memory"]
    check plan.selections[1].entered== @["active","planning"]
    check s.revision==0 and s.active[1].leaf=="idle"
    check m.commitMachineDecision(s,plan)==msAdvanced
    check s.revision==1 and s.active== @[("memory","review"),("work","planning")]
    check m.advanceMachine(s,event("2","plan-ready")).status==msUnhandled
    check s.active[1].leaf=="planning"
    check m.advanceMachine(s,event("3","plan-ready"),@[("verified","yes")]).status==msAdvanced
    let child=m.advanceMachine(s,event("4","pause"))
    check child.selections[0].transitionId=="pause-child"
    check s.active[1].leaf=="planning"
    let self=m.advanceMachine(s,event("5","reset"))
    check self.selections[0].exited== @["planning","active"]
    check self.selections[0].entered== @["active","planning"]
    let parent=m.advanceMachine(s,event("6","pause"))
    check parent.selections[0].transitionId=="pause-parent"
    check s.active[1].leaf=="paused"

  test "tied transition refuses the entire orthogonal step":
    var d=definition()
    d.transitions.add(MachineTransition(id:"conflicting",source:"idle",target:"paused",event:"start"))
    let m=compileStateMachine(d)
    var s=m.initialSnapshot("two")
    let before=m.encodeMachineSnapshot(s)
    let plan=m.advanceMachine(s,event("1","start"))
    check plan.status==msConflict and plan.selections.len==0
    check m.encodeMachineSnapshot(s)==before

  test "event identity, CAS, tampering and restoration":
    let m=compileStateMachine(definition())
    var s=m.initialSnapshot("three")
    let first=m.planMachineEvent(s,event("1","start"))
    let competing=m.planMachineEvent(s,event("2","start"))
    check m.commitMachineDecision(s,first)==msAdvanced
    check m.commitMachineDecision(s,competing)==msStale
    check m.advanceMachine(s,event("1","start")).status==msDuplicate
    check m.advanceMachine(s,event("1","pause")).status==msConflict
    let wire=m.encodeMachineSnapshot(s)
    var restored=m.decodeMachineSnapshot(wire)
    check m.encodeMachineSnapshot(restored)==wire
    var changed=m.planMachineEvent(restored,event("3","pause"))
    changed.selections[0].intentions.add("unapproved")
    expect ValueError: discard m.commitMachineDecision(restored,changed)
    check m.encodeMachineSnapshot(restored)==wire
    var d=definition()
    d.version="2"
    let different=compileStateMachine(d)
    expect ValueError: discard different.decodeMachineSnapshot(wire)
    var malformed=parseJson(wire)
    malformed["active"][1]["leaf"]= %"active"
    expect ValueError: discard m.decodeMachineSnapshot($malformed)

  test "malformed definitions and facts are rejected":
    var d=definition()
    d.states[2].initial="unknown"
    expect ValueError: discard compileStateMachine(d)
    d=definition()
    d.transitions[0].target="review"
    expect ValueError: discard compileStateMachine(d)
    d=definition()
    d.states[2].parent="planning"
    expect ValueError: discard compileStateMachine(d)
    let m=compileStateMachine(definition())
    var s=m.initialSnapshot("four")
    expect ValueError:
      discard m.planMachineEvent(s,event("1","start"),@[("a","1"),("a","2")])
    check s.revision==0

  test "declaration order is irrelevant and duplicate window is bounded":
    var d=definition()
    let original=compileStateMachine(d)
    swap(d.states[0],d.states[1])
    swap(d.transitions[0],d.transitions[1])
    swap(d.regions[0],d.regions[1])
    let m=compileStateMachine(d)
    check m.definitionDigest()==original.definitionDigest()
    var s=m.initialSnapshot("five")
    for i in 1..MaxMachineReceiptHistory+2:
      check m.advanceMachine(s,event($i,"unhandled")).status==msUnhandled
    check s.recent.len==MaxMachineReceiptHistory and s.revision==MaxMachineReceiptHistory+2
    check m.advanceMachine(s,event($(MaxMachineReceiptHistory+2),"unhandled")).status==msDuplicate
