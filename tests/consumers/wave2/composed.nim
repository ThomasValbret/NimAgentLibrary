## Two processes/sessions: durable finding -> bounded checks -> MCP -> correction.
import std/[json, options, os, osproc, sequtils, streams, strutils, tempfiles]
import nimagent
import nimagent/memory
import nimagent/mcp
import nimagent/delegation

type CheckFixture = ref object of LLMProvider
  expected, forbidden: string
  calls: int
  started: ref int
  captured: string

method generate(p: CheckFixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  inc p.started[]
  requestOptions.sendRegistry.raiseIfNotReservable(newProviderSendId("Q-composed"))
  for message in messages: p.captured.add(message.content & "\n")
  doAssert p.expected in p.captured and p.forbidden notin p.captured
  doAssert "FIRST_SESSION_PRIVATE" notin p.captured and "SECOND_SESSION_PRIVATE" notin p.captured
  await sleepAsync(10)
  doAssert p.started[] == 2
  return assistantMsg(p.expected, usage = TokenUsage(totalTokens: 2, isReported: true))

proc fixture(expected, forbidden: string, started: ref int): CheckFixture =
  var options = defaultGenerationOptions()
  options.maxTokens = some(128)
  CheckFixture(expected: expected, forbidden: forbidden, started: started, options: options)

proc secondProcess(root: string) =
  let project = projectMemoryScope("Q-composed")
  let recovery = missionMemoryScope("Q-recovery")
  let notes = openMemory(root / "knowledge", @[project, recovery])
  let first = notes.readMemory(project, "finding").get()
  doAssert first.text == "CHECK_VALUE: 41"
  doAssert first.provenance.len == 1
  let independent = notes.readMemory(recovery, "recovery").get()
  let client = waitFor connectMcpStdio("python3", @[currentSourcePath().parentDir / "source_server.py", root / "authority.txt"])
  let backend = newFileStorageBackend(root / "sessions", "Q-second", syncPolicy = sspFsync)
  var starts: ref int
  new(starts)
  let checkFinding = fixture("CHECK_VALUE: 41", "RTO_SECONDS: 60", starts)
  let checkRecovery = fixture("RTO_SECONDS: 60", "CHECK_VALUE: 41", starts)
  let parent = newAgent(provider = checkFinding, session = newSession(storage = backend, sessionId = "Q-second"),
    tools = waitFor client.discoverMcpTools(@["read_value"], namespace = "Q", permissions = {tpSafe, tpReadOnly, tpNoNetwork}),
    config = AgentConfig(enableTracing: false, maxProviderSends: 4, maxProviderPosts: 4))
  parent.session.setFact("private", "SECOND_SESSION_PRIVATE")
  let controller = newDelegator(parent, maxToolCalls = 3)
  var findingRequest = notes.memoryContextRequest("CHECK_VALUE", 3072, 128)
  findingRequest.allowedScopes = @[memoryScopeName(project)]
  var recoveryRequest = notes.memoryContextRequest("RTO_SECONDS", 3072, 128)
  recoveryRequest.allowedScopes = @[memoryScopeName(recovery)]
  let handle = controller.startDelegation("Q-checks", [
    DelegationChildSpec(id: "finding", prompt: "Verify CHECK_VALUE", provider: checkFinding,
      context: findingRequest, maxInferences: 1, maxPosts: 1, maxToolCalls: 0),
    DelegationChildSpec(id: "recovery", prompt: "Verify RTO_SECONDS", provider: checkRecovery,
      context: recoveryRequest, maxInferences: 1, maxPosts: 1, maxToolCalls: 0)])
  let checked = waitFor handle.awaitStopped()
  doAssert checked.status == rsCompleted and checked.parentSessionId == "Q-second"
  doAssert checked.children[0].sessionId != checked.children[1].sessionId
  doAssert checked.children[0].outcome.text == "CHECK_VALUE: 41"
  doAssert checked.children[1].outcome.text == "RTO_SECONDS: 60"
  doAssert checked.children[0].context.get().includedFragments[0].scope == memoryScopeName(project)
  doAssert checked.children[1].context.get().includedFragments[0].scope == memoryScopeName(recovery)
  let oldManifest = $manifestToJson(checked.children[0].context.get())
  doAssert checked.children[0].context.get().includedFragments.anyIt(it.fragmentId == first.fragmentId and it.revision == first.revision)
  let observation = waitFor parent.dispatchToolCall(ToolCall(id: "Q-authority", name: "Q__read_value",
    arguments: $(%*{"path": root / "authority.txt"})), userPrompt = "Read independent local authority", runId = "Q-observation")
  doAssert observation.state == asCompleted
  let observed = parseJson(observation.rawOutput)["result"]["structuredContent"]["content"].getStr()
  doAssert observed == "CHECK_VALUE: 42\n" and observed == readFile(root / "authority.txt")
  doAssert (waitFor client.close()).stopped
  let fresh = notes.observeMemorySource(project, "authority", observed,
    producerActionId = observation.actionId)
  doAssert notes.readMemory(project, "finding").get().state == mcsNeedsReverification
  doAssert notes.readMemory(project, "derived").get().state == mcsNeedsReverification
  let corrected = notes.updateMemory(project, "finding", first.revision,
    observed.strip(), @[memoryDependency(fresh)])
  doAssert corrected.status == mwsApplied and corrected.currentRevision != first.revision
  doAssert notes.readMemory(recovery, "recovery").get().revision == independent.revision
  doAssert notes.readMemory(recovery, "recovery").get().state == mcsCurrent
  doAssert notes.readMemory(project, "derived").get().state == mcsNeedsReverification
  let now = notes.memoryContextRequest("CHECK_VALUE", 3072, 128).prepareContext()
  doAssert now.ok
  var current = ""
  for message in now.messages: current.add(message.content)
  doAssert "CHECK_VALUE: 42" in current and "CHECK_VALUE: 41" notin current
  doAssert $manifestToJson(checked.children[0].context.get()) == oldManifest
  doAssert "CHECK_VALUE: 41" in checkFinding.captured and "CHECK_VALUE: 42" notin checkFinding.captured
  doAssert notes.readMemory(project, "finding", first.revision).get().text == "CHECK_VALUE: 41"
  doAssert parent.session.providerSends.reservedCount == 2 and parent.session.providerPosts.reservedCount == 2
  doAssert parent.toolCallBudget.reservedCount == 1
  backend.close()
  # Reopening delegation reads receipts; confirmed checks and MCP are not rerun.
  let reopened = newFileStorageBackend(root / "sessions", "Q-second", syncPolicy = sspFsync)
  defer: reopened.close()
  let recovered = newAgent(provider = checkFinding, session = recoverSession(reopened, "Q-second"), storage = reopened,
    config = AgentConfig(enableTracing: false, maxProviderSends: 4, maxProviderPosts: 4))
  let persisted = newDelegator(recovered, maxToolCalls = 3).resumeDelegation("Q-checks").snapshot()
  doAssert persisted.status == rsCompleted
  doAssert persisted.children[0].context.get().includedFragments.anyIt(it.fragmentId == first.fragmentId and it.revision == first.revision)
  doAssert checkFinding.calls == 1 and checkRecovery.calls == 1
  doAssert recovered.session.providerSends.reservedCount == 2 and recovered.session.providerPosts.reservedCount == 2
  doAssert recovered.toolCallBudget.reservedCount == 1
  echo "PASS composed child: two scoped checks, local MCP, fresh correction, stale derivatives, no replay"

proc main() =
  if paramCount() == 2 and paramStr(1) == "--second":
    secondProcess(paramStr(2))
    return
  let root = createTempDir("wave2-Q-composed-", "")
  defer: removeDir(root)
  let project = projectMemoryScope("Q-composed")
  let recovery = missionMemoryScope("Q-recovery")
  let private = sessionMemoryScope("Q-first")
  let notes = openMemory(root / "knowledge", @[project, recovery, private])
  let firstBackend = newFileStorageBackend(root / "sessions", "Q-first", syncPolicy = sspFsync)
  let firstSession = newSession(storage = firstBackend, sessionId = "Q-first")
  firstSession.setFact("private", "FIRST_SESSION_PRIVATE")
  writeFile(root / "authority.txt", "CHECK_VALUE: 41\n")
  let source = notes.observeMemorySource(project, "authority", readFile(root / "authority.txt"), producerActionId = "Q-first:observation")
  let finding = notes.createMemory(project, "finding", "CHECK_VALUE: 41", @[memoryDependency(source)]).card.get()
  discard notes.createMemory(project, "derived", "Archive after CHECK_VALUE: 41", @[memoryDependency(finding)])
  let recoverySource = notes.observeMemorySource(recovery, "recovery", "RTO_SECONDS: 60")
  discard notes.createMemory(recovery, "recovery", "RTO_SECONDS: 60", @[memoryDependency(recoverySource)])
  let secret = notes.observeMemorySource(private, "private", "FIRST_SESSION_PRIVATE")
  discard notes.createMemory(private, "private", "FIRST_SESSION_PRIVATE", @[memoryDependency(secret)])
  firstBackend.close()
  writeFile(root / "authority.txt", "CHECK_VALUE: 42\n")
  let child = startProcess(getAppFilename(), args = @["--second", root], options = {poStdErrToStdOut})
  let output = child.outputStream.readAll()
  doAssert child.waitForExit(15000) == 0, output
  child.close()
  doAssert "PASS composed child" in output, output
  echo "PASS composed wave2: two processes/sessions, durable provenance, scoped delegation, MCP, correction and recovery"

main()
