## A fixture with OS-assigned ports. No external provider or clipboard.
import std/[asyncdispatch, os]
import nimagent
import nimagent/remote
import nimagent/testing

let id = paramStr(1)
let model = newScriptedProvider([assistantMsg("Reply from " & id),
  assistantMsg("Calibration 1"), assistantMsg("Calibration 2"), assistantMsg("Standalone")])
var modules = @[memory(), lifecycle(10, repeatedReads = 4)]
when not defined(noController):
  let extra = if paramCount() == 2: @[route(viaSocket, "NIMAGENT_ALT_TOKEN", port = 0)] else: @[]
  modules.add(recording())
  modules.add(if id == "north": httpControl(id, port = 0, grant = interactiveGrant(calibration = true), alternatives = extra)
    else: socketControl(id, port = 0, grant = interactiveGrant(calibration = true)))
when not defined(noTelemetry):
  modules.add(if id == "north": socketTelemetry(id, port = 0) else: httpTelemetry(id, port = 0))
let a = newAgent(modules = modules, model = model)
let server = a.startRemote()
when not defined(noController): echo server.port(rkControl).int
when not defined(noTelemetry): echo server.port(rkTelemetry).int
when not defined(noController):
  if extra.len > 0: echo server.port(rkControl, 1).int
flushFile(stdout)
while true: poll(1000)
