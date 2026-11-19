## Deterministic summary of why a repair journey stopped (no provider I/O).
## Used by example_usage_repair and by unit tests; does not change RunResult.
##
## Verified means: an approved verify succeeded for the state that follows the
## last applied edit. Any later applied edit invalidates prior verification.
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
    lastEditRevision*: string
    verifySeen*: bool
    verifyAfterLastEdit*: bool
    verifyPassed*: bool
    verifyExitCode*: int
    verifySourceSha*: string
    stopKind*: string

proc previewToolContent(content: string, limit = 160): string =
  let oneLine = content.replace('\n', ' ').strip()
  if oneLine.len <= limit: return oneLine
  return oneLine[0 ..< limit] & "…"

proc extractVerifySourceSha(payload: JsonNode): string =
  ## Prefer structured fields; fall back to source_sha256 inside verify stdout JSON.
  result = payload{"source_sha256"}.getStr("")
  if result.len > 0: return
  result = payload{"sourceSha256"}.getStr("")
  if result.len > 0: return
  let stdoutText = payload{"stdout"}.getStr("")
  if stdoutText.len == 0: return
  try:
    let inner = parseJson(stdoutText)
    result = inner{"source_sha256"}.getStr("")
  except CatchableError:
    result = ""

proc summarizeRepairStop*(
  reply: RunResult,
  toolMessages: seq[Message]
): RepairStopSummary =
  ## Walk tool effects in order. Only a verify that covers the last applied edit
  ## can establish `verified` for the final state.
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
      if applied:
        result.editApplied = true
        result.lastEditRevision = payload{"revision"}.getStr("")
        # A new applied edit invalidates any earlier verification.
        result.verifyAfterLastEdit = false
        result.verifyPassed = false
        result.verifyExitCode = -1
        result.verifySourceSha = ""
      elif status.len > 0 and status != "ok":
        result.editRejected = true
      elif payload.hasKey("applied") and not applied:
        result.editRejected = true
    elif message.toolName == WorkCommandToolName:
      result.verifySeen = true
      let exitCode = payload{"exitCode"}.getInt(-1)
      let status = payload{"status"}.getStr("")
      let sourceSha = extractVerifySourceSha(payload)
      let passed = exitCode == 0 and status == "ok"
      if not result.editApplied:
        # Verify before any applied edit cannot certify a repaired final state.
        discard
      else:
        result.verifyAfterLastEdit = true
        result.verifyExitCode = exitCode
        result.verifySourceSha = sourceSha
        if result.lastEditRevision.len > 0 and sourceSha.len > 0:
          # Revision evidence available: verify must cover that exact post-edit state.
          result.verifyPassed = passed and sourceSha == result.lastEditRevision
        else:
          # Order-only: a verify after the last applied edit counts for that edit.
          result.verifyPassed = passed

  if reply.code == RunCodeOutputTruncated:
    result.stopKind = "truncated"
  elif reply.status == rsPartial:
    result.stopKind = "partial_unattested"
  elif result.editApplied and result.verifyAfterLastEdit and result.verifyPassed:
    result.stopKind = "verified"
  elif result.editRejected and not result.editApplied:
    result.stopKind = "edit_rejected"
  elif result.editApplied and result.verifyAfterLastEdit and not result.verifyPassed:
    result.stopKind = "verify_failed"
  elif result.editApplied and not result.verifyAfterLastEdit:
    result.stopKind = "unverified_after_edit"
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
    " lastEditRevision=" & (if summary.lastEditRevision.len > 0: summary.lastEditRevision else: "(none)") &
    " verifySeen=" & $summary.verifySeen &
    " verifyAfterLastEdit=" & $summary.verifyAfterLastEdit &
    " verifyPassed=" & $summary.verifyPassed &
    " verifyExitCode=" & $summary.verifyExitCode &
    " verifySourceSha=" & (if summary.verifySourceSha.len > 0: summary.verifySourceSha else: "(none)"))
  case summary.stopKind
  of "truncated":
    lines.add("RepairStop: note=attested " & RunCodeOutputTruncated &
      " (provider finish_reason=length); tool effects on that turn are not applied")
  of "partial_unattested":
    lines.add("RepairStop: note=rsPartial without " & RunCodeOutputTruncated &
      "; keep observed code/message — truncation not attested")
  of "unverified_after_edit":
    lines.add("RepairStop: note=an applied edit is not covered by a later successful verify for that revision")
  of "verified":
    lines.add("RepairStop: note=last applied edit is covered by a successful approved verify")
  of "stopped_before_edit":
    lines.add("RepairStop: note=run ended before a successful workEdit; cause may still be undetermined without wire capture")
  else:
    discard
  result = lines.join("\n")

proc repairSucceeded*(summary: RepairStopSummary): bool =
  ## Host-level repair success: final state verified after the last applied edit.
  summary.stopKind == "verified"
