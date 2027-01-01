## Local diagnostic visibility independent of optional control transports.
import ../core/runtime
import ./journal

type
  RecordingLevel* = enum
    rlAnonymous = "anonymous", rlSummary = "summary", rlActions = "actions", rlDetailed = "detailed"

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
