## Optional bridge to the sole registered workEdit implementation.
import std/[json, strutils, options]
import ./behavior
import ../tools/work_tools
import ../core/runtime
export behavior, work_tools

proc diagnoseWorkTool*(tool, output: string): Diagnosis =
  if tool notin [WorkReadToolName,WorkEditToolName,WorkSearchToolName,WorkCommandToolName]:
    return observation(ofState,"tool_completed",efObserved,ccContinue)
  var body: JsonNode
  try: body = parseJson(output)
  except ValueError: discard
  if body == nil or body.kind != JObject: return observation(ofUnknown,"unknown_result",efUnknown,ccReconcile)
  let status = body{"status"}.getStr
  let code = body{"code"}.getStr
  if status == "indeterminate": return observation(ofState,"unknown_effect",efUnknown,ccReconcile)
  if tool == WorkCommandToolName and status in ["failed","timed_out","launch_failed","output_limit"]:
    return observation(ofExecution,status,(if status == "launch_failed": efNone else: efUnknown),
      (if status == "launch_failed": ccStop else: ccReconcile))
  if status == "ok":
    if tool == WorkEditToolName:
      if body{"applied"} == nil or body["applied"].kind != JBool:
        return observation(ofUnknown,"missing_effect_receipt",efUnknown,ccReconcile)
      if body["applied"].getBool: return observation(ofState,"edit_applied",efApplied,ccContinue)
      return observation(ofState,"no_change",efNone,ccVerify)
    # Bind the evidence to the actual response, including its page or search hits.
    return observation(ofState,"resource_observed",efObserved,ccContinue,
      evidence=(if tool == WorkReadToolName and body.hasKey("anchoredLines"):
                  $(%*[body{"path"},body{"revision"},body{"startLine"},body["anchoredLines"],body{"partialLine"}])
                elif tool == WorkReadToolName: $(%*[body{"path"},body{"revision"},body{"startLine"},body{"content"}])
                elif tool == WorkSearchToolName and body.hasKey("hits"): $(body["hits"]) else: ""))
  case code
  of "stale_revision": observation(ofState,code,efNone,ccRefresh)
  of "invalid_anchor": observation(ofContract,code,efNone,ccRead)
  of "ambiguous_edit", "unproven_patch_target": observation(ofContract,code,efNone,ccClarify)
  of "worktree_locked": observation(ofState,code,efNone,ccStop)
  of "read_only_path","mandate_denied","command_not_approved","path_outside_mandate",
      "path_traversal_forbidden","symlink_target_forbidden","header_path_mismatch",
      "untracked_target_forbidden","edit_limit","limit_or_text_profile":
    observation(ofSecurity,code,efNone,ccStop)
  of "missing_trailing_newline","missing_git_diff_header","missing_unified_file_headers",
      "hunk_line_count_mismatch","patch_unapplicable","malformed_hunk_header","missing_hunks",
      "empty_patch","invalid_hunk_line_prefix","empty_unprefixed_hunk_line","unknown_diff_metadata",
      "misordered_plus_header","unexpected_top_level_line","duplicate_minus_header",
      "duplicate_file_diff_block","invalid_backslash_hunk_line","non_standard_diff_prefix",
      "non_standard_minus_prefix","non_standard_plus_prefix":
    observation(ofContract,code,efNone,ccFixFormat)
  else:
    if status == "denied": observation(ofSecurity,"denied",efNone,ccStop)
    elif status == "limit_exceeded": observation(ofSecurity,"limit_exceeded",efNone,ccStop)
    else: observation(ofUnknown,"unknown_result",efUnknown,ccReconcile)

proc classifyEdit*(output: string): ObservationKind =
  ## Coarse compatibility projection. New policies consume diagnoseWorkTool.
  let d = diagnoseWorkTool(WorkEditToolName,output)
  case d.family
  of ofContract: obFormatRefusal
  of ofSecurity: obDenied
  of ofState:
    if d.code in ["edit_applied","no_change"]: obProgress else: obUnknown
  else: obUnknown

