include common
import nimagent/memory
import nimagent/mcp
import nimagent/delegation
let project = projectMemoryScope("wave3-corpus")
let independent = missionMemoryScope("wave3-independent")
proc cardJson(card: MemoryCard): JsonNode =
  %*{"id": card.id, "scope": memoryScopeName(card.scope), "text": card.text,
    "revision": card.revision, "fragmentId": card.fragmentId, "state": $card.state,
    "sourceUri": card.sourceUri, "provenance": card.provenance}
block:
  let memory = openMemory(root / "knowledge", @[project, independent])
  if mode == "B-resume" and memory.readMemory(project, "finding").isNone:
    save(%*{"mode": mode, "status": "not_executed", "reason": "seed_finding_absent", "pid": getCurrentProcessId()})
    quit(0)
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
      "reservedAfter": agent.session.providerPosts.reservedCount, "children": resumed.children.len, "reservedToolCalls": agent.toolCallBudget.reservedCount})
  else:
    let client = waitFor connectMcpStdio("python3", @[getEnv("WAVE3_MCP_SERVER"), root / "corpus/limits.txt"])
    defer: discard waitFor client.close()
    let tools = waitFor client.discoverMcpTools(@["read_value"], namespace = "corpus",
      permissions = {tpSafe, tpReadOnly, tpNoNetwork})
    let session = newSession(storage = backend, sessionId = sessionId)
    let agent = newAgent(provider = provider(), session = session, storage = backend, tools = tools,
      config = AgentConfig(enableTracing: false, maxContextTokens: 8192, maxSteps: 5, maxProviderSends: 8, maxProviderPosts: 8))
    let controller = newDelegator(agent, maxToolCalls = 2)
    let observation = waitFor agent.dispatchToolCall(ToolCall(id: "read-authority", name: "corpus__read_value",
      arguments: $(%*{"path": root / "corpus/limits.txt"})), "Observe authorized corpus", "source-observation", decisionSource = "deterministic")
    doAssert observation.state == asCompleted
    let text = parseJson(observation.rawOutput)["result"]["structuredContent"]["content"].getStr()
    let source = memory.observeMemorySource(project, "corpus/limits.txt", text, producerActionId = observation.actionId)
    # Host observation is complete. Model finding phases intentionally expose
    # no tools; closing the already-read MCP prevents an accidental second read.
    doAssert (waitFor client.close()).stopped
    agent.tools = newToolRegistry()
    var outNode = %*{"mode": mode, "mcpAction": observation.actionId, "mcpOutput": observation.rawOutput,
      "source": fragmentMetaToJson(source), "pid": getCurrentProcessId(),
      "reservedToolCalls": agent.toolCallBudget.reservedCount}
    if mode == "B-seed":
      let private = sessionMemoryScope("wave3-first")
      let privateMemory = openMemory(root / "knowledge", @[private])
      let privateSource = privateMemory.observeMemorySource(private, "private-canary", "PRIVATE_FIRST_SESSION_CANARY")
      discard privateMemory.createMemory(private, "private", "PRIVATE_FIRST_SESSION_CANARY", @[memoryDependency(privateSource)])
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
        outNode["card"] = cardJson(card)
        outNode["derivedCard"] = cardJson(memory.readMemory(project, "derived").get())
        outNode["memoryRevision"] = %card.revision
        outNode["memoryText"] = %card.text
    else:
      let old = memory.readMemory(project, "finding").get()
      outNode["cardsObservedAfterRestart"] = newJArray()
      for card in memory.searchMemory(): outNode["cardsObservedAfterRestart"].add(cardJson(card))
      outNode["privateReadDenied"] = %memory.readMemory(sessionMemoryScope("wave3-first"), "private").isNone
      outNode["oldCard"] = cardJson(old)
      outNode["independentCardBefore"] = cardJson(memory.readMemory(independent, "recovery").get())
      outNode["oldFinding"] = %old.text
      outNode["oldRevision"] = %old.revision
      outNode["oldState"] = %($old.state)
      outNode["derivedStateBefore"] = %($memory.readMemory(project, "derived").get().state)
      outNode["independentState"] = %($memory.readMemory(independent, "recovery").get().state)
      let sources = newAutonomousContextStore(backend, session.sessionId)
      discard sources.putContextSource(source.sourceUri, text)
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
        outNode["correctedCard"] = cardJson(memory.readMemory(project, "finding").get())
        outNode["derivedCardAfter"] = cardJson(memory.readMemory(project, "derived").get())
        outNode["independentCardAfter"] = cardJson(memory.readMemory(independent, "recovery").get())
        outNode["historicalCard"] = cardJson(memory.readMemory(project, "finding", old.revision).get())
        outNode["memoryRevision"] = %changed.currentRevision
        outNode["memoryText"] = %memory.readMemory(project, "finding").get().text
        outNode["derivedStateAfter"] = %($memory.readMemory(project, "derived").get().state)
        outNode["historicalText"] = %memory.readMemory(project, "finding", old.revision).get().text
    save(outNode)
