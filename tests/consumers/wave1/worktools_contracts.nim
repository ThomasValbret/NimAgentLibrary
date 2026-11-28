## External consumer: reusable tools, shared dispatch, real local argv processes.
import std/[os, osproc, streams, strutils]
import nimagent
import nimagent/tools/work_tools

proc setup(): tuple[root, repo, state: string] =
  result.root = getTempDir() / ("wave1_Q_work_" & $getCurrentProcessId())
  result.repo = result.root / "repo"
  result.state = result.root / "state"
  createDir(result.repo)
  writeFile(result.repo / "note.txt", "intro\nTARGET_VALUE: 41\nlast\n")
  writeFile(result.repo / "private.txt", "private witness\n")
  writeFile(result.repo / "emit.py", """import os,sys,time
mode = sys.argv[1]
if mode == 'separate':
    os.write(1,b'o'*2000); os.write(2,b'e'*2000)
elif mode == 'error':
    os.write(2,b'failure witness'); sys.exit(9)
elif mode == 'limit':
    while True: os.write(1,b'x'*4096)
elif mode == 'timeout':
    child = os.fork()
    if child == 0:
        time.sleep(.5); open(sys.argv[2],'w').write('late')
    else: time.sleep(10)
""")
  for args in [@["init", "-q"], @["config", "user.name", "Q consumer fixture"],
      @["config", "user.email", "fixture@example.invalid"], @["add", "."],
      @["commit", "-q", "-m", "fixture"]]:
    let process = startProcess("git", workingDir = result.repo, args = args,
      options = {poUsePath, poStdErrToStdOut})
    discard process.outputStream.readAll()
    doAssert process.waitForExit() == 0
    process.close()

