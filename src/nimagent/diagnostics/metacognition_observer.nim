## Structured diagnostic projection of already observed metacognitive decisions.
## No text, tool arguments, provider calls, policy activation or hidden state.
import std/[json, options]
import ../runtime/journal
import ../cognition/metacognition

type
  MetaDiagnosticCode* = enum
    mdcNone = "", mdcAuthorityDenied = "cognitive_authority_denied",
    mdcStagnation = "cognitive_stagnation", mdcUnknownEffect = "tool_outcome_unknown",
    mdcBudget = "tool_call_budget_exhausted"

  MetaDiagnostic* = object
    eventIndex*: int
    trigger*: Option[MetaTrigger]
    code*: Option[MetaDiagnosticCode]
    consecutive*, contractTurns*: Option[int]
    revised*, suspended*: Option[bool]

proc observeMetacognitionJournal*(events: openArray[JournalEvent], firstEvent = 0,
    endEvent = -1): seq[MetaDiagnostic] =
  ## Use a single run interval. Bounded prefix, typed values only.
  let stop = if endEvent == -1: events.len else: endEvent
  if firstEvent < 0 or firstEvent > stop or stop > events.len:
    raise newException(ValueError, "Invalid journal observation interval")
  for i in firstEvent..<firstEvent + min(stop-firstEvent, 2048):
    let event = events[i]
    let a = event.attributes
    if event.kind notin {jekPolicyDecision, jekPolicyFallback} or
        a == nil or a.kind != JObject or a{"policy"}.getStr != "nimagent/metacognition/1":
      continue
    var row = MetaDiagnostic(eventIndex:i-firstEvent)
    if a{"reason"} != nil and a["reason"].kind == JString:
      for reason in MetaTrigger:
        if $reason == a["reason"].getStr: row.trigger = some(reason)
    if a{"code"} != nil and a["code"].kind == JString:
      for code in MetaDiagnosticCode:
        if $code == a["code"].getStr: row.code = some(code)
    if a{"consecutive"} != nil and a["consecutive"].kind == JInt and
        a["consecutive"].getBiggestInt in 0..3:
      row.consecutive = some(a["consecutive"].getInt)
    if a{"contractTurns"} != nil and a["contractTurns"].kind == JInt and
        a["contractTurns"].getBiggestInt in 0..4:
      row.contractTurns = some(a["contractTurns"].getInt)
    if a{"revise"} != nil and a["revise"].kind == JBool: row.revised = some(a["revise"].getBool)
    if a{"suspend"} != nil and a["suspend"].kind == JBool: row.suspended = some(a["suspend"].getBool)
    result.add(row)
