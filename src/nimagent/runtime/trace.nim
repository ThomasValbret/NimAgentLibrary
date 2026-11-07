## nimagent - Local Console & JSONL Sinks for `ExecutionJournal`
## =============================================================
## Pure presentation and local JSONL file sinks implementing `JournalSink`.
## - Zero separate event collector, zero global file-logger state, and zero
##   duplicated JSON serialization (delegates directly to `journal.eventToJson`).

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
  minKindFilter: set[JournalEventKind] = {}
): ConsoleJournalSink =
  ConsoleJournalSink(
    name: "console",
    mode: jsmBestEffort,
    enabled: enabled,
    minKindFilter: minKindFilter,
    agentName: agentName
  )

method writeEvent*(sink: ConsoleJournalSink, ev: JournalEvent) =
  if sink == nil or not sink.enabled:
    return
  case ev.kind
  of jekRunStarted:
    traceInfo(sink.agentName, "[run=" & ev.runId & "] " & ev.message)
  of jekContextBuilt:
    traceDebug(sink.agentName, "[run=" & ev.runId & " manifest=" & ev.manifestId & "] " & ev.message)
  of jekCompactionCompleted:
    traceAction(sink.agentName, "[run=" & ev.runId & "] Compaction completed: " & ev.message)
  of jekCompactionFallback:
    traceError(sink.agentName, "[run=" & ev.runId & "] Compaction fallback: " & ev.message)
  of jekInferenceCompleted:
    traceAgent(sink.agentName, "Inference (" & $ev.durationMs & "ms)", ev.message)
  of jekInferenceFailed, jekToolFailed, jekRunFailed:
    traceError(sink.agentName, "[run=" & ev.runId & "] " & ev.message)
  of jekToolStarted:
    traceAction(sink.agentName, "[act=" & ev.actionId & "] " & ev.message)
  of jekToolDenied:
    traceInfo(sink.agentName, "[act=" & ev.actionId & " DENIED] " & ev.message)
  of jekPolicyDecision:
    traceDebug(sink.agentName, "[run=" & ev.runId & " policy] " & ev.message)
  of jekStepVerified:
    traceAction(sink.agentName, "[run=" & ev.runId & " verified] " & ev.message)
  of jekPolicyFallback:
    traceError(sink.agentName, "[run=" & ev.runId & " FALLBACK] " & ev.message)
  of jekTaskSuspended:
    traceInfo(sink.agentName, "[run=" & ev.runId & " SUSPENDED] " & ev.message)
  of jekActionReconciled:
    traceAction(sink.agentName, "[act=" & ev.actionId & " RECONCILED] " & ev.message)
  of jekConfigUpdated:
    traceInfo(sink.agentName, "[CONFIG] " & ev.message)
  of jekPlanGenerated:
    traceAgent(sink.agentName, "Generated Plan", ev.message)
  of jekRunCompleted:
    traceInfo(sink.agentName, "[run=" & ev.runId & " done in " & $ev.durationMs & "ms] " & ev.message)
  else:
    discard

# ── `JsonlJournalSink` (`JournalSink` implementation) ──

proc newJsonlSink*(
  filepath: string,
  mode: JournalSinkMode = jsmBestEffort,
  enabled: bool = true,
  minKindFilter: set[JournalEventKind] = {}
): JsonlJournalSink =
  JsonlJournalSink(
    name: "jsonl",
    mode: mode,
    enabled: enabled and filepath.strip().len > 0,
    minKindFilter: minKindFilter,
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
    f.write($eventToJson(ev) & "\n")
  except CatchableError as e:
    if sink.mode == jsmStrict:
      raise newException(StorageError, "JsonlJournalSink write failed for '" & sink.filepath & "': " & e.msg)

proc formatEventAsOtelJson*(ev: JournalEvent): JsonNode {.inline.} =
  ## Alias delegating directly to the single canonical `journal.eventToJson`.
  eventToJson(ev)

proc exportJsonl*(journal: ExecutionJournal, filepath: string) =
  ## Exports all structured journal events to a JSONL file using `journal.eventToJson`.
  if journal == nil:
    return
  let parent = parentDir(filepath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  let f = open(filepath, fmWrite)
  defer: f.close()
  for ev in journal.events:
    f.write($eventToJson(ev) & "\n")
