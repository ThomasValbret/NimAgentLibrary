# State machines

Import the independent pure state machine module. Define regions and states, compile once, and supply explicit events. No Agent or provider is needed.

```nim
import nimagent/state_machine

let machine = compileStateMachine(MachineDefinition(
  id: "worker", version: "1",
  regions: @[MachineRegion(id: "work", initial: "idle")],
  states: @[MachineState(id: "idle", region: "work"),
            MachineState(id: "busy", region: "work")],
  transitions: @[MachineTransition(id: "start", source: "idle",
    target: "busy", event: "start", intentions: @["schedule_work"])]))
var state = machine.initialSnapshot("worker-1")
let decision = machine.planMachineEvent(state,
  MachineEvent(id: "event-1", kind: "start"))
doAssert machine.commitMachineDecision(state, decision) == msAdvanced
let checkpoint = machine.encodeMachineSnapshot(state)
state = machine.decodeMachineSnapshot(checkpoint)

```

The host interprets symbolic intentions; it must not treat a transition as execution or authorization. Additional regions can track independent lifecycle concerns, and guards can inspect other regions' pre-event leaves. Composite states have an initial child and child handlers override parent handlers. See [contract](../contracts/state_machines.md) for precise conflict, deduplication and recovery semantics. A future adapter can consume goal settlement and plasticity signals without coupling the pure engine to those modules.
