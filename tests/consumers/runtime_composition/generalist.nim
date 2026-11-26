## Consommateur 1 — agent généraliste (imports publics uniquement).
import std/[asyncdispatch, json, os, osproc, strutils, options]
import nimagent
import nimagent/composition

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
  return await p.generateStream(messages, onChunk, toolsSchema, forceJson)

llmTool "Renvoie la valeur":
  proc echo_v(v: string): string = v

type Pair = object
  a: int
  b: int

proc main() =
  var cfg = defaultConfig()
  cfg.enableTracing = false
  let prov = Scripted(replies: @[
    assistantMsg("1. echo"),
    assistantMsg("", @[ToolCall(id: "1", name: "echo_v", arguments: "{\"v\":\"ok\"}")]),
    assistantMsg("done")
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
  doAssert prov.i >= 2
  doAssert prov.lastForce[0] == false  # planning not forced JSON
  sub.close()

  let prov2 = Scripted(replies: @[
    assistantMsg("1. answer"), assistantMsg("plain")
  ], options: defaultGenerationOptions())
  let agent2 = newAgent(provider = prov2, config = cfg, executionMode = emPlanAndExecute)
  let plain = agent2.runSync("just plan")
  doAssert plain.status == rsCompleted, $plain
  doAssert prov2.streamHits == 0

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
  except CatchableError:
    raised = true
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
  var offlineCfg = cfg
  offlineCfg.workspaceRoot = root
  let offline = newAgent(offline = true, tools = [tool], storage = storage, config = offlineCfg)
  var procEvents: seq[string]
  discard offline.observe(proc(ev: JournalEvent) = procEvents.add($ev.kind))
  let procedure = newProcedure("tick", "one effect", @[
    newProcedureStep("effect", "Commit once", referencedTools = @["commitEffect"],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("effect"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "commitEffect", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "committed": passOutcome("ok")
        else: failCheckOutcome("missing"))
  ])
  let procRes = waitFor offline.runProcedure(procedure)
  doAssert procRes.status == tosCompleted, $procRes.status
  doAssert fileExists(root / "effect.receipt")
  storage.close()

  let childSrc = root / "resume_proc.nim"
  writeFile(childSrc, """
import std/[os]
import nimagent
proc main() =
  let storeRoot = paramStr(1)
  let receipt = paramStr(2)
  let storage = newFileStorageBackend(storeRoot, "rce-generalist")
  defer: storage.close()
  var cfg = defaultConfig()
  cfg.enableTracing = false
  let agent = newAgent(offline = true, storage = storage, config = cfg)
  doAssert agent.session != nil
  doAssert fileExists(receipt)
  var saw = 0
  let sub = agent.observe(proc(ev: JournalEvent) = inc saw)
  sub.close()
  echo "proc-resume-ok"
main()
""")
  let childBin = root / "resume_proc"
  # Prefer installed package; allow NIMAGENT_SRC for local smoke before install.
  let srcPath = getEnv("NIMAGENT_SRC")
  let compileCmd =
    if srcPath.len > 0:
      "nim c -d:ssl --path:" & srcPath & " --hints:off -o:" & childBin & " " & childSrc
    else:
      "nim c -d:ssl --hints:off -o:" & childBin & " " & childSrc
  let (cout, ccode) = execCmdEx(compileCmd)
  doAssert ccode == 0, cout
  let (outp, code) = execCmdEx(childBin & " " & storeRoot & " " & (root / "effect.receipt"))
  doAssert code == 0, outp
  doAssert "proc-resume-ok" in outp
  echo "generalist consumer OK"

when isMainModule:
  main()
