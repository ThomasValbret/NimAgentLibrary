## Optional bridge from the scoped verified procedural episode store.
## No model call, execution or new persistence layer.
import std/[json, algorithm]
import ../memory/procedural
import ../utils/digest
import ./induction

export induction

type
  ProcedureTraceSymbol* = object
    event*, tool*, contract*: string
    completed*: bool
  ProcedureAutomatonCandidate* = ref object
    candidate: AutomatonCandidate
    family,environment: string
    trainingRefs: seq[string]
    symbols: seq[ProcedureTraceSymbol]
  ProcedureAutomatonQualification* = object
    report*: AutomatonQualification
    heldOutRefs: seq[string]

proc projection(view:ProcedureTraceView):tuple[trace:AutomatonTrace,symbols:seq[ProcedureTraceSymbol]] =
  result.trace=AutomatonTrace(id:view.runIdentity,
    verdict:(if view.negative:tvNegative else:tvPositive))
  for action in view.actions:
    let event=(if action.completed:"tool.ok." else:"tool.failed.") &
      sha256Hex($( %[action.tool,action.contract]))
    result.trace.events.add(event)
    let symbol=ProcedureTraceSymbol(event:event,tool:action.tool,
      contract:action.contract,completed:action.completed)
    if symbol notin result.symbols: result.symbols.add(symbol)

proc readCorpus(m:ProceduralMemory,refs:openArray[string],family,environment:string):
    tuple[traces:seq[AutomatonTrace],symbols:seq[ProcedureTraceSymbol]] =
  if m==nil or refs.len notin 1..MaxAutomatonTraces:
    raise newException(ValueError,"Invalid procedural trace corpus")
  for reference in refs:
    let view=procedureTraceView(m.loadProcedureEpisode(reference))
    if view.episodeRef!=reference or view.family!=family or view.environment!=environment:
      raise newException(ValueError,"Episode does not match the procedural automaton corpus")
    let item=projection(view)
    result.traces.add(item.trace)
    for symbol in item.symbols:
      if symbol notin result.symbols: result.symbols.add(symbol)
  result.symbols.sort(proc(a,b:ProcedureTraceSymbol):int=cmp(a.event,b.event))

proc induceProceduralAutomaton*(m:ProceduralMemory,id:string,episodeRefs:openArray[string],
    policy=defaultAutomatonInductionPolicy()):ProcedureAutomatonCandidate =
  if m==nil or episodeRefs.len notin 2..MaxAutomatonTraces:
    raise newException(ValueError,"Invalid procedural induction corpus")
  let first=procedureTraceView(m.loadProcedureEpisode(episodeRefs[0]))
  let corpus=readCorpus(m,episodeRefs,first.family,first.environment)
  ProcedureAutomatonCandidate(candidate:induceAutomaton(id,corpus.traces,policy),
    family:first.family,environment:first.environment,trainingRefs: @episodeRefs,
    symbols:corpus.symbols)

proc proceduralAutomatonSummary*(c:ProcedureAutomatonCandidate):AutomatonSummary =
  if c==nil: raise newException(ValueError,"Missing procedural automaton")
  c.candidate.automatonSummary()

proc proceduralAutomatonSymbols*(c:ProcedureAutomatonCandidate):seq[ProcedureTraceSymbol] =
  if c==nil: raise newException(ValueError,"Missing procedural automaton")
  c.symbols

proc qualifyProceduralAutomaton*(m:ProceduralMemory,c:ProcedureAutomatonCandidate,
    heldOutRefs:openArray[string]):ProcedureAutomatonQualification =
  if c==nil: raise newException(ValueError,"Missing procedural automaton")
  discard readCorpus(m,c.trainingRefs,c.family,c.environment)
  let heldOut=readCorpus(m,heldOutRefs,c.family,c.environment)
  result=ProcedureAutomatonQualification(report:qualifyAutomaton(c.candidate,heldOut.traces),
    heldOutRefs: @heldOutRefs)

proc qualifiedProceduralAutomatonDefinition*(m:ProceduralMemory,c:ProcedureAutomatonCandidate,
    q:ProcedureAutomatonQualification):AutomatonDefinitionView =
  ## Recheck current source availability at export. The host must recheck
  ## provenance again before later use; this is not durable promotion.
  if c==nil: raise newException(ValueError,"Missing procedural automaton")
  discard readCorpus(m,c.trainingRefs,c.family,c.environment)
  let heldOut=readCorpus(m,q.heldOutRefs,c.family,c.environment)
  let current=qualifyAutomaton(c.candidate,heldOut.traces)
  if current!=q.report:
    raise newException(ValueError,"Qualification no longer matches current evidence")
  qualifiedAutomatonDefinition(c.candidate,q.report)
