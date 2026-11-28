## Crash-Safety Suite for the Single Decision-Format Reformulation of Code Zero
## ============================================================================
## Real OS child processes on a durable session. The fake provider returns an invalid
## decision on call #1 and, on call #2 (the single reformulation), enters the provider
## and calls `_exit(42)` BEFORE answering. A second, independent process then resumes
## the session (durable storage or compatible checkpoint) with a counting provider.
##
## Required after the fix:
##   - exactly 2 inference attempts in total, 1 reformulation reserved, 0 provider
##     invocations at resume, explicit suspension, proofs kept, no tool effect;
##   - a reservation without a recorded response consumes the right to reformulate;
##   - a merely *planned* reformulation (no reservation established) stays subject to
##     ordinary budgets and is sent once on resume;
##   - a legacy ambiguous state (no reservation fields) is handled conservatively.
##
## Everything runs offline (no network, no API key, no model).

import std/[asyncdispatch, json, options, os, osproc, strutils]
import nimagent
import ../examples/codezero/application
import nimagent/core/task_runtime

when defined(posix):
  proc cExit(status: cint) {.importc: "_exit", header: "<unistd.h>", noreturn.}

const
  SanitizedObservedCase1Prose =
    "The error message indicates that the execution of an external program failed due to an assertion defect in the Nim code. " &
    "Specifically, the assertion `allowBurstRequest(10, 10) == (true, 0)` failed, which means that the function `allowBurstRequest` " &
    "did not return the expected result.\n\n" &
    "In this case, the function is being called with `tokensAvailable = 10` and `cost = 10`, which should result in `(true, 0)`. " &
    "However, the assertion is failing, which means that the function is returning `(false, 10)` instead.\n\n" &
    "Once you have identified the problem, you can fix it and re-run the test to see if the issue has been resolved."
  ProseMarkerSentence = "The error message indicates that the execution of an external program failed"
  LegacyDroppedKeys = [
    "decision_format_retry_state",
    "decision_format_retry_reservation",
    "decision_format_retry_response_received",
    "decision_format_retry_decision_key"
  ]

proc validCase1ProposalJson(): string =
  $(%*{
    "name": "recordPatchProposal",
    "arguments": {
      "declaredFiles": ["src/rate_limiter.nim"],
      "rationale": "Allow exact-cost burst requests by changing > to >= in allowBurstRequest.",
      "edits": [
        {
          "filePath": "src/rate_limiter.nim",
          "oldText": "  if tokensAvailable > cost:\n    return (true, tokensAvailable - cost)",
          "newText": "  if tokensAvailable >= cost:\n    return (true, tokensAvailable - cost)"
        }
      ]
    }
  })

proc appendLine(path, line: string) =
  let f = open(path, fmAppend)
  defer: f.close()
  f.write(line & "\n")
  f.flushFile()

proc countLines(path: string): int =
  if not fileExists(path): return 0
  for l in readFile(path).splitLines():
    if l.strip().len > 0: inc result

proc crashExit(code: int) {.noreturn.} =
  when defined(posix):
    cExit(cint(code))
  else:
    quit(code)

# ── Providers ───────────────────────────────────────────────────────────────────

type
  CrashingRetryProvider = ref object of LLMProvider
    dir: string
    mode: string
    calls: int
    agent: Agent
    cfg: CodeZeroTaskConfig

