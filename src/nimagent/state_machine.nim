## Deterministic, effect-free hierarchical state machines.
## One active leaf per orthogonal region. All regions see the same event and
## pre-transition state; commits are atomic in memory. No Agent or provider.
import std/[algorithm, json, options, strutils, tables, sets]
import ./utils/digest
import ./validation/strict_json

const
  MaxMachineStates* = 256
  MaxMachineRegions* = 16
  MaxMachineTransitions* = 1024
  MaxMachineDepth* = 32
  MaxMachineFacts* = 64
  MaxMachineEventFields* = 64
  MaxMachineReceiptHistory* = 128

type
  MachineFact* = tuple[key,value:string]
  MachineGuardSource* = enum
    mgsFact, mgsEvent, mgsActiveLeaf
  MachineGuardOp* = enum
    mgoEquals, mgoNotEquals, mgoPresent, mgoAbsent
  MachineGuard* = object
    source*: MachineGuardSource
    key*, value*: string
    op*: MachineGuardOp
  MachineRegion* = object
    id*, initial*: string
  MachineState* = object
    id*, region*, parent*, initial*: string
  MachineTransition* = object
    id*, source*, target*, event*: string
    priority*: int
    guards*: seq[MachineGuard]
    intentions*: seq[string] ## Advisory symbols, never effect execution.
  MachineDefinition* = object
    id*, version*: string
    regions*: seq[MachineRegion]
    states*: seq[MachineState]
    transitions*: seq[MachineTransition]
  MachineEvent* = object
    id*, kind*: string
    facts*: seq[MachineFact]
  MachineActive* = tuple[region,leaf:string]
  MachineReceipt* = object
    eventId*, eventDigest*: string
  MachineSnapshot* = object
    machineId*, definitionDigest*: string
    instanceId*: string
    revision*: int64
    active*: seq[MachineActive]
    recent*: seq[MachineReceipt]
  MachineStatus* = enum
    msAdvanced, msUnhandled, msDuplicate, msConflict, msStale
  MachineSelection* = object
    region*, transitionId*, fromLeaf*, toLeaf*: string
    exited*, entered*, intentions*: seq[string]
  MachineDecision* = object
    status*: MachineStatus
    expectedRevision*: int64
    eventId*: string
    selections*: seq[MachineSelection]
    ## Internal sealed plan; no arbitrary host mutation of next state.
    sourceDigest, eventDigest: string
    next: MachineSnapshot
    seal: string
  StateMachine* = ref object
    definition: MachineDefinition
    digest: string
    stateIndex: Table[string,int]
    children: Table[string,seq[string]]
    bySourceEvent: Table[(string,string),seq[int]]

proc requireId(s,what:string) =
  if s.len notin 1..128 or not s.allCharsInSet(Letters+Digits+{'_','-','.',':','/'}):
    raise newException(ValueError,"Invalid " & what)

proc requireValue(s,what:string) =
  if s.len>1024 or '\0' in s:
    raise newException(ValueError,"Invalid " & what)

proc checkedFacts(facts:openArray[MachineFact],limit:int):Table[string,string] =
  if facts.len>limit: raise newException(ValueError,"Machine fact ceiling")
  for f in facts:
    requireId(f.key,"fact key")
    requireValue(f.value,"fact value")
    if result.hasKey(f.key): raise newException(ValueError,"Duplicate machine fact")
    result[f.key]=f.value

proc factsJson(facts:openArray[MachineFact]):JsonNode =
  discard checkedFacts(facts,MaxMachineFacts)
  var sorted= @facts
  sorted.sort(proc(a,b:MachineFact):int = cmp(a.key,b.key))
  result=newJArray()
  for f in sorted: result.add(%*{"key":f.key,"value":f.value})

proc stateAt(m:StateMachine,id:string):MachineState =
  if not m.stateIndex.hasKey(id): raise newException(ValueError,"Unknown state: " & id)
  m.definition.states[m.stateIndex[id]]

proc lineage(m:StateMachine,id:string):seq[string] =
  ## Leaf to root; bounded even when validating a malformed definition.
  var cursor=id
  while cursor.len>0:
    if cursor in result or result.len>=MaxMachineDepth:
      raise newException(ValueError,"State ancestry cycle or depth ceiling")
    result.add(cursor)
    cursor=m.stateAt(cursor).parent

proc leafAt(m:StateMachine,id:string):string =
  result=id
  for depth in 0..<MaxMachineDepth:
    let state=m.stateAt(result)
    if state.initial.len==0: return
    result=state.initial
  raise newException(ValueError,"Initial-state depth ceiling")

