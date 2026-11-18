## Real local qualification consumer; no checkout/internal imports.
import std/[json, options, os, sequtils, strutils]
import nimagent
import nimagent/worktools
import nimagent/memory
import nimagent/mcp
import nimagent/delegation

let mode = paramStr(1)
let root = absolutePath(paramStr(2))
let reportPath = paramStr(3)
let project = projectMemoryScope("wave3-corpus")
let independent = missionMemoryScope("wave3-independent")

proc provider(): OllamaProvider =
  result = newOllamaProvider(baseUrl = getEnv("WAVE3_URL"), model = "llama3.2:latest", temperature = 0.0, numCtx = 8192)
  result.options.maxRetries = 0
  result.options.maxTokens = some(768)
  result.options.timeoutMs = 88_000
  result.options.temperature = some(0.0)

proc output(agent: Agent, reply: RunResult): JsonNode =
  result = %*{"status": $reply.status, "text": reply.text, "code": reply.code,
    "message": reply.message, "runId": reply.runId,
    "sessionId": agent.session.sessionId, "pid": getCurrentProcessId(),
    "reservedPosts": agent.session.providerPosts.reservedCount,
    "reservedInferences": agent.session.providerSends.reservedCount,
    "usageReported": reply.usage.isReported, "inputTokens": reply.usage.promptTokens,
    "outputTokens": reply.usage.completionTokens, "actions": []}
  for action in agent.toolActions(reply):
    result["actions"].add(%*{"tool": action.toolName, "state": $action.state,
      "id": action.actionId, "arguments": action.arguments, "detail": action.detail, "artifactId": action.artifactId})
  if agent.lastContextManifest.isSome:
    result["manifest"] = manifestToJson(agent.lastContextManifest.get())

proc save(node: JsonNode) =
  writeFile(reportPath, pretty(node) & "\n")
  echo "WAVE3 ", node

llmTool "Return the sum of two integers":
  proc add(a, b: int): int = a + b

if mode == "smoke":
  let agent = newAgent(provider = provider(), tools = [addTool()],
    config = AgentConfig(enableTracing: false, maxSteps: 3, maxProviderSends: 2, maxProviderPosts: 2))
  save(output(agent, agent.runSync("Call add with a=17 and b=9, then report the actual tool result.")))
elif mode == "A":
  let backend = newFileStorageBackend(root.parentDir / (root.extractFilename & "-session"), "repair", syncPolicy = sspFsync)
  defer: backend.close()
  let session = newSession(storage = backend, sessionId = "repair")
  let sources = newAutonomousContextStore(backend, session.sessionId)
  discard sources.putContextSource("README.md", readFile(root / "README.md"))
  let allowed = getEnv("WAVE3_EDIT_FILE")
  var tools = newWorkTools(root, session, modifiableFiles = @[allowed],
    stateDir = root.parentDir / (root.extractFilename & "-work-state"),
    commands = @[approvedCommand("verify", "python3", @[getEnv("WAVE3_VERIFIER"), "verify-a", "--case", getEnv("WAVE3_CASE"), "--root", root], timeoutMs = 10000)])
  # Only a successful PUBLIC reader's returned bytes enter the existing context store.
  for idx in 0 ..< tools.len:
    if tools[idx].name == WorkReadToolName:
      let readAction = tools[idx].action
      tools[idx].action = proc(args: JsonNode): Future[string] {.async.} =
        let raw = await readAction(args)
        let observed = parseJson(raw)
        if observed{"status"}.getStr() == "ok" and not observed{"truncated"}.getBool():
          discard sources.putContextSource(observed["path"].getStr(), observed["content"].getStr())
        return raw
  let agent = newAgent(provider = provider(), session = session, storage = backend, tools = tools,
    config = AgentConfig(enableTracing: false, maxContextTokens: 8192, maxSteps: 9, maxProviderSends: 8, maxProviderPosts: 8))
  agent.useContext(sources, 8192, 768)
  let prompt = readFile(root / "request.txt") & "\nUse public workSearch/workRead to locate and inspect the relevant source. The approved verification commandId is verify. Edit only after reading its current revision: copy that exact expectedRevision into workEdit. Use oldText and newText for one literal replacement. After editing, run workCommand verify and give a factual report tied to its actual result. Do not invent a tool result."
  save(output(agent, agent.runSync(prompt)))
