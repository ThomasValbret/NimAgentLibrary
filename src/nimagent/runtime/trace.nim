## nimagent - Runtime Tracing & Logging
## Unified tracing module with optional console display and opt-in file persistence.

import std/[terminal, times, os]

type LogLevel* = enum
  lvlDebug, lvlInfo, lvlAction, lvlAgent, lvlError

var minLogLevel* = lvlInfo
var logDirectory* = "logs"
var enableConsoleLog* = true
var enableFileLog* = false   ## Opt-in only via initLogger(fileLog = true)
var sessionLogFile*: string = ""

proc initLogger*(dir: string = "logs", fileLog: bool = true) =
  ## Initializes the logging system.
  ## Creates `dir/` and a session log file only when `fileLog == true`.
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

  case level:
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

# ── Public API (short aliases) ──

proc traceDebug*(agentName, message: string) = logMessage(lvlDebug, agentName, message)
proc traceInfo*(agentName, message: string) = logMessage(lvlInfo, agentName, message)
proc traceAction*(agentName, message: string) = logMessage(lvlAction, agentName, message)
proc traceAgent*(agentName, title, content: string) = logMessage(lvlAgent, agentName, title & ": " & content)
proc traceError*(agentName, message: string) = logMessage(lvlError, agentName, message)

proc traceAgentToFile*(agentName: string, title: string, content: string) =
  ## Appends a markdown trace entry for a specific agent when file logging is enabled.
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
