## Familiar search commands over the same scoped inventory and evidence contracts.
import std/json
import ../discovery
import ./content
import ../core/runtime
import ../controls/[declarations, tool_controls]
import ../runtime/hooks
import ../tools/registry

proc attachSearchCommands*(agent: Agent, idx: DiscoveryIndex, limits = PreparationLimits(),
                           contentLimits = ContentSearchLimits()) =
  agent.requireModuleIdle()
  if not idx.boundTo(agent.session) or not contentLimits.valid or limits.maxMillis <= 0 or
      limits.maxFiles <= 0 or limits.maxBytes <= 0 or limits.maxEntries <= 0 or
      agent.tools.hasTool("grep") or agent.tools.hasTool("find"):
    raise newException(ValueError, "Search commands require a bound index, positive limits and free names")
  proc register(name: string, mode: SearchMode, description: string) =
    var props = %*{"query": {"type":"string","minLength":1,"maxLength":256}}
    if mode == contentRegex: props["pathGlob"] = %*{"type":"string","maxLength":256}
    agent.tools.register(Tool(name:name, owner:"discovery", permissions:{tpReadOnly},
      securityLevel:secStandard, description:description &
        " Empty hits apply only to examined coverage. Inspect preparation, coverage and resultsTruncated.",
      schema: %*{"type":"object","properties":props,"required":["query"],"additionalProperties":false},
      authorizeArgs: proc(a: JsonNode): string =
        if not idx.rootAuthorized(): return "Discovery root unavailable",
      action: proc(a: JsonNode): Future[string] {.async.} =
        return $toolResult(idx.search(mode, a["query"].getStr, maxMillis=limits.maxMillis,
          pathGlob=a{"pathGlob"}.getStr, contentLimits=contentLimits, matchBasename=mode == glob))))
    agent.attachUtility(beforeTool, name, proc(input: HookInput) =
      let id = if input.taskId.len > 0: input.taskId else: input.actionId
      discard idx.prepare(id, limits))
  register("grep", contentRegex, "Search authorized UTF-8 lines using a POSIX extended regex. Optional pathGlob.")
  register("find", glob, "Find authorized files by basename at any depth or by a relative path glob containing a slash.")

proc searchControls*(channels: set[ControlMode]): seq[ControlDeclaration] =
  proc query(value: string): JsonNode = %*{"query":value}
  @[toolControl[string]("grep", "Search content (POSIX ERE)", "grep", channels, query),
    toolControl[string]("find", "Find relative paths (POSIX glob)", "find", channels, query)]
