## nimagent - Local Console & JSONL Sinks for `ExecutionJournal`
## =============================================================
## Pure presentation and local JSONL file sinks implementing `JournalSink`.
## - Zero separate event collector, zero global file-logger state.
## - Export serialization uses `eventToDiagnosticJson` (default `demMetadata`).

import std/[terminal, times, os, json, strutils]
import ./errors
import ./journal

export journal

type
  LogLevel* = enum
    lvlDebug, lvlInfo, lvlAction, lvlAgent, lvlError

  ConsoleJournalSink* = ref object of JournalSink
    agentName*: string

  JsonlJournalSink* = ref object of JournalSink
    filepath*: string

var minLogLevel* = lvlInfo
var enableConsoleLog* = true

proc setLogLevel*(level: LogLevel) =
  minLogLevel = level

proc logMessage*(level: LogLevel, agentName, message: string) =
  if not enableConsoleLog or level < minLogLevel:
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

  try:
    styledEcho fgBlack, styleDim, timeStr, " ", color, styleBright, prefix,
      " [", agentName, "] ", fgDefault, message
  except CatchableError:
    echo timeStr, " ", prefix, " [", agentName, "] ", message

# ── Console Formatting Helpers ──

proc traceDebug*(agentName, message: string) = logMessage(lvlDebug, agentName, message)
proc traceInfo*(agentName, message: string) = logMessage(lvlInfo, agentName, message)
proc traceAction*(agentName, message: string) = logMessage(lvlAction, agentName, message)
proc traceAgent*(agentName, title, content: string) = logMessage(lvlAgent, agentName, title & ": " & content)
proc traceError*(agentName, message: string) = logMessage(lvlError, agentName, message)

# ── `ConsoleJournalSink` (`JournalSink` implementation) ──

proc newConsoleSink*(
  agentName: string = "NimAgent",
  enabled: bool = true,
  minKindFilter: set[JournalEventKind] = {},
  exportMode: DiagnosticExportMode = demMetadata
): ConsoleJournalSink =
  ConsoleJournalSink(
    name: "console",
    mode: jsmBestEffort,
    enabled: enabled,
    minKindFilter: minKindFilter,
    exportMode: exportMode,
    agentName: agentName
  )

method writeEvent*(sink: ConsoleJournalSink, ev: JournalEvent) =
  if sink == nil or not sink.enabled:
    return
  let msg = projectDiagnosticMessage(ev, sink.exportMode)
  let kindLabel = $ev.kind
  case ev.kind
  of jekRunStarted:
    traceInfo(sink.agentName, "[run=" & ev.runId & "] " & (if msg.len > 0: msg else: kindLabel))
  of jekContextBuilt:
    traceDebug(sink.agentName, "[run=" & ev.runId & " manifest=" & ev.manifestId & "] " &
      (if msg.len > 0: msg else: kindLabel))
  of jekCompactionCompleted:
    traceAction(sink.agentName, "[run=" & ev.runId & "] Compaction completed" &
      (if msg.len > 0: ": " & msg else: ""))
  of jekCompactionFallback:
    traceError(sink.agentName, "[run=" & ev.runId & "] Compaction fallback" &
      (if msg.len > 0: ": " & msg else: ""))
  of jekInferenceCompleted:
    traceAgent(sink.agentName, "Inference (" & $ev.durationMs & "ms)",
      (if msg.len > 0: msg else: kindLabel))
  of jekInferenceFailed, jekToolFailed, jekRunFailed:
    traceError(sink.agentName, "[run=" & ev.runId & "] " & (if msg.len > 0: msg else: kindLabel))
  of jekToolStarted:
    traceAction(sink.agentName, "[act=" & ev.actionId & "] " & (if msg.len > 0: msg else: kindLabel))
  of jekToolDenied:
    traceInfo(sink.agentName, "[act=" & ev.actionId & " DENIED] " & (if msg.len > 0: msg else: kindLabel))
  of jekPolicyDecision:
    traceDebug(sink.agentName, "[run=" & ev.runId & " policy] " & (if msg.len > 0: msg else: kindLabel))
  of jekStepVerified:
    traceAction(sink.agentName, "[run=" & ev.runId & " verified] " & (if msg.len > 0: msg else: kindLabel))
  of jekPolicyFallback:
    traceError(sink.agentName, "[run=" & ev.runId & " FALLBACK] " & (if msg.len > 0: msg else: kindLabel))
  of jekTaskSuspended:
    traceInfo(sink.agentName, "[run=" & ev.runId & " SUSPENDED] " & (if msg.len > 0: msg else: kindLabel))
  of jekActionReconciled:
    traceAction(sink.agentName, "[act=" & ev.actionId & " RECONCILED] " & (if msg.len > 0: msg else: kindLabel))
  of jekConfigUpdated:
    traceInfo(sink.agentName, "[CONFIG] " & (if msg.len > 0: msg else: kindLabel))
  of jekPlanGenerated:
    traceAgent(sink.agentName, "Generated Plan", (if msg.len > 0: msg else: kindLabel))
  of jekRunCompleted:
    traceInfo(sink.agentName, "[run=" & ev.runId & " done in " & $ev.durationMs & "ms] " &
      (if msg.len > 0: msg else: kindLabel))
  else:
    discard

# ── `JsonlJournalSink` (`JournalSink` implementation) ──

proc newJsonlSink*(
  filepath: string,
  mode: JournalSinkMode = jsmBestEffort,
  enabled: bool = true,
  minKindFilter: set[JournalEventKind] = {},
  exportMode: DiagnosticExportMode = demMetadata
): JsonlJournalSink =
  JsonlJournalSink(
    name: "jsonl",
    mode: mode,
    enabled: enabled and filepath.strip().len > 0,
    minKindFilter: minKindFilter,
    exportMode: exportMode,
    filepath: filepath.strip()
  )

method writeEvent*(sink: JsonlJournalSink, ev: JournalEvent) =
  if sink == nil or not sink.enabled or sink.filepath.len == 0:
    return
  try:
    let parent = parentDir(sink.filepath)
    if parent.len > 0 and not dirExists(parent):
      createDir(parent)
    let f = open(sink.filepath, fmAppend)
    defer: f.close()
    f.write($eventToDiagnosticJson(ev, sink.exportMode) & "\n")
  except CatchableError as e:
    if sink.mode == jsmStrict:
      raise newException(StorageError, "JsonlJournalSink write failed for '" & sink.filepath & "': " & e.msg)

proc formatEventAsOtelJson*(
  ev: JournalEvent,
  mode: DiagnosticExportMode = demMetadata
): JsonNode {.inline.} =
  ## Diagnostic / OTEL-aligned export. Defaults to metadata projection.
  eventToDiagnosticJson(ev, mode)

proc exportJsonl*(
  journal: ExecutionJournal,
  filepath: string,
  mode: DiagnosticExportMode = demMetadata
) =
  ## Exports journal events to JSONL. Default `demMetadata` omits free-text payloads;
  ## pass `demFull` for an explicit recipe/investigation dump. Does not mutate events.
  if journal == nil:
    return
  let parent = parentDir(filepath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  let f = open(filepath, fmWrite)
  defer: f.close()
  for ev in journal.events:
    f.write($eventToDiagnosticJson(ev, mode) & "\n")
