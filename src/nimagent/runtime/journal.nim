## nimagent - Operational Execution Journal & Recovery Checkpoints
## ===============================================================
## Records structured operational events correlated by `sessionId`, `runId`,
## and `actionId` (plus `parentActionId`).
## - Completely independent of diagnostic `trace` display toggles.
## - Tracks explicit `ActionState` lifecycle (`asRequested`, `asStartedIndeterminate`,
##   `asCompleted`, `asDenied`, `asFailed`) so an interrupted external tool action
##   whose outcome is unknown is NEVER silently assumed unexecuted on recovery!
## - Persists events and checkpoints through `StorageBackend` (propagating `StorageError`
##   when durable storage fails).

import std/[tables, json, strutils, options]
export tables
import ../messages
import ../storage/backend

type
  JournalEventKind* = enum
    jekRunStarted
    jekContextBuilt
    jekCompactionCompleted
    jekCompactionFallback
    jekInferenceStarted
    jekInferenceCompleted
    jekInferenceFailed
    jekToolRequested
    jekToolStarted
    jekToolCompleted
    jekToolDenied
    jekToolFailed
    jekCheckpointSaved
    jekRunCompleted
    jekRunFailed
    jekPolicyDecision
    jekStepVerified
    jekPolicyFallback
    jekTaskSuspended
    jekActionReconciled
    jekCheckpointExported
    jekCheckpointImported

  ActionState* = enum
    asRequested             ## Tool requested by LLM or policy, execution not started yet
    asStartedIndeterminate  ## Tool execution started (`jekToolStarted`), outcome unknown if interrupted!
    asCompleted             ## Tool finished and returned output
    asDenied                ## Refused before execution (security / HITL / hook / schema) — guaranteed not executed
    asFailed                ## Tool execution raised an exception
    asReconciled            ## Indeterminate action verified via reconciliation check without re-executing

  ActionRecord* = object
    actionId*: string
    parentActionId*: string
    sessionId*: string
    runId*: string
    toolCallId*: string
    toolName*: string
    arguments*: string
    state*: ActionState
    artifactId*: string
    startedAtMs*: int64
    endedAtMs*: int64
    durationMs*: int64
    detail*: string

  RunCheckpoint* = object
    checkpointId*: string
    sessionId*: string
    runId*: string
    step*: int
    lastEntryId*: string
    lastManifestId*: string
    summaryVersion*: int
    unresolvedActionIds*: seq[string]
    timestampMs*: int64

  JournalEvent* = object
    schemaVersion*: int
    seqNo*: int64
    eventId*: string
    timestampMs*: int64
    sessionId*: string
    runId*: string
    actionId*: string
    parentActionId*: string
    kind*: JournalEventKind
    durationMs*: int64
    usage*: TokenUsage
    manifestId*: string
    artifactId*: string
    message*: string
    attributes*: JsonNode

  JournalListener* = proc(ev: JournalEvent) {.closure.}

  ExecutionJournal* = ref object
    sessionId*: string
    storage*: StorageBackend
    events*: seq[JournalEvent]
    actions*: OrderedTable[string, ActionRecord]
    checkpoints*: seq[RunCheckpoint]
    listeners*: seq[JournalListener]
    nextRunNum: int
    nextActionNum: int
    nextEventNum: int
    nextCheckpointNum: int

proc parseEventKind(s: string): JournalEventKind =
  for k in JournalEventKind:
    if $k == s:
      return k
  return jekRunStarted

proc eventToJson*(ev: JournalEvent): JsonNode =
  %*{
    "schemaVersion": ev.schemaVersion,
    "seqNo": ev.seqNo,
    "eventId": ev.eventId,
    "timestampMs": ev.timestampMs,
    "sessionId": ev.sessionId,
    "runId": ev.runId,
    "actionId": ev.actionId,
    "parentActionId": ev.parentActionId,
    "kind": $ev.kind,
    "durationMs": ev.durationMs,
    "usage": {
      "promptTokens": ev.usage.promptTokens,
      "completionTokens": ev.usage.completionTokens,
      "totalTokens": ev.usage.totalTokens
    },
    "manifestId": ev.manifestId,
    "artifactId": ev.artifactId,
    "message": ev.message,
    "attributes": (if ev.attributes != nil: ev.attributes else: newJObject())
  }

