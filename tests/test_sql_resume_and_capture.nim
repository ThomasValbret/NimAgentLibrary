## SQLite demFull/demMetadata resume boundary, exchange capture vs transport, console projection.

import std/[asyncdispatch, asynchttpserver, httpcore, json, os, osproc, strutils, unittest, options]
import ../src/nimagent
import ../src/nimagent/runtime/journal_sql
import ../src/nimagent/runtime/errors
import ../src/nimagent/codezero/[costs_recipe, types]
import ../src/nimagent/providers/openai_compatible
import ../src/nimagent/runtime/trace
import ../src/nimagent/utils/http_compat
import ../src/nimagent/utils/provider_send_registry

const
  MkArgs = "MARKER_ARGS_resume_iban_FR76"
  MkPrompt = "MARKER_PROMPT_resume_charge"
  MkConsole = "MARKER_CONSOLE_should_not_leak"

proc writeInterruptedToolJournal(dbPath: string, mode: DiagnosticExportMode, sessionId: string) =
  let sink = newSqliteJournalSink(dbPath, tablePrefix = "na_", mode = jsmStrict, exportMode = mode)
  let j = newExecutionJournal(sessionId, sinks = [JournalSink(sink)])
  let runId = j.newRunId()
  discard j.emitEvent(jekRunStarted, runId = runId, message = MkPrompt)
  discard j.emitEvent(
    jekToolRequested,
    runId = runId,
    actionId = "act_charge",
    attributes = %*{
      "toolCallId": "tc_1",
      "toolName": "chargeCard",
      "arguments": "{\"amount\":4900,\"note\":\"" & MkArgs & "\"}"
    }
  )
  discard j.emitEvent(
    jekToolStarted,
    runId = runId,
    actionId = "act_charge",
    message = "Executing chargeCard",
    attributes = %*{
      "toolCallId": "tc_1",
      "toolName": "chargeCard",
      "arguments": "{\"amount\":4900,\"note\":\"" & MkArgs & "\"}"
    }
  )
  discard j.saveCheckpoint(
    runId = runId, step = 1, lastEntryId = "msg_1",
    lastManifestId = "mf_1", summaryVersion = 0
  )
  j.closeSinks()

