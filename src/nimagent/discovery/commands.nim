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
  let workspace = idx.workspaceIndexes()
  proc selected(args: JsonNode): seq[DiscoveryIndex] =
    if args{"root"}.getStr.len > 0 and indexForRoot != nil:
      return @[indexForRoot(args["root"].getStr)]
    workspace()

  proc register(name: string, mode: SearchMode, description: string) =
    var props = %*{"query": {"type":"string","minLength":1,"maxLength":256}}
    if indexForRoot != nil: props["root"] = %*{"type":"string", "minLength":1, "description":"Limit search to this authorized absolute directory. Omit to search the workspace and added directories."}
    if mode == contentRegex: props["pathGlob"] = %*{"type":"string","maxLength":256}
    agent.tools.register(Tool(name:name, owner:"discovery", permissions:{tpReadOnly},
      securityLevel:secStandard, description:description &
        " Empty hits apply only to examined coverage. Inspect preparation, coverage and resultsTruncated.",
      schema: %*{"type":"object","properties":props,"required":["query"],"additionalProperties":false},
      authorizeArgs: proc(a: JsonNode): string =
        var authorized = false
        for current in selected(a):
          if current == nil or not current.boundTo(agent.session): return "Discovery root unavailable"
          if not authorized: authorized = current.rootAuthorized()
        if not authorized: return "Discovery root unavailable",
      action: proc(a: JsonNode): Future[string] {.async.} =
        let roots = selected(a)
        for current in roots:
          if current == nil or not current.boundTo(agent.session): raise newException(ValueError, "Discovery root unavailable")
        let pattern = a["query"].getStr
        let pathGlob = a{"pathGlob"}.getStr
        if roots.len == 1:
          return $toolResult(roots[0].search(mode, pattern, maxMillis=limits.maxMillis,
            maxEntries=limits.maxEntries, maxVerifyBytes=min(4 * 1024 * 1024, limits.maxBytes),
            pathGlob=pathGlob, contentLimits=contentLimits, matchBasename=mode == glob))
        return $toolResult(searchWorkspace(roots, mode, pattern, limits, pathGlob, contentLimits))))
    agent.attachUtility(beforeTool, name, proc(input: HookInput) =
      let id = if input.taskId.len > 0: input.taskId else: input.actionId
      let roots = selected(input.arguments)
      for current in roots:
        if current == nil or not current.boundTo(agent.session): return
      if roots.len == 1:
        if roots[0].rootAuthorized(): discard roots[0].prepare(id, limits)
      else: prepareWorkspace(roots, id, limits))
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
  operatorModule(cmkSearch, proc(): ModuleInstance =
    let scopes = newWorkspaceScopes(policy)
    result.commands = scopes.scopeControls(channels)
    if searchShortcuts: result.commands.add(searchControls(channels))
    result.attach = proc(a: Agent) =
      scopes.bindSession(a.session)
      let primary = newDiscoveryIndex(scopes, root)
      var recentPath: string
      var recent: DiscoveryIndex
      proc forRoot(path: string): DiscoveryIndex =
        if not path.isAbsolute or normalizedPath(path) != path: return nil
        if path == root: return primary
        if path != recentPath:
          recent = newDiscoveryIndex(scopes, path)
          recentPath = path
        return recent
      a.attachSearchCommands(primary, limits, contentLimits, forRoot))
