## Bounded, deterministic induction of a labelled trace acceptor.
## Uses the existing state-machine calculator for replay; no Agent or LLM.
import std/[algorithm, json, strutils, tables, sets]
import ../state_machine
import ../utils/digest

export state_machine

const
  MaxAutomatonTraces* = 64
  MaxAutomatonTraceLength* = 64

type
  TraceVerdict* = enum
    tvPositive, tvNegative
  TraceClassification* = enum
    tcUnknown, tcAccepted, tcRejected
  AutomatonTrace* = object
    id*: string
    events*: seq[string]
    verdict*: TraceVerdict
  AutomatonInductionPolicy* = object
    tailDepth*: int = 1
    maxMergeAttempts*: int = 128 ## Zero keeps the prefix-tree witness.
    maxMerges*: int = 64
  AutomatonDefinitionView* = object
    definition*: MachineDefinition
    acceptingStates*, rejectingStates*: seq[string]
  AutomatonSummary* = object
    trainingTraces*, prefixStates*, learnedStates*: int
    mergeAttempts*, acceptedMerges*, refusedMerges*: int
    fingerprint*: string
  AutomatonModel = object
    machine: StateMachine
    labels: Table[string,TraceClassification]
  AutomatonCandidate* = ref object
    baseline, learned: AutomatonModel
    trainingIds, trainingWords: seq[string]
    summary: AutomatonSummary
  AutomatonCaseResult* = object
    traceId*, wordDigest*: string
    expected*, baseline*, learned*: TraceClassification
  AutomatonQualification* = object
    passed*: bool
    candidateFingerprint*: string
    cases*: seq[AutomatonCaseResult]
    positiveCases*, negativeCases*, correct*, baselineCorrect*: int
    seal: string
  TrieNode = object
    label: TraceClassification
    edges: Table[string,int]

proc defaultAutomatonInductionPolicy*():AutomatonInductionPolicy =
  AutomatonInductionPolicy()

proc validSymbol(value:string):bool =
  value.len in 1..128 and value.allCharsInSet(Letters+Digits+{'_','-','.',':','/'})

proc validateTrace(t:AutomatonTrace) =
  if not validSymbol(t.id) or t.events.len notin 1..MaxAutomatonTraceLength:
    raise newException(ValueError,"Invalid automaton trace identity or length")
  for event in t.events:
    if not validSymbol(event): raise newException(ValueError,"Invalid trace event kind")

proc expected(t:AutomatonTrace):TraceClassification =
  if t.verdict==tvPositive: tcAccepted else: tcRejected

proc wordDigest(t:AutomatonTrace):string = sha256Hex($(%t.events))

proc sortedEdges(n:TrieNode):seq[tuple[event:string,target:int]] =
  for event,target in n.edges: result.add((event,target))
  result.sort(proc(a,b:tuple[event:string,target:int]):int=cmp(a.event,b.event))

proc root(parents:seq[int],i:int):int =
  result=i
  while parents[result]!=result: result=parents[result]

proc unionRoots(parents:var seq[int],a,b:int):bool =
  let x=root(parents,a)
  let y=root(parents,b)
  if x==y: return false
  parents[max(x,y)]=min(x,y)
  true

proc consistentLabels(nodes:seq[TrieNode],parents:seq[int]):bool =
  var labels:Table[int,TraceClassification]
  for i,node in nodes:
    if node.label==tcUnknown: continue
    let representative=root(parents,i)
    if labels.hasKey(representative) and labels[representative]!=node.label:
      return false
    labels[representative]=node.label
  true

proc closeMerge(nodes:seq[TrieNode],parents:var seq[int],a,b:int):bool =
  ## Deterministic congruence closure. Every forced target merge is checked
  ## against both kinds of observed terminal label before accepting the trial.
  discard unionRoots(parents,a,b)
  while true:
    if not consistentLabels(nodes,parents): return false
    var edges:Table[(int,string),int]
    var changed=false
    for i,node in nodes:
      let source=root(parents,i)
      for event,target in node.edges:
        let key=(source,event)
        if edges.hasKey(key):
          if unionRoots(parents,edges[key],target): changed=true
        else: edges[key]=target
    if not changed: return true

proc tailSignature(nodes:seq[TrieNode],i,depth:int,
    memo:var Table[(int,int),string]):string =
  let key=(i,depth)
  if memo.hasKey(key): return memo[key]
  var suffixes=newJArray()
  if depth>0:
    for edge in sortedEdges(nodes[i]):
      let tail=tailSignature(nodes,edge.target,depth-1,memo)
      suffixes.add(%*[edge.event,tail])
  result=sha256Hex($( %*{"label": $nodes[i].label,"tails":suffixes}))
  memo[key]=result

