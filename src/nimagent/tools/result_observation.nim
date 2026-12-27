## Bounded, closed-vocabulary observation of SDK navigation/work responses.
## This does not decide whether a tool completed, authorize an effect, or
## publish result text. It records a logical outcome before projection.
import std/json
import ../validation/strict_json

type ToolResultObservation* = enum
  troUnobserved = "unobserved", troSucceeded = "succeeded", troFailed = "failed"

proc observesToolResult*(tool: string): bool =
  tool in ["workRead", "workEdit", "workEditExact", "workEditHashline", "workEditPatch", "workCommand", "workSearch",
    "scopeReadFile", "scopeDiscover", "read_context_fragment",
    "searchDiscovery", "searchRelevantPassages"]

proc observeToolResult*(tool, raw: string): ToolResultObservation =
  if not observesToolResult(tool) or raw.len notin 1..65536: return
  var node: JsonNode
  try: node = parseStrictObject(raw)
  except CatchableError: return
  let status = node{"status"}.getStr
  let ok = node{"ok"}
  # Never read stdout/stderr, nested arbitrary text, or infer from prose.
  if tool == "read_context_fragment":
    if ok != nil and ok.kind == JBool:
      return (if ok.getBool: troSucceeded else: troFailed)
    return
  if status in ["denied", "failed", "stale_revision", "invalid_edit",
      "limit_exceeded", "launch_failed", "indeterminate", "output_limit",
      "timed_out", "not_found", "unavailable", "invalid_line_range"]:
    return troFailed
  if ok != nil and ok.kind == JBool and not ok.getBool: return troFailed
  if tool == "workCommand":
    let code = node{"exitCode"}
    if code != nil and code.kind == JInt and code.getBiggestInt != 0:
      return troFailed
    if status == "ok" and code != nil and code.kind == JInt:
      return troSucceeded
    return
  if status == "ok": return troSucceeded
  if tool in ["searchDiscovery", "searchRelevantPassages"] and
      node{"status"} == nil and node{"hits"} != nil and node["hits"].kind == JArray:
    return troSucceeded
