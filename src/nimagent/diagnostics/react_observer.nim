## Opt-in developer diagnostics: bounded, read-only replay of a journal segment.
## It observes the runtime; it never drives it or calls a provider.
import std/json
import ../runtime/journal
import ../state_machine

proc observeReactJournal*(events: openArray[JournalEvent], firstEvent = 0, endEvent = -1): JsonNode =
  ## A real SDK state machine replaying the settled journal, not an installed
  ## controlling machine. Unhandled events remain explicit and chronological.
  # Supply the exact one-run segment, not an entire multi-run history.
  let stop = if endEvent == -1: events.len else: endEvent
  if firstEvent < 0 or firstEvent > stop or stop > events.len:
    raise newException(ValueError, "Invalid journal observation start")
  const phases = ["idle","active","context","inference","tools","terminal"]
  var spec = MachineDefinition(id:"catalogue-react-observer",version:"1",
    regions: @[MachineRegion(id:"cycle",initial:"idle")])
  for phase in phases: spec.states.add(MachineState(id:phase,region:"cycle"))
  template rule(before, after: string, eventKind: JournalEventKind) =
    spec.transitions.add(MachineTransition(id:before & "." & $eventKind & "." & after,
      source:before,target:after,event: $eventKind))
  rule("idle","active",jekRunStarted)
  for phase in ["active","context","inference","tools"]:
    rule(phase,"context",jekContextBuilt)
    rule(phase,"inference",jekInferenceStarted)
    rule(phase,"active",jekInferenceCompleted)
    rule(phase,"active",jekInferenceFailed)
    rule(phase,"tools",jekToolRequested)
    rule(phase,"tools",jekToolStarted)
    rule(phase,"tools",jekToolCompleted)
    rule(phase,"tools",jekToolDenied)
    rule(phase,"tools",jekToolFailed)
    rule(phase,"terminal",jekRunCompleted)
    rule(phase,"terminal",jekRunFailed)
    rule(phase,"terminal",jekTaskSuspended)
  let machine = compileStateMachine(spec)
  var snapshot = machine.initialSnapshot("campaign-stage")
  let length = stop - firstEvent
  var transitions = newJArray()
  for i in 0..<min(length,2048):
    let event = events[firstEvent+i]
    let decision = machine.advanceMachine(snapshot, MachineEvent(id:"e" & $i,kind: $event.kind))
    for selection in decision.selections:
      transitions.add(%*{"i":i,"event": $event.kind,"region":selection.region,
        "transition":selection.transitionId,"from":selection.fromLeaf,"to":selection.toLeaf,
        "revision":snapshot.revision})
  %*{"definition_sha256":machine.definitionDigest,"mode":"shadow_journal_replay",
    "events":min(length,2048),"complete":length <= 2048,"transitions":transitions,
    "unhandled":min(length,2048)-transitions.len,"final":snapshot.active[0].leaf}
