## Optional state machine persistence using the existing Session and backend.
## No automatic tool dispatch, scheduler, provider, or new storage engine.
import std/[json, options, strutils, sysrand, sets]
import ../state_machine
import ../memory/session
import ../utils/digest
import ../validation/strict_json

export state_machine

type
  MachineIntent* = object
    id*, symbol*, region*, transitionId*: string
    ordinal*: int
  MachineSessionReceipt* = object
    eventId*: string
    revision*: int64
    status*: MachineStatus
    intentions*: seq[MachineIntent]
  MachineSessionView* = object
    snapshot*: MachineSnapshot
    lastReceipt*: Option[MachineSessionReceipt]
  MachineSessionUpdate* = object
    status*: MachineStatus
    view*: MachineSessionView
    receipt*: Option[MachineSessionReceipt] ## Only present for a fresh commit.
  SessionMachine* = ref object
    machine: StateMachine
    session: Session
    sessionId, instanceId, key: string
    uncertain: bool
  SessionMachinePlan* = object
    decision*: MachineDecision
    owner: Session
    sessionId, key: string

proc belongsToSession*(b:SessionMachine,s:Session):bool =
  b!=nil and s!=nil and b.session==s and b.sessionId==s.sessionId

proc sessionMachineKey*(m:StateMachine,instanceId:string):string =
  let initial=m.initialSnapshot(instanceId)
  # Version is intentionally not part of the key: incompatible definitions
  # must refuse restoration, rather than silently start a second machine.
  "_nimagent.stateMachine." & sha256Hex($( %[initial.machineId,instanceId]))

proc openSessionMachine*(m:StateMachine,s:Session,instanceId:string):SessionMachine =
  if s==nil or s.storage==nil or s.sessionId.strip().len==0:
    raise newException(ValueError,"State machine requires an explicit session with storage")
  let key=m.sessionMachineKey(instanceId)
  # Lazy, no write or I/O at assembly. Existing checkpoints are validated
  # on access; optional observer installation cannot reset a machine.
  SessionMachine(machine:m,session:s,sessionId:s.sessionId,instanceId:instanceId,key:key)

proc checkBinding(b:SessionMachine) =
  if b==nil or b.session==nil or b.session.storage==nil or b.session.storage.closed or
      b.session.sessionId!=b.sessionId or b.uncertain:
    raise newException(ValueError,"State machine binding unavailable; recover the owning session")

proc lockBinding(b:SessionMachine):string =
  b.checkBinding()
  if b.session.advancingGoal:
    raise newException(ValueError,"State machine persistence requires a settled session")
  result="state-machine-"
  for byte in urandom(16): result.add(toHex(byte,2))
  if not b.session.tryAcquireSessionRun(result):
    raise newException(ValueError,"Session is busy")
  # Never permit a synchronous reentrant callback to mutate a goal in flight.
  if b.session.advancingGoal:
    b.session.releaseSessionRun(result)
    raise newException(ValueError,"Goal advancement is in flight")

proc intentId(b:SessionMachine,receipt:MachineSessionReceipt,region,transitionId:string,
    ordinal:int):string =
  sha256Hex($( %*[b.sessionId,b.instanceId,b.machine.definitionDigest(),
    receipt.eventId,$receipt.revision,region,transitionId,$ordinal]))

proc receiptFor(b:SessionMachine,d:MachineDecision,s:MachineSnapshot):MachineSessionReceipt =
  result=MachineSessionReceipt(eventId:d.eventId,revision:s.revision,status:d.status)
  for choice in d.selections:
    for i,symbol in choice.intentions:
      result.intentions.add(MachineIntent(id:b.intentId(result,choice.region,choice.transitionId,i),
        symbol:symbol,region:choice.region,transitionId:choice.transitionId,ordinal:i))

proc receiptJson(r:MachineSessionReceipt):JsonNode =
  var intents=newJArray()
  for i in r.intentions:
    intents.add(%*{"id":i.id,"symbol":i.symbol,"region":i.region,
      "transitionId":i.transitionId,"ordinal":i.ordinal})
  %*{"eventId":r.eventId,"revision":r.revision,"status": $r.status,"intentions":intents}

