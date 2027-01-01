## nimagent - Operational Execution Journal, Polymorphic Sinks & Diagnostics
## =========================================================================
## Single source of truth for operational events, tool `ActionState` tracking,
## recovery checkpoints, canonical JSON serialization, and aggregated metrics.
##
## Dependency-inverted sink design:
## - `ExecutionJournal` defines the lightweight `JournalSink` base type and imports
##   ZERO SQL drivers, ZERO HTTP clients, and ZERO terminal/file-logger globals.
## - External outputs live in separate opt-in modules (`nimagent/runtime/trace`,
##   `nimagent/runtime/journal_sql`, `nimagent/runtime/journal_http`) so an agent
##   only compiles and links the exact outputs it imports.
##
## Diagnostic export policy:
## - In-memory events, `StorageBackend` records, and checkpoints stay full-fidelity
##   for resume and historical journal replay (`eventToJson` / `checkpointToJson`).
## - Export sinks (console, JSONL, HTTP, SQL diagnostic tables) default to
##   `demMetadata`: correlations, codes, durations, and safe counters only — never
##   prompts, responses, tool arguments, or raw error text.
## - Operators enable `demFull` explicitly on a sink or `exportJsonl` for recipes.
## - `JournalListener` callbacks always receive the full in-memory event; custom
##   sinks should call `eventToDiagnosticJson` before leaving the process boundary.
## - Private request/response bodies belong in an explicitly configured
##   `ExchangeCaptureStore` (see `attachExchangeCapture`), never in metadata exports.
##   The capture hook is the documented junction point for any private-exchange or
##   usage-cost consumer.

import std/[tables, json, strutils, os]
export tables
import ../messages
import ../validation/json_schema
import ../utils/usage_json
import ../utils/digest
import ../utils/provider_send_registry
import ../storage/backend
import ./errors

const
  JournalSchemaVersion* = CurrentStorageSchemaVersion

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
    jekConfigUpdated
    jekPlanGenerated
    jekApprovalRequested
    jekApprovalDecided
    jekProviderAttempt
    jekSessionOpened
    jekSessionClosing
    jekSessionClosed
    jekToolEffectRecorded
    jekToolEffectConfirmed
    jekToolEffectProbed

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
    intentSeq*: int64
    traceId*, idempotencyKey*: string
    effectContractId*, effectArguments*: string
    effectClass*, effectWitness*, effectOutcome*: string
    effectSkipped*: bool
    effectRecorded*, effectConfirmed*: bool
    effectReceiptId*, effectEvidence*: string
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
    diagnosticMode*: string ## "" (legacy/full internal), "full", or "metadata"

  JournalListener* = proc(ev: JournalEvent) {.closure.}
    ## Receives the full in-memory event (including prompt/response/args).
    ## Listeners must not forward raw payloads to shared diagnostic channels
    ## without an explicit `demFull` / capture policy.

  ObservationProjection* = enum
    opPresentation ## Metadata projection: correlations + structured attrs; free text redacted
    opFull         ## Explicit full-fidelity view for the host (same fields as the journal event)

  ObservationSubscription* = ref object
    ## Closable observer handle. Closing does not cancel the run.
    journal: ExecutionJournal
    listener: JournalListener
    projection*: ObservationProjection
    active*: bool

  JournalSinkMode* = enum
    jsmBestEffort  ## Telemetry/presentation sink: sink failures never interrupt agent execution
    jsmStrict      ## Operational/audit sink: sink failures propagate immediately (fail-closed)

  DiagnosticExportMode* = enum
    demMetadata  ## Default export: correlations + safe counters; no free-text payloads
    demFull      ## Explicit full-fidelity export for recipes / investigations

  JournalSink* = ref object of RootObj
    name*: string
    mode*: JournalSinkMode
    enabled*: bool
    minKindFilter*: set[JournalEventKind] ## Empty `{}` = accept all event kinds
    exportMode*: DiagnosticExportMode     ## Defaults to `demMetadata` for new sinks

  DiagnosticSummary* = object
    totalRuns*: int
    completedRuns*: int
    failedRuns*: int
    totalDurationMs*: int64
    inferenceCount*: int
    inferenceDurationMs*: int64
    toolCallCount*: int
    toolDurationMs*: int64
    deniedToolCount*: int
    failedToolCount*: int
    indeterminateActionCount*: int
    compactionCount*: int
    compactionFallbackCount*: int
    artifactsCreatedCount*: int
    totalUsage*: TokenUsage
    compactionUsage*: TokenUsage

  ExchangeCaptureRecord* = object
    ## Private request/response body tied to a real transport attempt.
    ## Written only when an `ExchangeCaptureStore` is explicitly attached.
    runId*: string
    sessionId*: string
    attemptId*: string
    httpCode*: int
    requestBody*: string
    responseBody*: string
    outcome*: string ## "sent" | "unknown" (never "not_sent")
    timestampMs*: int64

  ExchangeCaptureStore* = ref object
    ## Distinct destination for raw provider exchanges (not a journal sink).
    records*: seq[ExchangeCaptureRecord]
    path*: string ## Optional JSONL path; empty = memory only

  ExecutionJournal* = ref object
    sessionId*: string
    initialAutoSessionId*: string
    storage*: StorageBackend
    events*: seq[JournalEvent]
    actions*: OrderedTable[string, ActionRecord]
    checkpoints*: seq[RunCheckpoint]
    sinks*: seq[JournalSink]
    listeners*: seq[JournalListener]
    exchangeCapture*: ExchangeCaptureStore ## Optional; nil unless operator attaches one
    invocationTraces: Table[string, string]
    nextRunNum: int
    nextActionNum: int
    nextEventNum: int
    nextCheckpointNum: int

