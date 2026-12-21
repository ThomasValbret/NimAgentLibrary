## Opt-in, scoped file and symbol discovery for Linux agents.
## Default index uses the language registry (Nim + line-filter adapters).
import std/[json, options, strutils]
import ./discovery/[index, symbols, language_adapters, arch_report]
from ./discovery/content import valid
import ./core/[runtime, task_runtime]
import ./tools/registry
import ./runtime/hooks
import ./context/store_contract
export index, symbols, language_adapters, arch_report

const DiscoveryToolName* = "searchDiscovery"

proc installDiscoveryCatalogue*(agent: Agent, catalogue: DiscoveryCatalogue) =
  ## Extend the existing scoped pager; never add a second read tool or replace
  ## the host's dispatch policy. The map is owned by this discovery attachment.
  if agent == nil or not catalogue.boundTo(agent.session):
    raise newException(ValueError, "Catalogue requires the discovery index's bound session")
  let refs = catalogue.catalogueReferences()
  proc liveScopes(): seq[string] =
    if catalogue.boundTo(agent.session): return refs.catalogueScopes()
  proc handles(id: string): bool = refs.handlesCatalogueReference(id)
  agent.tools.registerContextPaginationTool(refs.catalogueReader(), liveScopes,
    handlesFragment = handles)

proc installDiscovery*(agent: Agent, idx: DiscoveryIndex, limits = PreparationLimits(),
                       requiredSymbol = "", contentLimits = ContentSearchLimits(),
                       refreshAfter = "", changed: proc(input: HookInput): bool = nil,
                       liveRefresh = false, eventRefresh = false,
                       catalogue: DiscoveryCatalogue = nil): TaskPreparation =
  ## Register the governed search and return the optional runTask preparation hook.
  ## A requiredSymbol is an exact qualified name. Other partial coverage is usable.
  if not valid(contentLimits): raise newException(ValueError, "Invalid content search limits")
  if not idx.boundTo(agent.session) or agent.tools.hasTool(DiscoveryToolName):
    raise newException(ValueError, "Discovery requires its bound session and a free tool name")
  if eventRefresh and not liveRefresh:
    raise newException(ValueError, "Event refresh requires live refresh")
  if catalogue != nil and not catalogue.boundToIndex(idx):
    raise newException(ValueError, "Discovery catalogue belongs to a different index")
  if (refreshAfter.len > 0) != (changed != nil) or
      (refreshAfter.len > 0 and not agent.tools.hasTool(refreshAfter)):
    raise newException(ValueError, "Supply a registered mutation tool and its receipt predicate together")
  proc authorize(args: JsonNode): string =
    if not idx.rootAuthorized(): return "Discovery root unavailable"
  proc action(args: JsonNode): Future[string] {.async.} =
    let mode = parseEnum[SearchMode](args["mode"].getStr)
    let deadlineMs = if mode in {contentLiteral, contentRegex}: limits.maxMillis else: 2000
    let report = idx.search(mode, args["query"].getStr, maxMillis = deadlineMs,
      pathGlob = args{"pathGlob"}.getStr(""), contentLimits = contentLimits)
    if catalogue != nil:
      return $catalogue.navigationSearchResult(idx, report, contentLimits.maxOutputBytes)
    return $toolResult(report)
  agent.tools.register(Tool(name: DiscoveryToolName, owner: "discovery", permissions: {tpReadOnly},
    securityLevel: secStandard, authorizeArgs: authorize, action: action,
    description: "Search the configured root. Required JSON: {\"mode\":\"symbol\",\"query\":\"dispatch\"} for declarations; use mode path for an exact relative filename, glob or regex for patterns. " &
      "contentLiteral and contentRegex search UTF-8 lines (case-sensitive, POSIX ERE). Optional pathGlob filters their relative paths. " &
      "Line previews may be clipped. Use the exact range to read the full line. " &
      "Coverage is limited to the visible inventory or supported declarations. Empty hits never prove absence outside examined coverage. " &
      "Inspect preparation, outcome, filesPending, staleFiles, traversalComplete and resultsTruncated." &
      (if catalogue != nil: " Paths in hits are workspace-relative. To list candidates use mode=glob, query=*. For a verified hit with readRef, call read_context_fragment with fragmentId=readRef and startLine from range. Read beyond declaration lines for bodies. Do not guess absolute paths. If no readRef, search by symbol or contentLiteral." else: ""),
    schema: %*{"type": "object", "properties": {
      "mode": {"type": "string", "enum": ["path", "glob", "regex", "symbol", "contentLiteral", "contentRegex"]},
      "pathGlob": {"type":"string", "maxLength":256},
      "query": {"type": "string", "minLength": 1, "maxLength": 256}},
      "required": ["mode", "query"], "additionalProperties": false}))
  if catalogue != nil: agent.installDiscoveryCatalogue(catalogue)
  if liveRefresh:
    idx.enableLiveRefresh(limits, events = eventRefresh)
  if changed != nil and not liveRefresh:
    var dirty = false
    agent.attachUtility(afterTool, refreshAfter, proc(input: HookInput) = dirty = true, enabled = changed)
    agent.attachUtility(beforeTool, DiscoveryToolName, proc(input: HookInput) =
      if dirty:
        let id = if input.taskId.len > 0: input.taskId else: input.runId
        dirty = idx.prepare(id, limits).state != ready)
  return proc(a: Agent, taskId: string): Option[SuspensionInfo] =
    if a != agent or not idx.boundTo(a.session):
      raise newException(ValueError, "Discovery preparation belongs to another agent")
    let receipt = idx.prepare(taskId, limits, requiredSymbol)
    if requiredSymbol.len > 0 and not receipt.requiredVerified:
      return some(SuspensionInfo(code: "discovery_required_symbol_unverified",
        reason: "Could not verify the required declaration in the current scope."))
    none(SuspensionInfo)