suite "SQL resume boundary vs diagnostic projection":
  test "demFull SQLite: resume finds indeterminate args + checkpoint; reconcile zero reexec":
    let work = getTempDir() / ("sql_full_" & $getCurrentProcessId())
    if dirExists(work): removeDir(work)
    createDir(work)
    defer: removeDir(work)
    let dbPath = work / "j.sqlite"
    writeInterruptedToolJournal(dbPath, demFull, "sess_full")

    let (j, sink) = recoverJournalFromSqlite(
      sessionId = "sess_full", dbPath = dbPath, tablePrefix = "na_",
      keepOpenAsSink = false, requireOperationalResume = true
    )
    defer: sink.close()
    check j.checkpoints.len == 1
    let indet = j.indeterminateActions()
    check indet.len == 1
    check indet[0].actionId == "act_charge"
    check indet[0].state == asStartedIndeterminate
    check MkArgs in indet[0].arguments
    # Reconcile from existing receipt — no re-execution
    j.markActionReconciled("act_charge", detail = "receipt already present", runId = indet[0].runId)
    check j.actions["act_charge"].state == asReconciled

  test "demMetadata SQLite: diagnostic read OK; operational resume refuses with sql_projected_incomplete":
    let work = getTempDir() / ("sql_meta_" & $getCurrentProcessId())
    if dirExists(work): removeDir(work)
    createDir(work)
    defer: removeDir(work)
    let dbPath = work / "j.sqlite"
    writeInterruptedToolJournal(dbPath, demMetadata, "sess_meta")

    let diagSink = newSqliteJournalSink(dbPath, tablePrefix = "na_", mode = jsmStrict)
    defer: diagSink.close()
    let diag = diagSink.readEventsFromSqlite("sess_meta")
    check diag.len >= 3
    check diag[0].diagnosticMode == "metadata"
    # Diagnostic projection stripped args
    var sawArgs = false
    for ev in diag:
      if ev.attributes != nil and MkArgs in $ev.attributes:
        sawArgs = true
    check sawArgs == false

    var raised = false
    var msg = ""
    try:
      discard recoverJournalFromSqlite(
        sessionId = "sess_meta", dbPath = dbPath, tablePrefix = "na_",
        keepOpenAsSink = false, exportMode = demFull, requireOperationalResume = true
      )
    except CheckpointCompatibilityError as e:
      raised = true
      msg = e.msg
      check e.kind == ckProjectedIncomplete
    check raised
    check SqlProjectedIncompleteCode in msg

  test "mixed payloads: demFull open cannot invent missing args; StorageBackend resume independent":
    let work = getTempDir() / ("sql_mixed_" & $getCurrentProcessId())
    if dirExists(work): removeDir(work)
    createDir(work)
    defer: removeDir(work)
    let dbPath = work / "j.sqlite"
    # First write metadata incomplete action
    writeInterruptedToolJournal(dbPath, demMetadata, "sess_mixed")
    # Opening demFull must not make resume possible
    var raised = false
    try:
      discard recoverJournalFromSqlite(
        sessionId = "sess_mixed", dbPath = dbPath, tablePrefix = "na_",
        keepOpenAsSink = true, exportMode = demFull, requireOperationalResume = true
      )
    except CheckpointCompatibilityError as e:
      raised = true
      check e.kind == ckProjectedIncomplete
    check raised

    # StorageBackend path remains full-fidelity independently of SQL sink
    let store = newFileStorageBackend(work / "store", "sess_store", syncPolicy = sspFsync)
    let j = newExecutionJournal("sess_store", store)
    let runId = j.newRunId()
    discard j.emitEvent(
      jekToolRequested, runId = runId, actionId = "act_s",
      attributes = %*{"toolCallId": "t", "toolName": "x", "arguments": "{\"k\":\"" & MkArgs & "\"}"}
    )
    discard j.emitEvent(
      jekToolStarted, runId = runId, actionId = "act_s",
      attributes = %*{"toolCallId": "t", "toolName": "x", "arguments": "{\"k\":\"" & MkArgs & "\"}"}
    )
    store.close()
    let reopened = newFileStorageBackend(work / "store", "sess_store", syncPolicy = sspFsync)
    defer: reopened.close()
    var cfg = defaultConfig()
    cfg.enableTracing = false
    let ag = newAgent("StoreResume", config = cfg, storage = reopened)
    check ag.journal.indeterminateActions().len == 1
    check MkArgs in ag.journal.indeterminateActions()[0].arguments

  test "pre-lot-4 payload without diagnosticMode marker remains operationally complete":
    let node = %*{
      "schemaVersion": JournalSchemaVersion,
      "seqNo": 1,
      "eventId": "ev_legacy",
      "timestampMs": 1,
      "sessionId": "s",
      "runId": "r",
      "actionId": "act_legacy",
      "kind": "jekToolStarted",
      "message": "exec",
      "attributes": {"toolName": "x", "arguments": "{\"a\":1}"}
    }
    check payloadDiagnosticMode(node) == ""
    check isOperationallyCompletePayload(node)
    let ev = eventFromJson(node)
    check ev.diagnosticMode == ""
    check collectProjectedResumeGaps(@[ev]).len == 0

