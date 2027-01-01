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

## Optional session and event adapters

Use `openSessionMachine(machine, session, "worker-1")` from `nimagent/state_machine/session_binding` to read/plan/commit/advance an explicit instance with the existing session backend. A file-backed session can recover the current checkpoint and last symbolic receipt; an in-memory session makes no disk writes. For agents, import `nimagent/state_machine/agent_events` and include `stateMachineGoalModule(machine, "worker-1")` in applicationConfig modules to receive settled verified goal events. A host facts callback can decline events or add authorized facts; an onUpdate callback sees the committed result. This module has no effect on ordinary goal attainment and does not mount procedural memory. For independently evaluated plasticity, import `nimagent/state_machine/plasticity_events`, construct a `plasticityMachineEvent(assessment, assessmentId, subjectId, revision)`, and submit it explicitly. These three adapters are independently usable. Do not execute a recovered symbolic intention as if it were a new request; use existing dispatch, budgets, confirmation and reconciliation for any separately authorized effect.

## Learning trace automata (10b)

Import `nimagent/state_machine/induction`. Supply positive and negative `AutomatonTrace` records with stable IDs and ordered symbolic events. `induceAutomaton` builds a prefix-tree baseline and a compact candidate; `classifyTrace` distinguishes accepted, rejected and unknown. Inspect both models with `inspectAutomaton` and size/merge counts with `automatonSummary`. Set `maxMergeAttempts=0` for the non-generalizing witness. Use `qualifyAutomaton` on at least two positive and two negative unseen words; only a passing unchanged report permits `qualifiedAutomatonDefinition`. The resulting definition is a monitor, not an executor. To learn from an existing procedural library, import `nimagent/state_machine/procedural_traces`, supply current episode references to `induceProceduralAutomaton` and `qualifyProceduralAutomaton`, and export with `qualifiedProceduralAutomatonDefinition`. Family, environment, tool contract and evidence availability are checked; original values are not copied. Use a fresh independent runtime verification for any actual task result.
