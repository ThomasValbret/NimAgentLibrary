## Optional diagnostic controls. Never change the operational journal or a required sink.
import std/[asyncdispatch, json]
import ../[agent, composition]
import ../controls/declarations

type
  RemoteCommands* = ref object of RemoteExtension
    declarations*: seq[ControlDeclaration]
    attach*: proc(a: Agent) {.closure.}
  RecordingLevel* = enum
    rlAnonymous = "anonymous", rlSummary = "summary", rlActions = "actions", rlDetailed = "detailed"
  ManagedLog* = ref object of JournalSink
    level*: RecordingLevel

method install(binding: RemoteCommands, a: Agent): seq[ControlDeclaration] =
  a.requireControl(cmRemote)
  if binding.attach != nil: binding.attach(a)
  binding.declarations

proc recordingLevel*(a: Agent): RecordingLevel =
  let choice = a.localPreference("operator.recording")
  for level in RecordingLevel:
    if choice == $level: return level
  rlDetailed

proc records*(level: RecordingLevel, kind: JournalEventKind): bool =
  case level
  of rlAnonymous: false
  of rlSummary: kind in {jekRunStarted, jekRunCompleted, jekRunFailed, jekTaskSuspended}
  of rlActions: rlSummary.records(kind) or kind in {jekToolStarted, jekToolCompleted,
    jekToolFailed, jekToolDenied, jekApprovalDecided, jekActionReconciled, jekConfigUpdated}
  of rlDetailed: true

proc recording*(): ControlModule =
  ## The host explicitly grants control of optional recording. A required
  ## or independent export cannot be disabled from this channel.
  let binding = RemoteCommands(label: "Enregistrement")
  binding.attach = proc(a: Agent) =
    a.setLocalPreference("operator.console", $a.config.enableTracing)
  let item = declareControl[RecordingLevel]("recording", "Enregistrement", {cmRemote},
    proc(a: Agent, level: RecordingLevel, channel: ControlMode): Future[string] {.async.} =
      for sink in a.journal.sinks:
        if sink.enabled and (sink.mode == jsmStrict or
            not (sink of ConsoleJournalSink or sink of ManagedLog)):
          raise newException(ValueError, "Independent or required export present")
      if a.config.diagnosticJsonlPath.len > 0:
        raise newException(ValueError, "Host-managed diagnostics are locked")
      a.prepareSetting(channel, "recording", $a.recordingLevel, $level)
      a.setLocalPreference("operator.recording", $level)
      a.config.enableTracing = level == rlDetailed and a.localPreference("operator.console") == "true"
      for sink in a.journal.sinks:
        if sink of ConsoleJournalSink: sink.enabled = a.config.enableTracing
        if sink of ManagedLog: ManagedLog(sink).level = level
      return "Enregistrement = " & $level)
  binding.declarations = @[item.asSetting(dlSimple, proc(a: Agent): string = $a.recordingLevel,
    handlerRecordsReceipt = true, liveRemote = true)]
  ControlModule(binding: binding, commands: binding.declarations)
