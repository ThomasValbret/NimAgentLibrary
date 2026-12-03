## Tests for Core Architecture (`core/workspace`, `core/config`, `core/runtime`, `core/execution`)
## and Optional CLI (`cli/agentcli`), plus ultra-simple zero-arg agent & provider creation.

import std/[unittest, asyncdispatch, json, os, options, strutils]
import nimagent
import nimagent/cli/agentcli

type
  RecordedCall = object
    messages*: seq[Message]
    hasToolsSchema*: bool

  ScriptedCoreProvider = ref object of LLMProvider
    responses*: seq[Message]
    calls*: seq[RecordedCall]
    idx*: int

method generate*(
  p: ScriptedCoreProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  p.calls.add(RecordedCall(messages: messages, hasToolsSchema: toolsSchema != nil))
  if p.idx < p.responses.len:
    result = p.responses[p.idx]
    inc p.idx
  else:
    result = assistantMsg("Done")

suite "Core Modules, Execution Modes, Heartbeat Runtime & CLI":

  test "Zero-arg and 1-arg newAgent construction simplicity":
    let defaultAg = newAgent()
    check defaultAg.name == "NimAgent"
    check defaultAg.security == true
    check defaultAg.executionMode == emReAct
    check defaultAg.runtimeMode == rtOneShot

    let namedOnly = newAgent("QuickBot")
    check namedOnly.name == "QuickBot"

    let provOnly = newAgent(newOpenAIProvider("sk-demo"))
    check provOnly.name == "NimAgent"
    check OpenAIProvider(provOnly.provider).apiKey == "sk-demo"

  test "Execution modes: emDirect skips toolsSchema while emPlanAndExecute runs plan + execute":
    let prov = ScriptedCoreProvider(
      responses: @[
        assistantMsg("Direct single-pass reply"),
        assistantMsg("1. Echo greeting\n2. Summarize result"),
        Message(
          role: Role.Assistant,
          content: "",
          toolCalls: @[ToolCall(id: "tc_1", name: "echo", arguments: """{"message":"hello plan"}""")]
        ),
        assistantMsg("Plan completed: hello plan")
      ],
      options: defaultGenerationOptions()
    )

    var cfg = defaultConfig()
    cfg.enableTracing = false

    let ag = newAgent(
      "ExecBot",
      prov,
      tools = newToolRegistry([echoTool()]),
      config = cfg,
      executionMode = emDirect
    )

    # 1. emDirect: 1 LLM call, toolsSchema MUST be nil even though echoTool is registered
    let directReply = waitFor ag.run("Quick question")
    check directReply == "Direct single-pass reply"
    check prov.calls.len == 1
    check prov.calls[0].hasToolsSchema == false

    # 2. emPlanAndExecute: Phase 1 planning (no toolsSchema) + Phase 2 ReAct execution (with toolsSchema)
    ag.executionMode = emPlanAndExecute
    let plannedReply = waitFor ag.run("Greet using echo")
    check plannedReply == "Plan completed: hello plan"
    check prov.calls.len == 4
    check prov.calls[1].hasToolsSchema == false # Planning step
    check prov.calls[2].hasToolsSchema == true  # ReAct tool call step
    check prov.calls[3].hasToolsSchema == true  # ReAct final answer step

  test "Daemon runtime mode (`rtDaemon`) with `runHeartbeat` and `stopRuntime`":
    var cfg = defaultConfig()
    cfg.enableTracing = false
    cfg.heartbeatMs = 1
    let ag = newAgent("DaemonBot", config = cfg)

    var observedTicks: seq[int] = @[]
    let total = waitFor ag.runHeartbeat(
      proc(a: Agent, tick: int): Future[bool] {.async.} =
        observedTicks.add(tick)
        if tick >= 3:
          a.stopRuntime()
        return true
    )
    check ag.runtimeMode == rtDaemon
    check ag.running == false
    check total == 3
    check observedTicks == @[1, 2, 3]

  test "runHeartbeat zero delay requires explicit bound; positive delay progresses":
    # Zero delay without a pass bound is refused (no silent wait-free loop).
    var cfgZero = defaultConfig()
    cfgZero.enableTracing = false
    cfgZero.heartbeatMs = 0
    let agRefuse = newAgent("HeartbeatRefuse", config = cfgZero)
    expect ValueError:
      discard waitFor agRefuse.runHeartbeat(
        proc(a: Agent, tick: int): Future[bool] {.async.} = return true
      )

    # Zero delay with an explicit bound runs that many wait-free passes.
    let agBound = newAgent("HeartbeatBound", config = cfgZero)
    var zeroTicks: seq[int] = @[]
    let zeroTotal = waitFor agBound.runHeartbeat(
      proc(a: Agent, tick: int): Future[bool] {.async.} =
        zeroTicks.add(tick)
        return true,
      maxTicks = 3
    )
    check zeroTotal == 3
    check zeroTicks == @[1, 2, 3]
    check agBound.running == false

    # Positive bounded delay progresses normally.
    var cfgPos = defaultConfig()
    cfgPos.enableTracing = false
    cfgPos.heartbeatMs = 1
    let agPos = newAgent("HeartbeatPos", config = cfgPos)
    var posTicks: seq[int] = @[]
    let posTotal = waitFor agPos.runHeartbeat(
      proc(a: Agent, tick: int): Future[bool] {.async.} =
        posTicks.add(tick)
        return true,
      maxTicks = 2
    )
    check posTotal == 2
    check posTicks == @[1, 2]
    check agPos.running == false

  test "CLI parser & live workspace redirection on existing agent and workspace tools":
    let tmpWsA = getTempDir() / "nimagent_cli_ws_a"
    let tmpWsB = getTempDir() / "nimagent_cli_ws_b"
    createDir(tmpWsA)
    createDir(tmpWsB)
    writeFile(tmpWsA / "note.txt", "From Workspace A")
    writeFile(tmpWsB / "note.txt", "From Workspace B")
    defer:
      setDefaultWorkspaceRoot("")
      removeDir(tmpWsA)
      removeDir(tmpWsB)

    setDefaultWorkspaceRoot(tmpWsA)

    let prov = newOpenAIProvider("sk-test")
    var cfg = defaultConfig()
    cfg.enableTracing = false

    # Host attaches tools to this agent's workspace handle before any CLI change.
    let ag = newAgent("CliBot", prov, config = cfg)
    ag.allowedRuntimeConfigs = {cfgWorkspace, cfgExecution, cfgSecurity, cfgModel}
    ag.tools.registerAll(newWorkspaceTools(ag.workspace))
    check ag.getWorkspaceRoot() == tmpWsA

    let issuedBefore = waitFor ag.dispatchToolCall(ToolCall(id: "readBefore", name: "workspaceRead",
      arguments: """{"path":"note.txt"}"""), "Read workspace", ag.journal.newRunId())
    check issuedBefore.state == asCompleted
    let readBefore = issuedBefore.rawOutput
    check readBefore == "From Workspace A"

    # Parse space-separated AND `=` CLI flags, overriding workspace -> tmpWsB, model, security, mode
    let parsed = ag.configureFromCli(@[
      "--workspace", tmpWsB,
      "--model=gpt-4o",
      "--no-security",
      "--mode", "direct",
      "Read", "my", "notes"
    ])

    check parsed.workspace == tmpWsB
    check parsed.prompt == "Read my notes"
    check ag.getWorkspaceRoot() == tmpWsB
    check getDefaultWorkspaceRoot() == tmpWsA
    check ag.config.model == "gpt-4o"
    check ag.provider.resolvedModel() == "gpt-4o"
    check prov.model == "gpt-4o-mini"
    check ag.security == false
    check ag.executionMode == emDirect

    # Only this agent's tools follow its workspace change.
    let issuedAfter = waitFor ag.dispatchToolCall(ToolCall(id: "readAfter", name: "workspaceRead",
      arguments: """{"path":"note.txt"}"""), "Read workspace", ag.journal.newRunId())
    check issuedAfter.state == asCompleted
    let readAfter = issuedAfter.rawOutput
    check readAfter == "From Workspace B"

    # Shared `agent.workspace` handle tools also follow `ag.setWorkspace(...)` live
    let boundTool = workspaceReadTool(ag.workspace)
    ag.setWorkspace(tmpWsA)
    let boundRead = waitFor boundTool.action(%*{"path": "note.txt"})
    check boundRead == "From Workspace A"

  test "CLI `respectLocks = true` honors `allowedRuntimeConfigs`":
    var cfg = defaultConfig()
    cfg.enableTracing = false
    let ag = newAgent("LockedCliBot", newOpenAIProvider("sk-lock"), config = cfg)

    ag.allowedRuntimeConfigs = {}
    let opts = parseCliOptions(@["--workspace=/tmp/blocked", "--no-security", "--model=gpt-4o"])
    expect ValueError:
      ag.applyCliOptions(opts, respectLocks = true)
    # Everything remains locked because `allowedRuntimeConfigs == {}`
    check ag.security == true
    check ag.config.model == "gpt-4o-mini"
    check ag.getWorkspaceRoot() != "/tmp/blocked"

    # Unlock only `cfgWorkspace`
    ag.allowedRuntimeConfigs = {cfgWorkspace}
    expect ValueError:
      ag.applyCliOptions(opts, respectLocks = true)
    check ag.getWorkspaceRoot() != "/tmp/blocked"
    expect ValueError:
      ag.applyCliOptions(opts, respectLocks = false)
    check ag.getWorkspaceRoot() != "/tmp/blocked"
    ag.applyCliOptions(parseCliOptions(@["--workspace=/tmp/blocked"]))
    check ag.getWorkspaceRoot() == "/tmp/blocked"
    check ag.security == true # Still locked!
    setDefaultWorkspaceRoot("")

  test "CLI rejects unknown, missing, misspelled and conflicting arguments before configuration":
    for args in [@["--mdoel=test"], @["--model"], @["--workspace", "--stream"],
                 @["--security=perhaps"], @["--mode=bogus"], @["--stream=false"],
                 @["--prompt=a", "ignored"], @["--interactive", "--prompt=test"]]:
      expect ValueError: discard parseCliOptions(args)
    check parseCliOptions(@["--", "--literal"]).prompt == "--literal"

  test "a startup mutation remains an argument control even when launching the REPL":
    var cfg = defaultConfig()
    cfg.control = some(ControlPolicy(modes: {cmInteractive}, features: {cfgSecurity}))
    let agent = newAgent(offline = true, config = cfg)
    let help = cliHelpText(agent)
    check "--interactive" in help
    check "--security" notin help and "--model" notin help and "--goal" notin help
    expect ValueError:
      discard agent.configureFromCli(@["-i", "--no-security"])
    check agent.security

  test "goal command clients see the same durable state":
    let p = ScriptedCoreProvider(options: defaultGenerationOptions(), responses: @[assistantMsg("42")])
    let agent = newAgent(p)
    let started = waitFor agent.goalCommand(@["start", "compute"])
    let id = started["id"].getStr
    check (waitFor agent.goalCommand(@["list"])).len == 1
    check (waitFor agent.goalCommand(@["show", id]))["requested"].getStr == "compute"
    let done = waitFor agent.goalCommand(@["advance", id])
    check done["attainment"].getStr == $gaFinalAnswerReceived
    check p.calls.len == 1
    discard waitFor agent.goalCommand(@["cancel", id])
    check (waitFor agent.goalCommand(@["advance", id]))["attainment"].getStr == $gaCancelled
    check p.calls.len == 1
