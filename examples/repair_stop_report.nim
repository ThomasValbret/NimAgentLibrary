## Deterministic summary of why a repair journey stopped (no provider I/O).
## Used by example_usage_repair and by unit tests; does not change RunResult.
##
## Host success (verified) requires rsCompleted, an applied edit, then a successful
## approved verifier commandId covering the state after that last edit. Any later
## applied edit invalidates prior verification. Other workCommand results never
## certify the final state.
import std/[json, strutils]
import nimagent
import nimagent/tools/work_tools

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
    lastEditPostFingerprint*: string
    verifyCommandId*: string
    verifySeen*: bool
    verifyAfterLastEdit*: bool
    verifyPassed*: bool
    verifyExitCode*: int
    verifySourceSha*: string
    verifyPostFingerprint*: string
    otherCommandAfterEdit*: bool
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

proc fingerprintsAgree(editRevision, editPostFp, verifySourceSha, verifyPostFp: string): bool =
  ## When both sides expose the same kind of evidence, require equality.
  ## Missing evidence on one side does not reject the other kind.
  var compared = false
  result = true
  if editRevision.len > 0 and verifySourceSha.len > 0:
    compared = true
    if editRevision != verifySourceSha: return false
  if editPostFp.len > 0 and verifyPostFp.len > 0:
    compared = true
    if editPostFp != verifyPostFp: return false
  discard compared

proc summarizeRepairStop*(
  reply: RunResult,
  toolMessages: seq[Message],
  verifyCommandId: string = "verify"
): RepairStopSummary =
  ## Walk tool effects in order. Only the configured verifier commandId can
  ## establish coverage of the last applied edit.
  result.status = $reply.status
  result.code = reply.code
  result.message = reply.message
  result.verifyCommandId = verifyCommandId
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
        result.lastEditPostFingerprint = payload{"postSourceFingerprint"}.getStr("")
        # A new applied edit invalidates any earlier verification.
        result.verifyAfterLastEdit = false
        result.verifyPassed = false
        result.verifyExitCode = -1
        result.verifySourceSha = ""
        result.verifyPostFingerprint = ""
        result.otherCommandAfterEdit = false
      elif status.len > 0 and status != "ok":
        result.editRejected = true
      elif payload.hasKey("applied") and not applied:
        result.editRejected = true
    elif message.toolName == WorkCommandToolName:
      let commandId = payload{"commandId"}.getStr("")
      if commandId != verifyCommandId:
        if result.editApplied:
          result.otherCommandAfterEdit = true
        continue
      result.verifySeen = true
      let exitCode = payload{"exitCode"}.getInt(-1)
      let status = payload{"status"}.getStr("")
      let sourceSha = extractVerifySourceSha(payload)
      let postFp = payload{"postSourceFingerprint"}.getStr("")
      let passed = exitCode == 0 and status == "ok"
      if not result.editApplied:
        # Verify before any applied edit cannot certify a repaired final state.
        discard
      else:
        result.verifyAfterLastEdit = true
        result.verifyExitCode = exitCode
        result.verifySourceSha = sourceSha
        result.verifyPostFingerprint = postFp
        if passed and fingerprintsAgree(result.lastEditRevision,
            result.lastEditPostFingerprint, sourceSha, postFp):
          result.verifyPassed = true
        else:
          result.verifyPassed = false

  let verifyCoversFinal = result.editApplied and result.verifyAfterLastEdit and
    result.verifyPassed
  if reply.code == RunCodeOutputTruncated:
    result.stopKind = "truncated"
  elif reply.status == rsPartial:
    result.stopKind = "partial_unattested"
  elif verifyCoversFinal and reply.status == rsCompleted:
    result.stopKind = "verified"
  elif verifyCoversFinal and reply.status != rsCompleted:
    # Keep acquired verify proof in the summary fields; host success still fails.
    result.stopKind = "verify_acquired_run_incomplete"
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
    " lastEditPostFingerprint=" & (if summary.lastEditPostFingerprint.len > 0: summary.lastEditPostFingerprint else: "(none)") &
    " verifyCommandId=" & summary.verifyCommandId &
    " verifySeen=" & $summary.verifySeen &
    " verifyAfterLastEdit=" & $summary.verifyAfterLastEdit &
    " verifyPassed=" & $summary.verifyPassed &
    " verifyExitCode=" & $summary.verifyExitCode &
    " verifySourceSha=" & (if summary.verifySourceSha.len > 0: summary.verifySourceSha else: "(none)") &
    " verifyPostFingerprint=" & (if summary.verifyPostFingerprint.len > 0: summary.verifyPostFingerprint else: "(none)") &
    " otherCommandAfterEdit=" & $summary.otherCommandAfterEdit)
  case summary.stopKind
  of "truncated":
    lines.add("RepairStop: note=attested " & RunCodeOutputTruncated &
      " (provider finish_reason=length); tool effects on that turn are not applied")
  of "partial_unattested":
    lines.add("RepairStop: note=rsPartial without " & RunCodeOutputTruncated &
      "; keep observed code/message — truncation not attested")
  of "unverified_after_edit":
    lines.add("RepairStop: note=an applied edit is not covered by a later successful " &
      summary.verifyCommandId & " for that revision")
  of "verified":
    lines.add("RepairStop: note=rsCompleted with last applied edit covered by successful " &
      summary.verifyCommandId)
  of "verify_acquired_run_incomplete":
    lines.add("RepairStop: note=approved verify succeeded after last edit but run status is " &
      summary.status & " — proof kept; host success requires rsCompleted")
  of "stopped_before_edit":
    lines.add("RepairStop: note=run ended before a successful workEdit; cause may still be undetermined without wire capture")
  else:
    discard
  result = lines.join("\n")

proc repairSucceeded*(summary: RepairStopSummary): bool =
  ## Host-level repair success: completed run with final state verified after last edit.
  summary.stopKind == "verified"