proc main() =
  let fixture = setup()
  defer: removeDir(fixture.root)
  let storage = newFileStorageBackend(fixture.root / "store", "Q-work-contracts", syncPolicy = sspFsync)
  let session = newSession(storage = storage, sessionId = "Q-work-contracts")
  var limits = defaultWorkToolLimits()
  limits.maxReadBytes = 24
  limits.maxReadLines = 2
  limits.maxSearchResults = 1
  limits.maxSearchFiles = 2
  limits.maxInlineOutputBytes = 32
  limits.maxCommandOutputBytes = 4096
  let marker = fixture.root / "late-effect"
  let tools = newWorkTools(fixture.repo, session, modifiableFiles = @["note.txt"],
    readablePrefixes = @[], commands = @[
      approvedCommand("separate", "python3", @["emit.py", "separate"]),
      approvedCommand("error", "python3", @["emit.py", "error"]),
      approvedCommand("limit", "python3", @["emit.py", "limit"]),
      approvedCommand("timeout", "python3", @["emit.py", "timeout", marker], timeoutMs = 60)],
    stateDir = fixture.state, limits = limits)
  var config = defaultConfig()
  config.enableTracing = false
  config.contextBudget.toolProjection.artifactThresholdBytes = 64
  let agent = newAgent(offline = true, session = session, tools = tools, config = config)

  proc invoke(name: string, arguments: JsonNode): JsonNode =
    let dispatched = waitFor agent.dispatchToolCall(ToolCall(id: "Q-" & name,
      name: name, arguments: $arguments), "consumer contract", "Q-work",
      decisionSource = "deterministic")
    doAssert dispatched.state == asCompleted, $dispatched.state & ": " & dispatched.rawOutput
    parseJson(dispatched.rawOutput)

  # The host configures the search result ceiling; the model only supplies query.
  let beyond = invoke(WorkReadToolName, %*{"path": "note.txt", "startLine": high(int)})
  doAssert beyond["status"].getStr() == "ok" and beyond["returnedBytes"].getInt() == 0
  let first = invoke(WorkReadToolName, %*{"path": "note.txt", "maxBytes": high(int), "maxLines": high(int)})
  doAssert first["content"].getStr().len <= limits.maxReadBytes
  doAssert first["returnedLines"].getInt() <= limits.maxReadLines
  doAssert first["truncated"].getBool()
  let denied = invoke(WorkReadToolName, %*{"path": "private.txt"})
  doAssert denied["status"].getStr() == "denied"
  let search = invoke(WorkSearchToolName, %*{"query": "TARGET_VALUE"})
  doAssert search["hitCount"].getInt() <= limits.maxSearchResults
  doAssert search["snippetBytes"].getInt() <= limits.maxReadBytes
  doAssert search.hasKey("examinedPaths") and search["examinedPaths"].kind == JArray
  doAssert search["examinedPaths"].len >= 1

  writeFile(fixture.repo / "note.txt", "intro\nTARGET_VALUE: 42\nlast\n")
  let stale = invoke(WorkEditToolName, %*{"path": "note.txt", "expectedRevision": first["revision"],
    "oldText": "41", "newText": "43"})
  doAssert stale["status"].getStr() == "stale_revision"
  doAssert "42" in readFile(fixture.repo / "note.txt")
  let current = invoke(WorkReadToolName, %*{"path": "note.txt"})
  let changed = invoke(WorkEditToolName, %*{"path": "note.txt", "expectedRevision": current["revision"],
    "oldText": "42", "newText": "43"})
  doAssert changed["status"].getStr() == "ok" and changed["applied"].getBool()
  doAssert "43" in readFile(fixture.repo / "note.txt")
  doAssert changed["artifactId"].getStr() in session.artifactIds

  let success = invoke(WorkCommandToolName, %*{"commandId": "separate"})
  doAssert success["status"].getStr() == "ok" and success["exitCode"].getInt() == 0
  doAssert success["stdout"].getStr().len + success["stderr"].getStr().len <= limits.maxInlineOutputBytes
  let artifact = success["artifactId"].getStr()
  doAssert artifact in session.artifactIds
  let full = parseJson(session.storage.getArtifactRaw(artifact))
  doAssert full["stdout"].getStr() == repeat("o", 2000)
  doAssert full["stderr"].getStr() == repeat("e", 2000)
  let artifactRead = waitFor agent.dispatchToolCall(ToolCall(id: "Q-read-artifact", name: ArtifactReadToolName,
    arguments: $(%*{"artifactId": artifact})), "consumer contract", "Q-work", decisionSource = "deterministic")
  doAssert artifactRead.state == asCompleted
  let failed = invoke(WorkCommandToolName, %*{"commandId": "error"})
  doAssert failed["status"].getStr() == "failed" and failed["exitCode"].getInt() == 9
  let capped = invoke(WorkCommandToolName, %*{"commandId": "limit"})
  doAssert capped["status"].getStr() == "output_limit" and capped["outputLimitExceeded"].getBool()
  doAssert not capped["timedOut"].getBool()
  let cappedRaw = parseJson(session.storage.getArtifactRaw(capped["artifactId"].getStr()))
  doAssert cappedRaw["stdout"].getStr().len + cappedRaw["stderr"].getStr().len <= limits.maxCommandOutputBytes
  let interrupted = invoke(WorkCommandToolName, %*{"commandId": "timeout"})
  doAssert interrupted["status"].getStr() == "timed_out" and not interrupted["outputLimitExceeded"].getBool()
  sleep(650)
  doAssert not fileExists(marker)
  let overrideArgs = waitFor agent.dispatchToolCall(ToolCall(id: "Q-override", name: WorkCommandToolName,
    arguments: $(%*{"commandId": "separate", "args": ["unsafe"]})), "consumer contract", "Q-work")
  doAssert overrideArgs.state == asDenied
  let wrongSession = newAgent(offline = true, config = AgentConfig(enableTracing: false))
  let foreign = waitFor wrongSession.dispatchToolCall(ToolCall(id: "Q-foreign-artifact", name: ArtifactReadToolName,
    arguments: $(%*{"artifactId": artifact})), "consumer contract", "Q-other")
  doAssert foreign.state == asDenied or "unknown" in foreign.rawOutput.toLowerAscii() or "forbidden" in foreign.rawOutput.toLowerAscii()
  # Persist a Tool SessionEntry via the procedural runtime, with a projected outer envelope.
  var recoveryArtifact = ""
  let captureProcedure = newProcedure("Q-artifact-recovery", "capture one approved result", @[
    newProcedureStep("capture", "capture", referencedTools = @[WorkCommandToolName],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("capture"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: WorkCommandToolName, arguments: %*{"commandId": "separate"}),
      verify = proc(v: TaskStateView, attempt: Option[StepAttemptRecord]): StepCheckOutcome =
        if attempt.isSome:
          let payload = parseJson(attempt.get().rawOutput)
          if payload["status"].getStr() == "ok":
            recoveryArtifact = payload["artifactId"].getStr()
            return passOutcome("approved capture")
        failCheckOutcome("capture missing"))])
  let captured = waitFor agent.runProcedure(captureProcedure)
  doAssert captured.status == tosCompleted
  doAssert recoveryArtifact.len > 0
  doAssert session.entries[^1].artifactId.len > 0
  storage.close()
  let reopenedStorage = newFileStorageBackend(fixture.root / "store", "Q-work-contracts", syncPolicy = sspFsync)
  defer: reopenedStorage.close()
  let recovered = recoverSession(reopenedStorage, "Q-work-contracts")
  let reopenedTools = newWorkTools(fixture.repo, recovered, modifiableFiles = @["note.txt"],
    readablePrefixes = @[], stateDir = fixture.state / "reopened")
  doAssert recoveryArtifact in recovered.artifactIds
  let recoveredAgent = newAgent(offline = true, session = recovered, tools = reopenedTools, config = config)
  let reopenedRead = waitFor recoveredAgent.dispatchToolCall(ToolCall(id: "Q-reopened-artifact", name: ArtifactReadToolName,
    arguments: $(%*{"artifactId": recoveryArtifact})), "consumer contract", "Q-reopened", decisionSource = "deterministic")
  doAssert reopenedRead.state == asCompleted
  let faultStorage = newFileStorageBackend(fixture.root / "fault-store", "Q-storage-fault", syncPolicy = sspFsync)
  defer: faultStorage.close()
  let faultSession = newSession(storage = faultStorage, sessionId = "Q-storage-fault")
  let faultAgent = newAgent(offline = true, session = faultSession,
    tools = newWorkTools(fixture.repo, faultSession, modifiableFiles = @["note.txt"],
      stateDir = fixture.state / "fault"), config = AgentConfig(enableTracing: false))
  let beforeFault = readFile(fixture.repo / "note.txt")
  let blockedPath = fixture.root / "not-a-directory"
  writeFile(blockedPath, "artifact storage unavailable")
  faultStorage.artifactsDir = blockedPath
  var propagated = false
  try:
    discard waitFor faultAgent.dispatchToolCall(ToolCall(id: "Q-fault-edit", name: WorkEditToolName,
      arguments: $(%*{"path": "note.txt", "expectedRevision": changed["revision"],
        "oldText": "43", "newText": "44"})), "consumer storage contract", "Q-fault")
  except StorageError:
    propagated = true
  doAssert propagated
  doAssert readFile(fixture.repo / "note.txt") == beforeFault
  echo "PASS working-tool contracts: bounds, stale revision, streams, artifact, failures, timeout"

main()