suite "Exchange capture vs transport + console projection":
  test "usage Q&A projection is independent of private capture and full journal export":
    let dir = getTempDir() / ("projection-capture-" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)
    let journal = newExecutionJournal("exchange")
    let store = newExchangeCaptureStore()
    let witness = "document witness 123456789"
    discard journal.emitEvent(jekRunStarted, runId = "run", message = witness)
    journal.exportJsonl(dir / "full.jsonl", demFull)
    check witness in readFile(dir / "full.jsonl")
    var srv = newAsyncHttpServer()
    srv.listen(Port(0), "127.0.0.1")
    defer: srv.close()
    let provider = newOpenAIProvider("fixture", "fixture",
      "http://127.0.0.1:" & $int(srv.getPort()))
    clearProviderExchangeCapture()
    defer: clearProviderExchangeCapture()
    for policy in [qpKeepSources, qpExcludeSources]:
      if policy == qpExcludeSources:
        journal.attachExchangeCapture(store)
        setProviderExchangeCapture(proc(id, req, resp: string, code: int,
            outcome: ExchangeCaptureOutcome) =
          store.recordExchangeCapture("run", id, req, resp, code))
      let costs = attachCodeZeroUsageCostsEmitter(provider, CodeZeroTaskConfig(), $policy,
        queueDir = dir, qaProjection = policy)
      let served = srv.acceptRequest(proc(req: Request) {.async, gcsafe.} =
        await req.respond(Http200, """{"choices":[{"message":{"role":"assistant","content":"ok"}}]}"""))
      discard waitFor provider.generate(@[userMsg("=== FILE: a ===\n" & witness)], nil, false)
      waitFor served
      let attempt = attemptToJson(costs.attempts[0])
      check (witness in attempt["prompt"].getStr) == (policy == qpKeepSources)
      if policy == qpKeepSources:
        check journal.exchangeCapture == nil and store.records.len == 0
      else:
        check store.records.len == 1 and witness in store.records[0].requestBody

  test "503+retry: reservations/POSTs/captures align":
    var store = newExchangeCaptureStore()
    setProviderExchangeCapture(proc(
      attemptId, requestBody, responseBody: string, httpCode: int, outcome: ExchangeCaptureOutcome
    ) =
      let oc = if outcome == ecoUnknown: "unknown" else: "sent"
      recordExchangeCapture(
        store, providerCaptureRunId(), attemptId, requestBody, responseBody, httpCode,
        sessionId = providerCaptureSessionId(), outcome = oc)
    )
    defer: clearProviderExchangeCapture()

    var hits = 0
    var srv = newAsyncHttpServer()
    srv.listen(Port(0), "127.0.0.1")
    let portNum = int(srv.getPort())
    proc serveLoop() {.async.} =
      while hits < 2:
        await srv.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          {.cast(gcsafe).}:
            inc hits
            if hits == 1:
              await req.respond(Http503, """{"error":"busy"}""")
            else:
              await req.respond(Http200, """{"ok":true}""")
        )
    let serveFut = serveLoop()

    setProviderCaptureRunId("run_retry")
    setProviderCaptureSessionId("sess_a")
    let client = newHttpCompatClient()
    let reg = newProviderSendRegistry(maxPosts = 2)
    let sendId = "send_retry"
    let resp = waitFor client.postWithRetry(
      "http://127.0.0.1:" & $portNum & "/v1",
      """{"m":1}""",
      timeoutMs = 2000, maxRetries = 1, baseBackoffMs = 5,
      sendRegistry = reg, sendId = sendId
    )
    client.close()
    check resp.is2xx
    check hits == 2
    check reservedCount(reg) == 2
    check store.records.len == 2
    check store.records[0].attemptId == sendId
    check store.records[1].attemptId == sendId & "#r1"
    check store.records[0].httpCode == 503
    check store.records[1].httpCode == 200
    check store.records[0].outcome == "sent"
    check store.records[0].runId == "run_retry"
    setProviderCaptureRunId("")
    setProviderCaptureSessionId("")
    srv.close()
    discard serveFut

  test "maxPosts=1: refused retry produces no second sent capture":
    var store = newExchangeCaptureStore()
    setProviderExchangeCapture(proc(
      attemptId, requestBody, responseBody: string, httpCode: int, outcome: ExchangeCaptureOutcome
    ) =
      let oc = if outcome == ecoUnknown: "unknown" else: "sent"
      recordExchangeCapture(store, "run_ceil", attemptId, requestBody, responseBody, httpCode, outcome = oc)
    )
    defer: clearProviderExchangeCapture()

    var hits = 0
    var srv = newAsyncHttpServer()
    srv.listen(Port(0), "127.0.0.1")
    let portNum = int(srv.getPort())
    proc serveLoop() {.async.} =
      while true:
        await srv.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          {.cast(gcsafe).}:
            inc hits
            await req.respond(Http503, """{"error":"down"}""")
        )
    let serveFut = serveLoop()
    let client = newHttpCompatClient()
    let reg1 = newProviderSendRegistry(maxPosts = 1)
    expect ProviderSendExhaustedError:
      discard waitFor client.postWithRetry(
        "http://127.0.0.1:" & $portNum & "/v1",
        """{"m":2}""",
        timeoutMs = 2000, maxRetries = 3, baseBackoffMs = 5,
        sendRegistry = reg1, sendId = "one_only"
      )
    client.close()
    srv.close()
    discard serveFut
    check hits == 1
    check reservedCount(reg1) == 1
    check store.records.len == 1
    check store.records[0].attemptId == "one_only"
    check store.records[0].outcome == "sent"
    check store.records[0].httpCode == 503

  test "network failure yields unknown outcome; two sessions keep distinct runId":
    var store = newExchangeCaptureStore()
    setProviderExchangeCapture(proc(
      attemptId, requestBody, responseBody: string, httpCode: int, outcome: ExchangeCaptureOutcome
    ) =
      let oc = if outcome == ecoUnknown: "unknown" else: "sent"
      recordExchangeCapture(
        store, providerCaptureRunId(), attemptId, requestBody, responseBody, httpCode,
        sessionId = providerCaptureSessionId(), outcome = oc)
    )
    defer: clearProviderExchangeCapture()

    let client = newHttpCompatClient()
    defer: client.close()

    setProviderCaptureRunId("run_t1")
    setProviderCaptureSessionId("sess_1")
    var failed1 = false
    try:
      discard waitFor client.postWithRetry(
        "http://127.0.0.1:1/nope",
        """{"a":1}""",
        timeoutMs = 300, maxRetries = 0, baseBackoffMs = 1,
        sendRegistry = newProviderSendRegistry(maxPosts = 2),
        sendId = "tmo_1"
      )
    except CatchableError:
      failed1 = true
    check failed1
    check store.records.len >= 1
    check store.records[^1].outcome == "unknown"
    check store.records[^1].runId == "run_t1"
    check store.records[^1].sessionId == "sess_1"
    let firstAttempt = store.records[^1].attemptId

    setProviderCaptureRunId("run_t2")
    setProviderCaptureSessionId("sess_2")
    var failed2 = false
    try:
      discard waitFor client.postWithRetry(
        "http://127.0.0.1:1/nope",
        """{"a":2}""",
        timeoutMs = 300, maxRetries = 0, baseBackoffMs = 1,
        sendRegistry = newProviderSendRegistry(maxPosts = 2),
        sendId = "tmo_2"
      )
    except CatchableError:
      failed2 = true
    check failed2
    check store.records[^1].runId == "run_t2"
    check store.records[^1].sessionId == "sess_2"
    check store.records[^1].attemptId != firstAttempt
    setProviderCaptureRunId("")
    setProviderCaptureSessionId("")

  test "console sink metadata projection strips the same markers as JSONL/SQL/HTTP":
    let console = newConsoleSink(agentName = "Cap", enabled = false, exportMode = demMetadata)
    check console.exportMode == demMetadata
    var evStart = JournalEvent(kind: jekRunStarted, runId: "r1", message: MkConsole)
    var evInf = JournalEvent(kind: jekInferenceCompleted, runId: "r1", message: MkConsole)
    evInf.attributes = %*{"arguments": "{\"x\":\"" & MkConsole & "\"}", "finishReason": "stop"}
    # Same projection path used by ConsoleJournalSink.writeEvent
    check projectDiagnosticMessage(evStart, console.exportMode) == ""
    check projectDiagnosticMessage(evInf, console.exportMode) == ""
    let consoleProj = $eventToDiagnosticJson(evInf, console.exportMode)
    let jsonlProj = $eventToDiagnosticJson(evInf, demMetadata)
    check MkConsole notin consoleProj
    check MkConsole notin jsonlProj
    check "finishReason" in consoleProj
    check consoleProj == jsonlProj