# ── Base Polymorphic Sink Methods ──

method writeEvent*(sink: JournalSink, ev: JournalEvent) {.base.} =
  discard

method writeCheckpoint*(sink: JournalSink, cp: RunCheckpoint) {.base.} =
  discard

method flush*(sink: JournalSink) {.base.} =
  discard

method close*(sink: JournalSink) {.base.} =
  discard

proc acceptsEvent*(sink: JournalSink, kind: JournalEventKind): bool {.inline.} =
  sink != nil and sink.enabled and (sink.minKindFilter.len == 0 or kind in sink.minKindFilter)

# ── Diagnostic metadata projection (export-only; does not mutate events) ──

const DiagnosticSafeAttrKeys* = [
  "fromModel", "fromProvider", "toProvider", "servedProvider", "priceFamily",
  "priceStatus", "priceSource", "priceDate", "inputUsdPerMillion", "outputUsdPerMillion",
  "cacheUsdPerMillion", "estimatedUsd",
  "mode", "model", "provider", "code", "outcome", "finishReason",
  "providerSend", "checkpointId", "step", "summaryVersion",
  "toolName", "toolCallId", "decisionSource", "errorKind",
  "attemptId", "targetCriterion", "cacheTokens", "reasoningTokens",
  "promptTokensCached", "completionTokensReasoning",
  # E4 estimate↔usage gap (scalars only; no free-text payloads):
  "estimatedPromptTokens", "estimatorId",
  "estimateGapPromptTokens", "estimateOverReportedBp",
  # Structured correlation / machine event names (not free-text payloads):
  "event", "actionId", "parentActionId", "runId", "sessionId",
  "status", "businessStatus", "suspensionCode", "policy", "source",
  "reservedActionId", "reservedInferenceAttempt", "decisionKey",
  "stepName", "legacyState", "providerInvoked",
  "phase", "transmission", "form", "expectsTools", "organization",
  "finalObjectStatus", "finalObjectLevel", "finalObjectContract", "finalObjectReceiptCount"
]

proc projectDiagnosticAttributes*(attrs: JsonNode): JsonNode =
  ## Copies only allowlisted scalar attribute keys. Unknown / free-text keys
  ## (including `arguments`, nested payloads, and denial reasons) are omitted.
  result = newJObject()
  if attrs == nil or attrs.kind != JObject:
    return
  for key in DiagnosticSafeAttrKeys:
    if not attrs.hasKey(key):
      continue
    let v = attrs[key]
    if v.kind in {JString, JInt, JFloat, JBool, JNull}:
      result[key] = copy(v)
  if attrs{"toolResultObservation"}.getStr in ["unobserved", "succeeded", "failed"]:
    result["toolResultObservation"] = attrs["toolResultObservation"].copy()
  if attrs.hasKey("diagnosticCode"):
    let code = attrs["diagnosticCode"].getStr()
    result["diagnosticCode"] = %(if code in ["tool_forbidden", "wrong_tool",
      "cognitive_input_limit", "invalid_json", "invalid_argument_type", "invalid_arguments",
      "cognitive_method_denied", "cognitive_not_admitted", "tool_call_budget_exhausted",
      "missing_argument", "approval_mismatch", "sudo_auth_required", "mandate_denied",
      "permission_denied", "normalization_size_limit", "invalid_envelope",
      "duplicate_argument", "unsupported_final_schema"]: code else: "other")
  if attrs.hasKey("denialStage"):
    let stage = attrs["denialStage"].getStr()
    if stage in ["presentation", "argument_contract", "argument_authorizer",
        "technical_validator", "cognitive_supervisor", "mandate", "hook"]:
      result["denialStage"] = %stage
  if attrs{"contractCategories"} != nil and attrs["contractCategories"].kind == JArray:
    var categories = newJArray()
    for entry in attrs["contractCategories"]:
      if entry.kind == JString and entry.getStr in ArgumentContractCategories and entry notin categories:
        categories.add(entry.copy())
    if categories.len > 0: result["contractCategories"] = categories
  if attrs{"contractTurns"} != nil and attrs["contractTurns"].kind == JInt and
      attrs["contractTurns"].getBiggestInt in 0..4:
    result["contractTurns"] = attrs["contractTurns"].copy()
  if attrs{"stage"}.getStr == "normalization" and
      attrs{"rule"}.getStr == "arguments.canonical_integer":
    result["stage"] = %"normalization"
    result["rule"] = %"arguments.canonical_integer"
    if attrs{"status"}.getStr in ["validated","refused"]:
      result["status"] = attrs["status"].copy()
  if attrs.hasKey("denial") and attrs["denial"].kind == JObject:
    let d = attrs["denial"]
    var safeDenial = newJObject()
    for dk in ["denied", "scope", "code"]:
      if d.hasKey(dk) and d[dk].kind in {JString, JInt, JFloat, JBool, JNull}:
        safeDenial[dk] = copy(d[dk])
    if safeDenial.len > 0:
      result["denial"] = safeDenial

