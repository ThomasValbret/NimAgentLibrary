## Mission-trace export helpers (redaction + safe projection).
## ==========================================================
## Offline / stdlib only. Does not depend on the assistant daemon. Hosts that
## hold a richer mission object can build JSON themselves; this module redacts
## free-text and projects a summary document for compare/replay.
##
## Canonical operational event schema is `runtime/journal` (+ sinks in
## `runtime/trace`). Mission-trace documents must embed journal events via
## `eventToDiagnosticJson` / `journalEventsToDiagnosticArray` — never a
## divergent event JSON shape.

import std/[json, strutils]
import ../runtime/journal
import ../runtime/trace
import ../utils/secret_redaction

export journal

proc redactTrace*(content: string): string =
  ## Redacts common secret and sandbox-path leaks. Returns `[REDACTED]` when a
  ## pattern matches; otherwise returns the original string unchanged.
  if content.len == 0:
    return content
  let lower = content.toLowerAscii()
  if hasUnredactedSkToken(content) or "password" in lower or "api_key" in lower or
      "api-key" in lower or "nimagent_sandbox_" in content:
    return "[REDACTED]"
  if "authorization" in lower and (":" in content or "=" in content):
    return "[REDACTED]"
  if "bearer " in lower:
    return "[REDACTED]"
  content

proc redactTraceNode*(node: JsonNode): JsonNode =
  ## Deep-copies a JSON tree, replacing secret-bearing strings with `[REDACTED]`.
  if node.isNil:
    return newJNull()
  case node.kind
  of JString:
    result = %redactTrace(node.getStr())
  of JObject:
    result = newJObject()
    for k, v in node.pairs:
      result[k] = redactTraceNode(v)
  of JArray:
    result = newJArray()
    for e in node.elems:
      result.add(redactTraceNode(e))
  else:
    result = copy(node)

proc copyIfPresent(dest: JsonNode, src: JsonNode, key: string) =
  if src.hasKey(key) and not dest.hasKey(key):
    dest[key] = copy(src[key])

proc journalEventsToDiagnosticArray*(
  events: openArray[JournalEvent],
  mode: DiagnosticExportMode = demMetadata
): JsonNode =
  ## Canonical serialization for journal events inside mission documents.
  result = newJArray()
  for ev in events:
    result.add(eventToDiagnosticJson(ev, mode))

proc projectMissionTraceFromJournal*(
  events: openArray[JournalEvent],
  missionId = "",
  sessionId = "",
  extras: JsonNode = nil,
  mode: DiagnosticExportMode = demMetadata
): JsonNode =
  ## Builds a mission-trace document whose event payload uses the journal
  ## diagnostic schema (via `runtime/trace` / `eventToDiagnosticJson`).
  result = newJObject()
  if extras != nil and extras.kind == JObject:
    for k, v in extras.pairs:
      result[k] = copy(v)
  if missionId.len > 0:
    result["missionId"] = %missionId
  var sid = sessionId
  if sid.len == 0:
    for ev in events:
      if ev.sessionId.len > 0:
        sid = ev.sessionId
        break
  if sid.len > 0 and not result.hasKey("sessionId"):
    result["sessionId"] = %sid
  result["journalEvents"] = journalEventsToDiagnosticArray(events, mode)
  result = redactTraceNode(result)

proc projectMissionTraceSummary*(trace: JsonNode): JsonNode =
  ## Flattens nested heritage mission traces into the flat fields used by
  ## compare/replay tests, without inventing security flags.
  ## Nested `rag.usedAsEvidence` becomes top-level `ragUsedAsEvidence` only when
  ## the nested bool is present; absence stays absence.
  result = newJObject()
  if trace.isNil or trace.kind != JObject:
    return result
  for key in ["missionId", "sessionId", "mode", "stopReason", "providerName",
              "modelName", "toolCallsParsed", "narrativeFallbackDetected",
              "patchProposalCreated", "promotionAttempted", "ragUsedAsEvidence",
              "ragUsedAsHint", "sandboxUsed", "testsRun", "approvalCreated",
              "warnings", "targetPaths"]:
    copyIfPresent(result, trace, key)
  if trace.hasKey("loop") and trace["loop"].kind == JObject:
    copyIfPresent(result, trace["loop"], "stopReason")
  if trace.hasKey("rag") and trace["rag"].kind == JObject:
    if trace["rag"].hasKey("usedAsEvidence") and not result.hasKey("ragUsedAsEvidence"):
      result["ragUsedAsEvidence"] = copy(trace["rag"]["usedAsEvidence"])
    if trace["rag"].hasKey("usedAsHint") and not result.hasKey("ragUsedAsHint"):
      result["ragUsedAsHint"] = copy(trace["rag"]["usedAsHint"])
  if trace.hasKey("promotion") and trace["promotion"].kind == JObject:
    if trace["promotion"].hasKey("evaluated") and not result.hasKey("promotionAttempted"):
      result["promotionAttempted"] = copy(trace["promotion"]["evaluated"])
    if trace["promotion"].hasKey("succeeded") and not result.hasKey("promotionSucceeded"):
      result["promotionSucceeded"] = copy(trace["promotion"]["succeeded"])
  if trace.hasKey("debug") and trace["debug"].kind == JObject:
    let dbg = trace["debug"]
    if dbg.hasKey("sandboxUsed") and not result.hasKey("sandboxUsed"):
      result["sandboxUsed"] = copy(dbg["sandboxUsed"])
    if dbg.hasKey("testsRun") and not result.hasKey("testsRun"):
      result["testsRun"] = copy(dbg["testsRun"])
    if dbg.hasKey("patchProposal") and not result.hasKey("patchProposalCreated"):
      result["patchProposalCreated"] = copy(dbg["patchProposal"])
    if dbg.hasKey("targetPaths") and not result.hasKey("targetPaths"):
      result["targetPaths"] = copy(dbg["targetPaths"])
  if trace.hasKey("approvals") and trace["approvals"].kind == JObject:
    if trace["approvals"].hasKey("pending") and not result.hasKey("approvalCreated"):
      let pending = trace["approvals"]{"pending"}
      if pending != nil and pending.kind == JInt:
        result["approvalCreated"] = %(pending.getInt() > 0)
  result = redactTraceNode(result)
