## Revisioned workspace documents for the next inference and pending effect.
import std/[json, os, strutils, options, sequtils, algorithm, tables]
import ../core/runtime
import ../utils/async_compat
import ../tools/registry
import ../workspace/[project_files, project_policy]
import ../discovery/arch_report
import ./[prepared_sources, selection, evidence, store_contract, task_assembler]

type
  GuidanceTarget* = object
    tool*: string
    fields*: seq[string]
    absolutePaths*: bool
    beforeEffect*: bool
  ProjectGuidance* = object
    id*: string = "project-guidance"
    names*: seq[string]
    admitsSource*:proc(root,path:string):bool {.closure.} ## Host read policy for non-Git directories.
    targets*: seq[GuidanceTarget]
    nearestFirst*: bool
    maxContextTokens*: int ## Zero inherits the agent context ceiling.
    reservedOutputTokens*: int = 512
    maxSourceBytes*: int = 8192
    maxSources*: int = 16
    initialPaths*: seq[string]

proc architectureGuidanceSource*(report: ArchitectureReport, uri = "architecture-report.md"):
    tuple[path, content: string] =
  ## Admits a discovery `ArchitectureReport` as a guidance source document.
  ## Hosts can seed `PreparedSource` / guidance caches without re-walking disk.
  (uri, report.markdown)

proc guidanceTargets*(registry: ToolRegistry): seq[GuidanceTarget] =
  ## Snapshot the path declarations of the currently registered tools. Hosts can
  ## inspect, narrow or replace these targets before attaching their guidance.
  for name, tool in registry.tools:
    let inputs = tool.pathInputs
    if inputs.fields.len > 0:
      for field in inputs.fields:
        if tool.schema{"properties", field, "type"}.getStr != "string" or
            (inputs.beforeEffect and %field notin tool.schema{"required"}.getElems(@[])):
          raise newException(ValueError, "Invalid path declaration for " & name & "." & field)
      result.add(GuidanceTarget(tool: name, fields: inputs.fields,
        absolutePaths: inputs.absolutePaths, beforeEffect: inputs.beforeEffect))
  result.sort(proc(a, b: GuidanceTarget): int = cmp(a.tool, b.tool))

proc attachProjectGuidance*(agent: Agent, root: string, policy: ProjectFilePolicy, guidance: ProjectGuidance) =
  agent.requireModuleIdle()
  if guidance.maxSourceBytes <= 0 or guidance.maxSources <= 0 or guidance.names.len == 0:
    raise newException(ValueError, "Set positive project guidance limits and source names")
  let ceiling = if guidance.maxContextTokens > 0: guidance.maxContextTokens else: agent.config.maxContextTokens
  if guidance.reservedOutputTokens <= 0 or ceiling <= guidance.reservedOutputTokens:
    raise newException(ValueError, "Set a project context ceiling above the output reserve")
  for name in guidance.names:
    checkProjectPath(name, true)
    if '/' in name: raise newException(ValueError, "Expected a guidance filename")
  let canonical = expandFilename(root)
  var focus = guidance.initialPaths
  proc sourcePaths(paths: seq[string]): seq[string] =
    var directories = @[""]
    for path in paths:
      checkProjectPath(path,true)
      var current = ""
      for part in path.parentDir.split('/'):
        if part in ["", "."]: continue
        current = current / part
        if current notin directories: directories.add(current)
    if guidance.nearestFirst:
      directories.reverse()
    for dir in directories:
      for name in guidance.names:
        let path = dir / name
        result.add(path)

  proc sources(candidates: seq[string]): seq[tuple[path, content:string]] =
    for path in candidates:
      let permitted = if guidance.admitsSource == nil: policy.projectAllows(canonical,path,paRead)
                      else: guidance.admitsSource(canonical,path)
      if not permitted: continue
      try:
        let content = projectText(canonical,path,guidance.maxSourceBytes,allowHidden=true)
        if content.len > 0:
          if result.len >= guidance.maxSources:
            raise newException(ValueError,"Scoped project guidance exceeds source limit")
          result.add((path,content))
      except ProjectFileError as err:
        if err.code != "absent": raise

  proc pathsFor(rule: GuidanceTarget, args: JsonNode): seq[string] =
    for field in rule.fields:
      var path = args{field}.getStr
      if rule.absolutePaths and path.len > 0:
        if not path.isAbsolute: raise newException(ProjectFileError,"Expected absolute workspace path")
        path = relativePath(path,canonical)
        if path == ".." or path.startsWith("../"): continue
      if path.len > 0:
        checkProjectPath(path,true)
        result.add(path)

  # Recover the most recent targeted operation, including both ends of a move.
  # The original durable conversation remains the source of its arguments.
  if focus.len == 0:
    block restore:
      for i in countdown(agent.session.entries.high,0):
        for call in agent.session.entries[i].message.toolCalls:
          for rule in guidance.targets:
            if call.name == rule.tool:
              try:
                focus = pathsFor(rule,parseJson(call.arguments))
                if focus.len > 0: break restore
              except JsonParsingError, ProjectFileError: discard

  var cache:PreparedSources
  proc collect(active: Agent): FragmentContribution =
    var current:seq[PreparedSource]
    for source in sources(sourcePaths(focus)):
      current.add(PreparedSource(uri:source.path,text:source.content))
    cache.prepareSources("context",current)

  agent.attachContributor(ContextContributor(id:guidance.id, collect:collect,
    permanent:guidance.targets.len > 0, maxContextTokens:ceiling, reservedOutputTokens:guidance.reservedOutputTokens))

  proc selectTarget(active: Agent, rule: GuidanceTarget, args: JsonNode): string =
    try: focus = pathsFor(rule,args)
    except ProjectFileError as err: return err.msg
    if rule.absolutePaths and focus.len == 0: return "" # No target in this guidance root.
    if rule.beforeEffect:
      let applicable = sourcePaths(focus)
      let current = sources(applicable)
      if active.lastContextManifest.isSome:
        for fragment in active.lastContextManifest.get.includedFragments:
          if fragment.contributorId == guidance.id and fragment.sourceUri in applicable and not current.anyIt(it.path == fragment.sourceUri):
            return "Review the refreshed project guidance before retrying this operation."
      for source in current:
        let revision = computeContentSha256(source.content)
        if active.lastContextManifest.isNone or not active.lastContextManifest.get.includedFragments.anyIt(
            it.contributorId == guidance.id and it.sourceUri == source.path and it.revision == revision and it.completeSource):
          return "Review the refreshed project guidance before retrying this operation."

  proc guard(rule: GuidanceTarget, tool: Tool): proc(args:JsonNode):string {.closure.} =
    let prior = tool.authorizeArgs
    result = proc(args:JsonNode):string =
      if prior != nil:
        result = prior(args)
        if result.len > 0: return
      result = selectTarget(agent,rule,args)

  for rule in guidance.targets:
    if rule.beforeEffect and agent.tools.hasTool(rule.tool):
      agent.tools.tools[rule.tool].authorizeArgs = guard(rule,agent.tools.getTool(rule.tool))
  # Refresh again after confirmation; the operator may have waited or edited guidance.
  let previous = agent.hooks.beforeToolCall
  agent.hooks.beforeToolCall = proc(active: Agent, name: string, args: JsonNode): Future[bool] {.async.} =
    if previous != nil and not await previous(active,name,args): return false
    for rule in guidance.targets:
      if name == rule.tool and selectTarget(active,rule,args).len > 0: return false
    return true