proc eventFromJson*(node: JsonNode): JournalEvent =
  var usage = TokenUsage()
  if node.hasKey("usage") and node["usage"].kind == JObject:
    let u = node["usage"]
    usage = TokenUsage(
      promptTokens: u{"promptTokens"}.getInt(0),
      completionTokens: u{"completionTokens"}.getInt(0),
      totalTokens: u{"totalTokens"}.getInt(0)
    )
  JournalEvent(
    schemaVersion: node{"schemaVersion"}.getInt(CurrentStorageSchemaVersion),
    seqNo: (if node.hasKey("seqNo"): node["seqNo"].getBiggestInt() else: 0'i64),
    eventId: node{"eventId"}.getStr(""),
    timestampMs: (if node.hasKey("timestampMs"): node["timestampMs"].getBiggestInt() else: 0'i64),
    sessionId: node{"sessionId"}.getStr(""),
    runId: node{"runId"}.getStr(""),
    actionId: node{"actionId"}.getStr(""),
    parentActionId: node{"parentActionId"}.getStr(""),
    kind: parseEventKind(node{"kind"}.getStr("jekRunStarted")),
    durationMs: (if node.hasKey("durationMs"): node["durationMs"].getBiggestInt() else: 0'i64),
    usage: usage,
    manifestId: node{"manifestId"}.getStr(""),
    artifactId: node{"artifactId"}.getStr(""),
    message: node{"message"}.getStr(""),
    attributes: (if node.hasKey("attributes"): node["attributes"] else: newJObject())
  )

proc checkpointToJson(cp: RunCheckpoint): JsonNode =
  %*{
    "checkpointId": cp.checkpointId,
    "sessionId": cp.sessionId,
    "runId": cp.runId,
    "step": cp.step,
    "lastEntryId": cp.lastEntryId,
    "lastManifestId": cp.lastManifestId,
    "summaryVersion": cp.summaryVersion,
    "unresolvedActionIds": cp.unresolvedActionIds,
    "timestampMs": cp.timestampMs
  }

proc checkpointFromJson(node: JsonNode): RunCheckpoint =
  var unres: seq[string] = @[]
  if node.hasKey("unresolvedActionIds") and node["unresolvedActionIds"].kind == JArray:
    for x in node["unresolvedActionIds"]:
      unres.add(x.getStr())
  RunCheckpoint(
    checkpointId: node{"checkpointId"}.getStr(""),
    sessionId: node{"sessionId"}.getStr(""),
    runId: node{"runId"}.getStr(""),
    step: node{"step"}.getInt(0),
    lastEntryId: node{"lastEntryId"}.getStr(""),
    lastManifestId: node{"lastManifestId"}.getStr(""),
    summaryVersion: node{"summaryVersion"}.getInt(0),
    unresolvedActionIds: unres,
    timestampMs: (if node.hasKey("timestampMs"): node["timestampMs"].getBiggestInt() else: 0'i64)
  )

proc applyEventToActionTable(j: ExecutionJournal, ev: JournalEvent) =
  if ev.actionId.len == 0:
    return
  let attrs = if ev.attributes != nil and ev.attributes.kind == JObject: ev.attributes else: newJObject()
  case ev.kind
  of jekToolRequested:
    j.actions[ev.actionId] = ActionRecord(
      actionId: ev.actionId,
      parentActionId: ev.parentActionId,
      sessionId: ev.sessionId,
      runId: ev.runId,
      toolCallId: attrs{"toolCallId"}.getStr(""),
      toolName: attrs{"toolName"}.getStr(""),
      arguments: attrs{"arguments"}.getStr(""),
      state: asRequested,
      artifactId: "",
      startedAtMs: ev.timestampMs,
      endedAtMs: 0,
      durationMs: 0,
      detail: ev.message
    )
  of jekToolStarted:
    var rec = j.actions.getOrDefault(ev.actionId, ActionRecord(
      actionId: ev.actionId,
      parentActionId: ev.parentActionId,
      sessionId: ev.sessionId,
      runId: ev.runId,
      toolCallId: attrs{"toolCallId"}.getStr(""),
      toolName: attrs{"toolName"}.getStr(""),
      arguments: attrs{"arguments"}.getStr("")
    ))
    rec.state = asStartedIndeterminate
    rec.startedAtMs = ev.timestampMs
    j.actions[ev.actionId] = rec
  of jekToolCompleted:
    if j.actions.hasKey(ev.actionId):
      var rec = j.actions[ev.actionId]
      rec.state = asCompleted
      rec.artifactId = ev.artifactId
      rec.endedAtMs = ev.timestampMs
      rec.durationMs = ev.durationMs
      rec.detail = ev.message
      j.actions[ev.actionId] = rec
  of jekToolDenied:
    if j.actions.hasKey(ev.actionId):
      var rec = j.actions[ev.actionId]
      rec.state = asDenied
      rec.endedAtMs = ev.timestampMs
      rec.durationMs = ev.durationMs
      rec.detail = ev.message
      j.actions[ev.actionId] = rec
  of jekToolFailed:
    if j.actions.hasKey(ev.actionId):
      var rec = j.actions[ev.actionId]
      rec.state = asFailed
      rec.endedAtMs = ev.timestampMs
      rec.durationMs = ev.durationMs
      rec.detail = ev.message
      j.actions[ev.actionId] = rec
  of jekActionReconciled:
    if j.actions.hasKey(ev.actionId):
      var rec = j.actions[ev.actionId]
      rec.state = asReconciled
      rec.endedAtMs = ev.timestampMs
      rec.detail = ev.message
      j.actions[ev.actionId] = rec
  else:
    discard

proc newExecutionJournal*(sessionId: string, storage: StorageBackend = nil): ExecutionJournal =
  ExecutionJournal(
    sessionId: sessionId,
    storage: storage,
    events: @[],
    actions: initOrderedTable[string, ActionRecord](),
    checkpoints: @[],
    listeners: @[],
    nextRunNum: 0,
    nextActionNum: 0,
    nextEventNum: 0,
    nextCheckpointNum: 0
  )

proc recoverJournal*(sessionId: string, storage: StorageBackend): ExecutionJournal =
  ## Replays persisted `srkJournalEvent` and `srkCheckpoint` records from `storage`.
  ## Any tool action that logged `jekToolStarted` without a terminal event remains in
  ## `asStartedIndeterminate` state — explicitly signaling an unknown external side-effect!
  result = newExecutionJournal(sessionId, storage)
  if storage == nil:
    return

  let recs = storage.listRecords({srkJournalEvent, srkCheckpoint})
  for r in recs:
    case r.kind
    of srkJournalEvent:
      var ev = eventFromJson(r.payload)
      ev.seqNo = r.seqNo
      result.events.add(ev)
      inc result.nextEventNum
      applyEventToActionTable(result, ev)
    of srkCheckpoint:
      let cp = checkpointFromJson(r.payload)
      result.checkpoints.add(cp)
      inc result.nextCheckpointNum
    else:
      discard

proc addListener*(j: ExecutionJournal, listener: JournalListener) =
  if j != nil and listener != nil:
    j.listeners.add(listener)

proc newRunId*(j: ExecutionJournal): string =
  inc j.nextRunNum
  "run_" & align($j.nextRunNum, 4, '0')

proc newActionId*(j: ExecutionJournal, prefix: string = "act"): string =
  inc j.nextActionNum
  prefix & "_" & align($j.nextActionNum, 4, '0')

proc unresolvedActions*(j: ExecutionJournal): seq[ActionRecord] =
  ## Returns actions whose execution started (`asStartedIndeterminate`) or remained pending
  ## before an interruption. Callers MUST inspect rather than blindly re-executing external side-effects.
  result = @[]
  if j == nil:
    return
  for _, rec in j.actions.pairs:
    if rec.state in {asRequested, asStartedIndeterminate}:
      result.add(rec)

proc indeterminateActions*(j: ExecutionJournal): seq[ActionRecord] =
  ## Specifically returns actions in `asStartedIndeterminate` (external side-effect may have occurred).
  result = @[]
  if j == nil:
    return
  for _, rec in j.actions.pairs:
    if rec.state == asStartedIndeterminate:
      result.add(rec)

proc restoreImportedAction*(j: ExecutionJournal, rec: ActionRecord) =
  ## Restores an `ActionRecord` imported from a cross-process checkpoint and advances
  ## `nextActionNum` so subsequent action IDs in the new process never collide.
  if j == nil or rec.actionId.len == 0:
    return
  j.actions[rec.actionId] = rec
  let underscorePos = rec.actionId.rfind('_')
  if underscorePos >= 0 and underscorePos + 1 < rec.actionId.len:
    try:
      let parsedNum = parseInt(rec.actionId[(underscorePos + 1) .. ^1])
      if parsedNum > j.nextActionNum:
        j.nextActionNum = parsedNum
    except ValueError:
      discard

proc emitEvent*(
  j: ExecutionJournal,
  kind: JournalEventKind,
  runId: string = "",
  actionId: string = "",
  parentActionId: string = "",
  durationMs: int64 = 0,
  usage: TokenUsage = TokenUsage(),
  manifestId: string = "",
  artifactId: string = "",
  message: string = "",
  attributes: JsonNode = nil
): JournalEvent {.discardable.} =
  if j == nil:
    return JournalEvent()

  inc j.nextEventNum
  let evId = "ev_" & align($j.nextEventNum, 5, '0')
  let ts = nowUnixMs()

  var ev = JournalEvent(
    schemaVersion: CurrentStorageSchemaVersion,
    seqNo: int64(j.nextEventNum),
    eventId: evId,
    timestampMs: ts,
    sessionId: j.sessionId,
    runId: runId,
    actionId: actionId,
    parentActionId: parentActionId,
    kind: kind,
    durationMs: durationMs,
    usage: usage,
    manifestId: manifestId,
    artifactId: artifactId,
    message: message,
    attributes: (if attributes != nil: attributes else: newJObject())
  )

  if j.storage != nil:
    # Propagates `StorageError` directly when durable backend fails!
    let stored = j.storage.appendRecord(srkJournalEvent, evId, eventToJson(ev), ts)
    ev.seqNo = stored.seqNo

  j.events.add(ev)
  applyEventToActionTable(j, ev)

  # Diagnostic listeners (e.g. `trace.nim`) MUST NOT break operational execution if they fail!
  for listener in j.listeners:
    try:
      listener(ev)
    except CatchableError:
      discard

  return ev

proc markActionReconciled*(
  j: ExecutionJournal,
  actionId: string,
  detail: string,
  runId: string = ""
) =
  ## Transitions an indeterminate action to `asReconciled` and records `jekActionReconciled`.
  if j == nil or actionId.len == 0:
    return
  discard j.emitEvent(
    kind = jekActionReconciled,
    runId = runId,
    actionId = actionId,
    message = detail
  )

proc saveCheckpoint*(
  j: ExecutionJournal,
  runId: string,
  step: int,
  lastEntryId: string,
  lastManifestId: string,
  summaryVersion: int
): RunCheckpoint {.discardable.} =
  if j == nil:
    return RunCheckpoint()

  inc j.nextCheckpointNum
  let cpId = "chk_" & align($j.nextCheckpointNum, 4, '0')
  let ts = nowUnixMs()

  var unresIds: seq[string] = @[]
  for a in j.unresolvedActions():
    unresIds.add(a.actionId)

  let cp = RunCheckpoint(
    checkpointId: cpId,
    sessionId: j.sessionId,
    runId: runId,
    step: step,
    lastEntryId: lastEntryId,
    lastManifestId: lastManifestId,
    summaryVersion: summaryVersion,
    unresolvedActionIds: unresIds,
    timestampMs: ts
  )

  if j.storage != nil:
    discard j.storage.appendRecord(srkCheckpoint, cpId, checkpointToJson(cp), ts)

  j.checkpoints.add(cp)
  discard j.emitEvent(
    kind = jekCheckpointSaved,
    runId = runId,
    manifestId = lastManifestId,
    message = "Checkpoint " & cpId & " at step " & $step,
    attributes = %*{"checkpointId": cpId, "step": step, "summaryVersion": summaryVersion}
  )
  return cp
