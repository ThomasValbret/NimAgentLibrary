## One public composition: work tools + selected evidence + revisable procedure/resume.
## The provider and repository below are consumer-owned deterministic fixtures.
import std/[os, osproc, streams, strutils]
import nimagent
import nimagent/tools/work_tools

type
  EvidenceFixture = ref object of LLMProvider
    expected: int
    calls: int
    captured: seq[string]
  EvidencePolicy = ref object of TaskPolicy
    store: ContextFragmentStore
    deterministic: DeterministicPolicy

llmTool "Record the current value observed in the selected evidence":
  proc noteValue(value: int): string = $value

proc flattened(messages: seq[Message]): string =
  for message in messages: result.add(message.content & "\n")

method getMaxContextTokens(provider: EvidenceFixture): Future[int] {.async.} = return 8192
method generate(provider: EvidenceFixture, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  inc provider.calls
  let snapshot = flattened(messages)
  doAssert "LIVE_VALUE: " & $provider.expected in snapshot
  doAssert toolsSchema != nil and toolsSchema.len == 1
  doAssert toolsSchema[0]["function"]["name"].getStr() == "noteValue"
  provider.captured.add(snapshot)
  return assistantMsg("", @[ToolCall(id: "Q-evidence-" & $provider.calls,
    name: "noteValue", arguments: $(%*{"value": provider.expected}))],
    TokenUsage(promptTokens: 10, completionTokens: 2, totalTokens: 12, isReported: true))

method decide(policy: EvidencePolicy, procedure: Procedure, view: TaskStateView): PolicyDecision =
  result = policy.deterministic.decide(procedure, view)
  if result.kind == pdkExecuteTool and result.stepName in ["inspect", "confirm"]:
    var request = policy.store.contextRequest("What is LIVE_VALUE?", maxContextTokens = 4096,
      reservedOutputTokens = 128)
    request.relevantToolNames = @["noteValue"]
    request.stepName = result.stepName
    request.continuity.goal = view.goal
    result = decideRequestDecisionContext(result.stepName, request, "Q-evidence-policy")

proc setup(root: string): string =
  result = root / "repo"
  createDir(result)
  var document = ""
  for i in 1 .. 170:
    document.add(if i == 132: "LIVE_VALUE: 41\n" else: "Ordinary handbook paragraph " & $i & ".\n")
  writeFile(result / "note.txt", document)
  writeFile(result / "authority.py", "print('42')\n")
  for args in [@["init", "-q"], @["config", "user.name", "Q composed fixture"],
      @["config", "user.email", "fixture@example.invalid"], @["add", "."],
      @["commit", "-q", "-m", "fixture"]]:
    let process = startProcess("git", workingDir = result, args = args,
      options = {poUsePath, poStdErrToStdOut})
    discard process.outputStream.readAll()
    doAssert process.waitForExit() == 0
    process.close()

proc methodFor(store: ContextFragmentStore): Procedure =
  proc ingest(attempt: Option[StepAttemptRecord]): StepCheckOutcome =
    if attempt.isSome:
      let read = parseJson(attempt.get().rawOutput)
      if read["status"].getStr() == "ok" and not read["truncated"].getBool():
        let source = store.putContextSource("note.txt", read["content"].getStr(), fragmentId = "note")
        doAssert source.revision == read["revision"].getStr(), "complete authorized bytes preserve the file revision"
        return passOutcome("current authorized source ingested", observations = %*{"revision": source.revision})
    failCheckOutcome("complete authorized source required")
  proc readAction(v: TaskStateView): ProposedToolAction =
    ProposedToolAction(toolName: WorkReadToolName,
      arguments: %*{"path": "note.txt", "maxBytes": 8192, "maxLines": 200})
  result = newProcedure("Q-composed-method", "Inspect LIVE_VALUE, verify independently, repair only on contradiction", @[
    newProcedureStep("read", "Read authorized source", referencedTools = @[WorkReadToolName],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("read"),
      proposeAction = readAction,
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome = ingest(a)),
    newProcedureStep("inspect", "Observe selected late evidence", referencedTools = @["noteValue"],
      isApplicable = proc(v: TaskStateView): bool = v.isStepVerified("read"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "noteValue", arguments: %*{"value": 41}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get().rawOutput == "41": passOutcome("observed initial value", observations = %*{"suspected": "41"})
        else: failCheckOutcome("initial evidence missing")),
    newProcedureStep("verify", "Compare independent command output", referencedTools = @[WorkCommandToolName],
      isApplicable = proc(v: TaskStateView): bool = v.isStepVerified("inspect"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: WorkCommandToolName, arguments: %*{"commandId": "authority"}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome:
          let output = parseJson(a.get().rawOutput)
          if output["status"].getStr() == "ok" and output["stdout"].getStr().strip() == "42":
            return passOutcome("independent contradiction", observations = %*{"contradiction": v.getObservationStr("suspected") != "42"})
        failCheckOutcome("authority command failed")),
    newProcedureStep("repair", "Apply revision-checked repair", referencedTools = @[WorkEditToolName],
      isApplicable = proc(v: TaskStateView): bool = v.isStepVerified("verify") and v.getObservationBool("contradiction"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: WorkEditToolName, arguments: %*{"path": "note.txt",
          "expectedRevision": v.getObservationStr("revision"), "oldText": "LIVE_VALUE: 41", "newText": "LIVE_VALUE: 42"}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome:
          let edit = parseJson(a.get().rawOutput)
          if edit["status"].getStr() == "ok" and edit["applied"].getBool(): return passOutcome("repair confirmed")
        failCheckOutcome("repair failed")),
    newProcedureStep("refresh", "Read changed source", referencedTools = @[WorkReadToolName],
      isApplicable = proc(v: TaskStateView): bool = v.isStepVerified("repair"),
      proposeAction = readAction,
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome = ingest(a)),
    newProcedureStep("confirm", "Reinspect current evidence", referencedTools = @["noteValue"],
      isApplicable = proc(v: TaskStateView): bool = v.isStepVerified("refresh"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "noteValue", arguments: %*{"value": 42}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get().rawOutput == "42": passOutcome("current value verified")
        else: failCheckOutcome("changed evidence missing"))],
    globalVerify = proc(v: TaskStateView): StepCheckOutcome =
      if v.isStepVerified("verify") and (not v.getObservationBool("contradiction") or v.isStepVerified("confirm")):
        passOutcome("verified result", businessPassed = some(true))
      else: failCheckOutcome("not independently verified"))

proc makeAgent(repo, stateDir: string, session: Session, value: int): tuple[agent: Agent, provider: EvidenceFixture] =
  var options = defaultGenerationOptions()
  options.maxTokens = some(128)
  result.provider = EvidenceFixture(expected: value, options: options)
  var limits = defaultWorkToolLimits()
  limits.maxReadBytes = 8192
  limits.maxReadLines = 200
  var tools = newWorkTools(repo, session, modifiableFiles = @["note.txt"], readablePrefixes = @[],
    commands = @[approvedCommand("authority", "python3", @["authority.py"])], stateDir = stateDir, limits = limits)
  tools.add(noteValueTool())
  result.agent = newAgent(provider = result.provider, session = session, tools = tools,
    config = AgentConfig(enableTracing: false, maxContextTokens: 4096))

proc main() =
  let root = getTempDir() / ("wave1_Q_composed_" & $getCurrentProcessId())
  defer: removeDir(root)
  let repo = setup(root)
  let storage = newFileStorageBackend(root / "store", "Q-composed", syncPolicy = sspFsync)
  let session = newSession(storage = storage, sessionId = "Q-composed")
  let store = newAutonomousContextStore(storage, session.sessionId)
  let first = makeAgent(repo, root / "state-first", session, 41)
  let methodOne = methodFor(store)
  let state = newTaskState(methodOne, budget = initTaskBudget(maxSteps = 40,
    maxToolCalls = 6, maxInferences = 2, maxTotalTokens = 100))
  let firstPolicy = EvidencePolicy(id: "Q-evidence", source: dsDeterministic,
    store: store, deterministic: newDeterministicPolicy())
  let stopped = waitFor first.agent.runTask(methodOne, policy = firstPolicy, state = state, stopAfterStep = "repair")
  doAssert stopped.status == tosSuspended
  doAssert stopped.state.verifiedSteps == @["read", "inspect", "verify", "repair"]
  doAssert first.provider.calls == 1
  let firstSnapshot = first.provider.captured[0]
  let firstManifest = manifestToJson(first.agent.lastContextManifest.get())
  doAssert firstManifest["includedFragments"][0]["startLine"].getInt() > 60
  let firstRevision = firstManifest["includedFragments"][0]["revision"].getStr()
  first.agent.exportTaskCheckpoint(stopped.state, root / "checkpoint.json")
  storage.close()

  let reopenedStorage = newFileStorageBackend(root / "store", "Q-composed", syncPolicy = sspFsync)
  defer: reopenedStorage.close()
  let reopenedSession = recoverSession(reopenedStorage, "Q-composed")
  let refreshedStore = newAutonomousContextStore(reopenedStorage, reopenedSession.sessionId)
  refreshedStore.rebuildIndex()
  let second = makeAgent(repo, root / "state-second", reopenedSession, 42)
  let methodTwo = methodFor(refreshedStore)
  let secondPolicy = EvidencePolicy(id: "Q-evidence", source: dsDeterministic,
    store: refreshedStore, deterministic: newDeterministicPolicy())
  let resumed = waitFor second.agent.resumeFromCheckpoint(root / "checkpoint.json",
    newProcedureRegistry([methodTwo]), root, policy = secondPolicy)
  doAssert resumed.status == tosCompleted and resumed.businessStatus == bcsPassed
  doAssert resumed.state.budget.toolCallsUsed == 6 and resumed.state.budget.inferenceAttempts == 2
  doAssert second.provider.calls == 1
  doAssert "LIVE_VALUE: 42" in readFile(repo / "note.txt")
  doAssert second.agent.lastContextManifest.get().includedFragments[0].revision != firstRevision
  doAssert first.provider.captured[0] == firstSnapshot
  doAssert "LIVE_VALUE: 41" in firstSnapshot and "LIVE_VALUE: 42" notin firstSnapshot
  let historical = refreshedStore.getFragment("note", revision = firstRevision, allowedScopes = @["context"])
  doAssert historical.status == frsOk and "LIVE_VALUE: 41" in historical.content
  let manifests = reopenedStorage.listRecords({srkContextManifest})
  var decisionIds: seq[string] = @[]
  for record in manifests:
    let id = record.payload["manifestId"].getStr()
    if id notin decisionIds: decisionIds.add(id)
    if id == firstManifest["manifestId"].getStr():
      # Usage receipts append another record for this id; selected evidence stays fixed.
      doAssert record.payload["includedFragments"] == firstManifest["includedFragments"]
    doAssert record.payload["estimatedPromptTokens"].getInt() <= record.payload["usableInputBudget"].getInt()
  doAssert decisionIds.len == 2
  echo "PASS composed wave1: 6 tools, 2 fixture inferences, revision refresh, contradiction, confirmed repair not repeated"

main()
