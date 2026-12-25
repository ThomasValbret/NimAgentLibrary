## Optional bridge from settled agent goals to a session-owned state machine.
## No procedural memory import, tool grants, or automatic intention execution.
import std/[json, options]
import ../core/[runtime, config]
import ../controls/declarations
import ../utils/digest
import ./session_binding

export session_binding

type
  MachineGoalFactsReader* = proc(a:Agent,event:GoalSettlementEvent):
    Option[seq[MachineFact]] {.closure.}
  MachineGoalObserver* = proc(a:Agent,event:GoalSettlementEvent,
    update:MachineSessionUpdate) {.closure.}

proc goalSettlementMachineEvent*(event:GoalSettlementEvent):MachineEvent =
  if event.sessionId.len==0 or event.goalId.len==0 or event.runId.len==0:
    raise newException(ValueError,"Incomplete goal settlement identity")
  # Verdict is deliberately excluded from the identity. Contradictory
  # deliveries for the same attempt conflict rather than become a new event.
  result.id="goal-" & sha256Hex($( %[event.sessionId,event.goalId,event.runId]))
  result.kind=if event.verdict==gsvVerifiedSuccess: "goal.verified" else: "goal.rejected"
  result.facts= @[("goalId",event.goalId),("runId",event.runId)]

proc consumeGoalSettlement*(b:SessionMachine,a:Agent,event:GoalSettlementEvent,
    facts:seq[MachineFact]= @[]):MachineSessionUpdate =
  ## Trusted host bridge; GoalSettlementEvent is a notification, not authority.
  a.requireModuleIdle()
  if event.sessionId!=a.session.sessionId or not b.belongsToSession(a.session):
    raise newException(ValueError,"Goal settlement session mismatch")
  b.advanceSessionMachine(goalSettlementMachineEvent(event),facts)

proc stateMachineGoalModule*(machine:StateMachine,instanceId:string,
    facts:MachineGoalFactsReader=nil,onUpdate:MachineGoalObserver=nil):ControlModule =
  ## The optional subscriber attaches after ordinary agent construction.
  ## No storage operation on mount, no work when absent, no model-facing tools.
  let observerId="fsm." & sha256Hex(machine.sessionMachineKey(instanceId))
  operatorModule(cmkStateMachine, proc():ModuleInstance =
    var active=false
    result.attach=proc(a:Agent) =
      let binding=openSessionMachine(machine,a.session,instanceId)
      a.attachGoalSettlementObserver(GoalSettlementObserver(id:observerId,
        notify:proc(host:Agent,event:GoalSettlementEvent) =
          if active: return
          active=true
          defer: active=false
          let context=if facts==nil: some(newSeq[MachineFact]()) else: facts(host,event)
          if context.isNone: return
          let update=binding.consumeGoalSettlement(host,event,context.get())
          if onUpdate!=nil: onUpdate(host,event,update)
      ))
  )
