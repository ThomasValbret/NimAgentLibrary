## Installed external consumer. Provider responses are deterministic fixtures.
import std/[json, options, os, sequtils, strutils]
import nimagent
import nimagent/memory
import nimagent/mcp
import nimagent/delegation
import ./provider_fixture

proc save(path: string, node: JsonNode) =
  writeFile(path, pretty(node) & "\n")

proc cardJson(card: MemoryCard): JsonNode =
  %*{"id": card.id, "scope": memoryScopeName(card.scope), "text": card.text,
    "revision": card.revision, "fragmentId": card.fragmentId, "state": $card.state,
    "sourceUri": card.sourceUri, "provenance": card.provenance}

proc main() =
  if paramCount() != 7:
    quit("usage: memory_case observe|verify|resume STATE SOURCE MCP_SERVER CASE_ID REPORT", 2)
  let mode = paramStr(1)
  let root = absolutePath(paramStr(2))
  let sourcePath = absolutePath(paramStr(3))
  let mcpServer = absolutePath(paramStr(4))
  let caseId = paramStr(5)
  let reportPath = absolutePath(paramStr(6))
  let query = paramStr(7)
  let project = projectMemoryScope(caseId)
  let independent = missionMemoryScope(caseId & "-independent")
  let memory = openMemory(root / "knowledge", @[project, independent])
  let sessionId = if mode == "observe": caseId & "-observe" else: caseId & "-verify"
  let backend = newFileStorageBackend(root / "sessions", sessionId, syncPolicy = sspFsync)
  defer: backend.close()

  if mode == "resume":
    let agent = newAgent(provider = fixtureProvider("resume"),
      session = recoverSession(backend, sessionId), storage = backend,
      config = AgentConfig(enableTracing: false, maxProviderSends: 8, maxProviderPosts: 8))
    let postsBefore = agent.session.providerPosts.reservedCount
    let callsBefore = agent.toolCallBudget.reservedCount
    let snapshot = newDelegator(agent, maxToolCalls = 2).
      resumeDelegation("verify-source-revision").snapshot()
    let report = %*{"mode": mode, "status": $snapshot.status,
      "parentSessionId": snapshot.parentSessionId, "postsBefore": postsBefore,
      "postsAfter": agent.session.providerPosts.reservedCount,
      "toolCallsBefore": callsBefore, "toolCallsAfter": agent.toolCallBudget.reservedCount,
      "children": snapshot.children.len, "pid": getCurrentProcessId()}
    save(reportPath, report)
    doAssert snapshot.status == rsCompleted
    doAssert agent.session.providerPosts.reservedCount == postsBefore
    doAssert agent.toolCallBudget.reservedCount == callsBefore
    return

  var mcpCallsBefore = 0
  let client = waitFor connectMcpStdio("python3", @[mcpServer, sourcePath, getEnv("V3R1_MCP_LOG")])
  defer: discard waitFor client.close()
  let tools = waitFor client.discoverMcpTools(@["read_value"], namespace = "authority",
    permissions = {tpSafe, tpReadOnly, tpNoNetwork})
  let agent = newAgent(provider = fixtureProvider(mode),
    session = newSession(storage = backend, sessionId = sessionId), storage = backend,
    tools = tools, config = AgentConfig(enableTracing: false, maxContextTokens: 8192,
      maxSteps: 5, maxProviderSends: 8, maxProviderPosts: 8))
  let delegator = newDelegator(agent, maxToolCalls = 2)
  doAssert agent.toolCallBudget.reservedCount == 0,
    "shared tool quota must exist before the first public MCP dispatch"
  let old = memory.readMemory(project, "finding")
  let observation = waitFor agent.dispatchToolCall(ToolCall(id: mode & "-read",
    name: "authority__read_value", arguments: $(%*{"path": sourcePath})),
    "Observe the authorized source", mode, decisionSource = "deterministic-host")
  doAssert observation.state == asCompleted
  let raw = parseJson(observation.rawOutput)
  doAssert not raw["result"].hasKey("isError") or not raw["result"]["isError"].getBool()
  let currentText = raw["result"]["structuredContent"]["content"].getStr()
  let current = memory.observeMemorySource(project, sourcePath, currentText,
    producerActionId = observation.actionId)
  let callsAfterRead = agent.toolCallBudget.reservedCount
  doAssert callsAfterRead == 1
  doAssert (waitFor client.close()).stopped
  agent.tools = newToolRegistry()
  let closedSchemas = getToolsSchema(agent.tools)
  doAssert closedSchemas.isNil or closedSchemas.len == 0
  var report = %*{"mode": mode, "caseId": caseId, "pid": getCurrentProcessId(),
    "sessionId": sessionId, "sourceText": currentText, "source": fragmentMetaToJson(current),
    "mcpActionId": observation.actionId, "mcpState": $observation.state,
    "reservedBeforeRead": 0, "reservedAfterRead": callsAfterRead,
    "closedToolsCount": (if closedSchemas.isNil: 0 else: closedSchemas.len)}

  if mode == "observe":
    doAssert old.isNone
    let depSource = memory.observeMemorySource(independent, "independent://" & caseId,
      "Independent note for " & caseId)
    let independentCard = memory.createMemory(independent, "independent", "Unrelated, still current",
      @[memoryDependency(depSource)]).card.get()
    let context = newAutonomousContextStore(backend, sessionId)
    discard context.putContextSource(current.sourceUri, currentText)
    agent.useContext(context, maxContextTokens = 8192)
    let run = agent.runSync("Find the current sourced value for: " & query &
      ". Give its value, source, and revision.")
    doAssert run.status == rsCompleted
    let finding = memory.createMemory(project, "finding", run.text,
      @[memoryDependency(current)]).card.get()
    let derived = memory.createMemory(project, "derived", "Depends on " & finding.text,
      @[memoryDependency(finding)]).card.get()
    if agent.lastContextManifest.isSome:
      report["manifest"] = manifestToJson(agent.lastContextManifest.get())
    report["run"] = %*{"status": $run.status, "text": run.text, "runId": run.runId,
      "reservedPosts": agent.session.providerPosts.reservedCount,
      "reservedInferences": agent.session.providerSends.reservedCount}
    report["finding"] = cardJson(finding)
    report["derived"] = cardJson(derived)
    report["independent"] = cardJson(independentCard)
    report["providerCalls"] = %1
  elif mode == "verify":
    doAssert old.isSome
    let staleBefore = memory.readMemory(project, "finding").get()
    let derivedBefore = memory.readMemory(project, "derived").get()
    let independentBefore = memory.readMemory(independent, "independent").get()
    doAssert staleBefore.state == mcsNeedsReverification
    doAssert derivedBefore.state == mcsNeedsReverification
    doAssert independentBefore.state == mcsCurrent
    let context = newAutonomousContextStore(backend, sessionId)
    discard context.putContextSource(current.sourceUri, currentText)
    let handle = delegator.startDelegation("verify-source-revision", [DelegationChildSpec(
      id: "source-check", prompt: "Verify the current value in the attached authority source. Cite its source and revision.",
      provider: fixtureProvider("child"), context: context.contextRequest(query, 4096, 256),
      maxInferences: 1, maxPosts: 1, maxToolCalls: 0, timeoutMs: 85000)])
    let checked = waitFor handle.awaitStopped()
    doAssert checked.status == rsCompleted
    let child = checked.children[0]
    doAssert child.context.isSome
    doAssert child.sessionId == child.context.get().sessionId
    doAssert child.context.get().sessionId == child.sessionId
    doAssert checked.parentSessionId == sessionId
    doAssert agent.toolCallBudget.reservedCount == 1
    let savedFinding = %*{"id": staleBefore.id, "text": staleBefore.text,
      "state": $staleBefore.state, "memoryRevision": staleBefore.revision,
      "provenance": staleBefore.provenance}
    let savedFindingUri = "saved-finding:" & staleBefore.id
    let savedFindingText = $savedFinding
    let savedFindingMeta = context.putContextSource(savedFindingUri, savedFindingText)
    discard context.putContextSource("verification-child", child.outcome.text)
    agent.useContext(context, maxContextTokens = 8192)
    let run = agent.runSync("Reconcile the current authority with the saved prior finding and its provenance, using the child verification. State the current value with source and revision.")
    doAssert run.status == rsCompleted
    let updated = memory.updateMemory(project, "finding", staleBefore.revision,
      run.text, @[memoryDependency(current)])
    doAssert updated.status == mwsApplied
    let corrected = memory.readMemory(project, "finding").get()
    let derivedAfter = memory.readMemory(project, "derived").get()
    let independentAfter = memory.readMemory(independent, "independent").get()
    let historical = memory.readMemory(project, "finding", staleBefore.revision).get()
    doAssert corrected.state == mcsCurrent
    doAssert derivedAfter.state == mcsNeedsReverification
    doAssert independentAfter.state == mcsCurrent
    doAssert historical.text == staleBefore.text
    doAssert historical.revision == staleBefore.revision
    doAssert not historical.isCurrentRevision
    let manifest = child.context.get()
    let sourceFragmentFound = manifest.includedFragments.anyIt(
      it.sourceUri == current.sourceUri and it.revision == current.subjectRevision and
      it.revision == current.contentSha256)
    doAssert sourceFragmentFound, $manifest.includedFragments & " expected uri=" &
      current.sourceUri & " revision=" & current.revision
    if agent.lastContextManifest.isSome:
      report["parentManifest"] = manifestToJson(agent.lastContextManifest.get())
    report["savedFinding"] = savedFinding
    report["savedFindingText"] = %savedFindingText
    report["savedFindingProjection"] = fragmentMetaToJson(savedFindingMeta)
    report["oldFinding"] = cardJson(staleBefore)
    report["derivedBefore"] = cardJson(derivedBefore)
    report["independentBefore"] = cardJson(independentBefore)
    report["child"] = %*{"status": $checked.status, "sessionId": child.sessionId,
      "parentSessionId": checked.parentSessionId, "text": child.outcome.text,
      "artifacts": child.artifactIds, "manifest": manifestToJson(manifest)}
    report["run"] = %*{"status": $run.status, "text": run.text, "runId": run.runId,
      "reservedPosts": agent.session.providerPosts.reservedCount,
      "reservedInferences": agent.session.providerSends.reservedCount}
    report["corrected"] = cardJson(corrected)
    report["historical"] = cardJson(historical)
    report["derivedAfter"] = cardJson(derivedAfter)
    report["independentAfter"] = cardJson(independentAfter)
    report["providerCalls"] = %2
  else:
    quit("unknown mode: " & mode, 2)
  save(reportPath, report)

main()
