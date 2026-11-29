## Familiar search commands over the same scoped inventory and evidence contracts.
import std/[json, os]
import ../discovery
import ../workspace/scopes
import ./content
import ../core/runtime
import ../controls/[declarations, tool_controls]
import ../runtime/hooks
import ../tools/registry

proc attachSearchCommands*(agent: Agent, idx: DiscoveryIndex, limits = PreparationLimits(),
                           contentLimits = ContentSearchLimits(),
                           indexForRoot: proc(path: string): DiscoveryIndex {.closure.} = nil) =
  agent.requireModuleIdle()
  if not idx.boundTo(agent.session) or not contentLimits.valid or limits.maxMillis <= 0 or
      limits.maxFiles <= 0 or limits.maxBytes <= 0 or limits.maxEntries <= 0 or
      agent.tools.hasTool("grep") or agent.tools.hasTool("find"):
    raise newException(ValueError, "Search commands require a bound index, positive limits and free names")
  proc register(name: string, mode: SearchMode, description: string) =
    var props = %*{"query": {"type":"string","minLength":1,"maxLength":256}}
    if indexForRoot != nil: props["root"] = %*{"type":"string", "minLength":1, "description":"Optional authorized absolute directory"}
    proc selected(args: JsonNode): DiscoveryIndex =
      if indexForRoot == nil or args{"root"}.getStr.len == 0: return idx
      indexForRoot(args["root"].getStr)
    if mode == contentRegex: props["pathGlob"] = %*{"type":"string","maxLength":256}
    agent.tools.register(Tool(name:name, owner:"discovery", permissions:{tpReadOnly},
      securityLevel:secStandard, description:description &
        " Empty hits apply only to examined coverage. Inspect preparation, coverage and resultsTruncated.",
      schema: %*{"type":"object","properties":props,"required":["query"],"additionalProperties":false},
      authorizeArgs: proc(a: JsonNode): string =
        let current = selected(a)
        if current == nil or not current.boundTo(agent.session) or not current.rootAuthorized(): return "Discovery root unavailable",
      action: proc(a: JsonNode): Future[string] {.async.} =
        return $toolResult(selected(a).search(mode, a["query"].getStr, maxMillis=limits.maxMillis,
          pathGlob=a{"pathGlob"}.getStr, contentLimits=contentLimits, matchBasename=mode == glob))))
    agent.attachUtility(beforeTool, name, proc(input: HookInput) =
      let id = if input.taskId.len > 0: input.taskId else: input.actionId
      let current = selected(input.arguments)
      if current != nil and current.boundTo(agent.session) and current.rootAuthorized(): discard current.prepare(id, limits))
  register("grep", contentRegex, "Search authorized UTF-8 lines using a POSIX extended regex. Optional pathGlob.")
  register("find", glob, "Find authorized files by basename at any depth or by a relative path glob containing a slash.")

proc searchControls*(channels: set[ControlMode]): seq[ControlDeclaration] =
  proc query(value: string): JsonNode = %*{"query":value}
  @[toolControl[string]("grep", "Search content (POSIX ERE)", "grep", channels, query),
    toolControl[string]("find", "Find relative paths (POSIX glob)", "find", channels, query)]

proc searchModule*(policy: ScopePolicy, root: string, channels = operatorChannels,
                   searchShortcuts = false, limits = PreparationLimits(),
                   contentLimits = ContentSearchLimits()): ControlModule =
  ## The agent always gets grep and find. Operator shortcuts are independent.
  operatorModule(proc(): ModuleInstance =
    let scopes = newWorkspaceScopes(policy)
    result.commands = scopes.scopeControls(channels)
    if searchShortcuts: result.commands.add(searchControls(channels))
    result.attach = proc(a: Agent) =
      scopes.bindSession(a.session)
      var recentPath: string
      var recent: DiscoveryIndex
      proc forRoot(path: string): DiscoveryIndex =
        if not path.isAbsolute or normalizedPath(path) != path: return nil
        if path != recentPath:
          recent = newDiscoveryIndex(scopes, path)
          recentPath = path
        return recent
      a.attachSearchCommands(newDiscoveryIndex(scopes, root), limits, contentLimits, forRoot))