proc projectDiagnosticMessage*(ev: JournalEvent, mode: DiagnosticExportMode): string =
  ## Metadata mode never echoes free-text messages (prompts, replies, raw errors).
  if mode == demFull:
    return ev.message
  return ""

proc usageToDiagnosticJson(usage: TokenUsage): JsonNode =
  ## Preserves declared zeros; `isReported` distinguishes absent vs explicit zero.
  ## Cache/reasoning are included only when reported and provided (>0 or explicit).
  result = %*{
    "promptTokens": usage.promptTokens,
    "completionTokens": usage.completionTokens,
    "totalTokens": usage.totalTokens
  }
  storeCounterPresence(result, usage)
  if usage.isReported:
    result["isReported"] = %true
    if usage.cacheTokens > 0:
      result["cacheTokens"] = %usage.cacheTokens
    if usage.reasoningTokens > 0:
      result["reasoningTokens"] = %usage.reasoningTokens

proc eventToJson*(ev: JournalEvent): JsonNode =
  ## Full-fidelity canonical JSON for `StorageBackend` persistence and resume.
  ## Export sinks must use `eventToDiagnosticJson` instead.
  let startMs =
    if ev.durationMs > 0 and ev.timestampMs >= ev.durationMs: ev.timestampMs - ev.durationMs
    else: ev.timestampMs
  %*{
    "schemaVersion": ev.schemaVersion,
    "seqNo": ev.seqNo,
    "eventId": ev.eventId,
    "timestampMs": ev.timestampMs,
    "startTimeUnixMs": startMs,
    "endTimeUnixMs": ev.timestampMs,
    "sessionId": ev.sessionId,
    "runId": ev.runId,
    "traceId": (if ev.runId.len > 0: ev.runId else: ev.sessionId),
    "actionId": ev.actionId,
    "spanId": (if ev.actionId.len > 0: ev.actionId else: ev.eventId),
    "parentActionId": ev.parentActionId,
    "parentSpanId": ev.parentActionId,
    "kind": $ev.kind,
    "name": $ev.kind,
    "durationMs": ev.durationMs,
    "usage": usageToDiagnosticJson(ev.usage),
    "manifestId": ev.manifestId,
    "artifactId": ev.artifactId,
    "message": ev.message,
    "attributes": (if ev.attributes != nil: ev.attributes else: newJObject())
  }

proc eventToDiagnosticJson*(
  ev: JournalEvent,
  mode: DiagnosticExportMode = demMetadata
): JsonNode =
  ## Export projection. Never mutates `ev` or its attribute node.
  ## `diagnosticMode` distinguishes projected vs full payloads; absent marker on
  ## historical rows is treated as full-fidelity (pre-lot-4).
  if mode == demFull:
    result = eventToJson(ev)
    result["diagnosticMode"] = %"full"
    return
  let startMs =
    if ev.durationMs > 0 and ev.timestampMs >= ev.durationMs: ev.timestampMs - ev.durationMs
    else: ev.timestampMs
  result = %*{
    "schemaVersion": ev.schemaVersion,
    "seqNo": ev.seqNo,
    "eventId": ev.eventId,
    "timestampMs": ev.timestampMs,
    "startTimeUnixMs": startMs,
    "endTimeUnixMs": ev.timestampMs,
    "sessionId": ev.sessionId,
    "runId": ev.runId,
    "traceId": (if ev.runId.len > 0: ev.runId else: ev.sessionId),
    "actionId": ev.actionId,
    "spanId": (if ev.actionId.len > 0: ev.actionId else: ev.eventId),
    "parentActionId": ev.parentActionId,
    "parentSpanId": ev.parentActionId,
    "kind": $ev.kind,
    "name": $ev.kind,
    "durationMs": ev.durationMs,
    "usage": usageToDiagnosticJson(ev.usage),
    "manifestId": ev.manifestId,
    "artifactId": ev.artifactId,
    "message": projectDiagnosticMessage(ev, mode),
    "attributes": projectDiagnosticAttributes(ev.attributes),
    "diagnosticMode": "metadata"
  }

