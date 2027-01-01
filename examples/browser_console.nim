## Local interactive demonstration, no credentials or real model.
import std/[options, os]
import nimagent
import nimagent/experimental/[browser_console, console_trace, console_control, operator_link]
import nimagent/controls/declarations
import nimagent/runtime/trace_feed
import nimagent/utils/async_compat

let mode=if paramCount()==0: "both" else: paramStr(1)
if mode notin ["trace","control","both"]: quit("Use trace, control or both.")
var cfg=baseConfig()
if mode!="trace":
  cfg.control=some(ControlPolicy(modes:{cmRemote},commands: @[
    declareQuery("status","Example status",{cmRemote},proc(a:Agent):string="Local example; no model configured")]))
let a=newAgent("console-example",offline=true,config=cfg)
var endpoints:seq[ConsoleEndpoint]
var f:TraceFeed
var l:OperatorLink
if mode!="control":
  f=newTraceFeed(a.journal,a.session.sessionId)
  endpoints.add(traceConsoleEndpoint("trace","Example trace",f))
if mode!="trace":
  l=newOperatorLink(a,OperatorGrant(controls: @["status"],allowText:true))
  endpoints.add(controlConsoleEndpoint("control","Example controller",l))
for endpoint in endpoints.mitems:
  endpoint.agentId = "example"
  endpoint.label = "Exemple local"
let c=startBrowserConsole(endpoints)
stderr.writeLine("Local URL: " & c.consoleUrl())
stderr.writeLine("Temporary access token (enter into the page; do not share): " & c.accessToken())
proc localActivity():Future[void] {.async.} =
  while true:
    discard a.journal.emitEvent(jekPolicyDecision,message="Synthetic example heartbeat")
    await sleepAsync(2000)
# The example intentionally stays foreground until Ctrl-C.
waitFor localActivity()
