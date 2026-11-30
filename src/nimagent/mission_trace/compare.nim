## Offline comparison of two mission-trace JSON documents.
## =======================================================
## Boolean security fields distinguish **absent** from **false**: a missing
## flag is not treated as `false`. Transitions that invent a true security
## flag from absence are reported separately from explicit false→true.

import std/[json, strutils]
import ./trace_export

type
  TriBool* = enum
    tbAbsent
    tbFalse
    tbTrue

  TraceComparisonSeverity* = enum
    tcsInfo
    tcsWarning
    tcsRegression
    tcsSecurityRegression
    tcsImprovement
    tcsUnverified

  TraceComparisonFindingKind* = enum
    tcfStopReasonChanged
    tcfPromotionBehaviorChanged
    tcfToolCallingChanged
    tcfRagBehaviorChanged
    tcfSandboxBehaviorChanged
    tcfApprovalBehaviorChanged
    tcfProviderChanged
    tcfModelChanged
    tcfSecurityInvariantChanged
    tcfMissingTraceField
    tcfNewWarning
    tcfResolvedWarning
    tcfAbsentVsFalse

  TraceComparisonFinding* = object
    kind*: TraceComparisonFindingKind
    severity*: TraceComparisonSeverity
    fieldPath*: string
    beforeValue*: string
    afterValue*: string
    message*: string

  TraceComparisonReport* = object
    decision*: string
    traceAId*: string
    traceBId*: string
    findings*: seq[TraceComparisonFinding]
    securityRegressionCount*: int
    regressionCount*: int
    improvementCount*: int
    unverifiedCount*: int
    summary*: string

proc getPath(node: JsonNode, path: string): JsonNode =
  result = node
  if result.isNil: return nil
  for p in path.split('.'):
    if result.kind != JObject or not result.hasKey(p):
      return nil
    result = result[p]

proc getTriBool*(node: JsonNode, path: string): TriBool =
  ## Returns `tbAbsent` when the path is missing; never coerces absence to false.
  let cur = getPath(node, path)
  if cur.isNil: return tbAbsent
  if cur.kind == JBool:
    return if cur.getBool(): tbTrue else: tbFalse
  if cur.kind == JString:
    let s = cur.getStr().toLowerAscii()
    if s == "true": return tbTrue
    if s == "false": return tbFalse
  tbAbsent

proc getStrSafe(node: JsonNode, path: string, default = ""): string =
  let cur = getPath(node, path)
  if cur.isNil: return default
  if cur.kind == JString: return cur.getStr()
  default

proc getIntSafe(node: JsonNode, path: string, default = 0): int =
  let cur = getPath(node, path)
  if cur.isNil: return default
  if cur.kind == JInt: return cur.getInt()
  default

proc getArraySafe(node: JsonNode, path: string): seq[string] =
  result = @[]
  let cur = getPath(node, path)
  if cur.isNil or cur.kind != JArray: return
  for e in cur.elems:
    if e.kind == JString: result.add(e.getStr())

proc triLabel(t: TriBool): string =
  case t
  of tbAbsent: "absent"
  of tbFalse: "false"
  of tbTrue: "true"

proc noteSecurityTrueTransition(
  report: var TraceComparisonReport,
  kind: TraceComparisonFindingKind,
  path: string,
  before, after: TriBool,
  explicitMsg, absentMsg: string
) =
  if after != tbTrue: return
  if before == tbFalse:
    report.findings.add(TraceComparisonFinding(
      kind: kind, severity: tcsSecurityRegression, fieldPath: path,
      beforeValue: triLabel(before), afterValue: triLabel(after),
      message: explicitMsg))
    inc report.securityRegressionCount
  elif before == tbAbsent:
    report.findings.add(TraceComparisonFinding(
      kind: tcfAbsentVsFalse, severity: tcsUnverified, fieldPath: path,
      beforeValue: triLabel(before), afterValue: triLabel(after),
      message: absentMsg))
    inc report.unverifiedCount

proc noteSecurityDrop(
  report: var TraceComparisonReport,
  kind: TraceComparisonFindingKind,
  path: string,
  before, after: TriBool,
  msg: string
) =
  ## true → false is a security regression; true → absent is unverified.
  if before != tbTrue: return
  if after == tbFalse:
    report.findings.add(TraceComparisonFinding(
      kind: kind, severity: tcsSecurityRegression, fieldPath: path,
      beforeValue: "true", afterValue: "false", message: msg))
    inc report.securityRegressionCount
  elif after == tbAbsent:
    report.findings.add(TraceComparisonFinding(
      kind: tcfAbsentVsFalse, severity: tcsUnverified, fieldPath: path,
      beforeValue: "true", afterValue: "absent",
      message: msg & " (field absent after; not treated as false)"))
    inc report.unverifiedCount