proc payloadDiagnosticMode*(node: JsonNode): string =
  ## Returns "metadata", "full", or "" when the marker is absent (legacy full).
  if node == nil or node.kind != JObject:
    return ""
  return node{"diagnosticMode"}.getStr("").strip()

proc isMetadataProjectedPayload*(node: JsonNode): bool =
  payloadDiagnosticMode(node) == "metadata"

proc isOperationallyCompletePayload*(node: JsonNode): bool =
  ## Missing marker (pre-projection histories) and explicit `full` are resumable.
  not isMetadataProjectedPayload(node)

proc parseEventKind*(s: string): JournalEventKind =
  for k in JournalEventKind:
    if $k == s:
      return k
  return jekRunStarted

proc eventFromJson*(node: JsonNode): JournalEvent =
  let usage = readStoredUsage(node{"usage"})
  let rawKind =
    if node.hasKey("kind") and node["kind"].kind == JString: node["kind"].getStr("jekRunStarted")
    else: node{"name"}.getStr("jekRunStarted")
  let ts =
    if node.hasKey("timestampMs"): node["timestampMs"].getBiggestInt()
    elif node.hasKey("endTimeUnixMs"): node["endTimeUnixMs"].getBiggestInt()
    else: 0'i64
  JournalEvent(
    schemaVersion: node{"schemaVersion"}.getInt(CurrentStorageSchemaVersion),
    seqNo: (if node.hasKey("seqNo"): node["seqNo"].getBiggestInt() else: 0'i64),
    eventId: node{"eventId"}.getStr(""),
    timestampMs: ts,
    sessionId: node{"sessionId"}.getStr(""),
    runId: node{"runId"}.getStr(""),
    actionId: node{"actionId"}.getStr(""),
    parentActionId: (
      if node.hasKey("parentActionId"): node["parentActionId"].getStr("")
      else: node{"parentSpanId"}.getStr("")
    ),
    kind: parseEventKind(rawKind),
    durationMs: (if node.hasKey("durationMs"): node["durationMs"].getBiggestInt() else: 0'i64),
    usage: usage,
    manifestId: node{"manifestId"}.getStr(""),
    artifactId: node{"artifactId"}.getStr(""),
    message: node{"message"}.getStr(""),
    attributes: (if node.hasKey("attributes"): node["attributes"] else: newJObject()),
    diagnosticMode: payloadDiagnosticMode(node)
  )

proc collectProjectedResumeGaps*(events: openArray[JournalEvent]): seq[string] =
  ## Action ids that reached `asStartedIndeterminate` without recoverable arguments
  ## because their source events were metadata-projected.
  var argsByAction = initTable[string, string]()
  var projectedToolAction = initTable[string, bool]()
  var started: seq[string] = @[]
  for ev in events:
    if ev.actionId.len == 0:
      continue
    let attrs = if ev.attributes != nil and ev.attributes.kind == JObject: ev.attributes else: newJObject()
    if ev.kind in {jekToolRequested, jekToolStarted}:
      if ev.diagnosticMode == "metadata":
        projectedToolAction[ev.actionId] = true
      let args = attrs{"arguments"}.getStr("")
      if args.len > 0:
        argsByAction[ev.actionId] = args
      elif ev.diagnosticMode == "metadata":
        # Explicit empty after projection — mark gap candidate
        if not argsByAction.hasKey(ev.actionId):
          argsByAction[ev.actionId] = ""
    if ev.kind == jekToolStarted:
      started.add(ev.actionId)
  result = @[]
  for aid in started:
    let args = argsByAction.getOrDefault(aid, "")
    let wasProjected = projectedToolAction.getOrDefault(aid, false)
    if wasProjected and args.len == 0:
      if aid notin result:
        result.add(aid)

proc assertEventsAllowOperationalResume*(events: openArray[JournalEvent]) =
  ## Fails closed before any reconciliation/re-execution when projected SQL events
  ## cannot restore indeterminate tool arguments.
  let gaps = collectProjectedResumeGaps(events)
  if gaps.len > 0:
    raiseCheckpointError(
      ckProjectedIncomplete,
      SqlProjectedIncompleteCode & ": SQL journal events for action(s) [" &
        gaps.join(", ") &
        "] were stored with demMetadata and lack arguments required for operational resume."
    )

proc checkpointToJson*(cp: RunCheckpoint): JsonNode =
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

proc checkpointFromJson*(node: JsonNode): RunCheckpoint =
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

proc applyEventToActionTable*(j: ExecutionJournal, ev: JournalEvent) =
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
    rec.traceId = attrs{"invocationTrace"}.getStr
    if rec.traceId.len > 0:
      rec.intentSeq = ev.seqNo
      j.invocationTraces[ev.runId] = rec.traceId
      rec.idempotencyKey = sha256Hex($( %[rec.traceId, $rec.intentSeq]))
    rec.effectContractId = attrs{"effectContractId"}.getStr
    rec.effectArguments = attrs{"effectArguments"}.getStr
    rec.effectClass = attrs{"effectClass"}.getStr
    rec.effectWitness = attrs{"effectWitness"}.getStr
    rec.effectSkipped = attrs{"effectSkipped"}.getBool
    j.actions[ev.actionId] = rec
  of jekToolEffectRecorded:
    if j.actions.hasKey(ev.actionId):
      var rec = j.actions[ev.actionId]
      if rec.state == asStartedIndeterminate and (rec.effectContractId.len > 0 or rec.effectClass == "teOpaque"):
        rec.effectRecorded = true
        rec.effectReceiptId = ev.artifactId
        j.actions[ev.actionId] = rec
  of jekToolEffectConfirmed:
    if j.actions.hasKey(ev.actionId):
      var rec = j.actions[ev.actionId]
      if rec.state == asStartedIndeterminate and rec.effectRecorded and
          rec.effectContractId.len > 0 and attrs{"proof"}.getStr.strip().len > 0:
        rec.effectConfirmed = true
        rec.effectEvidence = attrs{"proof"}.getStr
        rec.effectOutcome = attrs{"state"}.getStr("epsPresent")
        j.actions[ev.actionId] = rec
  of jekToolCompleted:
    if j.actions.hasKey(ev.actionId):
      var rec = j.actions[ev.actionId]
      if rec.effectContractId.len > 0 and not rec.effectConfirmed: return
      rec.state = asCompleted
      rec.artifactId = ev.artifactId
      rec.endedAtMs = ev.timestampMs
      rec.durationMs = ev.durationMs
      rec.detail = ev.message
      j.actions[ev.actionId] = rec
  of jekToolDenied:
    if j.actions.hasKey(ev.actionId):
      var rec = j.actions[ev.actionId]
      if rec.effectContractId.len > 0 and rec.state == asStartedIndeterminate: return
      rec.state = asDenied
      rec.endedAtMs = ev.timestampMs
      rec.durationMs = ev.durationMs
      rec.detail = ev.message
      j.actions[ev.actionId] = rec
  of jekToolFailed:
    if j.actions.hasKey(ev.actionId):
      var rec = j.actions[ev.actionId]
      if rec.effectContractId.len > 0 and rec.state == asStartedIndeterminate: return
      rec.state = asFailed
      rec.endedAtMs = ev.timestampMs
      rec.durationMs = ev.durationMs
      rec.detail = ev.message
      j.actions[ev.actionId] = rec
  of jekActionReconciled:
    if j.actions.hasKey(ev.actionId):
      var rec = j.actions[ev.actionId]
      if rec.effectContractId.len > 0 and not rec.effectConfirmed: return
      rec.state = asReconciled
      rec.endedAtMs = ev.timestampMs
      rec.detail = ev.message
      j.actions[ev.actionId] = rec
  else:
    discard

# ── Constructors, Recovery & Sink Management ──

proc addSink*(j: ExecutionJournal, sink: JournalSink) =
  if j != nil and sink != nil and sink notin j.sinks:
    j.sinks.add(sink)

proc addListener*(j: ExecutionJournal, listener: JournalListener) =
  if j != nil and listener != nil:
    j.listeners.add(listener)

proc removeListener*(j: ExecutionJournal, listener: JournalListener) =
  ## Detaches one listener by identity. Does not cancel an in-flight run.
  if j == nil or listener == nil:
    return
  var kept: seq[JournalListener] = @[]
  for item in j.listeners:
    if item != listener:
      kept.add(item)
  j.listeners = kept

proc projectEventForObservation*(ev: JournalEvent, projection: ObservationProjection): JournalEvent =
  ## Returns a listener-safe copy. Attributes are deep-copied so observers cannot
  ## mutate the durable in-memory journal event through a shared JsonNode.
  result = ev
  case projection
  of opFull:
    result.attributes = if ev.attributes != nil: copy(ev.attributes) else: newJObject()
  of opPresentation:
    result.message = projectDiagnosticMessage(ev, demMetadata)
    result.attributes = projectDiagnosticAttributes(ev.attributes)

proc subscribeListener*(
  j: ExecutionJournal,
  listener: JournalListener,
  projection: ObservationProjection = opPresentation
): ObservationSubscription =
  ## Registers a closable subscription. Prefer this over raw `addListener` for hosts.
  if j == nil or listener == nil:
    raise newException(ValueError, "subscribeListener requires a journal and listener")
  let wrapped = proc(ev: JournalEvent) =
    listener(projectEventForObservation(ev, projection))
  result = ObservationSubscription(
    journal: j, listener: wrapped, projection: projection, active: true)
  j.addListener(wrapped)

proc close*(sub: ObservationSubscription) =
  ## Stops delivering events to this observer. Does not cancel the run.
  if sub == nil or not sub.active:
    return
  if sub.journal != nil:
    sub.journal.removeListener(sub.listener)
  sub.active = false
  sub.listener = nil
  sub.journal = nil

proc flushSinks*(j: ExecutionJournal) =
  if j == nil:
    return
  for sink in j.sinks:
    if sink != nil and sink.enabled:
      if sink.mode == jsmStrict:
        sink.flush()
      else:
        try:
          sink.flush()
        except CatchableError:
          discard

proc closeSinks*(j: ExecutionJournal) =
  if j == nil:
    return
  for sink in j.sinks:
    if sink != nil:
      if sink.mode == jsmStrict:
        sink.close()
      else:
        try:
          sink.close()
        except CatchableError:
          discard

proc hasJournalState*(j: ExecutionJournal): bool =
  j != nil and (
    j.events.len > 0 or
    j.actions.len > 0 or
    j.checkpoints.len > 0 or
    j.nextRunNum > 0 or
    j.nextActionNum > 0 or
    j.nextEventNum > 0 or
    j.nextCheckpointNum > 0
  )

proc hasPinnedSessionId*(j: ExecutionJournal): bool =
  j != nil and j.sessionId.strip().len > 0 and j.sessionId != "default" and
  j.sessionId != j.initialAutoSessionId

proc bindImportedSessionId*(j: ExecutionJournal, sid: string) =
  if j != nil and sid.strip().len > 0:
    j.sessionId = sid.strip()
    j.initialAutoSessionId = ""

proc sameActionRecord*(a, b: ActionRecord): bool =
  let sidA = a.sessionId.strip()
  let sidB = b.sessionId.strip()
  (sidA.len == 0 or sidB.len == 0 or sidA == sidB) and
  a.actionId == b.actionId and
  a.parentActionId == b.parentActionId and
  a.runId == b.runId and
  a.toolCallId == b.toolCallId and
  a.toolName == b.toolName and
  a.arguments == b.arguments and
  a.intentSeq == b.intentSeq and a.traceId == b.traceId and
  a.idempotencyKey == b.idempotencyKey and a.effectContractId == b.effectContractId and
  a.effectClass == b.effectClass and a.effectWitness == b.effectWitness and
  a.effectSkipped == b.effectSkipped and a.effectOutcome == b.effectOutcome and
  a.effectArguments == b.effectArguments and a.effectRecorded == b.effectRecorded and
  a.effectConfirmed == b.effectConfirmed and a.effectReceiptId == b.effectReceiptId and
  a.effectEvidence == b.effectEvidence and
  a.state == b.state and
  a.artifactId == b.artifactId and
  a.startedAtMs == b.startedAtMs and
  a.endedAtMs == b.endedAtMs and
  a.durationMs == b.durationMs and
  a.detail == b.detail

proc newExchangeCaptureStore*(path: string = ""): ExchangeCaptureStore =
  ExchangeCaptureStore(records: @[], path: path.strip())

proc recordExchangeCapture*(
  store: ExchangeCaptureStore,
  runId: string,
  attemptId: string,
  requestBody: string,
  responseBody: string,
  httpCode: int = 0,
  timestampMs: int64 = 0,
  sessionId: string = "",
  outcome: string = "sent"
) =
  ## Appends one private exchange. Does not touch journal events or sinks.
  ## `outcome` must be `sent` or `unknown` — refused pre-POST attempts are omitted.
  if store == nil:
    return
  let oc = outcome.strip().toLowerAscii()
  if oc == "not_sent" or oc == "notsent":
    return
  let ts = if timestampMs > 0: timestampMs else: nowUnixMs()
  let rec = ExchangeCaptureRecord(
    runId: runId,
    sessionId: sessionId,
    attemptId: attemptId,
    httpCode: httpCode,
    requestBody: requestBody,
    responseBody: responseBody,
    outcome: (if oc == "unknown": "unknown" else: "sent"),
    timestampMs: ts
  )
  store.records.add(rec)
  if store.path.len > 0:
    let parent = parentDir(store.path)
    if parent.len > 0 and not dirExists(parent):
      createDir(parent)
    let f = open(store.path, fmAppend)
    defer: f.close()
    f.write($(%*{
      "runId": rec.runId,
      "sessionId": rec.sessionId,
      "attemptId": rec.attemptId,
      "httpCode": rec.httpCode,
      "outcome": rec.outcome,
      "requestBody": rec.requestBody,
      "responseBody": rec.responseBody,
      "timestampMs": rec.timestampMs
    }) & "\n")

proc attachExchangeCapture*(j: ExecutionJournal, store: ExchangeCaptureStore) =
  ## Explicit operator opt-in for raw exchange retention (distinct from metadata sinks).
  if j != nil:
    j.exchangeCapture = store

proc newExecutionJournal*(
  sessionId: string = "default",
  storage: StorageBackend = nil,
  sinks: openArray[JournalSink] = [],
  listeners: openArray[JournalListener] = []
): ExecutionJournal =
  let autoSid =
    if sessionId.strip().len == 0 or sessionId == "default": sessionId
    else: ""
  result = ExecutionJournal(
    sessionId: sessionId,
    initialAutoSessionId: autoSid,
    storage: storage,
    events: @[],
    actions: initOrderedTable[string, ActionRecord](),
    invocationTraces: initTable[string, string](),
    checkpoints: @[],
    sinks: @[],
    listeners: @[],
    exchangeCapture: nil,
    nextRunNum: 0,
    nextActionNum: 0,
    nextEventNum: 0,
    nextCheckpointNum: 0
  )
  for s in sinks:
    result.addSink(s)
  for l in listeners:
    result.addListener(l)

proc replayHistoricalRecords*(
  j: ExecutionJournal,
  events: openArray[JournalEvent],
  checkpoints: openArray[RunCheckpoint] = []
) =
  ## Reconstructs in-memory journal state (`events`, `actions`, `checkpoints`, sequence counters)
  ## without re-emitting already-recorded historical events to live sinks.
  if j == nil:
    return
  for ev in events:
    j.events.add(ev)
    inc j.nextEventNum
    applyEventToActionTable(j, ev)
    if ev.runId.startsWith("run_"):
      try:
        let n = parseInt(ev.runId[4 .. ^1])
        if n > j.nextRunNum: j.nextRunNum = n
      except ValueError:
        discard
    if ev.actionId.len > 0:
      let pos = ev.actionId.rfind('_')
      if pos >= 0 and pos + 1 < ev.actionId.len:
        try:
          let n = parseInt(ev.actionId[(pos + 1) .. ^1])
          if n > j.nextActionNum: j.nextActionNum = n
        except ValueError:
          discard
  for cp in checkpoints:
    j.checkpoints.add(cp)
    inc j.nextCheckpointNum

proc recoverJournal*(
  sessionId: string,
  storage: StorageBackend,
  sinks: openArray[JournalSink] = [],
  listeners: openArray[JournalListener] = []
): ExecutionJournal =
  ## Replays persisted `srkJournalEvent` and `srkCheckpoint` records from `storage`.
  ## Any tool action that logged `jekToolStarted` without a terminal event remains in
  ## `asStartedIndeterminate` state — explicitly signaling an unknown external side-effect!
  result = newExecutionJournal(sessionId, storage, sinks = sinks, listeners = listeners)
  if storage == nil:
    return

  var evs: seq[JournalEvent] = @[]
  var cps: seq[RunCheckpoint] = @[]
  let recs = storage.listRecords({srkJournalEvent, srkCheckpoint})
  for r in recs:
    case r.kind
    of srkJournalEvent:
      var ev = eventFromJson(r.payload)
      ev.seqNo = r.seqNo
      evs.add(ev)
    of srkCheckpoint:
      cps.add(checkpointFromJson(r.payload))
    else:
      discard
  result.replayHistoricalRecords(evs, cps)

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
  ## Restores an `ActionRecord` imported from a compatible checkpoint and advances
  ## `nextActionNum` / `nextRunNum` so subsequent IDs never collide.
  ## Raises `CheckpointCompatibilityError` before modifying `j.actions` on session
  ## mismatch, uncertain session identity over an existing action, or contradictory record.
  if j == nil or rec.actionId.len == 0:
    return
  let jSid = j.sessionId.strip()
  let recSid = rec.sessionId.strip()
  if recSid.len == 0 and j.actions.hasKey(rec.actionId):
    raiseCheckpointError(
      ckSessionMismatch,
      "Cannot restore action '" & rec.actionId &
      "' with uncertain session identity over existing journal action."
    )
  if recSid.len > 0 and jSid.len > 0 and jSid != "default" and recSid != jSid:
    raiseCheckpointError(
      ckSessionMismatch,
      "Cannot restore action '" & rec.actionId & "' from session '" & recSid &
      "' into journal bound to session '" & jSid & "'."
    )

  var boundRec = rec
  if boundRec.sessionId.strip().len == 0 and jSid.len > 0 and jSid != "default":
    boundRec.sessionId = jSid

  if j.actions.hasKey(boundRec.actionId):
    let existing = j.actions[boundRec.actionId]
    if existing.sessionId.strip().len > 0 and boundRec.sessionId.strip().len > 0 and
       existing.sessionId.strip() != boundRec.sessionId.strip():
      raiseCheckpointError(
        ckSessionMismatch,
        "Existing journal action '" & boundRec.actionId & "' belongs to session '" &
        existing.sessionId & "', incompatible with '" & boundRec.sessionId & "'."
      )
    if not sameActionRecord(existing, boundRec):
      raiseCheckpointError(
        ckInconsistentState,
        "Imported action '" & boundRec.actionId &
        "' conflicts with existing ActionRecord in journal for session '" & jSid & "'."
      )
  else:
    j.actions[boundRec.actionId] = boundRec

  let underscorePos = boundRec.actionId.rfind('_')
  if underscorePos >= 0 and underscorePos + 1 < boundRec.actionId.len:
    try:
      let parsedNum = parseInt(boundRec.actionId[(underscorePos + 1) .. ^1])
      if parsedNum > j.nextActionNum:
        j.nextActionNum = parsedNum
    except ValueError:
      discard
  if boundRec.runId.startsWith("run_"):
    try:
      let parsedRun = parseInt(boundRec.runId[4 .. ^1])
      if parsedRun > j.nextRunNum:
        j.nextRunNum = parsedRun
    except ValueError:
      discard

proc dispatchEventToSinks(j: ExecutionJournal, ev: JournalEvent) =
  for sink in j.sinks:
    if sink.acceptsEvent(ev.kind):
      if sink.mode == jsmStrict:
        sink.writeEvent(ev)
      else:
        try:
          sink.writeEvent(ev)
        except CatchableError:
          discard

  # Snapshot listeners before delivery. Closing a subscription (including self-close
  # inside a callback) replaces `j.listeners`; Nim 2.4 seq iterators assert length
  # stability, so iterating the live sequence can abort the run with a Defect.
  # Semantics: the snapshot is fixed at emit time — listeners added during this
  # notification are not invoked for the current event; closed ones are skipped.
  let listenersSnapshot = j.listeners
  for listener in listenersSnapshot:
    if listener == nil or listener notin j.listeners:
      continue
    try:
      # Always hand a deep-copied attributes node so a listener cannot mutate the
      # durable in-memory event (or subsequent listeners) via a shared JsonNode.
      var view = ev
      view.attributes = if ev.attributes != nil: copy(ev.attributes) else: newJObject()
      listener(view)
    except CatchableError:
      discard

proc dispatchCheckpointToSinks(j: ExecutionJournal, cp: RunCheckpoint) =
  for sink in j.sinks:
    if sink != nil and sink.enabled:
      if sink.mode == jsmStrict:
        sink.writeCheckpoint(cp)
      else:
        try:
          sink.writeCheckpoint(cp)
        except CatchableError:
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

  if kind == jekToolStarted:
    # An unguessable namespace per run, persisted with each original intent.
    # Storage assigns the canonical seqNo; replay derives the same key.
    ev.attributes = ev.attributes.copy()
    if not j.invocationTraces.hasKey(runId):
      j.invocationTraces[runId] = newProviderSendId("trace")
    ev.attributes["invocationTrace"] = %j.invocationTraces[runId]
  if j.storage != nil:
    # Propagates `StorageError` directly when durable backend fails!
    let stored = j.storage.appendRecord(srkJournalEvent, evId, eventToJson(ev), ts)
    ev.seqNo = stored.seqNo

  j.events.add(ev)
  applyEventToActionTable(j, ev)
  j.dispatchEventToSinks(ev)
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
  if j.actions.hasKey(actionId):
    let rec = j.actions[actionId]
    if rec.effectContractId.len > 0 and not rec.effectConfirmed:
      raise newException(ValueError, "Effect requires independent confirmation before reconciliation")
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
  j.dispatchCheckpointToSinks(cp)

  discard j.emitEvent(
    kind = jekCheckpointSaved,
    runId = runId,
    manifestId = lastManifestId,
    message = "Checkpoint " & cpId & " at step " & $step,
    attributes = %*{"checkpointId": cpId, "step": step, "summaryVersion": summaryVersion}
  )
  return cp

proc computeDiagnostics*(journal: ExecutionJournal): DiagnosticSummary =
  ## Aggregates latencies, token consumption, compactions, artifacts, and indeterminate actions.
  result = DiagnosticSummary()
  if journal == nil:
    return

  for ev in journal.events:
    case ev.kind
    of jekRunStarted:
      inc result.totalRuns
    of jekRunCompleted:
      inc result.completedRuns
      result.totalDurationMs += ev.durationMs
    of jekRunFailed:
      inc result.failedRuns
      result.totalDurationMs += ev.durationMs
    of jekInferenceCompleted:
      inc result.inferenceCount
      result.inferenceDurationMs += ev.durationMs
      result.totalUsage += ev.usage
    of jekCompactionCompleted:
      inc result.compactionCount
      result.compactionUsage += ev.usage
      result.totalUsage += ev.usage
    of jekCompactionFallback:
      inc result.compactionFallbackCount
    of jekToolCompleted:
      inc result.toolCallCount
      result.toolDurationMs += ev.durationMs
      if ev.artifactId.len > 0:
        inc result.artifactsCreatedCount
    of jekToolDenied:
      inc result.deniedToolCount
    of jekToolFailed:
      inc result.failedToolCount
    else:
      discard

  result.indeterminateActionCount = journal.indeterminateActions().len
