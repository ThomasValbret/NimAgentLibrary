import std/[json, options, strutils, unittest]
import nimagent
import nimagent/controls/declarations
import nimagent/experimental/operator_link
import nimagent/testing
import nimagent/runtime/[errors, journal]
import nimagent/utils/async_compat

type SlowProvider = ref object of LLMProvider
  calls:int
  waiting:bool
  lastPrompt:string

method resolvedModel(p:SlowProvider):string = "operator-fixture"
method knownContextTokens(p:SlowProvider):int = 8192
method supportsProgressiveTransmission(p:SlowProvider):bool = false
method generate(p:SlowProvider,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  p.lastPrompt=""
  for msg in messages: p.lastPrompt.add(msg.content & "\n")
  while p.waiting: await sleepAsync(5)
  requestOptions.cancellation.raiseIfCancelled()
  return assistantMsg("fixture response")

proc frame(a:Agent,epoch,id:int64,kind:string,extras:JsonNode=newJObject()):string =
  let n = %*{"version":1,"session":a.session.sessionId,"connection":epoch,
    "request":id,"kind":kind}
  for k,v in extras.pairs: n[k]=v
  $n

proc epoch(n:JsonNode):int64 = n["connection"].getBiggestInt()

suite "Experimental operator link":
  test "remote is not implicit; allowlisted declared controls and replay protection":
    let a=newAgent("local",offline=true)
    check not a.allowsControl(cmRemote)
    expect ValueError: discard newOperatorLink(a,OperatorGrant())
    var calls=0
    let cmd=declareCommand("inspect-fixture","Fixture",{cmRemote},
      proc(a:Agent,ch:ControlMode):Future[string] {.async.} =
        check ch==cmRemote
        inc calls
        return "PRIVATE_CANARY")
    let local=declareQuery("local-only","Local",{cmEmbedded},proc(a:Agent):string="local")
    let b=newAgent("remote",offline=true,config=AgentConfig(control:some(
      ControlPolicy(modes:{cmRemote,cmEmbedded},commands: @[cmd,local]))))
    expect ValueError: discard newOperatorLink(b,OperatorGrant(controls: @["local-only"]))
    let l=newOperatorLink(b,OperatorGrant(controls: @["inspect-fixture"]),capacity=4)
    defer: l.close()
    let hello=l.connect()
    let e=hello.epoch
    check hello["capabilities"]["controls"].len==1
    check l.submit("{")["kind"].getStr()=="reject"
    check l.submit(repeat("x",MaxOperatorFrameBytes+1))["kind"].getStr()=="reject"
    check l.submit(frame(b,e,1,"control",%*{"control":"local-only"}))["kind"].getStr()=="reject"
    let req=frame(b,e,2,"control",%*{"control":"inspect-fixture"})
    check l.submit(req)["kind"].getStr()=="ack"
    waitFor l.waitIdle()
    check calls==1
    check l.submit(req)["kind"].getStr()=="reject"
    check "PRIVATE_CANARY" notin $l.poll(e,0)
    check l.poll(e,0)["lastReceipt"]["status"].getStr()=="returned"
    discard b.journal.emitEvent(jekRunStarted,message="TRACE_ONLY_CANARY")
    for ev in l.poll(e,0)["events"]:
      check ev["kind"].getStr()!="observation"
    check "TRACE_ONLY_CANARY" notin $l.poll(e,0)
    l.disconnect(e)
    let e2=l.connect().epoch
    check e2!=e
    check l.submit(frame(b,e,3,"control",%*{"control":"inspect-fixture"}))["kind"].getStr()=="reject"
    check l.submit(frame(b,e2,2,"control",%*{"control":"inspect-fixture"}))["kind"].getStr()=="reject"
    check l.submit(frame(b,e2,3,"control",%*{"control":"inspect-fixture"}))["kind"].getStr()=="ack"
    waitFor l.waitIdle()
    check calls==2
    check l.poll(e2,0)["gap"].getBool()

  test "busy run, correlated interrupt, drain, then explicit continuation":
    let p=SlowProvider(options:defaultGenerationOptions(),waiting:true)
    let a=newAgent("turn",p,executionMode=emDirect,config=AgentConfig(control:some(
      ControlPolicy(modes:{cmRemote}))))
    let l=newOperatorLink(a,OperatorGrant(allowTurn:true,allowCancel:true,allowIntervention:true,allowText:true))
    defer: l.close()
    let e=l.connect().epoch
    let prior=a.runCancellation
    check l.submit(frame(a,e,1,"turn",%*{"text":"first"}))["kind"].getStr()=="ack"
    for i in 0..<100:
      if p.calls>0: break
      waitFor sleepAsync(5)
    check p.calls==1
    check l.submit(frame(a,e,2,"intervene",%*{"target":99,"text":"wrong"}))["kind"].getStr()=="reject"
    check l.submit(frame(a,e,3,"intervene",%*{"target":1,"text":"corrected mandate"}))["kind"].getStr()=="ack"
    check l.poll(e,0)["activeRequest"].getInt()==1
    check l.submit(frame(a,e,4,"continue"))["kind"].getStr()=="reject"
    check p.calls==1
    p.waiting=false
    waitFor l.waitIdle()
    let stopped=l.poll(e,0)
    check stopped["activeRequest"].getInt()==0
    check stopped["lastReceipt"]["cancellationRequested"].getBool()
    check stopped["interventionPending"].getBool()
    check l.submit(frame(a,e,5,"turn",%*{"text":"bypass"}))["kind"].getStr()=="reject"
    check l.submit(frame(a,e,6,"continue"))["kind"].getStr()=="ack"
    waitFor l.waitIdle()
    check p.calls==2
    check "corrected mandate" in p.lastPrompt
    check not l.poll(e,0)["interventionPending"].getBool()
    check l.poll(e,0)["lastReceipt"]["status"].getStr()=="rsCompleted"
    check a.runCancellation==prior

  test "approval must match the pending action; private arguments never traverse metadata":
    var effects=0
    var gated=0
    let tool=Tool(name:"fixtureRead",description:"Fixture",schema: %*{"type":"object"},
      permissions:defaultSafePermissions(),securityLevel:secStandard,mandatoryConfirmation:true,
      action:proc(args:JsonNode):Future[string] {.async.} =
        inc effects
        return "PRIVATE_TOOL_OUTPUT")
    let cmd=declareCommand("fixture-command","Fixture",{cmRemote},
      proc(a:Agent,ch:ControlMode):Future[string] {.async.} =
        let reply=await a.dispatchToolCall(ToolCall(id:"fixture-call",name:"fixtureRead",
          arguments:"{\"private\":\"PRIVATE_APPROVAL_ARGUMENT\"}"),"fixture","fixture-run")
        return $reply.state)
    let a=newAgent("approval",offline=true,tools=[tool],config=AgentConfig(control:some(
      ControlPolicy(modes:{cmRemote},commands: @[cmd]))))
    let l=newOperatorLink(a,OperatorGrant(controls: @["fixture-command"],approvalTimeoutMs:1000,
      approvalGate:proc(req:ApprovalRequest):bool =
        inc gated
        req.toolName=="fixtureRead" and req.arguments{"private"}.getStr()=="PRIVATE_APPROVAL_ARGUMENT"))
    defer: l.close()
    let e=l.connect().epoch
    check l.submit(frame(a,e,1,"control",%*{"control":"fixture-command"}))["kind"].getStr()=="ack"
    var approval:JsonNode
    for i in 0..<100:
      for ev in l.poll(e,0)["events"]:
        if ev["kind"].getStr()=="approval": approval=ev["data"]
      if approval!=nil: break
      waitFor sleepAsync(5)
    require approval!=nil
    check gated==1 and effects==0
    check l.poll(e,0)["pendingApproval"]["action"]==approval["action"]
    check "PRIVATE_APPROVAL_ARGUMENT" notin $l.poll(e,0)
    check l.submit(frame(a,e,2,"approval",%*{"target":1,"run":approval["run"],
      "action":"wrong","approved":true}))["kind"].getStr()=="reject"
    check effects==0
    check l.submit(frame(a,e,3,"approval",%*{"target":1,"run":approval["run"],
      "action":approval["action"],"approved":true}))["kind"].getStr()=="ack"
    waitFor l.waitIdle()
    check effects==1
    check l.poll(e,0)["pendingApproval"].kind==JNull
    check "PRIVATE_TOOL_OUTPUT" notin $l.poll(e,0)
    check l.submit(frame(a,e,4,"approval",%*{"target":1,"run":approval["run"],
      "action":approval["action"],"approved":true}))["kind"].getStr()=="reject"
    check l.submit(frame(a,e,5,"control",%*{"control":"fixture-command"}))["kind"].getStr()=="ack"
    for i in 0..<100:
      if gated==2: break
      waitFor sleepAsync(5)
    check gated==2
    l.disconnect(e)
    waitFor l.waitIdle()
    check effects==1

    let e2=l.connect().epoch
    check l.submit(frame(a,e2,6,"control",%*{"control":"fixture-command"}))["kind"].getStr()=="ack"
    var third:JsonNode
    for i in 0..<100:
      let snapshot=l.poll(e2,0)
      if snapshot["pendingApproval"].kind==JObject:
        third=snapshot["pendingApproval"]
        break
      waitFor sleepAsync(5)
    require third!=nil
    waitFor sleepAsync(1200)
    waitFor l.waitIdle()
    check l.poll(e2,0)["pendingApproval"].kind==JNull
    check l.submit(frame(a,e2,7,"approval",%*{"target":6,"run":third["run"],
      "action":third["action"],"approved":true}))["kind"].getStr()=="reject"
    check effects==1

  test "calibration is opt-in and denies interactive tool approvals without prompting":
    var prompts, effects: int
    let gate = Tool(name: "mustConfirm", description: "Requires operator confirmation",
      schema: %*{"type": "object"}, permissions: defaultSafePermissions(),
      securityLevel: secStandard, mandatoryConfirmation: true,
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc effects
        return "effect")
    let provider = newScriptedProvider([
      assistantMsg("", @[ToolCall(id: "c1", name: "mustConfirm", arguments: "{}")]),
      assistantMsg("done")])
    let a = newAgent("test", provider, tools = [gate], config = AgentConfig(
      control: some(ControlPolicy(modes: {cmRemote}))))
    a.approvalHandler = proc(req: ApprovalRequest): Future[ApprovalDecision] {.async.} =
      inc prompts
      return ApprovalDecision(approved: true)
    var grant = OperatorGrant(allowTurn: true, allowText: true)
    let ordinary = newOperatorLink(a, grant)
    let request = %*{"text": "test", "sampling": {}}
    let first = ordinary.connect().epoch
    check ordinary.submit(frame(a, first, 1, "test", request))["code"].getStr == "calibration_refused"
    check provider.calls == 0
    ordinary.close()
    grant.allowCalibration = true
    let operator = newOperatorLink(a, grant)
    defer: operator.close()
    let epoch = operator.connect().epoch
    check operator.submit(frame(a, epoch, 1, "test", request))["kind"].getStr == "ack"
    waitFor operator.waitIdle()
    check provider.calls == 2
    check prompts == 0 and effects == 0
    check operator.poll(epoch, 0)["pendingApproval"].kind == JNull
    var denied = false
    for event in a.journal.events:
      if event.kind == jekToolDenied: denied = true
    check denied
