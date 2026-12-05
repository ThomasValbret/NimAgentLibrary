## First integration-pass exerciser. No API credentials, network model or shell tools.
## Compile with standard profile. All model responses are explicitly synthetic.
import std/[json, options, os, strutils]
import nimagent
import nimagent/cli/[tui, agentcli]
import nimagent/controls/[declarations, session_controls]
import nimagent/experimental/[browser_console, console_control, console_trace, operator_link]
import nimagent/runtime/[trace_feed, errors]
import nimagent/utils/async_compat

type IntegrationFixture = ref object of LLMProvider
method resolvedModel(p:IntegrationFixture):string = "synthetic-integration"
method knownContextTokens(p:IntegrationFixture):int = 8192
method supportsProgressiveTransmission(p:IntegrationFixture):bool = true

proc answer(messages:seq[Message],opts:GenerationOptions,
    onChunk:StreamCallback=nil):Future[Message] {.async.} =
  var prompt=""
  for msg in messages:
    if msg.role==Role.User: prompt=msg.content
  var text=""
  for chunk in ["[SYNTHETIC] ", "Processing ", "your ", "instruction: ", prompt]:
    for i in 0..<10:
      await sleepAsync(80)
      opts.cancellation.raiseIfCancelled()
    text.add(chunk)
    if onChunk!=nil: await onChunk(chunk)
  result=assistantMsg(text)
  result.finishReason="stop"

method generate(p:IntegrationFixture,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  return await answer(messages,requestOptions)
method generateStream(p:IntegrationFixture,messages:seq[Message],onChunk:StreamCallback,
    toolsSchema:JsonNode,forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  return await answer(messages,requestOptions,onChunk)

proc main() =
  let mode=if paramCount()==0: "tui" else: paramStr(1)
  if mode notin ["tui","cli","trace","control","both"]:
    quit("Usage: operator_integration tui|cli|trace|control|both [CLI flags]")
  let remote=mode in ["control","both"]
  let channels=if remote: {cmRemote} else: operatorChannels
  var cfg=defaultConfig()
  cfg.enableTracing=false
  if mode!="trace":
    cfg.control=some(ControlPolicy(modes:channels,terminalInterrupt:not remote,
      features:{cfgExecution},modules: @[sessionModule(channels=channels)],commands: @[
        declareQuery("fixture-status","Synthetic session status",channels,
          proc(a:Agent):string="Synthetic fixture; session " & a.session.sessionId),
        declareControl[string]("fixture-echo","Return the exact supplied argument",channels,
          proc(a:Agent,value:string,ch:ControlMode):Future[string] {.async.} =
            return value,accepts=proc(value:string):bool=value.len in 1..256)]))
  let p=IntegrationFixture(options:defaultGenerationOptions())
  let a=newAgent("integration-fixture",p,config=cfg,executionMode=emDirect)
  stderr.writeLine("Synthetic fixture, no real model calls or credentials.")
  if mode=="tui":
    waitFor a.runTui()
    return
  if mode=="cli":
    quit(waitFor a.runCliMain(args=commandLineParams()[1..^1]))
  var endpoints:seq[ConsoleEndpoint]
  var f:TraceFeed
  var l:OperatorLink
  if mode!="control":
    f=newTraceFeed(a.journal,a.session.sessionId,fullKinds={jekRunStarted,jekInferenceCompleted,jekRunCompleted})
    endpoints.add(traceConsoleEndpoint("trace","Synthetic trace",f))
  if remote:
    l=newOperatorLink(a,OperatorGrant(controls: @["fixture-status","fixture-echo"],
      allowTurn:true,allowCancel:true,allowIntervention:true,allowText:true))
    endpoints.add(controlConsoleEndpoint("control","Synthetic agent",l))
  let c=startBrowserConsole(endpoints)
  stderr.writeLine("Local URL: " & c.consoleUrl())
  stderr.writeLine("Temporary access token: " & c.accessToken())
  proc activity():Future[void] {.async.} =
    while true:
      if mode=="trace":
        discard await a.runResult("Synthetic local trace turn")
      await sleepAsync(1000)
  waitFor activity()

when isMainModule: main()
