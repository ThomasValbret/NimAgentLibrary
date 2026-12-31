## Deterministic classification of repair stop reasons (no network).
import std/[json, os, sequtils, strutils, tables, tempfiles, unittest]
import nimagent
import nimagent/tools/work_tools
import nimagent/utils/digest
import nimagent/workspace/fingerprint
import ../examples/repair_stop_report

suite "repair stop report":
  test "truncated only when output_truncated is attested":
    let reply = partialRun("", runId = "run_1", message = "Output truncated by provider")
    let tools = @[Message(role: Role.Tool, toolName: "workRead",
      content: """{"status":"ok","path":"project/catalog.py","revision":"abc"}""")]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "truncated"
    check summary.code == RunCodeOutputTruncated
    check summary.editApplied == false
    let formatted = formatRepairStop(summary)
    check formatted.find(RunCodeOutputTruncated) >= 0
    check formatted.find("NIMAGENT_API_MAX_TOKENS") < 0

  test "rsPartial without truncation code stays unattested":
    var reply = completedRun("", runId = "run_1b")
    reply.status = rsPartial
    reply.code = "other_partial"
    reply.message = "partial for another reason"
    let summary = summarizeRepairStop(reply, @[])
    check summary.stopKind == "partial_unattested"
    check formatRepairStop(summary).find("truncation not attested") >= 0

  test "verify green then edit without re-verify is not verified":
    let reply = completedRun("edited after verify", runId = "run_2")
    let tools = @[
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"ok","commandId":"verify","exitCode":0,"stdout":"{\"source_sha256\":\"rev-old\"}\n"}"""),
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"path":"a.py","previousRevision":"rev-old","revision":"rev-new"}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "unverified_after_edit"
    check summary.editApplied
    check summary.verifySeen
    check not summary.verifyAfterLastEdit
    check not summary.verifyPassed
    check not repairSucceeded(summary)

  test "edit then red verify is verify_failed":
    let reply = completedRun("still wrong", runId = "run_3")
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"revision":"rev-bad"}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"failed","commandId":"verify","exitCode":1,"stdout":"{\"source_sha256\":\"rev-bad\",\"behavior_passed\":false}\n"}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "verify_failed"
    check summary.verifyAfterLastEdit
    check not summary.verifyPassed
    check not repairSucceeded(summary)

  test "edit then green verify with matching revision is verified":
    let reply = completedRun("fixed", runId = "run_4")
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"path":"a.py","revision":"rev-ok","postSourceFingerprint":"fp-ok"}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"ok","commandId":"verify","exitCode":0,"postSourceFingerprint":"fp-ok","stdout":"{\"source_sha256\":\"rev-ok\",\"behavior_passed\":true}\n"}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "verified"
    check summary.lastEditRevision == "rev-ok"
    check summary.verifySourceSha == "rev-ok"
    check summary.verifyPassed
    check repairSucceeded(summary)

  test "green verify for older revision after later edit is not verified":
    let reply = completedRun("stale verify", runId = "run_5")
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"revision":"rev-1"}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"ok","commandId":"verify","exitCode":0,"stdout":"{\"source_sha256\":\"rev-1\"}\n"}"""),
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"revision":"rev-2"}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "unverified_after_edit"
    check summary.lastEditRevision == "rev-2"
    check not repairSucceeded(summary)

  test "edit rejected":
    let reply = completedRun("could not patch", runId = "run_6")
    let tools = @[Message(role: Role.Tool, toolName: "workEdit",
      content: """{"status":"stale","applied":false,"path":"a.py"}""")]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "edit_rejected"
    check summary.editRejected

  test "edit then green verify then rsFailed keeps proof but is not success":
    var reply = completedRun("provider died after verify", runId = "run_7")
    reply.status = rsFailed
    reply.code = RunCodeProviderError
    reply.message = "provider error after tools"
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"revision":"rev-ok"}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"ok","commandId":"verify","exitCode":0,"stdout":"{\"source_sha256\":\"rev-ok\"}\n"}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "verify_acquired_run_incomplete"
    check summary.verifyPassed
    check summary.verifyAfterLastEdit
    check not repairSucceeded(summary)
    check formatRepairStop(summary).find("proof kept") >= 0

  test "edit then other green command without verify is not verified":
    let reply = completedRun("ran lint only", runId = "run_8")
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"revision":"rev-ok"}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"ok","commandId":"lint","exitCode":0}""")
    ]
    let summary = summarizeRepairStop(reply, tools, verifyCommandId = "verify")
    check summary.stopKind == "unverified_after_edit"
    check not summary.verifySeen
    check summary.otherCommandAfterEdit
    check not summary.verifyAfterLastEdit
    check not repairSucceeded(summary)

  test "mismatched post fingerprints reject verify coverage":
    let reply = completedRun("fp mismatch", runId = "run_9")
    let tools = @[
      Message(role: Role.Tool, toolName: "workEdit",
        content: """{"status":"ok","applied":true,"revision":"rev-ok","postSourceFingerprint":"fp-a"}"""),
      Message(role: Role.Tool, toolName: "workCommand",
        content: """{"status":"ok","commandId":"verify","exitCode":0,"postSourceFingerprint":"fp-b","stdout":"{\"source_sha256\":\"rev-ok\"}\n"}""")
    ]
    let summary = summarizeRepairStop(reply, tools)
    check summary.stopKind == "verify_failed"
    check not summary.verifyPassed
    check not repairSucceeded(summary)

type RepairReplay = ref object of LLMProvider
  replies: seq[Message]
  consumed: int

method generate(p: RepairReplay, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  doAssert p.consumed < p.replies.len, "Unexpected decision after the replay boundary"
  result = p.replies[p.consumed]
  inc p.consumed

const replayFile = "module.txt"

proc seedReplay(root, body: string): string =
  result = root / "repo"
  createDir(result)
  writeFile(result / replayFile, body)
  for args in [@["init", "-q"], @["add", "--", replayFile],
               @["-c", "core.hooksPath=" & (root / "no-hooks"),
                 "-c", "user.name=Replay fixture", "-c", "user.email=fixture@example.invalid",
                 "-c", "commit.gpgsign=false", "commit", "-qm", "seed"]]:
    let gitResult = runGit(result, args, localOnly = true)
    doAssert not gitResult.launchFailed and not gitResult.timedOut and gitResult.exitCode == 0,
      gitResult.output

proc decision(id, name: string, args: JsonNode): Message =
  assistantMsg("", @[ToolCall(id: id, name: name, arguments: $args)])

proc replayRead(id: string): Message =
  decision(id, WorkReadToolName, %*{"path": replayFile})

proc replayEdit(id, body, oldText, newText: string): Message =
  decision(id, WorkEditToolName, %*{"path": replayFile, "expectedRevision": sha256Hex(body),
    "oldText": oldText, "newText": newText})

proc replayConfig(steps: int): AgentConfig =
  result = buildConfig(interfaceEnabled = false, workspaceTools = false)
  result.enableTracing = false
  result.maxSteps = steps

proc toolReplies(a: Agent, run: RunResult): seq[SessionEntry] =
  a.session.entries.filterIt(it.runId == run.runId and it.message.role == Role.Tool)

proc checkReplayTerminal(a: Agent, run: RunResult, outcome, code: string) =
  let terminal = a.journal.events.filterIt(it.runId == run.runId and
    it.kind in {jekRunCompleted, jekRunFailed})
  require terminal.len == 1
  check terminal[0].attributes["outcome"].getStr == outcome
  check terminal[0].attributes["code"].getStr == code
  check a.journal.indeterminateActions.len == 0

suite "Repair stop offline replays with real workspace tools":
  test "552: verification survives budget suspension and a final answer completes the control":
    const
      expected = "answer = 42\n"
      broken = "answer = 41\n"
    for finish in [false, true]:
      let root = createTempDir("nimagent-verified-replay-", "")
      defer: removeDir(root)
      let repo = seedReplay(root, expected)
      writeFile(repo / replayFile, broken)
      let verifyArgs = @["diff", "--quiet", "--no-ext-diff", "--no-textconv", "HEAD", "--", replayFile]
      let baseline = runGit(repo, verifyArgs, localOnly = true)
      require not baseline.launchFailed and not baseline.timedOut and baseline.exitCode == 1

      let provider = RepairReplay(options: defaultGenerationOptions(), replies: @[
        replayRead("read"),
        replayEdit("edit", broken, "41", "42"),
        decision("verify", WorkCommandToolName, %*{"commandId": "verify"}),
        (if finish: assistantMsg("Repair verified.") else: replayRead("extra-read"))])
      let storage = newMemoryStorageBackend()
      storage.toolCallBudget = newProviderSendRegistry(3)
      let a = newAgent(provider = provider, storage = storage, config = replayConfig(8))
      a.bindWorkTools(repo, @[replayFile], strategy = esExact, readablePrefixes = @[],
        commands = @[approvedCommand("verify", "git", verifyArgs)], stateDir = root / "state")
      let run = a.runSync("Repair the file and verify the result.")
      check provider.consumed == provider.replies.len
      check storage.toolCallBudget.reservedCount() == 3
      check readFile(repo / replayFile) == expected

      let replies = a.toolReplies(run)
      require replies.mapIt(it.message.toolCallId) == @["read", "edit", "verify"]
      let edit = parseJson(replies[1].message.content)
      let verify = parseJson(replies[2].message.content)
      check edit["applied"].getBool
      check edit["revision"].getStr == sha256Hex(expected)
      check verify["status"].getStr == "ok" and verify["exitCode"].getInt == 0
      check verify["worktreeExclusiveVerified"].getBool
      check edit["postSourceFingerprint"].getStr.len > 0
      check verify["postSourceFingerprint"] == edit["postSourceFingerprint"]
      let proof = parseJson(storage.getArtifactRaw(verify["artifactId"].getStr))
      check proof["exitCode"].getInt == 0
      check proof["postSourceFingerprint"] == verify["postSourceFingerprint"]

      let summary = summarizeRepairStop(run, replies.mapIt(it.message))
      check summary.verifyAfterLastEdit and summary.verifyPassed
      check repairSucceeded(summary) == finish
      if finish:
        check run.status == rsCompleted
        check summary.stopKind == "verified"
        a.checkReplayTerminal(run, "completed", "")
      else:
        check run.status == rsSuspended
        check run.code == "tool_call_budget_exhausted"
        check summary.stopKind == "verify_acquired_run_incomplete"
        a.checkReplayTerminal(run, "suspended", "tool_call_budget_exhausted")

  test "553: repeated ambiguous Exact edits settle without effects and a unique target can progress":
    const
      original = "first\nreturn value\nsecond\nreturn value\n"
      expected = "first\nreturn value\nsecond\nreturn fixed\n"
      attempts = 3
    for clarify in [false, true]:
      let root = createTempDir("nimagent-exact-replay-", "")
      defer: removeDir(root)
      let repo = seedReplay(root, original)
      let provider = RepairReplay(options: defaultGenerationOptions())
      for i in 1..attempts:
        provider.replies.add replayRead("read-" & $i)
        provider.replies.add replayEdit("edit-" & $i, original, "return value", "return fixed")
      if clarify:
        provider.replies.add replayEdit("unique", original, "second\nreturn value",
          "second\nreturn fixed")
        provider.replies.add assistantMsg("Edited the second occurrence.")
      var cfg = replayConfig(provider.replies.len)
      cfg.effortComponents = {ecBudgetHints, ecReadHints}
      let a = newAgent(provider = provider, config = cfg)
      a.bindWorkTools(repo, @[replayFile], strategy = esExact, readablePrefixes = @[],
        stateDir = root / "state")
      let run = a.runSync("Change the return value in the second block.")
      check provider.consumed == provider.replies.len
      let replies = a.toolReplies(run)
      require replies.len == attempts * 2 + ord(clarify)
      for i in 0..<attempts:
        let read = parseJson(replies[2 * i].message.content)
        let editEntry = replies[2 * i + 1]
        let edit = parseJson(editEntry.message.content)
        check replies[2 * i].message.toolName == WorkReadToolName
        check read["content"].getStr == original
        check read["revision"].getStr == sha256Hex(original)
        check editEntry.message.toolCallId == "edit-" & $(i + 1)
        check edit["status"].getStr == "invalid_edit"
        check edit["code"].getStr == "ambiguous_edit"
        let rec = a.journal.actions[editEntry.actionId]
        check rec.effectSkipped and rec.effectConfirmed
        check rec.effectOutcome == "epsAbsent"
      if clarify:
        check run.status == rsCompleted
        check parseJson(replies[^1].message.content)["applied"].getBool
        check readFile(repo / replayFile) == expected
        a.checkReplayTerminal(run, "completed", "")
      else:
        check run.status == rsSuspended
        check run.code == RunCodeMaxSteps
        check readFile(repo / replayFile) == original
        let summary = summarizeRepairStop(run, replies.mapIt(it.message))
        check summary.stopKind == "edit_rejected"
        check not summary.editApplied and not summary.verifySeen
        a.checkReplayTerminal(run, "suspended", RunCodeMaxSteps)