proc stateId(i:int):string = "q" & $i

proc buildModel(id:string,nodes:seq[TrieNode],parents:seq[int]):AutomatonModel =
  var d=MachineDefinition(id:id,version:"induced-1",
    regions: @[MachineRegion(id:"trace",initial:stateId(root(parents,0)))])
  for i in 0..<nodes.len:
    if root(parents,i)==i: d.states.add(MachineState(id:stateId(i),region:"trace"))
  var edges:Table[(int,string),int]
  for i,node in nodes:
    let source=root(parents,i)
    if node.label!=tcUnknown: result.labels[stateId(source)]=node.label
    for event,target in node.edges:
      let key=(source,event)
      let dest=root(parents,target)
      if edges.hasKey(key) and edges[key]!=dest:
        raise newException(ValueError,"Nondeterministic induced transition")
      edges[key]=dest
  var ordered:seq[tuple[source:int,event:string,target:int]]
  for key,target in edges: ordered.add((key[0],key[1],target))
  ordered.sort(proc(a,b:tuple[source:int,event:string,target:int]):int =
    let c=cmp(a.source,b.source)
    if c!=0: c else: cmp(a.event,b.event))
  for i,e in ordered:
    d.transitions.add(MachineTransition(id:"t" & $i,source:stateId(e.source),
      target:stateId(e.target),event:e.event))
  result.machine=compileStateMachine(d)

proc replay(model:AutomatonModel,events:openArray[string]):TraceClassification =
  if events.len notin 1..MaxAutomatonTraceLength:
    raise newException(ValueError,"Trace replay length outside bounds")
  var s=model.machine.initialSnapshot("trace-replay")
  for i,event in events:
    if not validSymbol(event): raise newException(ValueError,"Invalid replay event")
    let decision=model.machine.advanceMachine(s,MachineEvent(id:"e" & $i,kind:event))
    if decision.status!=msAdvanced: return tcUnknown
  model.labels.getOrDefault(s.active[0].leaf,tcUnknown)

proc modelView(model:AutomatonModel):AutomatonDefinitionView =
  result.definition=model.machine.definitionSnapshot()
  for state,label in model.labels:
    case label
    of tcAccepted: result.acceptingStates.add(state)
    of tcRejected: result.rejectingStates.add(state)
    else: discard
  result.acceptingStates.sort()
  result.rejectingStates.sort()

proc induceAutomaton*(id:string,traces:openArray[AutomatonTrace],
    policy=defaultAutomatonInductionPolicy()):AutomatonCandidate =
  if not validSymbol(id) or traces.len notin 2..MaxAutomatonTraces or
      policy.tailDepth notin 1..4 or policy.maxMergeAttempts notin 0..1024 or
      policy.maxMerges notin 0..MaxMachineStates:
    raise newException(ValueError,"Invalid induction bounds")
  var ordered= @traces
  ordered.sort(proc(a,b:AutomatonTrace):int=cmp(a.id,b.id))
  var nodes= @[TrieNode()]
  var ids=initHashSet[string]()
  var positives,negatives=0
  var provenance=newJArray()
  result=AutomatonCandidate()
  for t in ordered:
    validateTrace(t)
    if t.id in ids: raise newException(ValueError,"Duplicate training trace identity")
    ids.incl(t.id)
    result.trainingIds.add(t.id)
    let digest=wordDigest(t)
    if digest notin result.trainingWords: result.trainingWords.add(digest)
    provenance.add(%*{"id":t.id,"word":digest,"verdict": $t.verdict})
    if t.verdict==tvPositive: inc positives
    else: inc negatives
    var cursor=0
    for event in t.events:
      if not nodes[cursor].edges.hasKey(event):
        if nodes.len>=MaxMachineStates:
          raise newException(ValueError,"Prefix-tree state ceiling exceeded; partition the corpus")
        let next=nodes.len
        nodes.add(TrieNode())
        nodes[cursor].edges[event]=next
      cursor=nodes[cursor].edges[event]
    let label=expected(t)
    if nodes[cursor].label notin {tcUnknown,label}:
      raise newException(ValueError,"Conflicting verdicts for the same training word")
    nodes[cursor].label=label
  if positives==0 or negatives==0:
    raise newException(ValueError,"Induction requires both positive and negative traces")
  var parents:seq[int]
  for i in 0..<nodes.len: parents.add(i)
  result.baseline=buildModel(id,nodes,parents)
  result.summary=AutomatonSummary(trainingTraces:ordered.len,prefixStates:nodes.len)
  var memo:Table[(int,int),string]
  var signatures:seq[string]
  for i in 0..<nodes.len: signatures.add(tailSignature(nodes,i,policy.tailDepth,memo))
  block merges:
    for i in 0..<nodes.len:
      for j in i+1..<nodes.len:
        if result.summary.mergeAttempts>=policy.maxMergeAttempts or
            result.summary.acceptedMerges>=policy.maxMerges: break merges
        if signatures[i]!=signatures[j] or root(parents,i)==root(parents,j): continue
        inc result.summary.mergeAttempts
        var trial= @parents
        if closeMerge(nodes,trial,i,j):
          parents=trial
          inc result.summary.acceptedMerges
        else: inc result.summary.refusedMerges
  result.learned=buildModel(id,nodes,parents)
  for t in ordered:
    if replay(result.baseline,t.events)!=expected(t) or
        replay(result.learned,t.events)!=expected(t):
      raise newException(ValueError,"Induction failed to preserve training verdicts")
  let view=modelView(result.learned)
  result.summary.learnedStates=view.definition.states.len
  result.summary.fingerprint=sha256Hex($( %*{
    "schema":"nimagent.trace_automaton/1","baseline":result.baseline.machine.definitionDigest(),
    "learned":result.learned.machine.definitionDigest(),"accepting":view.acceptingStates,
    "rejecting":view.rejectingStates,"training":provenance,
    "tailDepth":policy.tailDepth,"maxMergeAttempts":policy.maxMergeAttempts,
    "maxMerges":policy.maxMerges}))

