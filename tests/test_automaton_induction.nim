import std/[unittest]
import nimagent/state_machine/induction

proc trace(id:string,events:seq[string],positive:bool):AutomatonTrace =
  AutomatonTrace(id:id,events:events,verdict:(if positive:tvPositive else:tvNegative))

proc countTrace(id:string,n:int,positive:bool):AutomatonTrace =
  var events= @["start"]
  for i in 0..<n: events.add("tick")
  events.add(if positive:"done" else:"fail")
  trace(id,events,positive)

proc training():seq[AutomatonTrace] =
  for i in 1..3:
    result.add(countTrace("positive-" & $i,i,true))
    result.add(countTrace("negative-" & $i,i,false))

proc validation():seq[AutomatonTrace] =
  for i in 4..5:
    result.add(countTrace("positive-" & $i,i,true))
    result.add(countTrace("negative-" & $i,i,false))

suite "Bounded trace automaton induction":
  test "controlled state merges learn a loop and preserve both verdicts":
    let c=induceAutomaton("monitor",training())
    let summary=c.automatonSummary()
    check summary.learnedStates<summary.prefixStates
    check summary.acceptedMerges>0
    for t in training():
      check c.classifyTrace(t.events)==(if t.verdict==tvPositive:tcAccepted else:tcRejected)
    check c.classifyTrace(@["start","tick"])==tcUnknown
    check c.classifyTrace(@["start","foreign"])==tcUnknown
    let q=c.qualifyAutomaton(validation())
    check q.passed and q.correct==4 and q.baselineCorrect==0
    let view=c.qualifiedAutomatonDefinition(q)
    check view.acceptingStates.len>0 and view.rejectingStates.len>0
    check view.definition.regions.len==1
    for t in view.definition.transitions: check t.intentions.len==0
    var changed=q
    changed.correct=0
    expect ValueError: discard c.qualifiedAutomatonDefinition(changed)

  test "prefix-only mode cannot pretend to generalize":
    var p=defaultAutomatonInductionPolicy()
    p.maxMergeAttempts=0
    let c=induceAutomaton("prefix",training(),p)
    check c.automatonSummary().learnedStates==c.automatonSummary().prefixStates
    let q=c.qualifyAutomaton(validation())
    check not q.passed and q.correct==0
    for item in q.cases: check item.learned==tcUnknown
    expect ValueError: discard c.qualifiedAutomatonDefinition(q)

  test "unknown negative is not established rejection; no overlap in held-out":
    let c=induceAutomaton("monitor",training())
    var cases=validation()
    cases[1]=trace("other-negative",@["unknown"],false)
    let q=c.qualifyAutomaton(cases)
    check not q.passed
    cases=validation()
    cases[0]=countTrace("renamed-training-word",1,true)
    expect ValueError: discard c.qualifyAutomaton(cases)
    cases=validation()
    cases[0].id="positive-1"
    expect ValueError: discard c.qualifyAutomaton(cases)
    cases=validation()
    cases[2].events=cases[0].events
    expect ValueError: discard c.qualifyAutomaton(cases)

  test "locally similar states with contradictory deeper outcomes cannot merge":
    let rows= @[trace("positive",@["a","x","y","z"],true),
      trace("negative",@["b","x","y","z"],false)]
    let c=induceAutomaton("contrast",rows)
    check c.automatonSummary().refusedMerges>0
    check c.classifyTrace(rows[0].events)==tcAccepted
    check c.classifyTrace(rows[1].events)==tcRejected

  test "contradictions, bounds and deterministic order":
    var rows=training()
    let a=induceAutomaton("monitor",rows)
    swap(rows[0],rows[5])
    let b=induceAutomaton("monitor",rows)
    check a.automatonSummary().fingerprint==b.automatonSummary().fingerprint
    rows.add(countTrace("contradiction",1,true))
    rows[^1].verdict=tvNegative
    expect ValueError: discard induceAutomaton("monitor",rows)
    expect ValueError: discard induceAutomaton("monitor",@[countTrace("a",1,true),countTrace("b",2,true)])
    var p=defaultAutomatonInductionPolicy()
    p.tailDepth=0
    expect ValueError: discard induceAutomaton("monitor",training(),p)
    var long=AutomatonTrace(id:"long",verdict:tvPositive)
    for i in 0..MaxAutomatonTraceLength: long.events.add("tick")
    expect ValueError: discard induceAutomaton("monitor",@[long,countTrace("bad",1,false)])