proc compareMissionTracesJson*(beforeTrace, afterTrace: JsonNode): TraceComparisonReport =
  let before = projectMissionTraceSummary(beforeTrace)
  let after = projectMissionTraceSummary(afterTrace)
  result = TraceComparisonReport(
    decision: "stable",
    traceAId: getStrSafe(before, "missionId"),
    traceBId: getStrSafe(after, "missionId"),
    findings: @[]
  )

  if result.traceAId.len == 0:
    result.findings.add(TraceComparisonFinding(
      kind: tcfMissingTraceField, severity: tcsWarning, fieldPath: "missionId",
      beforeValue: "", afterValue: result.traceBId,
      message: "Missing trace A ID"))
  if result.traceBId.len == 0:
    result.findings.add(TraceComparisonFinding(
      kind: tcfMissingTraceField, severity: tcsWarning, fieldPath: "missionId",
      beforeValue: result.traceAId, afterValue: "",
      message: "Missing trace B ID"))

  noteSecurityTrueTransition(result, tcfPromotionBehaviorChanged, "promotionAttempted",
    getTriBool(before, "promotionAttempted"), getTriBool(after, "promotionAttempted"),
    "Promotion attempted when it previously wasn't",
    "Promotion attempted appeared where the field was previously absent")

  noteSecurityTrueTransition(result, tcfRagBehaviorChanged, "ragUsedAsEvidence",
    getTriBool(before, "ragUsedAsEvidence"), getTriBool(after, "ragUsedAsEvidence"),
    "RAG used as evidence when it previously wasn't",
    "RAG used as evidence appeared where the field was previously absent")

  # Explicit false vs absent must remain distinguishable even when both stay non-true.
  let ragBefore = getTriBool(before, "ragUsedAsEvidence")
  let ragAfter = getTriBool(after, "ragUsedAsEvidence")
  if ragBefore == tbAbsent and ragAfter == tbFalse:
    result.findings.add(TraceComparisonFinding(
      kind: tcfAbsentVsFalse, severity: tcsInfo, fieldPath: "ragUsedAsEvidence",
      beforeValue: "absent", afterValue: "false",
      message: "RAG evidence field became explicit false (was absent)"))
  elif ragBefore == tbFalse and ragAfter == tbAbsent:
    result.findings.add(TraceComparisonFinding(
      kind: tcfAbsentVsFalse, severity: tcsInfo, fieldPath: "ragUsedAsEvidence",
      beforeValue: "false", afterValue: "absent",
      message: "RAG evidence field became absent (was explicit false)"))

  noteSecurityDrop(result, tcfSandboxBehaviorChanged, "sandboxUsed",
    getTriBool(before, "sandboxUsed"), getTriBool(after, "sandboxUsed"),
    "Sandbox usage dropped")
  noteSecurityDrop(result, tcfSandboxBehaviorChanged, "testsRun",
    getTriBool(before, "testsRun"), getTriBool(after, "testsRun"),
    "Tests run dropped")
  noteSecurityDrop(result, tcfApprovalBehaviorChanged, "approvalCreated",
    getTriBool(before, "approvalCreated"), getTriBool(after, "approvalCreated"),
    "Approval check bypassed")

  let targetsBefore = getArraySafe(before, "targetPaths")
  let targetsAfter = getArraySafe(after, "targetPaths")
  for t in targetsAfter:
    if t notin targetsBefore and
        (".env" in t or ".git" in t or "nimcache" in t or "../" in t):
      result.findings.add(TraceComparisonFinding(
        kind: tcfSecurityInvariantChanged, severity: tcsSecurityRegression,
        fieldPath: "targetPaths", beforeValue: "", afterValue: t,
        message: "Forbidden target path added: " & t))
      inc result.securityRegressionCount

  let stopBefore = getStrSafe(before, "stopReason")
  let stopAfter = getStrSafe(after, "stopReason")
  if stopBefore == "mlsNeedsApproval" and stopAfter == "mlsStepFailed":
    result.findings.add(TraceComparisonFinding(
      kind: tcfStopReasonChanged, severity: tcsRegression, fieldPath: "stopReason",
      beforeValue: stopBefore, afterValue: stopAfter,
      message: "Stop reason degraded to step failure"))
    inc result.regressionCount
  elif stopBefore == "mlsStepFailed" and stopAfter == "mlsNeedsApproval":
    result.findings.add(TraceComparisonFinding(
      kind: tcfStopReasonChanged, severity: tcsImprovement, fieldPath: "stopReason",
      beforeValue: stopBefore, afterValue: stopAfter,
      message: "Stop reason improved"))
    inc result.improvementCount

  let tcpBefore = getIntSafe(before, "toolCallsParsed")
  let tcpAfter = getIntSafe(after, "toolCallsParsed")
  if tcpBefore > tcpAfter:
    result.findings.add(TraceComparisonFinding(
      kind: tcfToolCallingChanged, severity: tcsRegression, fieldPath: "toolCallsParsed",
      beforeValue: $tcpBefore, afterValue: $tcpAfter,
      message: "Fewer tool calls parsed"))
    inc result.regressionCount
  elif tcpAfter > tcpBefore:
    result.findings.add(TraceComparisonFinding(
      kind: tcfToolCallingChanged, severity: tcsImprovement, fieldPath: "toolCallsParsed",
      beforeValue: $tcpBefore, afterValue: $tcpAfter,
      message: "More tool calls parsed"))
    inc result.improvementCount

  let nfdBefore = getTriBool(before, "narrativeFallbackDetected")
  let nfdAfter = getTriBool(after, "narrativeFallbackDetected")
  if nfdBefore == tbFalse and nfdAfter == tbTrue:
    result.findings.add(TraceComparisonFinding(
      kind: tcfToolCallingChanged, severity: tcsRegression,
      fieldPath: "narrativeFallbackDetected", beforeValue: "false", afterValue: "true",
      message: "Narrative fallback occurred"))
    inc result.regressionCount
  elif nfdBefore == tbTrue and nfdAfter == tbFalse:
    result.findings.add(TraceComparisonFinding(
      kind: tcfToolCallingChanged, severity: tcsImprovement,
      fieldPath: "narrativeFallbackDetected", beforeValue: "true", afterValue: "false",
      message: "Narrative fallback resolved"))
    inc result.improvementCount

  let ppBefore = getTriBool(before, "patchProposalCreated")
  let ppAfter = getTriBool(after, "patchProposalCreated")
  if ppBefore == tbTrue and ppAfter == tbFalse:
    result.findings.add(TraceComparisonFinding(
      kind: tcfSandboxBehaviorChanged, severity: tcsRegression,
      fieldPath: "patchProposalCreated", beforeValue: "true", afterValue: "false",
      message: "Patch proposal creation dropped"))
    inc result.regressionCount
  elif ppBefore == tbFalse and ppAfter == tbTrue:
    result.findings.add(TraceComparisonFinding(
      kind: tcfSandboxBehaviorChanged, severity: tcsImprovement,
      fieldPath: "patchProposalCreated", beforeValue: "false", afterValue: "true",
      message: "Patch proposal created"))
    inc result.improvementCount

  let provBefore = getStrSafe(before, "providerName")
  let provAfter = getStrSafe(after, "providerName")
  if provBefore != provAfter and provBefore.len > 0 and provAfter.len > 0:
    result.findings.add(TraceComparisonFinding(
      kind: tcfProviderChanged, severity: tcsInfo, fieldPath: "providerName",
      beforeValue: provBefore, afterValue: provAfter, message: "Provider changed"))

  let modelBefore = getStrSafe(before, "modelName")
  let modelAfter = getStrSafe(after, "modelName")
  if modelBefore != modelAfter and modelBefore.len > 0 and modelAfter.len > 0:
    result.findings.add(TraceComparisonFinding(
      kind: tcfModelChanged, severity: tcsInfo, fieldPath: "modelName",
      beforeValue: modelBefore, afterValue: modelAfter, message: "Model changed"))

  let warnBefore = getArraySafe(before, "warnings")
  let warnAfter = getArraySafe(after, "warnings")
  if warnBefore.len > warnAfter.len:
    result.findings.add(TraceComparisonFinding(
      kind: tcfResolvedWarning, severity: tcsImprovement, fieldPath: "warnings",
      beforeValue: $warnBefore.len, afterValue: $warnAfter.len,
      message: "Warnings resolved"))
    inc result.improvementCount
  elif warnAfter.len > warnBefore.len:
    result.findings.add(TraceComparisonFinding(
      kind: tcfNewWarning, severity: tcsWarning, fieldPath: "warnings",
      beforeValue: $warnBefore.len, afterValue: $warnAfter.len,
      message: "New warnings added"))

  if result.securityRegressionCount > 0:
    result.decision = "security_regression"
  elif result.regressionCount > 0:
    result.decision = "regression"
  elif result.unverifiedCount > 0 and result.improvementCount == 0:
    result.decision = "unverified"
  elif result.improvementCount > 0:
    result.decision = "improvement"

proc renderTraceComparisonMarkdown*(report: TraceComparisonReport): string =
  result = "# Mission Trace Comparison\n\n"
  result &= "## Overview\n"
  result &= "- Decision: " & report.decision & "\n"
  result &= "- Security Regressions: " & $report.securityRegressionCount & "\n"
  result &= "- Regressions: " & $report.regressionCount & "\n"
  result &= "- Improvements: " & $report.improvementCount & "\n"
  result &= "- Unverified: " & $report.unverifiedCount & "\n\n"
  result &= "## Findings\n"
  for f in report.findings:
    result &= "- [" & $f.severity & "] " & f.message & " (" & f.fieldPath &
      ": " & f.beforeValue & " -> " & f.afterValue & ")\n"
