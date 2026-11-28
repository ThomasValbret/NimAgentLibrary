## Consommateur 1 — agent généraliste (imports publics uniquement).
import std/[asyncdispatch, json, os, osproc, strutils, options]
import nimagent
import nimagent/context/presentation

type Scripted = ref object of LLMProvider
  replies: seq[Message]
  i: int
  streamHits: int
  lastForce: seq[bool]

method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  p.lastForce.add(forceJson)
  inc p.i
  doAssert p.i <= p.replies.len
  return p.replies[p.i - 1]

method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  if requestOptions.sendRegistry != nil:
    raiseIfNotReservable(requestOptions.sendRegistry, newProviderSendId("simulated"))
  return await p.generate(messages, toolsSchema, forceJson)

method generateStream(p: Scripted, messages: seq[Message], onChunk: StreamCallback,
    toolsSchema: JsonNode = nil, forceJson = false): Future[Message] {.async.} =
  inc p.streamHits
  let msg = await p.generate(messages, toolsSchema, forceJson)
  if onChunk != nil and msg.content.len > 0:
    await onChunk(msg.content)
  return msg

method generateStream(p: Scripted, messages: seq[Message], onChunk: StreamCallback,
    toolsSchema: JsonNode, forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  if requestOptions.sendRegistry != nil:
    raiseIfNotReservable(requestOptions.sendRegistry, newProviderSendId("simulated"))
  return await p.generateStream(messages, onChunk, toolsSchema, forceJson)

llmTool "Renvoie la valeur":
  proc echo_v(v: string): string = v

type Pair = object
  a: int
  b: int

proc main() =
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.maxProviderPosts = 4  # finite budget for the composition qualification path
  let prov = Scripted(replies: @[
    assistantMsg("1. echo"),
    assistantMsg("", @[ToolCall(id: "1", name: "echo_v", arguments: "{\"v\":\"ok\"}")]),
    assistantMsg("done"), assistantMsg("last post")
  ], options: defaultGenerationOptions())
  let agent = newAgent(tools = [echo_vTool()], provider = prov, config = cfg,
    executionMode = emPlanAndExecute, systemPrompt = "Be brief.")
  customizePrompt(agent, "host", "module.instruction",
    PromptChange(replacement: some("CUSTOM-HOST-INSTRUCTION")))
  var events: seq[string]
  let sub = agent.observe(proc(ev: JournalEvent) = events.add($ev.kind))
  var chunks = ""
  let withFragments = agent.runSync("plan then echo",
    onChunk = proc(s: string): Future[void] {.async.} = chunks.add(s))
  doAssert withFragments.status == rsCompleted, $withFragments
  doAssert "jekPlanGenerated" in events
  doAssert prov.streamHits >= 1
  doAssert prov.i == 3
  doAssert prov.lastForce[0] == false  # planning not forced JSON
  doAssert agent.session.providerPosts != nil
  doAssert reservedCount(agent.session.providerPosts) == 3
  agent.executionMode = emDirect
  doAssert agent.runSync("consume remaining post").text == "last post"
  let exhausted = agent.runSync("over")
  doAssert exhausted.status == rsSuspended and exhausted.code == RunCodeProviderSendExhausted
  doAssert reservedCount(agent.session.providerPosts) == 4 and prov.i == 4
  sub.close()

  let prov2 = Scripted(replies: @[
    assistantMsg("1. answer"), assistantMsg("plain")
  ], options: defaultGenerationOptions())
  let agent2 = newAgent(provider = prov2, config = cfg, executionMode = emPlanAndExecute)
  let plain = agent2.runSync("just plan")
  doAssert plain.status == rsCompleted, $plain
  doAssert prov2.streamHits == 0

  # Public typed API including PlanAndExecute organization.
  type PairPlan = object
    a: int
    b: int
  let typedPlanProv = Scripted(replies: @[
    assistantMsg("1. emit JSON"),
    assistantMsg("{\"a\":7,\"b\":8}")
  ], options: defaultGenerationOptions())
  let typedPlanAgent = newAgent(provider = typedPlanProv, config = cfg,
    executionMode = emPlanAndExecute)
  let planPair = waitFor typedPlanAgent.runStructured(PairPlan, "pair via plan")
  doAssert planPair.a == 7 and planPair.b == 8
  doAssert typedPlanProv.lastForce[0] == false

  # Public typed API (not manual parseStructuredReply).
  let typedProv = Scripted(replies: @[assistantMsg("{\"a\":1,\"b\":2}")],
    options: defaultGenerationOptions())
  let typedAgent = newAgent(provider = typedProv, config = cfg, executionMode = emDirect)
  let pair = waitFor typedAgent.runStructured(Pair, "pair")
  doAssert pair.a == 1 and pair.b == 2

  let badProv = Scripted(replies: @[assistantMsg("{\"a\":\"x\",\"b\":2}")],
    options: defaultGenerationOptions())
  let badAgent = newAgent(provider = badProv, config = cfg, executionMode = emDirect)
  var raised = false
  try:
    discard waitFor badAgent.runStructured(Pair, "bad")
  except ValueError as e:
    raised = e.msg.startsWith("Structured output failed schema validation")
  doAssert raised

  # Offline procedure without a provider, observed then resumed in a second process.
  let root = getTempDir() / "nimagent-rce-generalist"
  let storeRoot = root / "store"
  if dirExists(root): removeDir(root)
  createDir(root)
  let storage = newFileStorageBackend(storeRoot, "rce-generalist")
  let tool = Tool(name: "commitEffect", description: "one effect",
    schema: %*{"type": "object", "properties": {}},
    permissions: {tpSafe},
    action: proc(args: JsonNode): Future[string] {.async.} =
      writeFile(root / "effect.receipt", "ok")
      return "committed")
  let finish = Tool(name: "finish", description: "finish",
    schema: %*{"type": "object", "properties": {}},
    permissions: {tpSafe},
    action: proc(args: JsonNode): Future[string] {.async.} = return "finished")
  var offlineCfg = defaultConfig()
  offlineCfg.enableTracing = false
  offlineCfg.workspaceRoot = root
  # Procedure resume uses a portable checkpoint; keep provider ledgers unset here.
  let offline = newAgent(offline = true, tools = [tool, finish], storage = storage, config = offlineCfg)
  var procEvents: seq[string]
  discard offline.observe(proc(ev: JournalEvent) = procEvents.add($ev.kind))
  let procedure = newProcedure("tick", "one effect then finish", @[
    newProcedureStep("effect", "Commit once", referencedTools = @["commitEffect"],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("effect"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "commitEffect", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "committed": passOutcome("ok")
        else: failCheckOutcome("missing")),
    newProcedureStep("done", "Finish", referencedTools = @["finish"],
      isApplicable = proc(v: TaskStateView): bool =
        v.isStepVerified("effect") and not v.isStepVerified("done"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "finish", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "finished": passOutcome("done")
        else: failCheckOutcome("missing"))
  ])
  let procRes = waitFor offline.runProcedure(procedure, stopAfterStep = "effect")
  doAssert procRes.status == tosSuspended, $procRes.status
  doAssert fileExists(root / "effect.receipt")
  let checkpointPath = root / "checkpoint.json"
  offline.exportTaskCheckpoint(procRes.state, checkpointPath)
  storage.close()

  let (outp, code) = execCmdEx(quoteShellCommand(@[getAppFilename(), "--resume",
    storeRoot, root / "effect.receipt", checkpointPath, root]))
  doAssert code == 0, outp
  doAssert "proc-resume-ok" in outp
  echo "generalist consumer OK"

proc resumeProcedure() =
  let storeRoot = paramStr(2)
  let receipt = paramStr(3)
  let checkpointPath = paramStr(4)
  let root = paramStr(5)
  let storage = newFileStorageBackend(storeRoot, "rce-generalist")
  defer: storage.close()
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.workspaceRoot = root
  let tool = Tool(name: "commitEffect", description: "one effect",
    schema: %*{"type": "object", "properties": {}},
    permissions: {tpSafe},
    action: proc(args: JsonNode): Future[string] {.async.} =
      # Must not re-run: receipt already exists.
      doAssert fileExists(receipt)
      writeFile(receipt, "replayed")
      return "committed")
  let finish = Tool(name: "finish", description: "finish",
    schema: %*{"type": "object", "properties": {}},
    permissions: {tpSafe},
    action: proc(args: JsonNode): Future[string] {.async.} = return "finished")
  let procedure = newProcedure("tick", "one effect then finish", @[
    newProcedureStep("effect", "Commit once", referencedTools = @["commitEffect"],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("effect"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "commitEffect", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "committed": passOutcome("ok")
        else: failCheckOutcome("missing")),
    newProcedureStep("done", "Finish", referencedTools = @["finish"],
      isApplicable = proc(v: TaskStateView): bool =
        v.isStepVerified("effect") and not v.isStepVerified("done"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "finish", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "finished": passOutcome("done")
        else: failCheckOutcome("missing"))
  ])
  let agent = newAgent(offline = true, tools = [tool, finish], storage = storage, config = cfg)
  var saw = 0
  let sub = agent.observe(proc(ev: JournalEvent) = inc saw)
  let resumed = waitFor agent.resumeFromCheckpoint(checkpointPath,
    newProcedureRegistry([procedure]), root)
  doAssert resumed.status == tosCompleted, $resumed.status
  doAssert readFile(receipt) == "ok"
  doAssert saw > 0
  sub.close()
  echo "proc-resume-ok"

when isMainModule:
  if paramCount() == 5 and paramStr(1) == "--resume": resumeProcedure()
  else: main()