proc definitionJson(d:MachineDefinition):JsonNode =
  var regions=newJArray()
  for r in d.regions: regions.add(%*{"id":r.id,"initial":r.initial})
  var states=newJArray()
  for s in d.states:
    states.add(%*{"id":s.id,"region":s.region,"parent":s.parent,"initial":s.initial})
  var transitions=newJArray()
  for t in d.transitions:
    var guards=newJArray()
    for g in t.guards:
      guards.add(%*{"source": $g.source,"op": $g.op,"key":g.key,"value":g.value})
    transitions.add(%*{"id":t.id,"source":t.source,"target":t.target,
      "event":t.event,"priority":t.priority,"guards":guards,"intentions":t.intentions})
  %*{"schema":"nimagent.state_machine/1","id":d.id,"version":d.version,
    "regions":regions,"states":states,"transitions":transitions}

proc compileStateMachine*(definition:MachineDefinition):StateMachine =
  ## Validate once, copy into an immutable-to-callers compiled definition.
  requireId(definition.id,"machine id")
  requireId(definition.version,"definition version")
  if definition.regions.len notin 1..MaxMachineRegions or
      definition.states.len notin 1..MaxMachineStates or
      definition.transitions.len>MaxMachineTransitions:
    raise newException(ValueError,"Machine definition ceiling")
  result=StateMachine(definition:definition)
  # Nim seq/string value semantics: canonical order is independent of declaration order.
  result.definition.regions.sort(proc(a,b:MachineRegion):int=cmp(a.id,b.id))
  result.definition.states.sort(proc(a,b:MachineState):int=cmp(a.id,b.id))
  result.definition.transitions.sort(proc(a,b:MachineTransition):int=cmp(a.id,b.id))
  var regions=initHashSet[string]()
  for r in result.definition.regions:
    requireId(r.id,"region id")
    if r.id in regions: raise newException(ValueError,"Duplicate region")
    regions.incl(r.id)
  for i,s in result.definition.states:
    requireId(s.id,"state id")
    if s.region notin regions or result.stateIndex.hasKey(s.id):
      raise newException(ValueError,"Duplicate state or unknown region")
    result.stateIndex[s.id]=i
    if s.parent.len>0: result.children.mgetOrPut(s.parent,@[]).add(s.id)
  for s in result.definition.states:
    if s.parent.len>0 and result.stateAt(s.parent).region!=s.region:
      raise newException(ValueError,"Cross-region state parent")
    discard result.lineage(s.id)
    let kids=result.children.getOrDefault(s.id)
    if (kids.len>0 and s.initial notin kids) or (kids.len==0 and s.initial.len>0):
      raise newException(ValueError,"Composite state requires a direct initial child")
  for r in result.definition.regions:
    let initial=result.stateAt(r.initial)
    if initial.region!=r.id or initial.parent.len>0:
      raise newException(ValueError,"Region initial must be a root of that region")
    discard result.leafAt(r.initial)
  var transitions=initHashSet[string]()
  for i,t in result.definition.transitions:
    requireId(t.id,"transition id")
    requireId(t.event,"event kind")
    if t.id in transitions or t.guards.len>32 or t.intentions.len>16:
      raise newException(ValueError,"Duplicate transition or transition ceiling")
    transitions.incl(t.id)
    let source=result.stateAt(t.source)
    let target=result.stateAt(t.target)
    if source.region!=target.region:
      raise newException(ValueError,"Cross-region transition forbidden")
    for g in t.guards:
      requireId(g.key,"guard key")
      requireValue(g.value,"guard value")
      if g.source==mgsActiveLeaf:
        if g.key notin regions:
          raise newException(ValueError,"Unknown guard region")
        if g.op in {mgoEquals,mgoNotEquals}:
          let state=result.stateAt(g.value)
          if state.region!=g.key or state.initial.len>0:
            raise newException(ValueError,"Active guard requires a leaf of the region")
      if g.op in {mgoPresent,mgoAbsent} and g.value.len>0:
        raise newException(ValueError,"Presence guard has no comparison value")
    for intent in t.intentions: requireId(intent,"intention")
    result.bySourceEvent.mgetOrPut((t.source,t.event),@[]).add(i)
  result.digest=sha256Hex($definitionJson(result.definition))

proc definitionDigest*(m:StateMachine):string =
  if m==nil: raise newException(ValueError,"Missing compiled machine")
  m.digest

proc definitionSnapshot*(m:StateMachine):MachineDefinition =
  discard m.definitionDigest()
  m.definition

proc snapshotJson(s:MachineSnapshot):JsonNode =
  var active=newJArray()
  for a in s.active: active.add(%*{"region":a.region,"leaf":a.leaf})
  var recent=newJArray()
  for r in s.recent: recent.add(%*{"eventId":r.eventId,"eventDigest":r.eventDigest})
  %*{"schema":"nimagent.machine_snapshot/1","machineId":s.machineId,
    "definitionDigest":s.definitionDigest,"instanceId":s.instanceId,"revision":s.revision,
    "active":active,"recent":recent}

