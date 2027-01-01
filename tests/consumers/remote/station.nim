## A fixture with OS-assigned ports. No external provider or clipboard.
import std/[asyncdispatch, os]
import nimagent
import nimagent/remote
import nimagent/testing

let id = paramStr(1)
let model = newScriptedProvider([assistantMsg("Reply from " & id)])
var modules = @[memory(), lifecycle(10, repeatedReads = 4)]
when not defined(noController):
  modules.add(if id == "north": httpControl(id, port = 0, grant = interactiveGrant())
    else: socketControl(id, port = 0, grant = interactiveGrant()))
when not defined(noTelemetry):
  modules.add(if id == "north": socketTelemetry(id, port = 0) else: httpTelemetry(id, port = 0))
let a = newAgent(modules = modules, model = model)
let server = a.startRemote()
when not defined(noController): echo server.port(rkControl).int
when not defined(noTelemetry): echo server.port(rkTelemetry).int
flushFile(stdout)
while true: poll(1000)