proc requireCandidate(c:AutomatonCandidate) =
  if c==nil: raise newException(ValueError,"Missing automaton candidate")

proc automatonSummary*(c:AutomatonCandidate):AutomatonSummary =
  requireCandidate(c)
  c.summary

proc inspectAutomaton*(c:AutomatonCandidate,baseline=false):AutomatonDefinitionView =
  ## Inspection is not promotion, nor does the definition confer authority.
  requireCandidate(c)
  modelView(if baseline: c.baseline else: c.learned)

proc classifyTrace*(c:AutomatonCandidate,events:openArray[string],
    baseline=false):TraceClassification =
  requireCandidate(c)
  replay((if baseline:c.baseline else:c.learned),events)

proc qualificationSeal(q:AutomatonQualification):string =
  var cases=newJArray()
  for c in q.cases:
    cases.add(%*{"id":c.traceId,"word":c.wordDigest,"expected": $c.expected,
      "baseline": $c.baseline,"learned": $c.learned})
  sha256Hex($( %*{"fingerprint":q.candidateFingerprint,"passed":q.passed,
    "positive":q.positiveCases,"negative":q.negativeCases,"correct":q.correct,
    "baselineCorrect":q.baselineCorrect,"cases":cases}))

proc qualifyAutomaton*(c:AutomatonCandidate,heldOut:openArray[AutomatonTrace]):AutomatonQualification =
  requireCandidate(c)
  if heldOut.len notin 4..MaxAutomatonTraces:
    raise newException(ValueError,"Need bounded held-out positive and negative traces")
  var ordered= @heldOut
  ordered.sort(proc(a,b:AutomatonTrace):int=cmp(a.id,b.id))
  var ids,words:seq[string]
  result.candidateFingerprint=c.summary.fingerprint
  for t in ordered:
    validateTrace(t)
    let word=wordDigest(t)
    if t.id in ids or t.id in c.trainingIds or word in words or word in c.trainingWords:
      raise newException(ValueError,"Held-out trace identity or event word overlaps evidence")
    ids.add(t.id)
    words.add(word)
    if t.verdict==tvPositive: inc result.positiveCases
    else: inc result.negativeCases
    let wanted=expected(t)
    let baseline=replay(c.baseline,t.events)
    let learned=replay(c.learned,t.events)
    if baseline==wanted: inc result.baselineCorrect
    if learned==wanted: inc result.correct
    result.cases.add(AutomatonCaseResult(traceId:t.id,wordDigest:word,
      expected:wanted,baseline:baseline,learned:learned))
  if result.positiveCases<2 or result.negativeCases<2:
    raise newException(ValueError,"Need at least two held-out traces of each verdict")
  # Unknown is an abstention, not a proved negative.
  result.passed=result.correct==heldOut.len
  result.seal=qualificationSeal(result)

proc qualifiedAutomatonDefinition*(c:AutomatonCandidate,q:AutomatonQualification):AutomatonDefinitionView =
  ## Host opt-in export, not runtime installation. Report is bound to the
  ## exact training corpus, model and held-out results.
  requireCandidate(c)
  if not q.passed or q.candidateFingerprint!=c.summary.fingerprint or
      q.seal.len==0 or qualificationSeal(q)!=q.seal:
    raise newException(ValueError,"Automaton is not qualified by this report")
  modelView(c.learned)
