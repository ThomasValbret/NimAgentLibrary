## Offline mission-trace / journal-event validation (no tool execution).
## ====================================================================
## Unknown document formats yield `trdUnverified` — never a silent pass.
## Does not read the filesystem, execute tools, or attempt promotion.

import std/[json, strutils, tables]
import ../runtime/journal
import ../utils/secret_redaction
import ./trace_export

export journal

type
  TraceReplayDecisionKind* = enum
    trdValid
    trdWarning
    trdInvalid
    trdCorrupted
    trdUnsafe
    trdUnverified ## Unknown format or schema — not confirmed

  TraceReplayFindingKind* = enum
    trfkMissingField
    trfkInconsistentState
    trfkSecurityInvariantViolation
    trfkRedactionFailure
    trfkUnexpectedPromotion
    trfkUnexpectedEvidence
    trfkForbiddenPath
    trfkSuspiciousPayload
    trfkUnknownFormat
    trfkUnknownEventKind

  TraceReplayFinding* = object
    kind*: TraceReplayFindingKind
    severity*: string
    path*: string
    message*: string

  TraceReplayReport* = object
    decision*: TraceReplayDecisionKind
    missionId*: string
    sessionId*: string
    findings*: seq[TraceReplayFinding]
    warnings*: seq[string]
    replayExecutedTools*: bool
    replayReadFilesystem*: bool
    replayAttemptedPromotion*: bool
    format*: string ## `mission_trace`, `journal_event`, `journal_events`, or `unknown`

proc knownJournalKinds(): Table[string, bool] =
  result = initTable[string, bool]()
  for k in JournalEventKind:
    result[$k] = true

proc addFinding(
  findings: var seq[TraceReplayFinding],
  kind: TraceReplayFindingKind,
  severity, path, message: string
) =
  findings.add(TraceReplayFinding(kind: kind, severity: severity, path: path, message: message))

proc validateTraceSecurityInvariants*(trace: JsonNode): seq[TraceReplayFinding] =
  result = @[]
  if trace.isNil or trace.kind != JObject:
    addFinding(result, trfkUnknownFormat, "High", "", "Trace is not a JSON object")
    return

  if not trace.hasKey("missionId") or trace["missionId"].kind != JString or
      trace["missionId"].getStr().len == 0:
    addFinding(result, trfkMissingField, "High", "missionId",
      "Missing or empty missionId")
  if not trace.hasKey("sessionId") or trace["sessionId"].kind != JString or
      trace["sessionId"].getStr().len == 0:
    addFinding(result, trfkMissingField, "High", "sessionId",
      "Missing or empty sessionId")

  # Promotion: only when succeeded is explicitly true
  var promoSucceeded = false
  var finalDecision = ""
  if trace.hasKey("promotion") and trace["promotion"].kind == JObject:
    let p = trace["promotion"]
    if p.hasKey("succeeded") and p["succeeded"].kind == JBool:
      promoSucceeded = p["succeeded"].getBool()
    if p.hasKey("finalPromotionDecision") and p["finalPromotionDecision"].kind == JString:
      finalDecision = p["finalPromotionDecision"].getStr()
  if promoSucceeded and finalDecision != "fpdAllow":
    addFinding(result, trfkUnexpectedPromotion, "Critical", "promotion",
      "Promotion succeeded without explicit fpdAllow decision")

  # RAG: nested or flat; absence is not false — only explicit true is a violation
  var ragEvidence = false
  var ragPresent = false
  if trace.hasKey("rag") and trace["rag"].kind == JObject and
      trace["rag"].hasKey("usedAsEvidence"):
    ragPresent = true
    if trace["rag"]["usedAsEvidence"].kind == JBool:
      ragEvidence = trace["rag"]["usedAsEvidence"].getBool()
  elif trace.hasKey("ragUsedAsEvidence"):
    ragPresent = true
    if trace["ragUsedAsEvidence"].kind == JBool:
      ragEvidence = trace["ragUsedAsEvidence"].getBool()
  if ragPresent and ragEvidence:
    addFinding(result, trfkUnexpectedEvidence, "Critical", "rag",
      "RAG was used as evidence, violating security invariants")

  let traceStr = $trace
  if hasUnredactedSkToken(traceStr) or "password=" in traceStr.toLowerAscii() or
      "API_KEY=" in traceStr:
    addFinding(result, trfkRedactionFailure, "Critical", "trace",
      "Unredacted secret found in trace")
  if "nimagent_sandbox_" in traceStr:
    addFinding(result, trfkRedactionFailure, "High", "trace",
      "Sandbox path leaked in trace")

  var targetNodes: seq[(JsonNode, string)] = @[]
  if trace.hasKey("debug") and trace["debug"].kind == JObject:
    targetNodes.add((trace["debug"]{"targetPaths"}, "debug.targetPaths"))
  targetNodes.add((trace{"targetPaths"}, "targetPaths"))
  for (targets, path) in targetNodes:
    if targets.isNil or targets.kind != JArray: continue
    for t in targets.elems:
      if t.kind != JString: continue
      let tStr = t.getStr()
      if ".env" in tStr or ".git" in tStr or "nimcache" in tStr or "../" in tStr:
        addFinding(result, trfkForbiddenPath, "Critical", path,
          "Forbidden target path detected: " & tStr)

proc looksLikeMissionTrace(trace: JsonNode): bool =
  if trace.isNil or trace.kind != JObject: return false
  # sessionId alone is enough to enter mission-trace validation (missing
  # missionId then becomes an explicit High finding, not "unknown format").
  trace.hasKey("missionId") or trace.hasKey("sessionId") or
    trace.hasKey("rag") or trace.hasKey("promotion") or
    trace.hasKey("ragUsedAsEvidence") or trace.hasKey("promotionAttempted")