elif mode in ["B-seed", "B-resume", "B-check-resume"]:
  let memory = openMemory(root / "knowledge", @[project, independent])
  let sessionId = if mode == "B-seed": "wave3-first" else: "wave3-second"
  let backend = newFileStorageBackend(root / "sessions", sessionId, syncPolicy = sspFsync)
  defer: backend.close()
  if mode == "B-check-resume":
    let agent = newAgent(provider = provider(), session = recoverSession(backend, sessionId), storage = backend,
      config = AgentConfig(enableTracing: false, maxProviderSends: 8, maxProviderPosts: 8))
    let before = agent.session.providerPosts.reservedCount
    let resumed = newDelegator(agent, maxToolCalls = 2).resumeDelegation("verify-source-revision").snapshot()
    save(%*{"status": $resumed.status, "parentSessionId": resumed.parentSessionId,
      "pid": getCurrentProcessId(), "reservedBefore": before,
      "reservedAfter": agent.session.providerPosts.reservedCount, "children": resumed.children.len})
  else:
    let client = waitFor connectMcpStdio("python3", @[getEnv("WAVE3_MCP_SERVER"), root / "corpus/limits.txt"])
    defer: discard waitFor client.close()
    let tools = waitFor client.discoverMcpTools(@["read_value"], namespace = "corpus",
      permissions = {tpSafe, tpReadOnly, tpNoNetwork})
    let session = newSession(storage = backend, sessionId = sessionId)
    let agent = newAgent(provider = provider(), session = session, storage = backend, tools = tools,
      config = AgentConfig(enableTracing: false, maxContextTokens: 8192, maxSteps: 5, maxProviderSends: 8, maxProviderPosts: 8))
    let observation = waitFor agent.dispatchToolCall(ToolCall(id: "read-authority", name: "corpus__read_value",
      arguments: $(%*{"path": root / "corpus/limits.txt"})), "Observe authorized corpus", "source-observation", decisionSource = "deterministic")
    doAssert observation.state == asCompleted
    let text = parseJson(observation.rawOutput)["result"]["structuredContent"]["content"].getStr()
    let source = memory.observeMemorySource(project, "corpus/limits.txt", text, producerActionId = observation.actionId)
    var outNode = %*{"mode": mode, "mcpAction": observation.actionId, "mcpOutput": observation.rawOutput,
      "source": fragmentMetaToJson(source), "pid": getCurrentProcessId()}
    if mode == "B-seed":
      let recovery = memory.observeMemorySource(independent, "corpus/recovery.txt", readFile(root / "corpus/recovery.txt"))
      discard memory.createMemory(independent, "recovery", readFile(root / "corpus/recovery.txt"), @[memoryDependency(recovery)])
      let sources = newAutonomousContextStore(backend, session.sessionId)
      discard sources.putContextSource(source.sourceUri, text)
      agent.useContext(sources, 8192, 768)
      let reply = agent.runSync(readFile(root / "request.txt") & "\nThis is the first session. State only the sourced current finding with source name and revision. Do not call a tool: the attached source was just observed through MCP. Do not propose a fix or predict a later revision.")
      outNode["run"] = output(agent, reply)
      if reply.status == rsCompleted and reply.text.len > 0:
        let card = memory.createMemory(project, "finding", reply.text, @[memoryDependency(source)]).card.get()
        discard memory.createMemory(project, "derived", "Review depends on finding: " & reply.text, @[memoryDependency(card)])
        outNode["memoryRevision"] = %card.revision
        outNode["memoryText"] = %card.text
    else:
      let old = memory.readMemory(project, "finding").get()
      outNode["oldFinding"] = %old.text
      outNode["oldRevision"] = %old.revision
      outNode["oldState"] = %($old.state)
      outNode["derivedStateBefore"] = %($memory.readMemory(project, "derived").get().state)
      outNode["independentState"] = %($memory.readMemory(independent, "recovery").get().state)
      let sources = newAutonomousContextStore(backend, session.sessionId)
      discard sources.putContextSource(source.sourceUri, text)
      let controller = newDelegator(agent, maxToolCalls = 2)
      let handle = controller.startDelegation("verify-source-revision", [DelegationChildSpec(
        id: "source-check", prompt: "Read the attached authorized source. Determine the current maximum batch size for one ingestion request. Cite the source name and revision. Do not infer it from recovery times.",
        provider: provider(), context: sources.contextRequest("batch ingestion maximum revision", 4096, 768),
        maxInferences: 2, maxPosts: 2, maxToolCalls: 0, timeoutMs: 85000)])
      let checked = waitFor handle.awaitStopped()
      let child = checked.children[0]
      outNode["child"] = %*{"status": $checked.status, "parentSessionId": checked.parentSessionId,
        "sessionId": child.sessionId, "text": child.outcome.text, "state": $child.control,
        "artifactRefs": child.artifactIds}
      if child.context.isSome: outNode["child"]["manifest"] = manifestToJson(child.context.get())
      discard sources.putContextSource("verification-child", child.outcome.text)
      agent.useContext(sources, 8192, 768)
      let reply = agent.runSync("The source has been observed again in this new process. Previous finding, now marked for reverification: " & old.text & "\nReview the CURRENT source and child verification. Give the corrected current finding with source and revision; distinguish it from the previous finding. Do not call tools: the source was read through MCP by the host and supplied as evidence.")
      outNode["run"] = output(agent, reply)
      if checked.status == rsCompleted and reply.status == rsCompleted and reply.text.len > 0:
        let changed = memory.updateMemory(project, "finding", old.revision, reply.text, @[memoryDependency(source)])
        outNode["casStatus"] = %($changed.status)
        outNode["memoryRevision"] = %changed.currentRevision
        outNode["memoryText"] = %memory.readMemory(project, "finding").get().text
        outNode["derivedStateAfter"] = %($memory.readMemory(project, "derived").get().state)
        outNode["historicalText"] = %memory.readMemory(project, "finding", old.revision).get().text
    save(outNode)
else:
  quit("Unknown mode", 2)