method getMaxContextTokens*(p: CrashingRetryProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: CrashingRetryProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.calls
  appendLine(p.dir / "proc1_calls.log", "call " & $p.calls)
  if p.calls == 1:
    return assistantMsg(
      SanitizedObservedCase1Prose, @[],
      TokenUsage(promptTokens: 600, completionTokens: 140, totalTokens: 740)
    )
  if p.mode == "during" or p.mode == "checkpoint":
    # Entered the provider for the single reformulation: crash BEFORE answering.
    writeFile(p.dir / "entered_retry.marker", "entered")
    if p.mode == "checkpoint" and p.agent != nil:
      let procDef = buildCodeZeroProcedure(p.agent, p.cfg)
      let st = recoverTaskState(p.agent, procDef, baseDir = p.cfg.mandate.runDir)
      if st.isSome:
        exportTaskCheckpoint(p.agent, st.get(), p.dir / "pre_crash_checkpoint.json")
    crashExit(42)
  # Modes "afterReserve" / "planned" crash from the journal listener; reaching here
  # means the runtime did NOT stop at the expected boundary.
  return assistantMsg(
    validCase1ProposalJson(), @[],
    TokenUsage(promptTokens: 650, completionTokens: 95, totalTokens: 745)
  )

type
  ResumeCountingProvider = ref object of LLMProvider
    dir: string
    calls: int
    invalidReply: bool ## reproduces a duplicate: any call at resume answers with an invalid decision

method getMaxContextTokens*(p: ResumeCountingProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: ResumeCountingProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.calls
  appendLine(p.dir / "resume_calls.log", "call " & $p.calls)
  if p.invalidReply:
    return assistantMsg(
      SanitizedObservedCase1Prose, @[],
      TokenUsage(promptTokens: 610, completionTokens: 120, totalTokens: 730)
    )
  return assistantMsg(
    validCase1ProposalJson(), @[],
    TokenUsage(promptTokens: 650, completionTokens: 95, totalTokens: 745)
  )

# ── Child entry points ──────────────────────────────────────────────────────────

proc loadCfg(dir: string): CodeZeroTaskConfig =
  taskConfigFromJson(parseFile(dir / "cfg.json"))

proc runCrashChild(mode, dir: string) =
  let cfg = loadCfg(dir)
  let prov = CrashingRetryProvider(
    options: defaultGenerationOptions(), dir: dir, mode: mode, calls: 0, cfg: cfg
  )
  let agent = newCodeZeroAgent(cfg, provider = prov)
  prov.agent = agent
  if mode == "afterReserve" or mode == "planned" or mode == "plannedcp" or mode == "afterReceipt" or
     mode == "afterResolved":
    let wanted =
      if mode == "afterReserve": "decision_format_retry_reserved"
      elif mode == "afterReceipt": "decision_format_retry_response_received"
      elif mode == "afterResolved": "decision_format_retry_resolved"
      else: "decision_format_retry_planned"
    agent.journal.addListener(proc(ev: JournalEvent) =
      if ev.attributes != nil and ev.attributes.kind == JObject and
         ev.attributes{"event"}.getStr("") == wanted:
        writeFile(dir / (wanted & ".marker"), "seen")
        if mode == "plannedcp":
          let procDef = buildCodeZeroProcedure(agent, cfg)
          let st = recoverTaskState(agent, procDef, baseDir = cfg.mandate.runDir)
          if st.isSome:
            exportTaskCheckpoint(agent, st.get(), dir / "planned_checkpoint.json")
        crashExit(42)
    )
  discard waitFor runCodeZero(agent, cfg)

proc runResumeChild(dir, checkpointPath: string, relaunch: bool, invalidReply: bool) =
  let cfg = loadCfg(dir)
  let prov = ResumeCountingProvider(
    options: defaultGenerationOptions(), dir: dir, calls: 0, invalidReply: invalidReply)
  let agent = newCodeZeroAgent(cfg, provider = prov)
  let outcome = waitFor resumeCodeZero(
    agent, cfg, checkpointPath = checkpointPath, relaunchUnresolvedFormatRetry = relaunch)
  let st = outcome.taskResult.state
  let view = st.toView()
  let suspCode = if st.suspension.isSome: st.suspension.get().code else: ""
  let suspData = if st.suspension.isSome: st.suspension.get().data else: nil
  echo "SUMMARY:" & $(%*{
    "status": $outcome.taskResult.status,
    "businessStatus": $outcome.taskResult.businessStatus,
    "suspensionCode": suspCode,
    "suspensionHasReservation":
      suspData != nil and suspData.kind == JObject and
      suspData.hasKey("decision_format_retry_reservation"),
    "providerCalls": prov.calls,
    "inferenceAttempts": st.budget.inferenceAttempts,
    "inferencesUsed": st.budget.inferencesUsed,
    "retriesTotal": view.getObservationInt("decision_format_retries_total", 0),
    "uninterpretable": view.getObservationInt("uninterpretable_responses_count", 0),
    "proposals": view.getObservationInt("patch_proposals_count", 0),
    "patchApplied": view.getObservationBool("patch_applied", false),
    "initialFingerprintLen": view.getObservationStr("initial_source_fingerprint", "").len,
    "verifiedSteps": st.verifiedSteps.len
  })
  closeCodeZeroAgent(agent)

when isMainModule:
  var childHandled = false
  var resumeDir = ""
  var resumeCp = ""
  var resumeRelaunch = false
  var resumeInvalid = false
  for arg in commandLineParams():
    if arg.startsWith("--child-crash="):
      let spec = arg["--child-crash=".len .. ^1]
      let sep = spec.find(':')
      runCrashChild(spec[0 ..< sep], spec[sep + 1 .. ^1])
      childHandled = true
    elif arg.startsWith("--child-resume="):
      resumeDir = arg["--child-resume=".len .. ^1]
    elif arg.startsWith("--cp="):
      resumeCp = arg["--cp=".len .. ^1]
    elif arg == "--relaunch":
      resumeRelaunch = true
    elif arg == "--resume-invalid":
      resumeInvalid = true
  if resumeDir.len > 0:
    runResumeChild(resumeDir, resumeCp, resumeRelaunch, resumeInvalid)
    childHandled = true
  if childHandled:
    quit(0)

# ── Parent harness ──────────────────────────────────────────────────────────────

var passedCount = 0
var failedCount = 0

proc check(cond: bool, label: string) =
  if cond:
    echo "  [OK] ", label
    inc passedCount
  else:
    echo "  [FAIL] ", label
    inc failedCount

proc makeTempDir(tag: string): string =
  result = getTempDir() / ("cz_fmtcrash_" & tag & "_" & $getCurrentProcessId() & "_" & $nowUnixMs())
  createDir(result)

type CaseHandle = object
  dir: string
  setup: CodeZeroCampaignCaseSetup

proc newCase(tag: string): CaseHandle =
  let dir = makeTempDir(tag)
  let setup = createCodeZeroCampaignCase(
    rootDir = dir,
    kind = czcDirectDiagnostic,
    promptMode = czpmUnifiedContextV1,
    enableInvestigationLoop = true,
    enableRevisionLoop = true,
    maxPatchAttempts = 2,
    sessionId = "cz_fmtcrash_" & tag
  )
  writeFile(dir / "cfg.json", pretty(setup.taskConfig.toJson()))
  CaseHandle(dir: dir, setup: setup)

proc runChild(args: string): tuple[output: string, exitCode: int] =
  execCmdEx(quoteShell(getAppFilename()) & " " & args)

proc readJournal(h: CaseHandle): seq[JsonNode] =
  let path = h.setup.runDir / "logs" / "journal.jsonl"
  if not fileExists(path): return @[]
  for l in readFile(path).splitLines():
    if l.strip().len > 0:
      try: result.add(parseJson(l))
      except CatchableError: discard

proc countRetryEvents(evs: seq[JsonNode], name: string): int =
  for e in evs:
    let a = e{"attributes"}
    if a != nil and a.kind == JObject and a{"event"}.getStr("") == name:
      inc result

proc countKind(evs: seq[JsonNode], kindSubstr: string): int =
  for e in evs:
    if kindSubstr in e{"kind"}.getStr(""):
      inc result

proc parseSummary(output: string): JsonNode =
  for l in output.splitLines():
    if l.startsWith("SUMMARY:"):
      return parseJson(l["SUMMARY:".len .. ^1])
  newJObject()

proc worktreeUntouched(h: CaseHandle): bool =
  readFile(h.setup.worktreePath / "src" / "rate_limiter.nim") == Case1BuggyRateLimiter

echo "\n[Suite] Code Zero — crash during the single decision-format reformulation"

# ── T1: crash inside the provider during the reformulation (durable session) ──
block t1CrashDuringReformulation:
  let h = newCase("t1")
  defer: removeDir(h.dir)

  let crash = runChild("--child-crash=during:" & quoteShell(h.dir))
  check(crash.exitCode == 42, "T1: child exits with code 42 inside the reformulation call (got " & $crash.exitCode & ")")
  check(fileExists(h.dir / "entered_retry.marker"), "T1: provider was entered for the reformulation before the crash")
  check(countLines(h.dir / "proc1_calls.log") == 2, "T1: process 1 reached exactly 2 provider invocations")

  let res = runChild("--child-resume=" & quoteShell(h.dir))
  check(res.exitCode == 0, "T1: resume process exits cleanly (got " & $res.exitCode & ")")
  let s = parseSummary(res.output)
  check(s{"providerCalls"}.getInt(-1) == 0, "T1: ZERO provider invocations at resume (got " & $s{"providerCalls"}.getInt(-1) & ")")
  check(countLines(h.dir / "resume_calls.log") == 0, "T1: resume provider log stays empty")
  check(s{"inferenceAttempts"}.getInt(-1) == 2, "T1: exactly 2 inference attempts in total (got " & $s{"inferenceAttempts"}.getInt(-1) & ")")
  check(s{"retriesTotal"}.getInt(-1) == 1, "T1: exactly 1 reformulation reserved (decision_format_retries_total)")
  check(s{"status"}.getStr("") == "tosSuspended" and
        s{"suspensionCode"}.getStr("") == "format_retry_reservation_unresolved",
    "T1: explicit suspension format_retry_reservation_unresolved (got " & s{"suspensionCode"}.getStr("") & ")")
  check(s{"suspensionHasReservation"}.getBool(false), "T1: suspension data keeps the durable reservation")
  check(s{"uninterpretable"}.getInt(-1) == 1, "T1: uninterpretable_responses_count kept at 1")
  check(s{"initialFingerprintLen"}.getInt(0) == 64 and s{"verifiedSteps"}.getInt(0) >= 1,
    "T1: proofs (baseline fingerprint, verified steps) are preserved")
  check(s{"proposals"}.getInt(-1) == 0 and not s{"patchApplied"}.getBool(true) and worktreeUntouched(h),
    "T1: no tool effect linked to this decision (no proposal, no patch, worktree intact)")

  let evs = readJournal(h)
  check(countRetryEvents(evs, "decision_format_retry_reserved") == 1,
    "T1: journal records exactly 1 reservation event")
  check(countRetryEvents(evs, "decision_format_retry_response_received") == 0,
    "T1: journal records NO response received for the crashed reformulation")
  check(countKind(evs, "InferenceStarted") == 2, "T1: journal shows exactly 2 inference starts across both processes")
  check(not readFile(h.setup.runDir / "logs" / "journal.jsonl").contains(ProseMarkerSentence),
    "T1: raw invalid response is never copied into the journal")
  var reservedAction = ""
  var unresolvedAction = ""
  for e in evs:
    let a = e{"attributes"}
    if a != nil and a.kind == JObject:
      if a{"event"}.getStr("") == "decision_format_retry_reserved":
        reservedAction = e{"actionId"}.getStr("")
      elif a{"event"}.getStr("") == "decision_format_retry_unresolved":
        unresolvedAction = a{"reservedActionId"}.getStr("")
  check(reservedAction.len > 0 and reservedAction == unresolvedAction,
    "T1: unresolved-suspension event correlates to the reserved action id")

# ── T1b: resume from a compatible checkpoint exported before the crash ──
block t1bCheckpointResume:
  let h = newCase("t1b")
  defer: removeDir(h.dir)
  let crash = runChild("--child-crash=checkpoint:" & quoteShell(h.dir))
  check(crash.exitCode == 42, "T1b: child exits with code 42")
  let cp = h.dir / "pre_crash_checkpoint.json"
  check(fileExists(cp), "T1b: checkpoint exported from durable state before the crash")
  let res = runChild("--child-resume=" & quoteShell(h.dir) & " --cp=" & quoteShell(cp))
  let s = parseSummary(res.output)
  check(res.exitCode == 0 and s{"providerCalls"}.getInt(-1) == 0,
    "T1b: ZERO provider invocations when resuming from the checkpoint")
  check(s{"inferenceAttempts"}.getInt(-1) == 2 and s{"retriesTotal"}.getInt(-1) == 1,
    "T1b: counters stay at 2 attempts / 1 reformulation")
  check(s{"suspensionCode"}.getStr("") == "format_retry_reservation_unresolved",
    "T1b: explicit suspension from the checkpoint (got " & s{"suspensionCode"}.getStr("") & ")")
  check(worktreeUntouched(h), "T1b: worktree intact")

# ── T1c: crash between reservation and send ──
block t1cCrashAfterReservationBeforeSend:
  let h = newCase("t1c")
  defer: removeDir(h.dir)
  let crash = runChild("--child-crash=afterReserve:" & quoteShell(h.dir))
  check(crash.exitCode == 42, "T1c: child stops right after the durable reservation (got " & $crash.exitCode & ")")
  check(countLines(h.dir / "proc1_calls.log") == 1, "T1c: the reformulation was never sent")
  let res = runChild("--child-resume=" & quoteShell(h.dir))
  let s = parseSummary(res.output)
  check(s{"providerCalls"}.getInt(-1) == 0, "T1c: ZERO provider invocations at resume (cannot establish whether it was sent)")
  check(s{"suspensionCode"}.getStr("") == "format_retry_reservation_unresolved",
    "T1c: same explicit suspension (got " & s{"suspensionCode"}.getStr("") & ")")
  check(s{"inferenceAttempts"}.getInt(-1) == 2 and s{"retriesTotal"}.getInt(-1) == 1,
    "T1c: counters coherent with the reservation (2 attempts / 1 reformulation)")

# ── T1d: crash after planning, before any reservation ──
block t1dPlannedOnlyIsStillSendable:
  let h = newCase("t1d")
  defer: removeDir(h.dir)
  let crash = runChild("--child-crash=planned:" & quoteShell(h.dir))
  check(crash.exitCode == 42, "T1d: child stops right after the planning persistence (got " & $crash.exitCode & ")")
  let res = runChild("--child-resume=" & quoteShell(h.dir))
  let s = parseSummary(res.output)
  check(s{"providerCalls"}.getInt(-1) == 1,
    "T1d: a merely planned reformulation (no reservation) is sent once on resume (got " & $s{"providerCalls"}.getInt(-1) & ")")
  check(s{"inferenceAttempts"}.getInt(-1) == 2 and s{"retriesTotal"}.getInt(-1) == 1,
    "T1d: exactly 2 attempts and 1 reformulation in total")
  check(s{"status"}.getStr("") == "tosCompleted" and s{"businessStatus"}.getStr("") == "bcsPassed",
    "T1d: resumed run completes after the single reformulation")
  check(countRetryEvents(readJournal(h), "decision_format_retry_reserved") == 1,
    "T1d: exactly 1 reservation event is journaled on resume")

# ── T1e: legacy ambiguous state (ccd2a63 shape: no reservation fields) ──
block t1eLegacyAmbiguousState:
  let h = newCase("t1e")
  defer: removeDir(h.dir)
  let crash = runChild("--child-crash=checkpoint:" & quoteShell(h.dir))
  check(crash.exitCode == 42, "T1e: child exits with code 42")
  let cp = h.dir / "pre_crash_checkpoint.json"
  var cpJson = parseFile(cp)
  proc stripLegacy(n: JsonNode) =
    if n.kind == JObject:
      for k in LegacyDroppedKeys:
        if n.hasKey(k): n.delete(k)
      for _, v in n.pairs: stripLegacy(v)
    elif n.kind == JArray:
      for v in n.items: stripLegacy(v)
  stripLegacy(cpJson)
  writeFile(cp, pretty(cpJson))
  let res = runChild("--child-resume=" & quoteShell(h.dir) & " --cp=" & quoteShell(cp))
  let s = parseSummary(res.output)
  check(s{"providerCalls"}.getInt(-1) == 0,
    "T1e: legacy ambiguous state is treated conservatively: ZERO provider invocations")
  check(s{"suspensionCode"}.getStr("") == "format_retry_reservation_unresolved",
    "T1e: explicit suspension for the legacy ambiguous state (got " & s{"suspensionCode"}.getStr("") & ")")

# ── T1f: ordinary resume ALWAYS suspends; relaunch is a distinct explicit action ──
block t1fRelaunchIsDistinctFromResume:
  let h = newCase("t1f")
  defer: removeDir(h.dir)
  let crash = runChild("--child-crash=during:" & quoteShell(h.dir))
  check(crash.exitCode == 42, "T1f: child exits with code 42")
  for round in 1 .. 2:
    let r = parseSummary(runChild("--child-resume=" & quoteShell(h.dir)).output)
    check(r{"suspensionCode"}.getStr("") == "format_retry_reservation_unresolved" and
          r{"providerCalls"}.getInt(-1) == 0 and r{"inferenceAttempts"}.getInt(-1) == 2,
      "T1f: ordinary resume #" & $round & " suspends again, 0 call, 2 attempts (never relaunches by itself)")
  let rel = parseSummary(runChild("--child-resume=" & quoteShell(h.dir) & " --relaunch").output)
  check(rel{"providerCalls"}.getInt(-1) == 1,
    "T1f: the explicit relaunch makes exactly 1 ordinary call under ordinary budgets (got " & $rel{"providerCalls"}.getInt(-1) & ")")
  check(rel{"retriesTotal"}.getInt(-1) == 1,
    "T1f: no further reformulation is granted for this decision (retries_total stays 1)")
  check(rel{"inferenceAttempts"}.getInt(-1) == 3,
    "T1f: global attempts count the relaunched call (3), never hidden")
  check(countRetryEvents(readJournal(h), "decision_format_retry_relaunch_acknowledged") == 1,
    "T1f: journal records the explicit relaunch acknowledgement")

# ── T1i: same distinction for the unrecoverable received response ──
block t1iRelaunchAfterUnrecoverableReceipt:
  let h = newCase("t1i")
  defer: removeDir(h.dir)
  let crash = runChild("--child-crash=afterReceipt:" & quoteShell(h.dir))
  check(crash.exitCode == 42, "T1i: child stops after the receipt is recorded")
  for round in 1 .. 2:
    let r = parseSummary(runChild("--child-resume=" & quoteShell(h.dir)).output)
    check(r{"suspensionCode"}.getStr("") == "format_retry_response_unrecoverable" and
          r{"providerCalls"}.getInt(-1) == 0,
      "T1i: ordinary resume #" & $round & " suspends again with 0 call")
  let rel = parseSummary(runChild("--child-resume=" & quoteShell(h.dir) & " --relaunch").output)
  check(rel{"providerCalls"}.getInt(-1) == 1 and rel{"inferenceAttempts"}.getInt(-1) == 3 and
        rel{"retriesTotal"}.getInt(-1) == 1,
    "T1i: the explicit relaunch makes 1 ordinary call (3 attempts, still 1 reformulation)")

# ── T1g: a merely planned reformulation stays subject to ORDINARY budgets (no reservation) ──
block t1gPlannedStaysSubjectToBudget:
  let h = newCase("t1g")
  defer: removeDir(h.dir)
  let crash = runChild("--child-crash=plannedcp:" & quoteShell(h.dir))
  check(crash.exitCode == 42, "T1g: child stops right after the planning persistence")
  let cp = h.dir / "planned_checkpoint.json"
  check(fileExists(cp), "T1g: checkpoint exported from the planned state")
  var cpJson = parseFile(cp)
  var patched = false
  proc capInferences(n: JsonNode) =
    if n.kind == JObject:
      if n.hasKey("maxInferences") and n.hasKey("inferenceAttempts"):
        n["maxInferences"] = %1
        patched = true
      for _, v in n.pairs: capInferences(v)
    elif n.kind == JArray:
      for v in n.items: capInferences(v)
  capInferences(cpJson)
  writeFile(cp, pretty(cpJson))
  check(patched, "T1g: inference ceiling lowered to 1 in the checkpoint budget")
  let res = runChild("--child-resume=" & quoteShell(h.dir) & " --cp=" & quoteShell(cp))
  let s = parseSummary(res.output)
  check(s{"providerCalls"}.getInt(-1) == 0,
    "T1g: ordinary inference budget blocks the planned reformulation: ZERO provider invocations")
  check(s{"inferenceAttempts"}.getInt(-1) == 1,
    "T1g: no reservation consumed an attempt (still 1)")
  check(countRetryEvents(readJournal(h), "decision_format_retry_reserved") == 0,
    "T1g: no reservation event journaled")
  check(s{"suspensionCode"}.getStr("") != "format_retry_reservation_unresolved",
    "T1g: budget refusal stays distinct from the unresolved-reservation suspension")

# ── T1h: crash right after the reformulation's response receipt is recorded, before it is decoded ──
block t1hCrashAfterReceiptBeforeDecode:
  let h = newCase("t1h")
  defer: removeDir(h.dir)
  let crash = runChild("--child-crash=afterReceipt:" & quoteShell(h.dir))
  check(crash.exitCode == 42, "T1h: child stops after the receipt of the reformulation response is recorded (got " & $crash.exitCode & ")")
  check(countLines(h.dir / "proc1_calls.log") == 2,
    "T1h: process 1 reached exactly 2 provider invocations (the reformulation answered)")
  let res = runChild("--child-resume=" & quoteShell(h.dir))
  check(res.exitCode == 0, "T1h: resume process exits cleanly (got " & $res.exitCode & ")")
  let s = parseSummary(res.output)
  check(s{"providerCalls"}.getInt(-1) == 0,
    "T1h: ZERO provider invocations at resume: the received response cannot be recovered, the prompt is NOT re-sent (got " & $s{"providerCalls"}.getInt(-1) & ")")
  check(s{"inferenceAttempts"}.getInt(-1) == 2 and s{"retriesTotal"}.getInt(-1) == 1,
    "T1h: exactly 2 attempts and 1 reformulation accounted (got " & $s{"inferenceAttempts"}.getInt(-1) & " attempts)")
  check(s{"status"}.getStr("") == "tosSuspended" and
        s{"suspensionCode"}.getStr("") == "format_retry_response_unrecoverable",
    "T1h: explicit suspension format_retry_response_unrecoverable (got " & s{"suspensionCode"}.getStr("") & ")")
  check(s{"proposals"}.getInt(-1) == 0 and not s{"patchApplied"}.getBool(true) and worktreeUntouched(h),
    "T1h: no tool effect linked to this decision")
  check(s{"initialFingerprintLen"}.getInt(0) == 64 and s{"verifiedSteps"}.getInt(0) >= 1,
    "T1h: proofs are preserved")
  let evs = readJournal(h)
  check(countKind(evs, "InferenceStarted") == 2, "T1h: journal shows exactly 2 inference starts across both processes")
  check(countRetryEvents(evs, "decision_format_retry_reserved") == 1,
    "T1h: journal shows exactly 1 reservation")

# ── T1j: crash on decision_format_retry_resolved (valid reformulation decoded), before the tool runs ──
block t1jCrashAfterResolvedBeforeTool:
  let h = newCase("t1j")
  defer: removeDir(h.dir)
  let crash = runChild("--child-crash=afterResolved:" & quoteShell(h.dir))
  check(crash.exitCode == 42, "T1j: child stops on decision_format_retry_resolved (got " & $crash.exitCode & ")")
  check(fileExists(h.dir / "decision_format_retry_resolved.marker"),
    "T1j: the resolved event was reached (valid reformulation decoded)")
  check(countLines(h.dir / "proc1_calls.log") == 2, "T1j: process 1 reached exactly 2 provider invocations")
  # The resume provider answers INVALID if it is ever called: this reproduces the duplicate.
  for round in 1 .. 2:
    let res = runChild("--child-resume=" & quoteShell(h.dir) & " --resume-invalid")
    check(res.exitCode == 0, "T1j: ordinary resume #" & $round & " exits cleanly (got " & $res.exitCode & ")")
    let s = parseSummary(res.output)
    check(s{"providerCalls"}.getInt(-1) == 0,
      "T1j: ordinary resume #" & $round & ": ZERO provider invocations (got " & $s{"providerCalls"}.getInt(-1) & ")")
    check(s{"status"}.getStr("") == "tosSuspended" and
          s{"suspensionCode"}.getStr("") == "format_retry_response_unrecoverable",
      "T1j: ordinary resume #" & $round & ": suspends with format_retry_response_unrecoverable (got " & s{"suspensionCode"}.getStr("") & ")")
    check(s{"inferenceAttempts"}.getInt(-1) == 2,
      "T1j: ordinary resume #" & $round & ": 2 global attempts (got " & $s{"inferenceAttempts"}.getInt(-1) & ")")
    check(s{"retriesTotal"}.getInt(-1) == 1, "T1j: ordinary resume #" & $round & ": 1 reformulation counted")
    check(s{"proposals"}.getInt(-1) == 0 and not s{"patchApplied"}.getBool(true) and worktreeUntouched(h),
      "T1j: ordinary resume #" & $round & ": worktree intact, no tool effect")
  check(countLines(h.dir / "resume_calls.log") == 0, "T1j: the resume provider log stays empty")
  check(countRetryEvents(readJournal(h), "decision_format_retry_reserved") == 1,
    "T1j: exactly 1 reformulation reservation across all processes")

echo "\n  Passed: ", passedCount, ", Failed: ", failedCount
doAssert failedCount == 0, "Code Zero format-retry crash suite had " & $failedCount & " failure(s)!"