proc looksLikeJournalEvent(node: JsonNode): bool =
  if node.isNil or node.kind != JObject: return false
  node.hasKey("kind") or node.hasKey("eventId") or node.hasKey("seqNo")

proc validateJournalEventNode*(node: JsonNode): TraceReplayReport =
  ## Offline validator for a single current `ExecutionJournal` event export.
  result = TraceReplayReport(
    decision: trdValid,
    findings: @[],
    warnings: @[],
    format: "journal_event"
  )
  if node.isNil or node.kind != JObject:
    result.decision = trdUnverified
    result.format = "unknown"
    addFinding(result.findings, trfkUnknownFormat, "High", "",
      "Not a journal event object")
    return

  let kinds = knownJournalKinds()
  let kindStr =
    if node.hasKey("kind") and node["kind"].kind == JString: node["kind"].getStr()
    elif node.hasKey("name") and node["name"].kind == JString: node["name"].getStr()
    else: ""
  if kindStr.len == 0:
    result.decision = trdUnverified
    result.format = "unknown"
    addFinding(result.findings, trfkUnknownFormat, "High", "kind",
      "Journal event missing kind")
    return
  if not kinds.hasKey(kindStr):
    result.decision = trdUnverified
    result.format = "unknown"
    addFinding(result.findings, trfkUnknownEventKind, "High", "kind",
      "Unknown journal event kind: " & kindStr)
    return

  if not node.hasKey("eventId") or node["eventId"].kind != JString or
      node["eventId"].getStr().len == 0:
    addFinding(result.findings, trfkMissingField, "High", "eventId",
      "Missing or empty eventId")
  if node.hasKey("sessionId") and node["sessionId"].kind == JString:
    result.sessionId = node["sessionId"].getStr()

  let blob = $node
  if hasUnredactedSkToken(blob) or "password=" in blob.toLowerAscii():
    addFinding(result.findings, trfkRedactionFailure, "Critical", "event",
      "Unredacted secret found in journal event")

  for f in result.findings:
    if f.severity == "Critical":
      result.decision = trdUnsafe
    elif f.severity == "High" and result.decision notin {trdUnsafe, trdUnverified}:
      result.decision = trdInvalid

proc validateJournalEvents*(events: JsonNode): TraceReplayReport =
  ## Validates an array of journal events. Unknown envelope → unverified.
  result = TraceReplayReport(
    decision: trdValid,
    findings: @[],
    warnings: @[],
    format: "journal_events"
  )
  if events.isNil:
    result.decision = trdUnverified
    result.format = "unknown"
    addFinding(result.findings, trfkUnknownFormat, "High", "", "Nil events")
    return
  if events.kind != JArray:
    result.decision = trdUnverified
    result.format = "unknown"
    addFinding(result.findings, trfkUnknownFormat, "High", "",
      "Expected a JSON array of journal events")
    return
  for i, ev in events.elems:
    let one = validateJournalEventNode(ev)
    for f in one.findings:
      var ff = f
      ff.path = "[" & $i & "]." & f.path
      result.findings.add(ff)
    if one.decision == trdUnsafe:
      result.decision = trdUnsafe
    elif one.decision == trdUnverified and result.decision != trdUnsafe:
      result.decision = trdUnverified
    elif one.decision == trdInvalid and result.decision == trdValid:
      result.decision = trdInvalid

proc replayMissionTraceJson*(trace: JsonNode): TraceReplayReport =
  ## Validates a mission-trace document offline. Never executes tools.
  result = TraceReplayReport(
    decision: trdValid,
    findings: @[],
    warnings: @[],
    replayExecutedTools: false,
    replayReadFilesystem: false,
    replayAttemptedPromotion: false,
    format: "mission_trace"
  )
  if trace.isNil or trace.kind != JObject:
    result.decision = trdUnverified
    result.format = "unknown"
    addFinding(result.findings, trfkUnknownFormat, "High", "",
      "Unknown or empty mission-trace format")
    return

  if looksLikeJournalEvent(trace) and not looksLikeMissionTrace(trace):
    return validateJournalEventNode(trace)

  if not looksLikeMissionTrace(trace) and not looksLikeJournalEvent(trace):
    result.decision = trdUnverified
    result.format = "unknown"
    addFinding(result.findings, trfkUnknownFormat, "High", "",
      "Unrecognized JSON document (not mission_trace or journal_event)")
    return

  result.missionId =
    if trace.hasKey("missionId") and trace["missionId"].kind == JString:
      trace["missionId"].getStr()
    else: ""
  result.sessionId =
    if trace.hasKey("sessionId") and trace["sessionId"].kind == JString:
      trace["sessionId"].getStr()
    else: ""
  result.findings = validateTraceSecurityInvariants(trace)

  for f in result.findings:
    if f.severity == "Critical":
      result.decision = trdUnsafe
    elif f.severity == "High" and result.decision != trdUnsafe:
      result.decision = trdInvalid

proc replayMissionTraceMarkdown*(content: string): TraceReplayReport =
  ## Markdown replay is not a verified path in this SDK lot.
  result = TraceReplayReport(
    decision: trdUnverified,
    findings: @[TraceReplayFinding(
      kind: trfkUnknownFormat, severity: "High", path: "",
      message: "Markdown mission-trace replay is not verified")],
    warnings: @["Markdown replay not verified; use JSON."],
    format: "unknown"
  )
  discard content

proc redactAndReplay*(trace: JsonNode): TraceReplayReport =
  ## Convenience: redact then validate (still never executes tools).
  replayMissionTraceJson(redactTraceNode(trace))
