## Diagnostic export privacy: metadata projection, SQL message column, exchange capture.
## Markers prove which channels leaked free text before projection, and that they do not after.

import std/[asyncdispatch, asynchttpserver, httpcore, json, os, strutils, unittest]
import ../src/nimagent
import ../src/nimagent/runtime/journal_sql
import ../src/nimagent/runtime/journal_http
import ../src/nimagent/utils/http_compat
import ../src/nimagent/utils/provider_send_registry

const
  MkPrompt = "MARKER_PROMPT_alpha7"
  MkReply = "MARKER_REPLY_beta8"
  MkArgs = "MARKER_ARGS_gamma9"
  MkErr = "MARKER_ERR_delta10"
  MkNested = "MARKER_NESTED_epsilon11"

type
  PrivacyProvider = ref object of LLMProvider
    calls*: int

method getMaxContextTokens*(p: PrivacyProvider): Future[int] {.async.} =
  return 8192

method generate*(
  p: PrivacyProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  inc p.calls
  return Message(
    role: Role.Assistant,
    content: MkReply,
    finishReason: "stop",
    usage: TokenUsage(promptTokens: 3, completionTokens: 2, totalTokens: 5, isReported: true)
  )

method generate*(
  p: PrivacyProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  discard requestOptions
  return await p.generate(messages, toolsSchema, forceJson)

proc silentConfig(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false
  result.autoSaveMemory = false

proc dumpContains(blob: string, marker: string): bool =
  marker in blob

proc fixtureEvents(): seq[JournalEvent] =
  ## Synthetic events with distinct markers in message, args, error, nested attr.
  @[
    JournalEvent(
      schemaVersion: JournalSchemaVersion,
      seqNo: 1,
      eventId: "ev_00001",
      timestampMs: 1,
      sessionId: "sess_priv",
      runId: "run_1",
      kind: jekRunStarted,
      message: MkPrompt,
      attributes: %*{"mode": "emReAct", "model": "scripted", "secretHint": MkNested}
    ),
    JournalEvent(
      schemaVersion: JournalSchemaVersion,
      seqNo: 2,
      eventId: "ev_00002",
      timestampMs: 2,
      sessionId: "sess_priv",
      runId: "run_1",
      actionId: "act_1",
      parentActionId: "inf_1",
      kind: jekToolRequested,
      message: "Tool requested: echo",
      attributes: %*{
        "toolCallId": "tc_1",
        "toolName": "echo",
        "arguments": "{\"payload\":\"" & MkArgs & "\"}",
        "decisionSource": "llm"
      }
    ),
    JournalEvent(
      schemaVersion: JournalSchemaVersion,
      seqNo: 3,
      eventId: "ev_00003",
      timestampMs: 3,
      sessionId: "sess_priv",
      runId: "run_1",
      actionId: "inf_1",
      kind: jekInferenceFailed,
      message: MkErr,
      attributes: %*{
        "code": "provider_error",
        "denial": {
          "denied": true, "scope": "msTool", "code": "sec",
          "reason": MkNested, "subject": "x"
        }
      }
    ),
    JournalEvent(
      schemaVersion: JournalSchemaVersion,
      seqNo: 4,
      eventId: "ev_00004",
      timestampMs: 4,
      sessionId: "sess_priv",
      runId: "run_1",
      kind: jekInferenceCompleted,
      message: MkReply,
      usage: TokenUsage(promptTokens: 3, completionTokens: 2, totalTokens: 5, isReported: true),
      attributes: %*{"finishReason": "stop", "provider": "scripted"}
    )
  ]

suite "Diagnostic export privacy":
  test "before: full eventToJson / demFull sinks expose all markers":
    let evs = fixtureEvents()
    var fullBlob = ""
    for ev in evs:
      fullBlob.add($eventToJson(ev))
    check dumpContains(fullBlob, MkPrompt)
    check dumpContains(fullBlob, MkReply)
    check dumpContains(fullBlob, MkArgs)
    check dumpContains(fullBlob, MkErr)
    check dumpContains(fullBlob, MkNested)

    let sql = newSqliteJournalSink(":memory:", mode = jsmStrict, exportMode = demFull)
    defer: sql.close()
    let j = newExecutionJournal("sess_before", sinks = [JournalSink(sql)])
    for ev in evs:
      discard j.emitEvent(
        kind = ev.kind,
        runId = ev.runId,
        actionId = ev.actionId,
        parentActionId = ev.parentActionId,
        message = ev.message,
        usage = ev.usage,
        attributes = ev.attributes
      )
    let rows = sql.readEventsFromSqlite("sess_before")
    var sqlBlob = ""
    for r in rows:
      sqlBlob.add(r.message)
      sqlBlob.add($eventToJson(r))
    check dumpContains(sqlBlob, MkPrompt)
    check dumpContains(sqlBlob, MkArgs)
    check dumpContains(sqlBlob, MkErr)

  test "after: metadata projection strips markers from JSONL/SQL/HTTP fields":
    let evs = fixtureEvents()
    let beforeMsg = evs[0].message
    let beforeArgs = $evs[1].attributes
    var metaBlob = ""
    for ev in evs:
      let node = eventToDiagnosticJson(ev, demMetadata)
      metaBlob.add($node)
      check node{"message"}.getStr("") == ""
      check node{"diagnosticMode"}.getStr("") == "metadata"
      check node.hasKey("sessionId")
      check node.hasKey("runId")
      check node{"kind"}.getStr("").len > 0
    check beforeMsg == MkPrompt
    check MkArgs in beforeArgs
    check not dumpContains(metaBlob, MkPrompt)
    check not dumpContains(metaBlob, MkReply)
    check not dumpContains(metaBlob, MkArgs)
    check not dumpContains(metaBlob, MkErr)
    check not dumpContains(metaBlob, MkNested)
    check "act_1" in metaBlob
    check "inf_1" in metaBlob
    check "finishReason" in metaBlob
    check "provider_error" in metaBlob
    check "isReported" in metaBlob

    let work = getTempDir() / ("nimagent_priv_" & $getCurrentProcessId())
    if dirExists(work): removeDir(work)
    createDir(work)
    defer:
      if dirExists(work): removeDir(work)

    let jsonlPath = work / "diag.jsonl"
    let sqlPath = work / "diag.sqlite"
    var httpBodies: seq[string] = @[]
    let jsonl = newJsonlSink(jsonlPath, mode = jsmStrict)
    let sql = newSqliteJournalSink(sqlPath, mode = jsmStrict)
    let http = newHttpJournalSink(
      endpointUrl = "http://127.0.0.1:9/unused",
      batchSize = 100,
      mode = jsmBestEffort,
      transport = proc(url: string, headers: seq[(string, string)], body: string, timeoutMs: int):
          tuple[code: int, body: string] =
        discard url
        discard headers
        discard timeoutMs
        httpBodies.add(body)
        (200, "ok")
    )
    let j = newExecutionJournal(
      "sess_after",
      sinks = [JournalSink(jsonl), JournalSink(sql), JournalSink(http)]
    )
    for ev in evs:
      discard j.emitEvent(
        kind = ev.kind,
        runId = ev.runId,
        actionId = ev.actionId,
        parentActionId = ev.parentActionId,
        message = ev.message,
        usage = ev.usage,
        attributes = ev.attributes
      )
    http.flush()

    check j.events[0].message == MkPrompt
    check MkArgs in $j.events[1].attributes

    let jsonlText = readFile(jsonlPath)
    check not dumpContains(jsonlText, MkPrompt)
    check not dumpContains(jsonlText, MkReply)
    check not dumpContains(jsonlText, MkArgs)
    check not dumpContains(jsonlText, MkErr)
    check not dumpContains(jsonlText, MkNested)

    let sqlEvents = sql.readEventsFromSqlite("sess_after")
    var sqlExport = ""
    for r in sqlEvents:
      sqlExport.add(r.message)
      sqlExport.add($eventToJson(r))
    check not dumpContains(sqlExport, MkPrompt)
    check not dumpContains(sqlExport, MkArgs)
    check not dumpContains(sqlExport, MkErr)
    check not dumpContains(sqlExport, MkNested)

    let httpJoined = httpBodies.join("\n")
    check not dumpContains(httpJoined, MkPrompt)
    check not dumpContains(httpJoined, MkArgs)
    check not dumpContains(httpJoined, MkErr)

    let fullPath = work / "full.jsonl"
    exportJsonl(j, fullPath, demFull)
    let fullText = readFile(fullPath)
    check dumpContains(fullText, MkPrompt)
    check dumpContains(fullText, MkArgs)

  test "exchange capture: two attempts keep distinct bodies; metadata has none":
    var store = newExchangeCaptureStore()
    setProviderExchangeCapture(proc(
      attemptId, requestBody, responseBody: string, httpCode: int, outcome: ExchangeCaptureOutcome
    ) =
      let oc = if outcome == ecoUnknown: "unknown" else: "sent"
      recordExchangeCapture(
        store, "run_live", attemptId, requestBody, responseBody, httpCode, outcome = oc)
    )
    defer: clearProviderExchangeCapture()

    var hit = 0
    var srv = newAsyncHttpServer()
    proc onReq(req: Request) {.async.} =
      inc hit
      if hit == 1:
        await req.respond(Http503, """{"error":"busy"}""")
      else:
        await req.respond(Http200, """{"ok":true,"bodyMarker":"RESP_OK"}""")

    let port = 18766
    proc serve() {.async.} =
      await srv.serve(Port(port), onReq)
    asyncCheck serve()
    waitFor sleepAsync(80)

    let client = newHttpCompatClient()
    defer:
      client.close()
      srv.close()
    let reg = newProviderSendRegistry(maxPosts = 2)
    let sendId = "cap_send_1"
    let resp = waitFor client.postWithRetry(
      "http://127.0.0.1:" & $port & "/v1",
      """{"reqMarker":"REQ_BODY"}""",
      timeoutMs = 2_000,
      maxRetries = 1,
      baseBackoffMs = 10,
      sendRegistry = reg,
      sendId = sendId
    )
    check resp.is2xx
    check store.records.len == 2
    check store.records[0].attemptId == sendId
    check store.records[1].attemptId == sendId & "#r1"
    check "REQ_BODY" in store.records[0].requestBody
    check "REQ_BODY" in store.records[1].requestBody
    check store.records[0].httpCode == 503
    check store.records[1].httpCode == 200
    check "RESP_OK" in store.records[1].responseBody
    check reservedCount(reg) == 2

    let meta = $eventToDiagnosticJson(
      JournalEvent(
        eventId: "ev_x", runId: "run_live", kind: jekInferenceCompleted,
        message: "leak?",
        attributes: %*{"attemptId": sendId, "finishReason": "stop"}
      ),
      demMetadata
    )
    check "REQ_BODY" notin meta
    check "RESP_OK" notin meta
    check "leak?" notin meta
    check sendId in meta

  test "checkpoint resume keeps internal prompt; metadata export omits it":
    let tmp = getTempDir() / ("nimagent_priv_resume_" & $getCurrentProcessId())
    if dirExists(tmp): removeDir(tmp)
    defer:
      if dirExists(tmp): removeDir(tmp)

    block:
      let store = newFileStorageBackend(tmp, "sess_resume", syncPolicy = sspFsync)
      let j = newExecutionJournal("sess_resume", store)
      let runId = j.newRunId()
      discard j.emitEvent(jekRunStarted, runId = runId, message = MkPrompt)
      discard j.saveCheckpoint(
        runId = runId, step = 1, lastEntryId = "msg_1",
        lastManifestId = "mf_1", summaryVersion = 0
      )
      store.close()

    block:
      let store = newFileStorageBackend(tmp, "sess_resume", syncPolicy = sspFsync)
      defer: store.close()
      var cfg = silentConfig()
      let ag = newAgent("ResumeAg", PrivacyProvider(), config = cfg, storage = store)
      check ag.journal.checkpoints.len >= 1
      check ag.journal.events.len >= 1
      var sawPrompt = false
      for ev in ag.journal.events:
        if MkPrompt in ev.message: sawPrompt = true
      check sawPrompt
      let exportPath = tmp / "meta.jsonl"
      exportJsonl(ag.journal, exportPath, demMetadata)
      check MkPrompt notin readFile(exportPath)

  test "runResult suspended: metadata export omits system/prompt free text":
    let prov = PrivacyProvider()
    var cfg = silentConfig()
    cfg.maxContextTokens = 48
    cfg.systemPrompt = "SYSTEM_DOC " & "retention-policy-diagnostic-fixture ".repeat(40)
    cfg.contextBudget.reservedOutputTokens = 32
    let ag = newAgent("Susp", prov, config = cfg)
    ag.executionMode = emDirect
    let reply = waitFor ag.runResult("Read the document.")
    check reply.status == rsSuspended
    check prov.calls == 0
    var exportBlob = ""
    for ev in ag.journal.events:
      exportBlob.add($eventToDiagnosticJson(ev, demMetadata))
    check not dumpContains(exportBlob, "SYSTEM_DOC")
    check not dumpContains(exportBlob, "retention-policy-diagnostic-fixture")
    check reply.runId.len > 0