proc snapshotDigest(s:MachineSnapshot):string =
  sha256Hex($snapshotJson(s))

proc validateSnapshot(m:StateMachine,s:MachineSnapshot) =
  if m==nil or s.machineId!=m.definition.id or s.definitionDigest!=m.digest or
      s.revision<0 or s.active.len!=m.definition.regions.len or
      s.recent.len>MaxMachineReceiptHistory or s.recent.len.int64>s.revision:
    raise newException(ValueError,"Machine snapshot identity or bounds mismatch")
  requireId(s.instanceId,"machine instance")
  for i,a in s.active:
    if a.region!=m.definition.regions[i].id:
      raise newException(ValueError,"Invalid snapshot region order or membership")
    let state=m.stateAt(a.leaf)
    if state.region!=a.region or state.initial.len>0:
      raise newException(ValueError,"Snapshot must contain exactly one active leaf per region")
  var ids=initHashSet[string]()
  for r in s.recent:
    requireId(r.eventId,"event receipt id")
    if r.eventId in ids or r.eventDigest.len!=64 or not r.eventDigest.allCharsInSet(HexDigits):
      raise newException(ValueError,"Invalid event receipt")
    ids.incl(r.eventId)

proc initialSnapshot*(m:StateMachine,instanceId:string):MachineSnapshot =
  discard m.definitionDigest()
  requireId(instanceId,"instance id")
  result=MachineSnapshot(machineId:m.definition.id,definitionDigest:m.digest,instanceId:instanceId)
  for r in m.definition.regions: result.active.add((r.id,m.leafAt(r.initial)))

proc encodeMachineSnapshot*(m:StateMachine,s:MachineSnapshot):string =
  m.validateSnapshot(s)
  $snapshotJson(s)

proc decodeMachineSnapshot*(m:StateMachine,raw:string):MachineSnapshot =
  if raw.len notin 1..131072: raise newException(ValueError,"Snapshot size ceiling")
  let n=parseStrictObject(raw)
  if n.len!=7 or n{"schema"}.getStr()!="nimagent.machine_snapshot/1" or
      n{"revision"}==nil or n["revision"].kind!=JInt or
      n{"active"}==nil or n["active"].kind!=JArray or
      n{"recent"}==nil or n["recent"].kind!=JArray or
      n["active"].len>MaxMachineRegions or n["recent"].len>MaxMachineReceiptHistory:
    raise newException(ValueError,"Invalid machine snapshot schema")
  for key in ["machineId","definitionDigest","instanceId"]:
    if n{key}==nil or n[key].kind!=JString: raise newException(ValueError,"Missing snapshot identity")
  result=MachineSnapshot(machineId:n["machineId"].getStr(),
    definitionDigest:n["definitionDigest"].getStr(),instanceId:n["instanceId"].getStr(),
    revision:n["revision"].getBiggestInt())
  for a in n["active"]:
    if a.kind!=JObject or a.len!=2 or a{"region"}==nil or a["region"].kind!=JString or
        a{"leaf"}==nil or a["leaf"].kind!=JString:
      raise newException(ValueError,"Invalid active-state record")
    result.active.add((a["region"].getStr(),a["leaf"].getStr()))
  for r in n["recent"]:
    if r.kind!=JObject or r.len!=2 or r{"eventId"}==nil or r["eventId"].kind!=JString or
        r{"eventDigest"}==nil or r["eventDigest"].kind!=JString:
      raise newException(ValueError,"Invalid event receipt record")
    result.recent.add(MachineReceipt(eventId:r["eventId"].getStr(),
      eventDigest:r["eventDigest"].getStr()))
  m.validateSnapshot(result)

proc guardPass(g:MachineGuard,facts,eventFields,active:Table[string,string]):bool =
  let values=case g.source
    of mgsFact: facts
    of mgsEvent: eventFields
    of mgsActiveLeaf: active
  let present=values.hasKey(g.key)
  case g.op
  of mgoEquals: present and values[g.key]==g.value
  of mgoNotEquals: present and values[g.key]!=g.value
  of mgoPresent: present
  of mgoAbsent: not present

proc selectedTransition(m:StateMachine,leaf,eventKind:string,
    facts,eventFields,active:Table[string,string]):tuple[index:int,ambiguous:bool] =
  ## Child handlers override ancestors. Priority resolves guards at one level.
  ## Ties are refused rather than silently resolved by declaration order.
  for source in m.lineage(leaf):
    var best = -1
    var ambiguous=false
    for index in m.bySourceEvent.getOrDefault((source,eventKind)):
      let t=m.definition.transitions[index]
      var passes=true
      for g in t.guards:
        if not guardPass(g,facts,eventFields,active):
          passes=false
          break
      if not passes: continue
      if best<0 or t.priority>m.definition.transitions[best].priority:
        best=index
        ambiguous=false
      elif t.priority==m.definition.transitions[best].priority: ambiguous=true
    if best>=0: return (best,ambiguous)
  (-1,false)

