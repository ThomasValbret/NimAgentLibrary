## Consommateur 1 — agent généraliste (imports publics uniquement).
import std/[asyncdispatch, json, os, strutils, options]
import nimagent
import nimagent/validation/json_schema

type Scripted = ref object of LLMProvider
  replies: seq[Message]
  i: int
  streamHits: int

method generate(p: Scripted, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  inc p.i
  doAssert p.i <= p.replies.len
  return p.replies[p.i - 1]

method generateStream(p: Scripted, messages: seq[Message], onChunk: StreamCallback,
    toolsSchema: JsonNode = nil, forceJson = false): Future[Message] {.async.} =
  inc p.streamHits
  let msg = await p.generate(messages, toolsSchema, forceJson)
  if onChunk != nil and msg.content.len > 0:
    await onChunk(msg.content)
  return msg

llmTool "Renvoie la valeur":
  proc echo_v(v: string): string = v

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
  var events: seq[string]
  agent.observe(proc(ev: JournalEvent) = events.add($ev.kind))
  var chunks = ""
  let withFragments = agent.runSync("plan then echo",
    onChunk = proc(s: string): Future[void] {.async.} = chunks.add(s))
  doAssert withFragments.status == rsCompleted, $withFragments
  doAssert "jekPlanGenerated" in events
  doAssert prov.streamHits >= 1
  doAssert prov.i >= 2

  let prov2 = Scripted(replies: @[
    assistantMsg("1. answer"), assistantMsg("plain")
  ], options: defaultGenerationOptions())
  let agent2 = newAgent(provider = prov2, config = cfg, executionMode = emPlanAndExecute)
  let plain = agent2.runSync("just plan")
  doAssert plain.status == rsCompleted, $plain
  doAssert prov2.streamHits == 0

  type Pair = object
    a: int
    b: int
  let typedProv = Scripted(replies: @[assistantMsg("{\"a\":1,\"b\":2}")],
    options: defaultGenerationOptions())
  let typedAgent = newAgent(provider = typedProv, config = cfg, executionMode = emReAct,
    forceJson = true)
  let typed = typedAgent.runSync("pair")
  doAssert typed.status == rsCompleted, $typed
  let pair = parseStructuredReply[Pair](typed.text, schemaForType[Pair]())
  doAssert pair.a == 1 and pair.b == 2

  # Offline procedure without a provider: one durable effect then verify.
  let root = getTempDir() / "nimagent-rce-generalist"
  createDir(root)
  let storage = newFileStorageBackend(root / "store", "rce-generalist")
  let tool = Tool(name: "commitEffect", description: "one effect",
    schema: %*{"type": "object", "properties": {}},
    permissions: {tpSafe},
    action: proc(args: JsonNode): Future[string] {.async.} =
      writeFile(root / "effect.receipt", "ok")
      return "committed")
  var offlineCfg = cfg
  offlineCfg.workspaceRoot = root
  let offline = newAgent(offline = true, tools = [tool], storage = storage, config = offlineCfg)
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
  echo "generalist consumer OK"

when isMainModule:
  main()