proc decodeReceipt(b:SessionMachine,s:MachineSnapshot,n:JsonNode):MachineSessionReceipt =
  if n==nil or n.kind!=JObject or n.len!=4 or n{"eventId"}==nil or n["eventId"].kind!=JString or
      n{"revision"}==nil or n["revision"].kind!=JInt or n{"status"}==nil or
      n["status"].kind!=JString or n{"intentions"}==nil or n["intentions"].kind!=JArray or
      n["intentions"].len>MaxMachineRegions*16:
    raise newException(ValueError,"Malformed machine receipt")
  result.eventId=n["eventId"].getStr()
  result.revision=n["revision"].getBiggestInt()
  case n["status"].getStr()
  of "msAdvanced": result.status=msAdvanced
  of "msUnhandled": result.status=msUnhandled
  else: raise newException(ValueError,"Invalid committed machine status")
  if result.revision!=s.revision or s.revision<1 or s.recent.len==0 or
      result.eventId!=s.recent[^1].eventId or
      (result.status==msUnhandled and n["intentions"].len!=0):
    raise newException(ValueError,"Machine receipt does not match checkpoint")
  let definition=b.machine.definitionSnapshot()
  var seen=initHashSet[string]()
  for row in n["intentions"]:
    if row.kind!=JObject or row.len!=5 or row{"ordinal"}==nil or row["ordinal"].kind!=JInt or
        row["ordinal"].getBiggestInt() notin 0'i64..15'i64:
      raise newException(ValueError,"Invalid intent record")
    for key in ["id","symbol","region","transitionId"]:
      if row{key}==nil or row[key].kind!=JString:
        raise newException(ValueError,"Invalid intent identity")
    let intent=MachineIntent(id:row["id"].getStr(),symbol:row["symbol"].getStr(),
      region:row["region"].getStr(),transitionId:row["transitionId"].getStr(),
      ordinal:row["ordinal"].getInt())
    var valid=false
    for t in definition.transitions:
      if t.id!=intent.transitionId: continue
      if intent.ordinal<t.intentions.len and t.intentions[intent.ordinal]==intent.symbol:
        for state in definition.states:
          if state.id==t.source and state.region==intent.region: valid=true
      break
    if not valid or intent.id in seen or
        intent.id!=b.intentId(result,intent.region,intent.transitionId,intent.ordinal):
      raise newException(ValueError,"Intent does not match the compiled definition")
    seen.incl(intent.id)
    result.intentions.add(intent)

proc readLocked(b:SessionMachine):MachineSessionView =
  b.checkBinding()
  let raw=b.session.getFact(b.key,"\0")
  if raw=="\0":
    return MachineSessionView(snapshot:b.machine.initialSnapshot(b.instanceId))
  if raw.len notin 1..262144: raise newException(ValueError,"Machine session envelope size ceiling")
  let n=parseStrictObject(raw)
  if n.len!=4 or n{"schema"}.getStr()!="nimagent.session_machine/1" or
      n{"sessionId"}.getStr()!=b.sessionId or n{"snapshot"}==nil or
      n["snapshot"].kind!=JObject or n{"lastReceipt"}==nil:
    raise newException(ValueError,"Machine session identity or format mismatch")
  result.snapshot=b.machine.decodeMachineSnapshot($n["snapshot"])
  if result.snapshot.instanceId!=b.instanceId:
    raise newException(ValueError,"Machine session instance mismatch")
  result.lastReceipt=some(b.decodeReceipt(result.snapshot,n["lastReceipt"]))

proc readSessionMachine*(b:SessionMachine):MachineSessionView =
  let owner=b.lockBinding()
  defer: b.session.releaseSessionRun(owner)
  b.readLocked()

proc planSessionMachine*(b:SessionMachine,event:MachineEvent,
    facts:seq[MachineFact]= @[]):SessionMachinePlan =
  let current=b.readSessionMachine()
  SessionMachinePlan(decision:b.machine.planMachineEvent(current.snapshot,event,facts),
    owner:b.session,sessionId:b.sessionId,key:b.key)

proc commitLocked(b:SessionMachine,current:MachineSessionView,
    d:MachineDecision):MachineSessionUpdate =
  var next=current.snapshot
  result.status=b.machine.commitMachineDecision(next,d)
  result.view=current
  if result.status notin {msAdvanced,msUnhandled}: return
  let receipt=b.receiptFor(d,next)
  let raw= $(%*{"schema":"nimagent.session_machine/1","sessionId":b.sessionId,
    "snapshot":parseStrictObject(b.machine.encodeMachineSnapshot(next)),
    "lastReceipt":receiptJson(receipt)})
  if raw.len>262144: raise newException(ValueError,"Machine session envelope size ceiling")
  # One existing working-memory record contains both checkpoint and symbolic
  # receipt. Session.setFact rolls back its in-memory change on write failure.
  # An uncertain append may nevertheless have reached disk: stop this binding
  # and require host recovery, never emit fresh intentions from that attempt.
  try:
    b.session.setFact(b.key,raw)
  except CatchableError:
    b.uncertain=true
    raise
  result.view=MachineSessionView(snapshot:next,lastReceipt:some(receipt))
  result.receipt=some(receipt)

proc commitSessionMachine*(b:SessionMachine,plan:SessionMachinePlan):MachineSessionUpdate =
  let owner=b.lockBinding()
  defer: b.session.releaseSessionRun(owner)
  if plan.owner!=b.session or plan.sessionId!=b.sessionId or plan.key!=b.key:
    raise newException(ValueError,"Machine plan belongs to another session or instance")
  b.commitLocked(b.readLocked(),plan.decision)

proc advanceSessionMachine*(b:SessionMachine,event:MachineEvent,
    facts:seq[MachineFact]= @[]):MachineSessionUpdate =
  let owner=b.lockBinding()
  defer: b.session.releaseSessionRun(owner)
  let current=b.readLocked()
  let d=b.machine.planMachineEvent(current.snapshot,event,facts)
  b.commitLocked(current,d)