proc selection(m:StateMachine,a:MachineActive,t:MachineTransition):MachineSelection =
  result=MachineSelection(region:a.region,transitionId:t.id,fromLeaf:a.leaf,
    toLeaf:m.leafAt(t.target),intentions:t.intentions)
  let fromPath=m.lineage(a.leaf)
  let toPath=m.lineage(result.toLeaf)
  # External transitions exit/re-enter the declared source if it is an
  # ancestor of the destination; self transitions also re-enter.
  var boundary=""
  for id in fromPath:
    if id in toPath:
      boundary=id
      break
  if t.source in toPath:
    boundary=m.stateAt(t.source).parent
  for id in fromPath:
    if id==boundary: break
    result.exited.add(id)
  for id in toPath:
    if id==boundary: break
    result.entered.add(id)
  result.entered.reverse()

proc planSeal(d:MachineDecision):string =
  var selections=newJArray()
  for s in d.selections:
    selections.add(%*{"region":s.region,"transition":s.transitionId,"from":s.fromLeaf,
      "to":s.toLeaf,"exited":s.exited,"entered":s.entered,"intentions":s.intentions})
  sha256Hex($( %*{"status": $d.status,"expectedRevision":d.expectedRevision,
    "eventId":d.eventId,"eventDigest":d.eventDigest,"sourceDigest":d.sourceDigest,
    "next":snapshotJson(d.next),"selections":selections}))

proc planMachineEvent*(m:StateMachine,s:MachineSnapshot,event:MachineEvent,
    facts:seq[MachineFact]= @[]):MachineDecision =
  m.validateSnapshot(s)
  requireId(event.id,"event id")
  requireId(event.kind,"event kind")
  let hostFacts=checkedFacts(facts,MaxMachineFacts)
  let eventFields=checkedFacts(event.facts,MaxMachineEventFields)
  result=MachineDecision(status:msUnhandled,expectedRevision:s.revision,eventId:event.id,
    sourceDigest:snapshotDigest(s),next:s,
    eventDigest:sha256Hex($( %*{"kind":event.kind,"facts":factsJson(event.facts)})))
  for r in s.recent:
    if r.eventId==event.id:
      result.status=if r.eventDigest==result.eventDigest: msDuplicate else: msConflict
      result.seal=planSeal(result)
      return
  var active:Table[string,string]
  for a in s.active: active[a.region]=a.leaf
  for i,a in s.active:
    let choice=m.selectedTransition(a.leaf,event.kind,hostFacts,eventFields,active)
    if choice.ambiguous:
      result.status=msConflict
      result.selections.setLen(0)
      result.next=s
      result.seal=planSeal(result)
      return
    if choice.index>=0:
      let selected=m.selection(a,m.definition.transitions[choice.index])
      result.selections.add(selected)
      result.next.active[i].leaf=selected.toLeaf
  if s.revision==high(int64): raise newException(ValueError,"Machine revision exhausted")
  # Consume even unhandled events, so the same event cannot be retried after
  # a fact change and silently acquire new meaning.
  inc result.next.revision
  result.next.recent.add(MachineReceipt(eventId:event.id,eventDigest:result.eventDigest))
  if result.next.recent.len>MaxMachineReceiptHistory: result.next.recent.delete(0)
  if result.selections.len>0: result.status=msAdvanced
  result.seal=planSeal(result)

proc commitMachineDecision*(m:StateMachine,s:var MachineSnapshot,
    decision:MachineDecision):MachineStatus =
  ## Single-owner in-memory compare-and-set. Durable/multi-process CAS belongs
  ## to the caller's existing storage transaction, not this pure calculator.
  m.validateSnapshot(s)
  if decision.seal.len==0 or planSeal(decision)!=decision.seal:
    raise newException(ValueError,"Modified or unsealed machine decision")
  if s.revision!=decision.expectedRevision or snapshotDigest(s)!=decision.sourceDigest:
    return msStale
  if decision.status in {msAdvanced,msUnhandled}:
    m.validateSnapshot(decision.next)
    s=decision.next
  decision.status

proc advanceMachine*(m:StateMachine,s:var MachineSnapshot,event:MachineEvent,
    facts:seq[MachineFact]= @[]):MachineDecision =
  result=m.planMachineEvent(s,event,facts)
  discard m.commitMachineDecision(s,result)
