## Opt-in, scoped file and Nim declaration discovery for Linux agents.
import std/[json, jsonutils, options, strutils]
import ./discovery/[index, symbols]
import ./core/[runtime, task_runtime]
import ./context/evidence
import ./tools/registry
export index, symbols

const DiscoveryToolName* = "searchDiscovery"

proc toolResult*(r: SearchResult): JsonNode =
  result = %*{"preparation": $r.state, "outcome": $r.outcome, "coverage": toJson(r.coverage),
    "resultsTruncated": r.resultsTruncated, "hits": newJArray()}
  for hit in r.hits:
    var row = fragmentMetaToJson(hit.meta)
    row["kind"] = %hit.kind
    row["qualifiedName"] = %hit.qualifiedName
    row["signatureFingerprint"] = %hit.signatureFingerprint
    row["freshness"] = %hit.freshness
    row["contentFreshness"] = %hit.contentFreshness
    row["preparedByTaskId"] = %hit.preparedByTaskId
    result["hits"].add(row)

proc installDiscovery*(agent: Agent, idx: DiscoveryIndex, limits = PreparationLimits(),
                       requiredSymbol = ""): TaskPreparation =
  ## Register the governed search and return the optional runTask preparation hook.
  ## A requiredSymbol is an exact qualified name. Other partial coverage is usable.
  if not idx.boundTo(agent.session) or agent.tools.hasTool(DiscoveryToolName):
    raise newException(ValueError, "Discovery requires its bound session and a free tool name")
  proc authorize(args: JsonNode): string =
    if not idx.rootAuthorized(): return "Discovery root unavailable"
  proc action(args: JsonNode): Future[string] {.async.} =
    let mode = parseEnum[SearchMode](args["mode"].getStr)
    return $toolResult(idx.search(mode, args["query"].getStr))
  agent.tools.register(Tool(name: DiscoveryToolName, owner: "discovery", permissions: {tpReadOnly},
    securityLevel: secStandard, authorizeArgs: authorize, action: action,
    description: "Search the configured root by exact relative path, POSIX glob, extended regex, or qualified Nim routine substring. " &
      "Coverage is limited to the visible inventory or supported declarations. Empty hits never prove absence outside examined coverage. " &
      "Inspect preparation, outcome, filesPending, staleFiles, traversalComplete and resultsTruncated.",
    schema: %*{"type": "object", "properties": {
      "mode": {"type": "string", "enum": ["path", "glob", "regex", "symbol"]},
      "query": {"type": "string", "minLength": 1, "maxLength": 256}},
      "required": ["mode", "query"], "additionalProperties": false}))
  return proc(a: Agent, taskId: string): Option[SuspensionInfo] =
    if a != agent or not idx.boundTo(a.session):
      raise newException(ValueError, "Discovery preparation belongs to another agent")
    let receipt = idx.prepare(taskId, limits, requiredSymbol)
    if requiredSymbol.len > 0 and not receipt.requiredVerified:
      return some(SuspensionInfo(code: "discovery_required_symbol_unverified",
        reason: "Could not verify the required declaration in the current scope."))
    none(SuspensionInfo)
