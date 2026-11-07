## nimagent - Diagnostic Presentation, JSONL Exporter & Telemetry Stats
## ====================================================================
## Consumes structured operational events from `ExecutionJournal` without
## owning or altering operational memory/recovery state.
## Supports:
## - Readable colored console output (`consoleEnabled`)
## - OpenTelemetry-aligned JSONL span/event export (`exportJsonl` / live `jsonlPath`)
## - Aggregated latency & token cost statistics (`computeDiagnostics`)
## - Backward-compatible `traceInfo` / `traceAction` / `traceAgent` / `traceError` helpers.

import std/[terminal, times, os, json, strutils]
import ../messages
import ./journal

type
  LogLevel* = enum
    lvlDebug, lvlInfo, lvlAction, lvlAgent, lvlError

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

  DiagnosticTracer* = ref object
    agentName*: string
    consoleEnabled*: bool
    jsonlPath*: string

var minLogLevel* = lvlInfo
var logDirectory* = "logs"
var enableConsoleLog* = true
var enableFileLog* = false   ## Opt-in only via initLogger(fileLog = true)
var sessionLogFile*: string = ""

proc initLogger*(dir: string = "logs", fileLog: bool = true) =
  ## Initializes legacy file logging only when `fileLog == true`.
  logDirectory = dir
  enableFileLog = fileLog
  if enableFileLog:
    try:
      createDir(logDirectory)
      let timeStr = now().format("yyyy-MM-dd") & "_" & now().format("HH-mm-ss")
      sessionLogFile = logDirectory / "session_" & timeStr & ".log"
    except CatchableError:
      enableFileLog = false

proc setLogLevel*(level: LogLevel) =
  minLogLevel = level

proc logMessage*(level: LogLevel, agentName, message: string) =
  if level < minLogLevel:
    return

  let timeStr = now().format("HH:mm:ss")
  var prefix = ""
  var color = fgWhite

  case level
  of lvlDebug:
    prefix = "[DEBUG]"
    color = fgBlue
  of lvlInfo:
    prefix = "[INFO]"
    color = fgCyan
  of lvlAction:
    prefix = "[ACTION]"
    color = fgMagenta
  of lvlAgent:
    prefix = "[AGENT]"
    color = fgYellow
  of lvlError:
    prefix = "[ERROR]"
    color = fgRed

  if enableConsoleLog:
    try:
      styledEcho fgBlack, styleDim, timeStr, " ", color, styleBright, prefix,
        " [", agentName, "] ", fgDefault, message
    except CatchableError:
      echo timeStr, " ", prefix, " [", agentName, "] ", message

  if enableFileLog:
    try:
      if sessionLogFile == "":
        initLogger(logDirectory, fileLog = true)
      if sessionLogFile != "":
        let plainLog = timeStr & " " & prefix & " [" & agentName & "] " & message & "\n"
        let f = open(sessionLogFile, fmAppend)
        defer: f.close()
        f.write(plainLog)
    except CatchableError:
      discard

# ── Backward-Compatible Public Console Aliases ──

proc traceDebug*(agentName, message: string) = logMessage(lvlDebug, agentName, message)
proc traceInfo*(agentName, message: string) = logMessage(lvlInfo, agentName, message)
proc traceAction*(agentName, message: string) = logMessage(lvlAction, agentName, message)
proc traceAgent*(agentName, title, content: string) = logMessage(lvlAgent, agentName, title & ": " & content)
proc traceError*(agentName, message: string) = logMessage(lvlError, agentName, message)

proc traceAgentToFile*(agentName: string, title: string, content: string) =
  if not enableFileLog:
    return
  try:
    if sessionLogFile == "":
      initLogger(logDirectory, fileLog = true)
    let traceFile = logDirectory / agentName & "_trace.md"
    let f = open(traceFile, fmAppend)
    defer: f.close()
    let timeStr = now().format("HH:mm:ss")
    f.write("### " & timeStr & " - " & title & "\n")
    f.write(content & "\n\n---\n\n")
  except CatchableError:
    discard

# ── Structured OpenTelemetry-Aligned Diagnostic Formatter & JSONL Exporter ──