proc configureEditing*(agent: Agent, editor: WorkEditor, policy: AdaptivePolicy,
    task: TaskProfile, profile = ModelProfile(),
    permitted = {esExact, esPatch, esHashline}): Selection {.discardable.} =
  if task.requiredAction != WorkEditToolName: raise newException(ValueError, "Editing requires workEdit")
  let previous = agent.behavior
  let previousContract = agent.session.getFact(BehaviorFact)
  var available: seq[string]
  for strategy in permitted: available.add(($strategy)[2..^1].toLowerAscii())
  var effective = policy
  if editor.forcedStrategy.isSome:
    let pin = ($editor.forcedStrategy.get)[2..^1].toLowerAscii()
    if effective.overrideTechnique.len > 0 and effective.overrideTechnique != pin:
      raise newException(ValueError,"Conflicting explicit editor preferences")
    effective.overrideTechnique = pin
  let chosen = configureBehavior(agent, effective, task, profile,
    available, "exact", diagnose=diagnoseWorkTool)
  agent.behavior.editorContract = chosen.technique
  agent.behavior.editorOverride = chosen.rule == "host_override"
  try:
    editor.selectEditStrategy(agent, parseEnum[EditStrategy]("es" & chosen.technique.capitalizeAscii))
  except:
    agent.session.setFact(BehaviorFact, previousContract)
    agent.behavior = previous
    raise
  chosen

type EditSwitchSuggestion* = object
  current*, proposed*: EditStrategy
  sessionId*, runId*, evidenceId*, contract*, qualification*: string
  boundary*, contextChange*: string

proc suggestEditSwitch*(agent: Agent, editor: WorkEditor, previousRun: string,
    task: TaskProfile, policy: AdaptivePolicy, profile: ModelProfile,
    permitted = {esExact,esPatch,esHashline}): EditSwitchSuggestion =
  agent.requireModuleIdle()
  var latestRun = ""
  for event in agent.journal.events:
    if event.kind in {jekRunCompleted,jekRunFailed}: latestRun = event.runId
  if latestRun != previousRun: raise newException(ValueError,"Suggestion requires the most recent completed run")
  let revised = agent.observedTask(task,previousRun)
  if TaskFact(name:"repeatedRefusal",value:"true",source:tsObserved) notin revised.facts:
    raise newException(ValueError,"No attested stagnation in that run")
  var allowed: seq[string]
  for strategy in permitted: allowed.add(($strategy)[2..^1].toLowerAscii)
  let selection = selectBehavior(policy,profile,revised,allowed,"exact")
  let proposed = parseEnum[EditStrategy]("es" & selection.technique.capitalizeAscii)
  if editor.forcedStrategy.isSome: raise newException(ValueError,"Host pinned the editor")
  if proposed == editor.activeStrategy or selection.rule notin ["experimental_opt_in","host_qualified","host_override"]:
    raise newException(ValueError,"A distinct authorized technique is required")
  EditSwitchSuggestion(current:editor.activeStrategy,proposed:proposed,sessionId:agent.session.sessionId,
    contract:agent.session.getFact(BehaviorFact),runId:previousRun,qualification:selection.rule,
    evidenceId:selection.evidenceId,boundary:"idle_reconciled",contextChange:"replace workRead and workEdit schemas")

proc applyEditSwitch*(agent: Agent, editor: WorkEditor, suggestion: EditSwitchSuggestion,
    task: TaskProfile, policy: AdaptivePolicy, profile: ModelProfile,
    permitted = {esExact,esPatch,esHashline}) =
  let current = agent.suggestEditSwitch(editor,suggestion.runId,task,policy,profile,permitted)
  if current != suggestion: raise newException(ValueError,"Stale switch suggestion")
  agent.configureEditing(editor,policy,agent.observedTask(task,current.runId),profile,permitted)
