## Deterministic summary of why a repair journey stopped (no provider I/O).
## Used by example_usage_repair and by unit tests; does not change RunResult.
import std/[json, strutils]
import nimagent
import nimagent/worktools

type
  RepairStopSummary* = object
    status*: string
    code*: string
    message*: string
    lastTool*: string
    lastToolPreview*: string
    editApplied*: bool
    editRejected*: bool
    verifySeen*: bool
    verifyPassed*: bool
    verifyExitCode*: int
    stopKind*: string

proc previewToolContent(content: string, limit = 160): string =
  let oneLine = content.replace('\n', ' ').strip()
  if oneLine.len <= limit: return oneLine
  return oneLine[0 ..< limit] & "…"

proc summarizeRepairStop*(
  reply: RunResult,
  toolMessages: seq[Message]
): RepairStopSummary =
  ## Classify the observable stop from RunResult + tool role messages only.
  result.status = $reply.status
  result.code = reply.code
  result.message = reply.message
  result.verifyExitCode = -1
  for message in toolMessages:
    if message.role != Role.Tool: continue
    result.lastTool = message.toolName
    result.lastToolPreview = previewToolContent(message.content)
    var payload: JsonNode
    try:
      payload = parseJson(message.content)
    except CatchableError:
      continue
    if message.toolName == WorkEditToolName:
      let applied = payload{"applied"}.getBool(false)
      let status = payload{"status"}.getStr("")
      if applied: result.editApplied = true
      elif status.len > 0 and status != "ok": result.editRejected = true
      elif payload.hasKey("applied") and not applied: result.editRejected = true
    elif message.toolName == WorkCommandToolName:
      result.verifySeen = true
      result.verifyExitCode = payload{"exitCode"}.getInt(-1)
      if result.verifyExitCode == 0 and payload{"status"}.getStr("") == "ok":
        result.verifyPassed = true
      else:
        result.verifyPassed = false

  if reply.status == rsPartial or reply.code == RunCodeOutputTruncated:
    result.stopKind = "truncated"
  elif reply.status == rsCompleted and result.editApplied and result.verifyPassed:
    result.stopKind = "verified"
  elif result.editRejected:
    result.stopKind = "edit_rejected"
  elif result.editApplied and result.verifySeen and not result.verifyPassed:
    result.stopKind = "verify_failed"
  elif not result.editApplied and reply.status != rsCompleted:
    result.stopKind = "stopped_before_edit"
  elif not result.editApplied and reply.status == rsCompleted:
    result.stopKind = "completed_without_edit"
  else:
    result.stopKind = "other"

proc formatRepairStop*(summary: RepairStopSummary): string =
  ## One block a developer can read when a repair ends early or fails verification.
  var lines: seq[string] = @[]
  lines.add("RepairStop: kind=" & summary.stopKind &
    " status=" & summary.status &
    " code=" & (if summary.code.len > 0: summary.code else: "(none)"))
  if summary.message.len > 0:
    lines.add("RepairStop: message=" & summary.message.replace('\n', ' '))
  else:
    lines.add("RepairStop: message=(empty)")
  if summary.lastTool.len > 0:
    lines.add("RepairStop: lastTool=" & summary.lastTool & " preview=" & summary.lastToolPreview)
  else:
    lines.add("RepairStop: lastTool=(none)")
  lines.add("RepairStop: editApplied=" & $summary.editApplied &
    " editRejected=" & $summary.editRejected &
    " verifySeen=" & $summary.verifySeen &
    " verifyPassed=" & $summary.verifyPassed &
    " verifyExitCode=" & $summary.verifyExitCode)
  if summary.stopKind == "truncated":
    lines.add("RepairStop: note=provider signaled finish_reason=length; tool effects on that turn are not applied")
    lines.add("RepairStop: hint=if capture shows completion_tokens==max_tokens on a tool_calls turn, raise NIMAGENT_API_MAX_TOKENS and retry")
  elif summary.stopKind == "stopped_before_edit":
    lines.add("RepairStop: note=run ended before a successful workEdit; cause may still be undetermined without wire capture")
  result = lines.join("\n")