proc formatEventAsOtelJson*(ev: JournalEvent): JsonNode =
  ## Formats a `JournalEvent` following OpenTelemetry span/event conventions
  ## (`traceId` = `runId`, `spanId` = `actionId`, `parentSpanId`, `durationMs`, `attributes`)
  ## without requiring external OTel SDK dependencies.
  let startMs = if ev.durationMs > 0 and ev.timestampMs >= ev.durationMs: ev.timestampMs - ev.durationMs else: ev.timestampMs
  %*{
    "traceId": (if ev.runId.len > 0: ev.runId else: ev.sessionId),
    "spanId": (if ev.actionId.len > 0: ev.actionId else: ev.eventId),
    "parentSpanId": ev.parentActionId,
    "sessionId": ev.sessionId,
    "eventId": ev.eventId,
    "seqNo": ev.seqNo,
    "name": $ev.kind,
    "startTimeUnixMs": startMs,
    "endTimeUnixMs": ev.timestampMs,
    "durationMs": ev.durationMs,
    "manifestId": ev.manifestId,
    "artifactId": ev.artifactId,
    "message": ev.message,
    "usage": {
      "promptTokens": ev.usage.promptTokens,
      "completionTokens": ev.usage.completionTokens,
      "totalTokens": ev.usage.totalTokens
    },
    "attributes": (if ev.attributes != nil: ev.attributes else: newJObject())
  }

proc newDiagnosticTracer*(
  agentName: string,
  consoleEnabled: bool = true,
  jsonlPath: string = ""
): DiagnosticTracer =
  DiagnosticTracer(
    agentName: agentName,
    consoleEnabled: consoleEnabled,
    jsonlPath: jsonlPath
  )

proc handleJournalEvent*(tracer: DiagnosticTracer, ev: JournalEvent) =
  if tracer == nil:
    return

  if tracer.consoleEnabled:
    case ev.kind
    of jekRunStarted:
      traceInfo(tracer.agentName, "[run=" & ev.runId & "] " & ev.message)
    of jekContextBuilt:
      traceDebug(tracer.agentName, "[run=" & ev.runId & " manifest=" & ev.manifestId & "] " & ev.message)
    of jekCompactionCompleted:
      traceAction(tracer.agentName, "[run=" & ev.runId & "] Compaction completed: " & ev.message)
    of jekCompactionFallback:
      traceError(tracer.agentName, "[run=" & ev.runId & "] Compaction fallback: " & ev.message)
    of jekInferenceCompleted:
      traceAgent(tracer.agentName, "Inference (" & $ev.durationMs & "ms)", ev.message)
    of jekInferenceFailed, jekToolFailed, jekRunFailed:
      traceError(tracer.agentName, "[run=" & ev.runId & "] " & ev.message)
    of jekToolStarted:
      traceAction(tracer.agentName, "[act=" & ev.actionId & "] " & ev.message)
    of jekToolDenied:
      traceInfo(tracer.agentName, "[act=" & ev.actionId & " DENIED] " & ev.message)
    of jekPolicyDecision:
      traceDebug(tracer.agentName, "[run=" & ev.runId & " policy] " & ev.message)
    of jekStepVerified:
      traceAction(tracer.agentName, "[run=" & ev.runId & " verified] " & ev.message)
    of jekPolicyFallback:
      traceError(tracer.agentName, "[run=" & ev.runId & " FALLBACK] " & ev.message)
    of jekTaskSuspended:
      traceInfo(tracer.agentName, "[run=" & ev.runId & " SUSPENDED] " & ev.message)
    of jekActionReconciled:
      traceAction(tracer.agentName, "[act=" & ev.actionId & " RECONCILED] " & ev.message)
    of jekRunCompleted:
      traceInfo(tracer.agentName, "[run=" & ev.runId & " done in " & $ev.durationMs & "ms] " & ev.message)
    else:
      discard

  if tracer.jsonlPath.strip().len > 0:
    # Diagnostic export failures are non-fatal (unlike operational `StorageBackend` errors)
    try:
      let parent = parentDir(tracer.jsonlPath)
      if parent.len > 0 and not dirExists(parent):
        createDir(parent)
      let f = open(tracer.jsonlPath, fmAppend)
      defer: f.close()
      f.write($formatEventAsOtelJson(ev) & "\n")
    except CatchableError:
      discard

proc attachTracer*(journal: ExecutionJournal, tracer: DiagnosticTracer) =
  if journal != nil and tracer != nil:
    journal.addListener(proc(ev: JournalEvent) =
      handleJournalEvent(tracer, ev)
    )

proc exportJsonl*(journal: ExecutionJournal, filepath: string) =
  ## Exports all structured journal events to a JSONL file in OpenTelemetry-aligned span format.
  if journal == nil:
    return
  let parent = parentDir(filepath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  let f = open(filepath, fmWrite)
  defer: f.close()
  for ev in journal.events:
    f.write($formatEventAsOtelJson(ev) & "\n")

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
