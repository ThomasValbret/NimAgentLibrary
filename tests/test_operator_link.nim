import std/[json, options, strutils, unittest]
import nimagent
import nimagent/controls/declarations
import nimagent/experimental/operator_link
import nimagent/runtime/[errors, journal]
import nimagent/utils/async_compat

type SlowProvider = ref object of LLMProvider
  calls:int
  waiting:Future[void]
  lastPrompt:string

method resolvedModel(p:SlowProvider):string = "operator-fixture"
method knownContextTokens(p:SlowProvider):int = 8192
method generate(p:SlowProvider,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  p.lastPrompt=messages[^1].content
  if p.waiting!=nil and not p.waiting.finished: await p.waiting
  requestOptions.cancellation.raiseIfCancelled()
  return assistantMsg("fixture response")

proc frame(a:Agent,epoch,id:int64,kind:string,extras:JsonNode=newJObject()):string =
  let n = %*{"version":1,"session":a.session.sessionId,"connection":epoch,
    "request":id,"kind":kind}
  for k,v in extras.pairs: n[k]=v
  $n

proc epoch(n:JsonNode):int64 = n["connection"].getBiggestInt()
proc kind(n:JsonNode):string = n["kind"].getStr()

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
    check l.submit("{").kind=="reject"
    check l.submit(repeat("x",MaxOperatorFrameBytes+1)).kind=="reject"
    check l.submit(frame(b,e,1,"control",%*{"control":"local-only"})).kind=="reject"
    let req=frame(b,e,2,"control",%*{"control":"inspect-fixture"})
    check l.submit(req).kind=="ack"
    waitFor l.waitIdle()
    check calls==1
    check l.submit(req).kind=="reject"
    check "PRIVATE_CANARY" notin $l.poll(e,0)
    check l.poll(e,0)["lastReceipt"]["status"].getStr()=="returned"
    l.disconnect(e)
    let e2=l.connect().epoch
    check e2!=e
    check l.submit(frame(b,e,3,"control",%*{"control":"inspect-fixture"})).kind=="reject"
    check l.submit(frame(b,e2,2,"control",%*{"control":"inspect-fixture"})).kind=="reject"
    check l.submit(frame(b,e2,3,"control",%*{"control":"inspect-fixture"})).kind=="ack"
    waitFor l.waitIdle()
    check calls==2
    check l.poll(e2,0)["gap"].getBool()

  test "busy run, correlated interrupt, drain, then explicit continuation":
    let p=SlowProvider(options:defaultGenerationOptions(),waiting:newFuture[void]("fixture.pause"))
    let a=newAgent("turn",p,executionMode=emDirect,config=AgentConfig(control:some(
      ControlPolicy(modes:{cmRemote}))))
    let l=newOperatorLink(a,OperatorGrant(allowTurn:true,allowCancel:true,allowIntervention:true,allowText:true))
    defer: l.close()
    let e=l.connect().epoch
    check l.submit(frame(a,e,1,"turn",%*{"text":"first"})).kind=="ack"
    for i in 0..<100:
      if p.calls>0: break
      waitFor sleepAsync(5)
    check p.calls==1
    check l.submit(frame(a,e,2,"intervene",%*{"target":99,"text":"wrong"})).kind=="reject"
    check l.submit(frame(a,e,3,"intervene",%*{"target":1,"text":"corrected mandate"})).kind=="ack"
    check l.poll(e,0)["activeRequest"].getInt()==1
    check l.submit(frame(a,e,4,"continue")).kind=="reject"
    check p.calls==1
    p.waiting.complete()
    waitFor l.waitIdle()
    let stopped=l.poll(e,0)
    check stopped["activeRequest"].getInt()==0
    check stopped["lastReceipt"]["cancellationRequested"].getBool()
    check stopped["interventionPending"].getBool()
    check l.submit(frame(a,e,5,"turn",%*{"text":"bypass"})).kind=="reject"
    check l.submit(frame(a,e,6,"continue")).kind=="ack"
    waitFor l.waitIdle()
    check p.calls==2
    check "corrected mandate" in p.lastPrompt
    check not l.poll(e,0)["interventionPending"].getBool()
    check l.poll(e,0)["lastReceipt"]["status"].getStr()=="rsCompleted"
    check a.runCancellation==nil
