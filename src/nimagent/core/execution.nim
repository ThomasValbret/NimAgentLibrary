## nimagent - Core Agent Execution Strategies
## ==========================================
## Orchestrates `Session`, `ContextBuilder` (budgeted turn window + `ContextManifest`),
## `Compaction` (80% trigger -> 60% target, non-destructive), dual-representation tool
## artifacts + session-scoped auto `artifactRead` (without mutating shared `ToolRegistry`),
## and `ExecutionJournal` operational events (`sessionId`, `runId`, `actionId`, checkpoints).
## Propagates `StorageError` explicitly whenever a durable `StorageBackend` fails.

import ../adaptation/correction
import ./features
import ../utils/digest
import ../utils/async_compat
import ../utils/json_compat
import ../messages
import ../providers/base
import ../storage/backend
import ../storage/artifacts
import ../memory/session
import ../memory/basic_memory
import ../context/compaction
import ../context/builder
import ../context/task_assembler
import ../tools/[registry, composition_contract]
import ../runtime/errors
import ../runtime/[journal, session_lifecycle]
when not NimAgentNoNetwork:
  import ../utils/http_compat
import ../validation/json_schema
import ./config
import ./runtime
import ./security
import ./run_result
import std/[strutils, tables, options, json]

export run_result

when NimAgentWithSecurity:
  import ./sudo_auth
  import ../tools/permissions

when NimAgentWithRag:
  import ../memory/vector_memory

when NimAgentWithSkills:
  import ../skills/skill_manager

export ExecutionMode, ContentTransmission, ResultForm, parseExecutionMode

proc workOrganization*(mode: ExecutionMode): ExecutionMode =
  ## Maps compatibility aliases to the work-organization dimension.
  case mode
  of emStream, emStructured: emReAct
  else: mode

proc resolveRunDimensions*(
  mode: ExecutionMode,
  onChunk: StreamCallback = nil,
  forceJson = false
): tuple[organization: ExecutionMode, transmission: ContentTransmission, form: ResultForm, streaming: bool] =
  ## Separates work organization, content transmission and result form.
  ## `onChunk` selects progressive transmission without replacing organization.
  let org = workOrganization(mode)
  let progressive = onChunk != nil or mode == emStream
  let form = if forceJson or mode == emStructured: rfStructured else: rfText
  (org, (if progressive: ctProgressive else: ctComplete), form, progressive)

proc observe*(
  agent: Agent,
  listener: JournalListener,
  projection: ObservationProjection = opPresentation
): ObservationSubscription {.discardable.} =
  ## Best-effort presentation observer. Returns a closable subscription.
  ## Closing the subscription does not cancel the run; use runtime cancellation.
  ## Listener errors never repeat effects. Default projection redacts free text
  ## while preserving structured attributes such as `phase`.
  if agent == nil or agent.journal == nil or listener == nil:
    raise newException(ValueError, "observe requires an agent with a journal and a non-nil listener")
  result = agent.journal.subscribeListener(listener, projection)

proc unobserve*(sub: ObservationSubscription) =
  ## Detaches an observer. Alias of `close` for hosts that prefer verb naming.
  if sub != nil:
    sub.close()

type
  ToolDispatchResult* = object
    actionId*: string
    toolCallId*: string
    toolName*: string
    followupFailed*: bool ## Native action completed, a configured after-hook did not.
    state*: ActionState       ## asCompleted, asDenied, asFailed
    errorKind*: ErrorKind     ## ekNone, ekSecurity, ekValidation, ekTool, ekConfig
    denial*: ToolDenialInfo   ## Minimal structured denial metadata on security/mandate refusal
    diagnosis*: Diagnosis
    diagnosticCode*: string
    rawOutput*: string
    projectedOutput*: string
    artifactId*: string
    durationMs*: int64
    toolMessage*: Message

  ExecutedToolEntry = object
    observation: TurnObservation
    rawMsg: Message
    projectedContent: string
    artifactId: string

# ── Effective Session Tool Resolution (Never Mutates Shared `agent.tools`!) ──

proc canAgentReadArtifacts*(agent: Agent): bool =
  let registered = agent.tools != nil and agent.tools.hasTool(ArtifactReadToolName)
  let owner = if registered: agent.tools.getTool(ArtifactReadToolName).owner else: "artifacts"
  (registered or agent.config.contextBudget.toolProjection.autoArtifactRead) and
    (agent.presentation == nil or agent.presentation.allows(owner, ArtifactReadToolName))

proc isAutoArtifactReadActive*(agent: Agent): bool =
  ## True when session-scoped `artifactRead` should be exposed automatically:
  ## enabled in config, at least one artifact exists in this session, and no
  ## custom `artifactRead` tool is already registered on `agent.tools`.
  agent.config.contextBudget.toolProjection.autoArtifactRead and
  agent.session != nil and
  agent.session.artifactIds.len > 0 and
  (agent.tools == nil or not agent.tools.hasTool(ArtifactReadToolName))

proc presentationOwner*(agent: Agent, name: string): string =
  if agent.tools != nil and agent.tools.hasTool(name): return agent.tools.getTool(name).owner
  if name == ArtifactReadToolName and agent.isAutoArtifactReadActive: return "artifacts"

proc getEffectiveToolsSchema*(agent: Agent): JsonNode =
  ## Builds the JSON tools schema for the current inference call without mutating `agent.tools`.
  var arr = newJArray()
  if agent.tools != nil and agent.tools.tools.len > 0:
    let baseSchema = agent.registeredToolsSchema()
    if baseSchema != nil and baseSchema.kind == JArray:
      for item in baseSchema:
        let name = item{"function","name"}.getStr
        let owner = agent.tools.getTool(name).owner
        if agent.presentation != nil:
          if not agent.presentation.allows(owner,name): continue
          item["function"]["description"] = %agent.presentation.fragment(owner,"tool." & name,item{"function","description"}.getStr)
        arr.add(item)

  const defaultDescription = "Read a paginated line/byte slice or filter lines inside a large tool output artifact stored in this session."
  if isAutoArtifactReadActive(agent) and (agent.presentation == nil or agent.presentation.allows("artifacts", ArtifactReadToolName)):
    let description = if agent.presentation == nil: defaultDescription
                      else: agent.presentation.fragment("artifacts", "tool." & ArtifactReadToolName, defaultDescription)
    arr.add(%*{
      "type": "function",
      "function": {
        "name": ArtifactReadToolName,
        "description": description,
        "parameters": artifactReadSchema()
      }
    })

  if arr.len == 0:
    return nil
  return arr

# ── Validated Single Tool Execution Pipeline + Dual Artifact Representation ──

when NimAgentWithSecurity:
  proc requiresHumanConfirmation(effLevel: SecurityLevel, toolName: string, perms: ToolPermissions): bool =
    case effLevel
    of secNone:
      return false
    of secStandard, secCognitif:
      return isDangerousAction(toolName) or requiresConfirmation(perms)
    of secAlways, secSudo:
      return true

proc independentReads(agent: Agent, calls: seq[ToolCall]): bool =
  if calls.len < 2 or agent.tools == nil or agent.behavior != nil or
      agent.hooks.beforeToolCall != nil or agent.hooks.afterToolCall != nil or
      agent.hooks.calls.len > 0 or agent.metaBindings.len > 0 or
      agent.mandateCheck != nil: return false
  for call in calls:
    if not agent.tools.hasTool(call.name): return false
    let tool = agent.tools.getTool(call.name)
    if tool.permissionsInferred or tpReadOnly notin tool.permissions or
        (tool.permissions * {tpWriteOnly, tpShell, tpDangerous, tpRequiresConfirmation}) != {} or
        tool.mandatoryConfirmation or tool.requiresResolvedActions or tool.authorizeArgs != nil:
      return false
    when NimAgentWithSecurity:
      let level = agent.getToolSecurity(call.name)
      if level == secCognitif or requiresHumanConfirmation(level, call.name, tool.permissions): return false
  true

type
  DispatchScope = ref object
    taskId: string
    extraCalls: int
    reserve: proc(): bool {.closure.}
  DispatchPath = object
    scope: DispatchScope
    names: seq[string]
    fromModel, nativeOwner: bool

proc dispatchInner(agent: Agent, tc: ToolCall, userPrompt, runId, parentActionId,
    decisionSource, targetCriterion: string, adjustment: CallAdjustment,
    path: DispatchPath): Future[ToolDispatchResult] {.async.} =
  ## Shared tool validation, security/permission check, JSON Schema check, call-time mandate check,
  ## journaling, execution, and dual artifact projection pipeline used identically for LLM,
  ## deterministic procedure, and classifier tool invocations.
  let actId = if agent.journal != nil: agent.journal.newActionId("act") else: "act_0"
  var meta: MetaBinding
  for binding in agent.metaBindings:
    if binding.owner == tc.name and not path.nativeOwner:
      meta = binding
      break

  var reqAttrs = %*{
    "toolCallId": tc.id,
    "toolName": tc.name,
    "arguments": tc.arguments,
    "decisionSource": decisionSource
  }
  if meta.invoke != nil:
    reqAttrs["toolName"] = %meta.name
    reqAttrs["publicTool"] = %tc.name
    reqAttrs["composition"] = %true
  if agent.normalizeArguments != nil and path.fromModel:
    reqAttrs.delete("arguments")
    if adjustment.sessionMessageId.len > 0:
      reqAttrs["sessionMessageId"] = %adjustment.sessionMessageId
      reqAttrs["callIndex"] = %adjustment.callIndex
    reqAttrs["argumentsSha256"] = if adjustment.refusal == "normalization_size_limit": newJNull() else: %sha256Hex(tc.arguments)
    reqAttrs["argumentBytes"] = %tc.arguments.len
  if targetCriterion.len > 0:
    reqAttrs["targetCriterion"] = %targetCriterion

  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekToolRequested,
      runId = runId,
      actionId = actId,
      parentActionId = parentActionId,
      message = "Tool requested (" & decisionSource & "): " & tc.name,
      attributes = reqAttrs
    )

  proc denyTool(
    errMsg: string,
    kind: ErrorKind,
    usage: TokenUsage = TokenUsage(),
    denial: ToolDenialInfo = ToolDenialInfo(), diagnosticCode = ""
  ): ToolDispatchResult =
    let effDenial =
      if denial.denied: denial
      elif kind == ekSecurity:
        ToolDenialInfo(
          denied: true,
          scope: msTool,
          code: "security_denied",
          subject: tc.name,
          reason: errMsg,
          evaluatedAtMs: nowUnixMs()
        )
      else:
        ToolDenialInfo(denied: false, scope: msNone)

    var denyAttrs = reqAttrs.copy()
    denyAttrs["errorKind"] = %($kind)
    if effDenial.denied:
      denyAttrs["denial"] = denialInfoToJson(effDenial)

    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekToolDenied,
        runId = runId,
        actionId = actId,
        parentActionId = parentActionId,
        usage = usage,
        message = errMsg,
        attributes = denyAttrs
      )
    return ToolDispatchResult(
      actionId: actId,
      toolCallId: tc.id,
      toolName: tc.name,
      state: asDenied,
      errorKind: kind,
      denial: effDenial,
      diagnosticCode: (if diagnosticCode.len > 0: diagnosticCode elif denial.denied: "mandate_denied" else: "permission_denied"),
      rawOutput: errMsg,
      projectedOutput: "",
      artifactId: "",
      durationMs: 0,
      toolMessage: toolMsg(errMsg, tc.id, tc.name)
    )

  if agent.presentation != nil and path.fromModel:
    let owner = agent.presentationOwner(tc.name)
    if not agent.presentation.allows(owner,tc.name):
      return denyTool("Tool outside the presented interface", ekSecurity, diagnosticCode="tool_forbidden")
  if adjustment.refusal == "tool_not_presented":
    return denyTool("Tool absent from the current schema", ekSecurity, diagnosticCode="tool_forbidden")
  if adjustment.refusal.len > 0:
    return denyTool("Invalid structured arguments: " & adjustment.refusal, ekValidation, diagnosticCode=adjustment.refusal)

  if agent.behavior != nil and path.fromModel and
      tc.name notin agent.behavior.presentedTools:
    if agent.tools == nil or not agent.tools.hasTool(tc.name):
      return denyTool("Unknown tool in active context", ekValidation, diagnosticCode="wrong_tool")
    return denyTool("Tool outside the active decision context", ekSecurity, diagnosticCode="tool_forbidden")

  var argsNode = newJObject()
  if tc.arguments.strip().len > 0:
    try:
      argsNode = parseJson(tc.arguments)
    except CatchableError as e:
      return denyTool("Error: Invalid JSON arguments: " & e.msg, ekValidation, diagnosticCode="invalid_json")

  if argsNode.kind != JObject:
    return denyTool("Error validating tool '" & tc.name & "': arguments must be a JSON object.", ekValidation, diagnosticCode="invalid_argument_type")

  let autoRead = (tc.name == ArtifactReadToolName) and isAutoArtifactReadActive(agent)
  let toolExists = agent.tools != nil and agent.tools.hasTool(tc.name)

  if not autoRead and not toolExists:
    return denyTool("Error: Tool '" & tc.name & "' does not exist.", ekValidation, diagnosticCode="wrong_tool")

  var childFailure: ToolDispatchResult
  proc children(source: string, ownerStep: bool): ChildDispatch =
    return proc(name: string, args: JsonNode): Future[ChildResult] {.async.} =
      let nativeOwner = ownerStep and name == tc.name
      if args == nil or args.kind != JObject or not agent.tools.hasTool(name):
        return ChildResult(visible: "Invalid bound tool or arguments")
      if (name == tc.name and not nativeOwner) or name in path.names:
        return ChildResult(visible: "Tool composition cycle")
      if not nativeOwner:
        for binding in agent.metaBindings:
          if binding.owner == name: return ChildResult(visible: "A bound owner requires its own public invocation")
      if path.scope.extraCalls >= 64 or (path.scope.reserve != nil and not path.scope.reserve()):
        return ChildResult(visible: "Tool composition budget exhausted")
      inc path.scope.extraCalls
      let child = ToolCall(name: name, id: tc.id & "." & $path.scope.extraCalls, arguments: $args)
      let childPath = DispatchPath(scope: path.scope, names: path.names & @[tc.name],
        fromModel: path.fromModel, nativeOwner: nativeOwner)
      var dispatched: ToolDispatchResult
      try:
        dispatched = await dispatchInner(agent, child, userPrompt, runId, actId,
          source, targetCriterion, CallAdjustment(), childPath)
      except ToolCallBudgetExhaustedError:
        return ChildResult(visible: "Shared tool-call budget exhausted")

      if dispatched.state in {asDenied, asFailed}: childFailure = dispatched
      return ChildResult(completed: dispatched.state == asCompleted,
        ok: dispatched.state == asCompleted and not dispatched.followupFailed,
        output: dispatched.rawOutput, visible: dispatched.toolMessage.content)

  proc runHooks(phase: HookPhase, output: string): Future[string] {.async.} =
    for hook in agent.hooks.calls:
      if hook.owner != tc.name or hook.phase != phase: continue
      let input = HookInput(phase: phase, sessionId: agent.session.sessionId, tool: tc.name, taskId: path.scope.taskId, runId: runId, actionId: actId,
        arguments: argsNode.copy(), output: output)
      agent.runCancellation.raiseIfCancelled()
      try:
        if hook.enabled != nil and not hook.enabled(input): continue
        if hook.utility != nil:
          hook.utility(input)
        else:
          let child = await children("hook", false)(hook.tool, hook.arguments(input))
          if not child.ok or (hook.accepts != nil and not hook.accepts(child.output)):
            return "Hook tool did not complete: " & hook.tool
      except StorageError, ToolOutcomeUnknownError, RunCancelledError:
        raise
      except CatchableError as e:
        return "Hook failed: " & e.msg
    return ""

  if meta.invoke != nil:
    if validateToolArguments(argsNode, meta.schema).len > 0:
      return denyTool("Invalid metatool arguments", ekValidation)
    agent.runCancellation.raiseIfCancelled()
    if agent.toolCallBudget != nil:
      agent.ensureProviderSendRegistry()
      if agent.toolCallBudget.tryReservePost(newProviderSendId("tool")) != psrReservedNew:
        return denyTool("Shared tool-call budget exhausted", ekConfig)
    let began = nowUnixMs()
    let response = await meta.invoke(agent.session.sessionId, runId, argsNode, children("metatool", true))
    let raw = $response
    let projection = storeAndProjectToolOutput(backend = agent.storage, sessionId = agent.session.sessionId,
      runId = runId, actionId = actId, toolName = tc.name, raw = raw,
      cfg = agent.config.contextBudget.toolProjection, canReadArtifact = canAgentReadArtifacts(agent))
    if projection.wasExternalized: agent.session.registerArtifact(projection.artifactId)
    var visible = raw
    if projection.wasExternalized:
      # A clipped JSON prefix cannot carry a reliable continuation protocol.
      let envelope = response.copy()
      envelope.delete("results")
      envelope["resultPreview"] = %projection.projectedContent
      envelope["artifactId"] = %projection.artifactId
      visible = $envelope
    let status = response["status"].getStr
    let ownerFinished = response{"ownerCompleted"}.getBool
    var state = asCompleted
    var error = ekNone
    var denial: ToolDenialInfo
    if not ownerFinished:
      case status
      of "step_failed":
        if childFailure.errorKind != ekNone:
          state = childFailure.state
          error = childFailure.errorKind
          denial = childFailure.denial
        else:
          state = asFailed
          error = ekTool
      of "busy", "invalid_start", "invalid_answer", "invalid_continuation", "binding_failed":
        state = asDenied
        error = ekValidation
      else: discard
    if agent.journal != nil:
      var attrs = reqAttrs.copy()
      attrs["metatoolStatus"] = %status
      if error != ekNone: attrs["errorKind"] = %($error)
      if denial.denied: attrs["denial"] = denialInfoToJson(denial)
      let kind = if state == asDenied: jekToolDenied elif state == asFailed: jekToolFailed else: jekToolCompleted
      discard agent.journal.emitEvent(kind, runId = runId, actionId = actId,
        parentActionId = parentActionId, attributes = attrs, artifactId = projection.artifactId)
    return ToolDispatchResult(actionId: actId, toolCallId: tc.id, toolName: tc.name,
      state: state, errorKind: error, denial: denial, rawOutput: raw,
      projectedOutput: (if projection.wasExternalized: visible else: ""),
      artifactId: projection.artifactId, durationMs: max(0'i64, nowUnixMs() - began),
      toolMessage: toolMsg(visible, tc.id, tc.name))

  if toolExists and agent.tools.getTool(tc.name).requiresResolvedActions and
      agent.journal != nil and agent.journal.indeterminateActions.len > 0:
    return denyTool("Reconcile the outstanding session action before another effect.", ekSecurity)

  # Validate the shape before consulting host callbacks.
  let targetSchema =
    if autoRead: artifactReadSchema()
    else: agent.tools.getTool(tc.name).schema
  if targetSchema != nil and targetSchema.kind == JObject and targetSchema.len > 0:
    let validationErrors = validateToolArguments(argsNode, targetSchema)
    if validationErrors.len > 0:
      return denyTool(
        "Error validating arguments for tool '" & tc.name & "': " & validationErrors.join("; "),
        ekValidation, diagnosticCode=(if "Missing required field" in validationErrors.join(" "): "missing_argument" else: "invalid_arguments")
      )

  if toolExists:
    let check = agent.tools.getTool(tc.name).authorizeArgs
    if check != nil:
      let refusal = check(argsNode)
      if refusal.len > 0: return denyTool(refusal, ekSecurity, diagnosticCode="tool_forbidden")

  if toolExists and agent.tools.getToolSecurity(tc.name) == secSudo and not agent.security:
    return denyTool("Enable security or explicitly change the tool's sudo level.", ekSecurity)
  if toolExists and agent.tools.getTool(tc.name).mandatoryConfirmation:
    when NimAgentWithSecurity:
      if agent.getToolSecurity(tc.name) == secNone:
        return denyTool("Required host confirmation is disabled.", ekSecurity)
    else:
      return denyTool("Required host confirmation is unavailable in this build.", ekSecurity)

  when NimAgentWithSecurity:
    if not autoRead:
      let toolPerms = agent.tools.getTool(tc.name).permissions
      let effLevel = agent.getToolSecurity(tc.name)

      # 1. Technical security validation (`secStandard` & `secCognitif`)
      if effLevel in {secStandard, secCognitif, secSudo}:
        let techRes = agent.validator.validateToolCall(tc.name, toolPerms, argsNode)
        if not techRes.isValid:
          return denyTool("[Security blocked] " & techRes.reason, ekSecurity)

      # 2. Cognitive supervisor LLM reflection (`secCognitif`)
      if effLevel == secCognitif:
        let cogRes = await evaluateCognitiveSecurity(agent.provider, userPrompt, tc.name, tc.arguments,
          requestOptions = agent.observedOptions(agent.sessionRequestOptions(), runId, actId, "supervision", agent.provider), beforeSend = proc() = agent.reserveInference(runId, actId, "supervision"))
        agent.totalUsage += cogRes.usage
        if not cogRes.isValid:
          return denyTool("[Cognitive security supervisor blocked] " & cogRes.reason, ekSecurity, cogRes.usage)

      # 3. Human-in-the-loop confirmation
      if agent.tools.getTool(tc.name).mandatoryConfirmation or requiresHumanConfirmation(effLevel, tc.name, toolPerms):
        if agent.approvalHandler == nil and agent.confirmationHandler == nil:
          return denyTool(
            "[Confirmation required] Tool '" & tc.name & "' requires human approval under " & $effLevel & ".",
            ekSecurity
          )
        let reason = "Confirmation required for tool '" & tc.name & "' (" & $effLevel & ")"
        var approved: bool
        if agent.approvalHandler != nil:
          agent.runCancellation.raiseIfCancelled()
          let request = ApprovalRequest(sessionId: agent.session.sessionId, runId: runId,
            actionId: actId, toolCallId: tc.id, toolName: tc.name, reason: reason, arguments: argsNode.copy())
          let metadata = %*{"toolName": tc.name, "toolCallId": tc.id}
          discard agent.journal.emitEvent(jekApprovalRequested, runId = runId, actionId = actId,
            parentActionId = parentActionId, attributes = metadata)
          let decision = await agent.approvalHandler(request)
          if decision.sessionId != request.sessionId or decision.runId != runId or
              decision.actionId != actId or decision.decisionId.len == 0:
            return denyTool("Approval decision does not identify this action.", ekSecurity,
              diagnosticCode = "approval_mismatch")
          let responseAttrs = metadata.copy()
          responseAttrs["decisionId"] = %decision.decisionId
          responseAttrs["approved"] = %decision.approved
          discard agent.journal.emitEvent(jekApprovalDecided, runId = runId, actionId = actId,
            parentActionId = parentActionId, attributes = responseAttrs)
          approved = decision.approved
        else:
          approved = await agent.confirmationHandler(agent, tc.name, argsNode, reason)
        if not approved:
          return denyTool("[Denied by user confirmation] Tool '" & tc.name & "' was not approved.", ekSecurity)

      if effLevel == secSudo and not authenticateTerminalUser():
        return denyTool("Foreground sudo authentication required.", ekSecurity, diagnosticCode="sudo_auth_required")
  else:
    if toolExists and agent.tools.getToolSecurity(tc.name) == secSudo:
      return denyTool("sudo authentication unavailable in this build.", ekSecurity)

  # 5. Runtime hook: `beforeToolCall`
  if agent.hooks.beforeToolCall != nil:
    let shouldCall = await agent.hooks.beforeToolCall(agent, tc.name, argsNode)
    if not shouldCall:
      return denyTool("[Blocked by beforeToolCall hook] Tool '" & tc.name & "' execution skipped.", ekSecurity)

  # 5b. Call-time mandate & permission enforcement (`agent.mandateCheck`, evaluated right before execution!)
  proc mandateDenial(): Option[ToolDispatchResult] =
    if agent.mandateRequired and (not agent.security or agent.mandateCheck == nil):
      let reason =
        if not agent.security and agent.mandateCheck == nil:
          "Mandated profile requires active security and a mandateCheck callback, both are disabled."
        elif not agent.security:
          "Mandated profile requires active security (agent.security == false)."
        else:
          "Mandated profile requires a non-nil mandateCheck callback."
      let dInfo = ToolDenialInfo(
        denied: true,
        scope: msEffect,
        code: "mandate_enforcement_disabled",
        subject: tc.name,
        reason: reason,
        evaluatedAtMs: nowUnixMs()
      )
      return some(denyTool("[Mandate denied: mandate_enforcement_disabled] " & reason, ekSecurity, denial = dInfo))

    if agent.security and agent.mandateCheck != nil:
      let mRes = agent.mandateCheck(agent, tc.name, argsNode)
      if not mRes.allowed:
        let dInfo = mRes.toDenialInfo()
        let prefix =
          if dInfo.code.len > 0: "[Mandate denied: " & dInfo.code & "] "
          else: "[Mandate denied] "
        return some(denyTool(prefix & dInfo.reason, ekSecurity, denial = dInfo))
    none(ToolDispatchResult)

  let refusal = mandateDenial()
  if refusal.isSome: return refusal.get()
  for hook in agent.hooks.calls:
    if hook.owner == tc.name and hook.phase == beforeTool:
      let problem = await runHooks(beforeTool, "")
      if problem.len > 0: return denyTool(problem, ekTool)
      if toolExists:
        let authorize = agent.tools.getTool(tc.name).authorizeArgs
        if authorize != nil:
          let reason = authorize(argsNode)
          if reason.len > 0: return denyTool(reason, ekSecurity)
      let current = mandateDenial()
      if current.isSome: return current.get()
      break

  agent.runCancellation.raiseIfCancelled()
  if agent.toolCallBudget != nil:
    agent.ensureProviderSendRegistry()
    if agent.toolCallBudget.tryReservePost(newProviderSendId("tool")) != psrReservedNew:
      raise newException(ToolCallBudgetExhaustedError, "Shared parent/child tool-call budget exhausted.")

  # 6. Mark tool execution started (`asStartedIndeterminate` while in flight!)
  let tStart = nowUnixMs()
  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekToolStarted,
      runId = runId,
      actionId = actId,
      parentActionId = parentActionId,
      message = "Executing tool (" & decisionSource & "): " & tc.name,
      attributes = reqAttrs
    )

  proc assess(state: ActionState, output: string): Diagnosis =
    if agent.behavior != nil and agent.behavior.assessResult != nil and decisionSource == "llm":
      return agent.behavior.assessResult(agent,runId,TurnObservation(call:tc,actionId:actId,state:state,output:output))

  var resultStr = ""
  try:
    if autoRead:
      # Paginated session-scoped artifact read — NEVER recursively externalized!
      resultStr = executeSessionArtifactRead(
        backend = agent.storage,
        sessionId = agent.session.sessionId,
        allowedArtifactIds = agent.session.artifactIds,
        args = argsNode,
        cfg = agent.config.contextBudget.toolProjection
      )
    else:
      let targetTool = agent.tools.getTool(tc.name)
      if adjustment.guardedPatch:
        if targetTool.guardedPatchAction == nil:
          raise newException(ValueError, "Patch normalization contract changed")
        resultStr = await targetTool.guardedPatchAction(argsNode)
      else:
        resultStr = await targetTool.action(argsNode)
  except StorageError:
    raise
  except ToolOutcomeUnknownError:
    raise
  except RunCancelledError:
    raise
  except CatchableError as e:
    let dur = max(0'i64, nowUnixMs() - tStart)
    resultStr = "Error executing tool '" & tc.name & "': " & e.msg
    let diagnosis = assess(asFailed,resultStr)
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekToolFailed,
        runId = runId,
        actionId = actId,
        parentActionId = parentActionId,
        durationMs = dur,
        message = resultStr,
        attributes = reqAttrs
      )
    return ToolDispatchResult(
      actionId: actId,
      toolCallId: tc.id,
      toolName: tc.name,
      state: asFailed, diagnosis:diagnosis,
      errorKind: ekTool,
      rawOutput: resultStr,
      projectedOutput: "",
      artifactId: "",
      durationMs: dur,
      toolMessage: toolMsg(resultStr, tc.id, tc.name)
    )

  let dur = max(0'i64, nowUnixMs() - tStart)

  # 7. Dual representation for oversized tool outputs (except `artifactRead` itself!)
  var projStr = ""
  var artId = ""
  if tc.name != ArtifactReadToolName:
    let ext = storeAndProjectToolOutput(
      backend = agent.storage,
      sessionId = (if agent.session != nil: agent.session.sessionId else: ""),
      runId = runId,
      actionId = actId,
      toolName = tc.name,
      raw = resultStr,
      cfg = agent.config.contextBudget.toolProjection,
      canReadArtifact = canAgentReadArtifacts(agent)
    )
    if ext.wasExternalized:
      artId = ext.artifactId
      projStr = ext.projectedContent
      if agent.session != nil:
        agent.session.registerArtifact(artId)

  let diagnosis = assess(asCompleted,resultStr)
  # Artifact (if any) is ALREADY published on disk before `jekToolCompleted` or `SessionEntry` references it!
  if agent.journal != nil:
    var completionAttrs = reqAttrs.copy()
    if adjustment.guardedPatch:
      let response = parseJson(resultStr)
      var receipt = %*{"validator":"workEdit","format":"git.unified",
        "validation":response{"status"}.getStr,"code":response{"code"}.getStr}
      for key in ["formatValid","applicable","applied","revision"]:
        let value = response{key}
        receipt[key] = if value == nil: newJNull() else: value
      completionAttrs["normalizedPatch"] = receipt
    completionAttrs["rawResultBytes"] = %resultStr.len
    completionAttrs["projectedResultBytes"] = %(if artId.len > 0: projStr.len else: resultStr.len)
    discard agent.journal.emitEvent(
      kind = jekToolCompleted,
      runId = runId,
      actionId = actId,
      parentActionId = parentActionId,
      durationMs = dur,
      artifactId = artId,
      message = "Completed tool: " & tc.name,
      attributes = completionAttrs
    )

  # 8. Runtime hook: `afterToolCall` (receives full result string)
  if agent.hooks.afterToolCall != nil:
    await agent.hooks.afterToolCall(agent, tc.name, resultStr)

  var followup = ""
  if agent.hooks.calls.len > 0:
    followup = await runHooks(afterTool, resultStr)
  if followup.len > 0:
    # Preserve the native completion and its artifact, including on a refused post-check.
    let visible = if artId.len > 0: projStr else: resultStr
    projStr = $(%*{"status":"after_hook_failed","ownerCompleted":true,
      "ownerResult":visible,"detail":followup})
  return ToolDispatchResult(
    actionId: actId,
    toolCallId: tc.id,
    toolName: tc.name,
    state: asCompleted, diagnosis:diagnosis, followupFailed: followup.len > 0,
    errorKind: ekNone,
    rawOutput: resultStr,
    projectedOutput: projStr,
    artifactId: artId,
    durationMs: dur,
    toolMessage: toolMsg((if projStr.len > 0: projStr else: resultStr), tc.id, tc.name)
  )

proc hookBoundary(agent: Agent, closing: bool, lockOwner, taskId: string,
                  reserve: proc(): bool {.closure.}): Future[bool] {.async.} =
  let scope = DispatchScope(reserve: reserve, taskId: taskId)
  proc dispatch(input: HookInput, tool: string, args: JsonNode): Future[ChildResult] {.async.} =
    if args == nil or args.kind != JObject: return ChildResult(visible: "Invalid session tool arguments")
    for binding in agent.metaBindings:
      if binding.owner == tool: return ChildResult(visible: "Metatool requires a public invocation")
    if scope.extraCalls >= 64 or (reserve != nil and not reserve()):
      raise newException(SessionHookError, "Session hook tool budget exhausted")
    inc scope.extraCalls
    let call = ToolCall(id: input.actionId & "." & $scope.extraCalls, name: tool, arguments: $args)
    let reply = await dispatchInner(agent, call, $input.phase, input.runId, input.actionId,
      "sessionHook", "", CallAdjustment(), DispatchPath(scope: scope))
    return ChildResult(ok: reply.state == asCompleted and not reply.followupFailed,
      completed: reply.state == asCompleted, output: reply.rawOutput, visible: reply.toolMessage.content)
  return await sessionBoundary(agent, closing, dispatch, lockOwner, taskId)

proc beginSession*(agent: Agent): Future[bool] =
  ## Open once after assembling the agent. Also explicitly retries a failed lifecycle through recovery.
  hookBoundary(agent, false, "", "", nil)

proc endSession*(agent: Agent): Future[bool] =
  ## Finish hooks before the host releases storage. Ending twice is harmless.
  hookBoundary(agent, true, "", "", nil)

proc ensureSessionStarted*(agent: Agent, lockOwner = "", taskId = "",
                           reserve: proc(): bool {.closure.} = nil): Future[void] {.async.} =
  if agent.storage.sessionTransition: raise newException(ValueError, "Session hook already in progress")
  if agent.sessionHookFailed: raise newException(SessionHookError, "Explicit beginSession required after a failed hook")
  if agent.sessionOpening.len == 0 and agent.hasSessionHooks:
    discard await hookBoundary(agent, false, lockOwner, taskId, reserve)

proc dispatchToolCall*(
  agent: Agent,
  tc: ToolCall,
  userPrompt: string,
  runId: string,
  parentActionId: string = "",
  decisionSource: string = "llm",
  targetCriterion: string = "",
  adjustment: CallAdjustment = CallAdjustment(),
  reserveChild: proc(): bool {.closure.} = nil,
  taskId = ""
): Future[ToolDispatchResult] {.async.} =
  await agent.ensureSessionStarted(taskId = taskId, reserve = reserveChild)
  let tracked = agent.storage.liveSessionOpening.len > 0
  if tracked: inc agent.storage.activeSessionDispatches
  defer:
    if tracked: dec agent.storage.activeSessionDispatches
  let path = DispatchPath(scope: DispatchScope(reserve: reserveChild, taskId: taskId), fromModel: decisionSource == "llm")
  return await dispatchInner(agent, tc, userPrompt, runId, parentActionId, decisionSource,
    targetCriterion, adjustment, path)

proc executeSingleToolCallInternal(
  agent: Agent,
  tc: ToolCall,
  userPrompt: string,
  runId: string,
  parentActionId: string = "", adjustment = CallAdjustment()
): Future[ExecutedToolEntry] {.async.} =
  let dispatched = await dispatchToolCall(agent, tc, userPrompt, runId, parentActionId, decisionSource = "llm", adjustment=adjustment)
  return ExecutedToolEntry(
    observation: TurnObservation(diagnosis:dispatched.diagnosis, call: tc, actionId: dispatched.actionId, output: dispatched.rawOutput,
      state: dispatched.state, error: dispatched.errorKind, diagnosticCode: dispatched.diagnosticCode),
    rawMsg: toolMsg(dispatched.rawOutput, tc.id, tc.name),
    projectedContent: dispatched.projectedOutput,
    artifactId: dispatched.artifactId
  )

proc executeSingleToolCall*(
  agent: Agent,
  tc: ToolCall,
  userPrompt: string
): Future[Message] {.async.} =
  let res = await executeSingleToolCallInternal(agent, tc, userPrompt, runId = "")
  if res.projectedContent.len > 0:
    return toolMsg(res.projectedContent, tc.id, tc.name)
  return res.rawMsg

# ── Internal Auxiliary Contexts & Pre-Inference Budgeted Builder ──

proc gatherAuxiliaryContexts(
  agent: Agent,
  prompt, runId: string
): Future[tuple[vectorQuery: Option[seq[float]], skills: string, skillNames: seq[string]]] {.async.} =
  var skillPrompt = ""
  var sNames: seq[string] = @[]
  when NimAgentWithSkills:
    if agent.skills != nil and agent.presentation != nil:
      var selected: seq[Skill]
      for sk in agent.skills.skills:
        if agent.presentation.skillSelected(sk.name):
          var current = sk
          current.content = agent.presentation.fragment("skills","skill." & sk.name,sk.content)
          if current.content.len > 0:
            selected.add(current)
            sNames.add(sk.name)
      skillPrompt = SkillManager(skills:selected).getSkillPrompt()

  var vectorQuery = none(seq[float])
  when NimAgentWithRag:
    if agent.vectorMemory != nil and agent.config.ragTopK > 0:
      var embedding: seq[float]
      if agent.vectorMemory.documents.len > 0:
        embedding = await agent.provider.safeGetEmbedding(prompt, agent.observedOptions(
          agent.sessionRequestOptions(), runId, agent.receiptActionId("embedding"), "embedding", agent.provider))
      vectorQuery = some(embedding)
  return (vectorQuery, skillPrompt, sNames)


proc contextFailure(manifest: ContextManifest): string =
  if manifest.budgetFailureCode == "required_contribution_unavailable":
    return "A required context source was not fully admitted. See the decision manifest."
  "Indispensable context exceeds usable input budget (" &
    $manifest.indispensableTokens & "/" & $manifest.usableInputBudget & ")."

proc prepareBudgetedInferenceContext(
  agent: Agent,
  runId: string,
  step: int,
  toolsSchema: JsonNode,
  vectorQuery: Option[seq[float]],
  skillPrompt: string,
  skillNames: seq[string],
  phaseInstruction = ""
): Future[tuple[context: BuiltContext, usage: TokenUsage, toolsSchema: JsonNode]] {.async.} =
  let fullToolsSchema = if toolsSchema != nil: copy(toolsSchema) else: nil
  var selectedToolsSchema = fullToolsSchema
  var maxCtx = agent.provider.boundedContextWindow(agent.config.maxContextTokens)
  if maxCtx <= 0 and agent.provider != nil:
    maxCtx = await agent.provider.getMaxContextTokens()
  var contextRequest = none(DecisionContextRequest)
  var contextCfg = agent.config.contextBudget
  if vectorQuery.isSome or agent.hasContributors or agent.contextRequestFactory != nil or agent.behavior != nil or agent.presentation != nil:
    var request: DecisionContextRequest
    if agent.contextRequestFactory != nil: request = agent.contextRequestFactory(agent)
    if agent.behavior != nil: agent.behavior.context(agent, request)
    agent.collectContributions(request)
    when NimAgentWithRag:
      if vectorQuery.isSome:
        let scopes = if agent.contextRequestFactory != nil or request.store != nil:
            request.allowedScopes
          else: @["context"]
        let ranked = agent.vectorMemory.rankDocuments(vectorQuery.get(), agent.config.ragTopK,
          allowedScopes = scopes, forbiddenDataSubjects = request.forbiddenDataSubjects)
        request.contributions.add(("sdk:vector", ranked.vectorContribution(scopes)))
    let (filteredTools, selectedNames, _) = filterToolsSchemaForDecision(fullToolsSchema, request.relevantToolNames)
    if agent.presentation != nil:
      let instructions = agent.presentation.instructions(selectedNames, skillNames)
      if instructions.len > 0: request.systemRoleInstruction.add("\n" & instructions)
    selectedToolsSchema = if filteredTools != nil: copy(filteredTools) else: nil
    if request.maxContextTokens > 0:
      maxCtx = if maxCtx > 0: min(maxCtx, request.maxContextTokens) else: request.maxContextTokens
    request.maxContextTokens = maxCtx
    if request.reservedOutputTokens > 0:
      contextCfg.reservedOutputTokens = request.reservedOutputTokens
    if vectorQuery.isSome or agent.hasContributors or request.systemRoleInstruction.len > 0 or agent.contextRequestFactory != nil or (agent.behavior != nil and not agent.behavior.compactContext):
      contextRequest = some(request)

  let (fixedOverhead, _) = estimateFixedContextOverhead(
    agent.session, agent.provider, selectedToolsSchema, "", skillPrompt, phaseInstruction
  )

  # Budget-driven pre-inference compaction check (80% trigger -> 60% target)
  let compId = agent.receiptActionId("compact")
  var compOutcome: CompactionOutcome
  try:
    compOutcome = await maybeCompactSession(
      session = agent.session,
      provider = agent.provider,
      maxContextTokens = maxCtx,
      fixedOverheadTokens = fixedOverhead,
      cfg = contextCfg,
      force = false,
      requestOptions = agent.observedOptions(agent.sessionRequestOptions(), runId, compId, "compaction", agent.provider),
      beforeSend = proc() = agent.reserveInference(runId, compId, "compaction")
    )
  except ProviderSendExhaustedError as e:
    # No summarization request sent. The primary reservation below will return
    # the ordinary suspended RunResult with its run id and checkpoint.
    compOutcome = CompactionOutcome(triggered: true, fallbackUsed: true, error: e.msg)
  agent.totalUsage += compOutcome.usage

  if compOutcome.triggered and agent.journal != nil:
    if compOutcome.succeeded and compOutcome.summary.isSome:
      let s = compOutcome.summary.get()
      discard agent.journal.emitEvent(
        kind = jekCompactionCompleted, actionId = compId,
        runId = runId,
        usage = compOutcome.usage,
        message = "Summary v" & $s.version & " covering " & $s.coveredMessageIds.len & " messages",
        attributes = %*{
          "summaryId": s.summaryId,
          "version": s.version,
          "coveredTurnIds": s.coveredTurnIds
        }
      )
    elif compOutcome.fallbackUsed:
      discard agent.journal.emitEvent(
        kind = jekCompactionFallback, actionId = compId,
        runId = runId,
        usage = compOutcome.usage,
        message = "Compaction fallback used: " & compOutcome.error
      )

  var built: BuiltContext
  var completedTurnLimit = -1
  while true:
    let history = buildContextView(
      session = agent.session,
      provider = agent.provider,
      maxContextTokens = maxCtx,
      cfg = contextCfg,
      toolsSchema = selectedToolsSchema,
      skillsContext = skillPrompt,
      skillNames = skillNames,
      runId = runId,
      step = step,
      modelName = agent.config.model,
      compactionTriggered = compOutcome.triggered,
      compactionFallbackUsed = compOutcome.fallbackUsed,
      persistManifest = contextRequest.isNone,
      completedTurnLimit = completedTurnLimit,
      phaseInstruction = phaseInstruction
    )
    built = history
    if contextRequest.isSome:
      built.manifest.roleId = contextRequest.get.role.id
      built.manifest.roleRevision = contextRequest.get.role.revision
    if contextRequest.isNone or history.manifest.budgetFailureCode.len > 0:
      break
    var request = contextRequest.get()
    request.conversation = history
    request.maxContextTokens = maxCtx
    let selected = assembleDecisionContext(
      request, agent.session, agent.provider, fullToolsSchema,
      budgetCfg = contextCfg, runId = runId, step = step,
      modelName = agent.config.model, persistManifest = false
    )
    built = BuiltContext(messages: selected.messages, manifest: selected.manifest)
    selectedToolsSchema = if selected.toolsSchema != nil: copy(selected.toolsSchema) else: nil
    # Completed dialogue is optional; active tool pairs and instructions are not.
    # Reuse the same builders with fewer whole old turns when evidence needs room.
    var needsRoom = not selected.ok
    for omitted in selected.manifest.omittedFragments:
      if "budget_exceeded" in omitted.omissionReason:
        needsRoom = true
    if not needsRoom:
      break
    var retainedCompleted = 0
    for turn in agent.session.computeTurns():
      if not turn.inProgress and turn.turnId in history.manifest.selectedTurnIds:
        inc retainedCompleted
    if retainedCompleted == 0:
      break
    completedTurnLimit = retainedCompleted - 1

  for fragment in built.manifest.includedFragments:
    if fragment.contributorId == "sdk:vector" and fragment.sourceUri notin built.manifest.ragSourceIds:
      built.manifest.ragSourceIds.add(fragment.sourceUri)

  if contextRequest.isSome and agent.session.storage != nil:
    discard agent.session.storage.appendRecord(srkContextManifest,
      built.manifest.manifestId, manifestToJson(built.manifest), built.manifest.timestampMs)

  agent.lastContextManifest = some(built.manifest)

  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekContextBuilt,
      runId = runId,
      manifestId = built.manifest.manifestId,
      message = "Context built (" & $built.manifest.estimatedPromptTokens & "/" & $built.manifest.usableInputBudget & " tokens, " & $built.manifest.selectedTurnIds.len & " turns)",
      attributes = %*{
        "step": step,
        "roleId": built.manifest.roleId,
        "roleRevision": built.manifest.roleRevision,
        "selectedTurns": built.manifest.selectedTurnIds,
        "omittedTurns": built.manifest.omittedTurnIds,
        "summaryVersion": built.manifest.summaryVersion,
        "artifactRefs": built.manifest.artifactRefs
      }
    )

  return (built, compOutcome.usage, selectedToolsSchema)


proc makeAgentRequestOptions*(
  agent: Agent,
  responseSchema: JsonNode = nil,
  clearSchema: bool = false,
  schemaName: string = ""
): GenerationOptions =
  ## Snapshot of provider defaults for one request; never mutates shared `provider.options`.
  if agent == nil or agent.provider == nil:
    result = defaultGenerationOptions()
  else:
    result = agent.sessionRequestOptions()
    let effort = agent.localPreference("reasoning-effort")
    if effort in agent.provider.reasoningEfforts(): result.reasoningEffort = effort
  if clearSchema:
    result.responseSchema = nil
  elif responseSchema != nil:
    result.responseSchema = copy(responseSchema)
    if schemaName.len > 0:
      result.schemaName = schemaName

proc messageContentBytes(messages: openArray[Message]): int =
  for message in messages: result += message.content.len

proc inferenceWireAttrs*(agent: Agent, extra: JsonNode = nil): JsonNode =
  result = %*{
    "model": (if agent != nil and agent.provider != nil: agent.provider.resolvedModel() else: ""),
    "provider": (if agent != nil and agent.provider != nil: agent.provider.providerKind() else: "")
  }
  if extra != nil and extra.kind == JObject:
    for k, v in extra.pairs:
      result[k] = v

proc saveEndCheckpoint(agent: Agent, runId: string, step: int): string =
  ## Persists an end-of-step checkpoint and returns its id (empty if unavailable).
  if agent.journal == nil or agent.session == nil:
    return ""
  let lastEntryId = if agent.session.entries.len > 0: agent.session.entries[^1].messageId else: ""
  let lastManId = if agent.lastContextManifest.isSome: agent.lastContextManifest.get().manifestId else: ""
  let sumVer = if agent.session.latestSummary().isSome: agent.session.latestSummary().get().version else: 0
  let cp = agent.journal.saveCheckpoint(
    runId = runId,
    step = step,
    lastEntryId = lastEntryId,
    lastManifestId = lastManId,
    summaryVersion = sumVer
  )
  return cp.checkpointId

proc emitTerminalRunEvent(
  agent: Agent,
  run: RunResult,
  runStartMs: int64
) =
  if agent.journal == nil:
    return
  let attrs = %*{
    "outcome": outcomeAttribute(run.status),
    "code": run.code,
    "status": outcomeAttribute(run.status)
  }
  if run.checkpointId.len > 0:
    attrs["checkpointId"] = %run.checkpointId
  let dur = max(0'i64, nowUnixMs() - runStartMs)
  if run.status == rsFailed:
    discard agent.journal.emitEvent(
      kind = jekRunFailed,
      runId = run.runId,
      durationMs = dur,
      usage = run.usage,
      manifestId = run.manifestId,
      message = run.message,
      attributes = attrs
    )
  else:
    discard agent.journal.emitEvent(
      kind = jekRunCompleted,
      runId = run.runId,
      durationMs = dur,
      usage = run.usage,
      manifestId = run.manifestId,
      message = (if run.message.len > 0: run.message else: run.text),
      attributes = attrs
    )

proc latestCheckpointIdForRun(agent: Agent, runId: string): string =
  if agent.journal == nil:
    return ""
  result = ""
  for cp in agent.journal.checkpoints:
    if cp.runId == runId:
      result = cp.checkpointId

proc finalizeRunResult(
  agent: Agent,
  run: var RunResult,
  runStartMs: int64,
  step: int,
  emitTerminal = true
): RunResult =
  ## Attach a checkpoint that belongs to this run without duplicating mid-loop saves.
  ## Durable auto-save runs before the public terminal event so observers never see
  ## a definitive success while finalization can still fail.
  var cpId = latestCheckpointIdForRun(agent, run.runId)
  if cpId.len == 0:
    cpId = saveEndCheckpoint(agent, run.runId, step)
  run.checkpointId = cpId
  if agent.config.autoSaveMemory:
    agent.memory.saveToDisk(agent.config.autoSavePath)
  if emitTerminal:
    emitTerminalRunEvent(agent, run, runStartMs)
  return run

proc progressiveTransmissionGate(
  agent: Agent,
  streaming: bool,
  runId = "run_0"
): Option[RunResult] =
  ## Refuse known progressive incompatibilities before the first provider send.
  if not streaming or agent == nil or agent.provider == nil:
    return none(RunResult)
  if not agent.provider.supportsProgressiveTransmission():
    let reason = agent.provider.progressiveRefusalReason()
    return some(blockedRun(
      runId = runId,
      code = RunCodeStreamUnsupported,
      message = (if reason.len > 0: reason else:
        "Provider cannot honour progressive transmission for this configuration")
    ))
  none(RunResult)

# ── 1. Direct Single-Shot Execution (`emDirect`) ──

proc presentationAllowed(org: ExecutionMode): bool =
  org in {emReAct, emDirect, emPlanAndExecute}

proc normalizationAllowed(org: ExecutionMode): bool =
  ## Normalization runs on complete structured calls after assembly.
  org in {emReAct, emPlanAndExecute}

proc behaviorAllowed(org: ExecutionMode): bool =
  ## Adaptation observes complete turns; Direct has no tool loop to adapt.
  org in {emReAct, emPlanAndExecute}

proc behaviorGate(
  agent: Agent,
  organization: ExecutionMode,
  streaming = false,
  runId = "run_0"
): Option[RunResult] =
  ## Capability gate by work organization. Progressive transmission alone does
  ## not disable presentation, normalization or adaptation: those act after the
  ## turn is assembled. Direct still refuses adaptation (no tool loop).
  discard streaming
  let org = workOrganization(organization)
  let expected = agent.session.getFact("_nimagent.presentation")
  if expected.len > 0 and (agent.presentation == nil or agent.presentation.digest != expected):
    return some(suspendedRun("presentation_reattach_required", "Reattach the host presentation", runId))
  if agent.normalizeArguments == nil and agent.session.getFact("_nimagent.normalization") notin ["","off"]:
    return some(suspendedRun("normalization_reattach_required", "Reattach the host normalization registry", runId))
  if agent.presentation != nil and not presentationAllowed(org):
    return some(blockedRun(runId=runId,code="incompatible_module_mode",
      message="Presentation is not available for this work organization"))
  if agent.normalizeArguments != nil and not normalizationAllowed(org):
    return some(blockedRun(runId=runId,code="incompatible_module_mode",
      message="Normalization requires a tool-calling organization (ReAct or plan-and-execute)"))
  if agent.behavior == nil:
    if agent.session.getFact(BehaviorFact).len > 0:
      return some(suspendedRun("behavior_reattach_required", "Reattach the host behavior policy", runId))
  elif not behaviorAllowed(org):
    return some(blockedRun(runId = runId, code = "incompatible_behavior_mode",
      message = "This behavior policy requires ReAct or plan-and-execute"))
  elif agent.journal.indeterminateActions.len > 0:
    return some(suspendedRun("tool_outcome_unknown", "Reconcile the existing action before inference", runId))
  none(RunResult)

proc truncatedContent(response: Message, role: Role): Message =
  ## Keep content offsets and image indices intact when removing unfinished calls.
  result = Message(role: role, content: response.content, images: response.images,
    protocol: response.protocol, usage: response.usage, finishReason: response.finishReason)
  for part in response.parts:
    if part.kind != pkTool:
      result.parts.add(part)

proc runDirectResult*(
  agent: Agent,
  prompt: string,
  images: seq[string] = @[],
  requestOptions: GenerationOptions = defaultGenerationOptions(),
  forceJsonOverride: bool = false,
  hasRequestOptions: bool = false,
  sessionOwner: string = "",
  streaming: bool = false,
  onChunk: StreamCallback = nil,
  emitTerminalEvent: bool = true
): Future[RunResult] {.async.} =
  ## Typed single-pass LLM inference without tool looping.
  var runUsage = TokenUsage()
  let gate = behaviorGate(agent, emDirect, streaming = streaming)
  if gate.isSome: return gate.get
  let streamGate = progressiveTransmissionGate(agent, streaming)
  if streamGate.isSome: return streamGate.get
  let acquiredHere = sessionOwner.len == 0
  var lockOwner = sessionOwner
  var holdSession = false
  if acquiredHere:
    lockOwner = agent.name & ":direct:" & $nowUnixMs()
    if not tryAcquireSessionRun(agent.session, lockOwner):
      return blockedRun(
        runId = "run_0",
        code = RunCodeSessionBusy,
        message = "Session is busy with another run."
      )
    holdSession = true
  defer:
    if holdSession:
      releaseSessionRun(agent.session, lockOwner)
  try:
    await agent.ensureSessionStarted(lockOwner)
  except SessionHookError as err:
    return blockedRun(runId = "run_0", code = RunCodeSessionHookFailed, message = err.msg)
  if agent.provider == nil:
    var missing = failedRun(
      RunCodeProviderMissing,
      "No LLM provider configured (agent is in offline mode; use runProcedure / runTask or attach a provider).",
      runId = "run_0"
    )
    return missing
  agent.syncTracerConfig()
  let runStartMs = nowUnixMs()
  let runId = if agent.journal != nil: agent.journal.newRunId() else: "run_0"
  when not NimAgentNoNetwork:
    setProviderCaptureRunId(runId)
    if agent.session != nil:
      setProviderCaptureSessionId(agent.session.sessionId)
  defer:
    when not NimAgentNoNetwork:
      setProviderCaptureRunId("")
      setProviderCaptureSessionId("")
  let reqOpts = if hasRequestOptions: agent.sessionRequestOptions(requestOptions)
                else: makeAgentRequestOptions(agent)
  let forceJson = forceJsonOverride or agent.forceJson

  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekRunStarted,
      runId = runId,
      message = prompt,
      attributes = %*{
        "mode": "emDirect",
        "model": agent.config.model,
        "transmission": (if streaming: "progressive" else: "complete")
      }
    )

  let (vectorQuery, skillPrompt, skillNames) = await gatherAuxiliaryContexts(agent, prompt, runId)
  discard agent.session.appendMessage(userMsg(prompt, images))

  let (built, auxiliaryUsage, preparedToolsSchema) = await prepareBudgetedInferenceContext(
    agent, runId, step = 1, toolsSchema = nil,
    vectorQuery, skillPrompt, skillNames
  )
  runUsage += auxiliaryUsage
  if built.manifest.budgetFailureCode.len > 0:
    var sus = suspendedRun(
      built.manifest.budgetFailureCode,
      contextFailure(built.manifest),
      runId = runId,
      manifestId = built.manifest.manifestId
    )
    return finalizeRunResult(agent, sus, runStartMs, 1, emitTerminal = emitTerminalEvent)

  if agent.presentation != nil and agent.journal != nil:
    discard agent.journal.emitEvent(jekPolicyDecision, runId = runId, attributes = %*{
      "presentationDigest": agent.presentation.digest,
      "phase": "direct",
      "fragments": agent.presentation.manifest(@[], skillNames)
    })

  if agent.hooks.beforeInference != nil:
    let shouldContinue = await agent.hooks.beforeInference(agent, built.messages)
    if not shouldContinue:
      var blocked = blockedRun(
        runId = runId,
        manifestId = built.manifest.manifestId,
        usage = runUsage
      )
      return finalizeRunResult(agent, blocked, runStartMs, 1, emitTerminal = emitTerminalEvent)

  let infActId = if agent.journal != nil: agent.journal.newActionId("inf") else: "inf_1"
  let infStartMs = nowUnixMs()
  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekInferenceStarted,
      runId = runId,
      actionId = infActId,
      manifestId = built.manifest.manifestId,
      message = "Direct inference step 1",
      attributes = %*{"messageContentBytes":messageContentBytes(built.messages),
        "estimatedPromptTokens":built.manifest.estimatedPromptTokens,"schemaBytes": (if preparedToolsSchema == nil: 0 else: ($preparedToolsSchema).len),
        "transmission": (if streaming: "progressive" else: "complete")}
    )

  var response: Message
  try:
    agent.reserveInference(runId, infActId)
    if streaming:
      response = await agent.provider.generateStream(
        built.messages,
        onChunk = onChunk,
        toolsSchema = preparedToolsSchema,
        forceJson = forceJson,
        requestOptions = agent.observedOptions(reqOpts, runId, infActId, "inference", agent.provider)
      )
    else:
      response = await agent.provider.generate(
        built.messages,
        toolsSchema = preparedToolsSchema,
        forceJson = forceJson,
        requestOptions = agent.observedOptions(reqOpts, runId, infActId, "inference", agent.provider)
      )
    agent.totalUsage += response.usage
    runUsage += response.usage
  except StorageError:
    raise
  except RunCancelledError:
    raise
  except RequestOptionsUnsupportedError as e:
    var failed = failedRun(
      RunCodeRequestOptionsUnsupported,
      e.msg,
      runId = runId,
      manifestId = built.manifest.manifestId,
      usage = runUsage
    )
    return finalizeRunResult(agent, failed, runStartMs, 1, emitTerminal = emitTerminalEvent)
  except ProviderSendExhaustedError as e:
    let infDur = max(0'i64, nowUnixMs() - infStartMs)
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceFailed,
        runId = runId,
        actionId = infActId,
        durationMs = infDur,
        manifestId = built.manifest.manifestId,
        message = e.msg,
        attributes = %*{"code": RunCodeProviderSendExhausted}
      )
    var exh = suspendedRun(
      RunCodeProviderSendExhausted,
      e.msg,
      runId = runId,
      manifestId = built.manifest.manifestId,
      usage = runUsage
    )
    return finalizeRunResult(agent, exh, runStartMs, 1, emitTerminal = emitTerminalEvent)
  except CatchableError as e:
    let infDur = max(0'i64, nowUnixMs() - infStartMs)
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceFailed,
        runId = runId,
        actionId = infActId,
        durationMs = infDur,
        manifestId = built.manifest.manifestId,
        message = e.msg,
        attributes = %*{"code": (if e.msg.startsWith("HTTP POST timed out after "): "timeout" else: RunCodeProviderError)}
      )
    if agent.hooks.onError != nil:
      await agent.hooks.onError(agent, e)
    var failed = failedRun(
      RunCodeProviderError,
      e.msg,
      runId = runId,
      manifestId = built.manifest.manifestId,
      usage = runUsage
    )
    return finalizeRunResult(agent, failed, runStartMs, 1, emitTerminal = emitTerminalEvent)

  let infDur = max(0'i64, nowUnixMs() - infStartMs)
  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekInferenceCompleted,
      runId = runId,
      actionId = infActId,
      durationMs = infDur,
      usage = response.usage,
      manifestId = built.manifest.manifestId,
      message = response.content
    )

  if agent.hooks.afterInference != nil:
    await agent.hooks.afterInference(agent, response)
  agent.runCancellation.raiseIfCancelled()

  if isTruncatedFinishReason(response.finishReason):
    discard agent.session.appendMessage(truncatedContent(response, response.role))
    if agent.hooks.onCycleEnd != nil:
      await agent.hooks.onCycleEnd(agent, 1, response.content)
    var part = partialRun(
      response.content,
      runId = runId,
      manifestId = built.manifest.manifestId,
      usage = runUsage
    )
    return finalizeRunResult(agent, part, runStartMs, 1, emitTerminal = emitTerminalEvent)

  # Progressive Direct: refuse definitive success when the protocol turn is incomplete
  # (valid JSON/text in an unfinished OpenAI/Anthropic/Gemini SSE turn).
  if isIncompleteProgressiveTurn(response, streaming):
    discard agent.session.appendMessage(truncatedContent(response, response.role))
    if agent.hooks.onCycleEnd != nil:
      await agent.hooks.onCycleEnd(agent, 1, response.content)
    var part = partialRun(
      response.content,
      runId = runId,
      manifestId = built.manifest.manifestId,
      usage = runUsage,
      message = "Progressive provider turn incomplete; definitive result withheld."
    )
    part.code = RunCodeIncompleteStream
    return finalizeRunResult(agent, part, runStartMs, 1, emitTerminal = emitTerminalEvent)

  if response.toolCalls.len > 0:
    # Direct mode advertised no tools. Do not retain an unanswered protocol call.
    discard agent.session.appendMessage(truncatedContent(response, response.role))
    var refused = failedRun("unexpected_direct_tool_call", "Direct mode received an unsolicited tool call.",
      runId = runId, manifestId = built.manifest.manifestId, usage = runUsage)
    return finalizeRunResult(agent, refused, runStartMs, 1, emitTerminal = emitTerminalEvent)

  discard agent.session.appendMessage(response)
  let finalResponse = response.content

  if agent.hooks.onCycleEnd != nil:
    await agent.hooks.onCycleEnd(agent, 1, finalResponse)

  var ok = completedRun(
    finalResponse,
    runId = runId,
    manifestId = built.manifest.manifestId,
    usage = runUsage
  )
  return finalizeRunResult(agent, ok, runStartMs, 1, emitTerminal = emitTerminalEvent)

proc runDirect*(
  agent: Agent,
  prompt: string,
  images: seq[string] = @[]
): Future[string] {.async.} =
  ## Executes a single-pass LLM inference without exposing or looping over tools.
  let r = await runDirectResult(agent, prompt, images)
  return runResultToLegacyString(r)

# ── 2. Core ReAct Loop (`emReAct` & `emStream`) ──

proc runReActLoopResult*(
  agent: Agent,
  prompt: string,
  images: seq[string],
  streaming: bool,
  onChunk: StreamCallback,
  existingRunId: string = "",
  priorUsage: TokenUsage = TokenUsage(),
  priorProviderSends: int = 0,
  requestOptions: GenerationOptions = defaultGenerationOptions(),
  forceJsonOverride: bool = false,
  hasRequestOptions: bool = false,
  sessionOwner: string = "",
  emitTerminalEvent: bool = true
): Future[RunResult] {.async.} =
  var runUsage = priorUsage
  let gate = behaviorGate(agent, emReAct, streaming = streaming)
  if gate.isSome: return gate.get
  let streamGate = progressiveTransmissionGate(agent, streaming,
    runId = (if existingRunId.len > 0: existingRunId else: "run_0"))
  if streamGate.isSome: return streamGate.get
  let acquiredHere = sessionOwner.len == 0
  var lockOwner = sessionOwner
  var holdSession = false
  if acquiredHere:
    lockOwner = agent.name & ":react:" & $nowUnixMs()
    if not tryAcquireSessionRun(agent.session, lockOwner):
      return blockedRun(
        runId = (if existingRunId.len > 0: existingRunId else: "run_0"),
        code = RunCodeSessionBusy,
        message = "Session is busy with another run."
      )
    holdSession = true
  defer:
    if holdSession:
      releaseSessionRun(agent.session, lockOwner)
  try:
    await agent.ensureSessionStarted(lockOwner)
  except SessionHookError as err:
    return blockedRun(runId = "run_0", code = RunCodeSessionHookFailed, message = err.msg)
  let reqOpts = if hasRequestOptions: agent.sessionRequestOptions(requestOptions)
                else: makeAgentRequestOptions(agent)
  let forceJson = forceJsonOverride or agent.forceJson
  if agent.provider == nil:
    return failedRun(
      RunCodeProviderMissing,
      "No LLM provider configured (agent is in offline mode; use runProcedure / runTask or attach a provider).",
      runId = (if existingRunId.len > 0: existingRunId else: "run_0")
    )
  agent.syncTracerConfig()
  let runStartMs = nowUnixMs()
  let runId = if existingRunId.len > 0: existingRunId
              elif agent.journal != nil: agent.journal.newRunId()
              else: "run_0"
  when not NimAgentNoNetwork:
    setProviderCaptureRunId(runId)
    if agent.session != nil:
      setProviderCaptureSessionId(agent.session.sessionId)
  defer:
    when not NimAgentNoNetwork:
      setProviderCaptureRunId("")
      setProviderCaptureSessionId("")

  if existingRunId.len == 0 and agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekRunStarted,
      runId = runId,
      message = prompt,
      attributes = %*{
        "mode": "emReAct",
        "model": agent.config.model,
        "transmission": (if streaming: "progressive" else: "complete"),
        "form": (if forceJson: "structured" else: "text"),
        "legacyAlias": (if streaming: "emStream" else: "")
      }
    )

  let (vectorQuery, skillPrompt, skillNames) = await gatherAuxiliaryContexts(agent, prompt, runId)
  discard agent.session.appendMessage(userMsg(prompt, images))

  var isDone = false
  var steps = 0
  var finalResponse = ""
  var lastManifestId = ""
  var providerSends = priorProviderSends
  var blockedByHook = false

  while not isDone and (agent.config.maxSteps <= 0 or steps < agent.config.maxSteps):
    steps += 1

    var toolsSchema = getEffectiveToolsSchema(agent)
    let (built, auxiliaryUsage, preparedToolsSchema) = await prepareBudgetedInferenceContext(
      agent, runId, step = steps, toolsSchema = toolsSchema,
      vectorQuery, skillPrompt, skillNames
    )
    toolsSchema = preparedToolsSchema
    runUsage += auxiliaryUsage
    lastManifestId = built.manifest.manifestId

    if built.manifest.budgetFailureCode.len > 0:
      var sus = suspendedRun(
        built.manifest.budgetFailureCode,
        contextFailure(built.manifest),
        runId = runId,
        text = finalResponse,
        manifestId = built.manifest.manifestId,
        usage = runUsage
      )
      return finalizeRunResult(agent, sus, runStartMs, steps, emitTerminal = emitTerminalEvent)

    if agent.presentation != nil:
      var presented: seq[string]
      if toolsSchema != nil:
        for spec in toolsSchema: presented.add(spec{"function","name"}.getStr)
      discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,attributes= %*{
        "presentationDigest":agent.presentation.digest,"tools":presented,
        "skills":skillNames,"fragments":agent.presentation.manifest(presented,skillNames)})
    if agent.behavior != nil:
      agent.behavior.presenting(agent, runId, toolsSchema)
    if agent.hooks.beforeInference != nil:
      let shouldContinue = await agent.hooks.beforeInference(agent, built.messages)
      if not shouldContinue:
        blockedByHook = true
        break

    # Reserve the provider send before the network call (crash-safe count).
    inc providerSends

    let infActId = if agent.journal != nil: agent.journal.newActionId("inf") else: "inf_" & $steps
    let infStartMs = nowUnixMs()
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceStarted,
        runId = runId,
        actionId = infActId,
        manifestId = built.manifest.manifestId,
        message = "ReAct inference step " & $steps,
        attributes = inferenceWireAttrs(agent, %*{"providerSend": providerSends,
          "messageContentBytes":messageContentBytes(built.messages),
        "estimatedPromptTokens":built.manifest.estimatedPromptTokens,"schemaBytes": (if toolsSchema == nil: 0 else: ($toolsSchema).len)})
      )

    var response: Message
    try:
      agent.reserveInference(runId, infActId)
      if streaming:
        response = await agent.provider.generateStream(
          built.messages,
          onChunk = onChunk,
          toolsSchema = toolsSchema,
          forceJson = forceJson,
          requestOptions = agent.observedOptions(reqOpts, runId, infActId, "inference", agent.provider)
        )
      else:
        response = await agent.provider.generate(
          built.messages,
          toolsSchema = toolsSchema,
          forceJson = forceJson,
          requestOptions = agent.observedOptions(reqOpts, runId, infActId, "inference", agent.provider)
        )
      agent.totalUsage += response.usage
      runUsage += response.usage
    except StorageError:
      raise
    except RunCancelledError:
      raise
    except RequestOptionsUnsupportedError as e:
      var failed = failedRun(
        RunCodeRequestOptionsUnsupported,
        e.msg,
        runId = runId,
        text = finalResponse,
        manifestId = built.manifest.manifestId,
        usage = runUsage
      )
      return finalizeRunResult(agent, failed, runStartMs, steps, emitTerminal = emitTerminalEvent)
    except ProviderSendExhaustedError as e:
      let infDur = max(0'i64, nowUnixMs() - infStartMs)
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekInferenceFailed,
          runId = runId,
          actionId = infActId,
          durationMs = infDur,
          manifestId = built.manifest.manifestId,
          message = e.msg,
          attributes = %*{"code": RunCodeProviderSendExhausted}
        )
      var exh = suspendedRun(
        RunCodeProviderSendExhausted,
        e.msg,
        runId = runId,
        text = finalResponse,
        manifestId = built.manifest.manifestId,
        usage = runUsage
      )
      return finalizeRunResult(agent, exh, runStartMs, steps, emitTerminal = emitTerminalEvent)
    except CatchableError as e:
      agent.runCancellation.raiseIfCancelled()
      let infDur = max(0'i64, nowUnixMs() - infStartMs)
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekInferenceFailed,
          runId = runId,
          actionId = infActId,
          durationMs = infDur,
          manifestId = built.manifest.manifestId,
          message = e.msg,
          attributes = %*{"code": (if e.msg.startsWith("HTTP POST timed out after "): "timeout" else: RunCodeProviderError)}
        )
      if agent.hooks.onError != nil:
        await agent.hooks.onError(agent, e)
      var failed = failedRun(
        RunCodeProviderError,
        e.msg,
        runId = runId,
        text = finalResponse,
        manifestId = built.manifest.manifestId,
        usage = runUsage
      )
      return finalizeRunResult(agent, failed, runStartMs, steps, emitTerminal = emitTerminalEvent)

    let infDur = max(0'i64, nowUnixMs() - infStartMs)
    var traceSummary = if agent.normalizeArguments == nil: response.content else: ""
    for tc in response.toolCalls:
      if agent.normalizeArguments != nil: break
      traceSummary &= "\nTool: " & tc.name & " Args: " & tc.arguments

    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceCompleted,
        runId = runId,
        actionId = infActId,
        durationMs = infDur,
        usage = response.usage,
        manifestId = built.manifest.manifestId,
        message = traceSummary,
        attributes = %*{"finishReason": response.finishReason}
      )

    if agent.hooks.afterInference != nil:
      await agent.hooks.afterInference(agent, response)
    agent.runCancellation.raiseIfCancelled()

    # Truncation must be handled before any tool effect.
    if isTruncatedFinishReason(response.finishReason):
      discard agent.session.appendMessage(truncatedContent(response, Role.Assistant))
      finalResponse = response.content
      if agent.hooks.onCycleEnd != nil:
        await agent.hooks.onCycleEnd(agent, steps, finalResponse)
      var part = partialRun(
        finalResponse,
        runId = runId,
        manifestId = built.manifest.manifestId,
        usage = runUsage
      )
      return finalizeRunResult(agent, part, runStartMs, steps, emitTerminal = emitTerminalEvent)

    # Progressive turn incomplete (transport done, protocol finish missing): no effects.
    # Adapters mark incompleteness via protocol-specific markers (OpenAI / Anthropic / Gemini).
    if isIncompleteProgressiveTurn(response, streaming):
      discard agent.session.appendMessage(truncatedContent(response, Role.Assistant))
      finalResponse = response.content
      if agent.hooks.onCycleEnd != nil:
        await agent.hooks.onCycleEnd(agent, steps, finalResponse)
      var part = partialRun(
        finalResponse,
        runId = runId,
        manifestId = built.manifest.manifestId,
        usage = runUsage,
        message = "Progressive provider turn incomplete; tool effects withheld."
      )
      part.code = RunCodeIncompleteStream
      return finalizeRunResult(agent, part, runStartMs, steps, emitTerminal = emitTerminalEvent)

    if response.role != Role.Assistant:
      var bad = failedRun(RunCodeProviderError,"Provider returned a non-assistant decision",runId=runId)
      return finalizeRunResult(agent, bad, runStartMs, steps, emitTerminal = emitTerminalEvent)
    var originals: seq[OriginalToolArguments]
    var adjustments: seq[CallAdjustment]
    template preparedAt(i: int): CallAdjustment =
      (if adjustments.len == 0: CallAdjustment() else: adjustments[i])
    if agent.normalizeArguments != nil or agent.presentation != nil:
      adjustments.setLen(response.toolCalls.len)
      for i, call in response.toolCalls:
        adjustments[i].refusal = "tool_not_presented"
        if toolsSchema == nil: continue
        for spec in toolsSchema:
          if spec{"function","name"}.getStr == call.name:
            if agent.normalizeArguments == nil:
              adjustments[i] = CallAdjustment()
              break
            let guarded = agent.tools.hasTool(call.name) and agent.tools.getTool(call.name).guardedPatchAction != nil
            let prepared = agent.normalizeArguments()(call,spec{"function","parameters"},guarded)
            adjustments[i] = prepared
            if prepared.refusal.len == 0 and call.arguments != prepared.arguments:
              originals.add(OriginalToolArguments(callIndex: i, arguments: call.arguments))
              response.toolCalls[i].arguments = prepared.arguments
            break
    var observations: seq[TurnObservation]
    if response.toolCalls.len > 0:
      # Persist the whole assistant turn, including sparse private preimages, before
      # launching even the first action. Only the effective message enters context.
      let entry = agent.session.appendMessage(response, originalToolArguments = originals)
      for i, adjustment in adjustments.mpairs:
        adjustment.sessionMessageId = entry.messageId
        adjustment.callIndex = i
        for receipt in adjustment.receipts:
          let metadata = receipt.copy()
          metadata["sessionMessageId"] = %entry.messageId
          metadata["callIndex"] = %i
          discard agent.journal.emitEvent(jekPolicyDecision, runId=runId,
            parentActionId=infActId, attributes=metadata)

      if agent.config.parallelToolCalls and agent.independentReads(response.toolCalls):
        var pendingFutures: seq[Future[ExecutedToolEntry]] = @[]
        for i, tc in response.toolCalls:
          pendingFutures.add(executeSingleToolCallInternal(agent, tc, prompt, runId, parentActionId = infActId, adjustment=preparedAt(i)))
        # Keep ownership of every launched read until it settles, even if a
        # sibling or journal sink raises. Preserve provider order and the first error.
        var firstError: ref CatchableError
        for fut in pendingFutures:
          try:
            let item = await fut
            discard agent.session.appendMessage(item.rawMsg, item.projectedContent, item.artifactId,
              runId=runId, actionId=item.observation.actionId)
          except CatchableError as err:
            if firstError == nil: firstError = err
        if firstError != nil: raise firstError
      else:
        for i, tc in response.toolCalls:
          let item = await executeSingleToolCallInternal(agent, tc, prompt, runId, parentActionId = infActId, adjustment=preparedAt(i))
          if agent.behavior != nil: observations.add(item.observation)
          discard agent.session.appendMessage(item.rawMsg, item.projectedContent, item.artifactId,
            runId=runId, actionId=item.observation.actionId)
    else:
      discard agent.session.appendMessage(response)
      finalResponse = response.content
      isDone = true

    discard saveEndCheckpoint(agent, runId, steps)

    if agent.behavior != nil:
      let advice = agent.behavior.afterTurn(agent, runId, observations)
      if advice.suspension.len > 0:
        var stopped = suspendedRun(advice.suspension, advice.resumeCondition,
          runId, finalResponse, lastManifestId, runUsage)
        return finalizeRunResult(agent, stopped, runStartMs, steps, emitTerminal = emitTerminalEvent)
      if advice.reminder.len > 0:
        discard agent.session.appendMessage(userMsg(advice.reminder))
        isDone = false

    if agent.hooks.onCycleEnd != nil:
      await agent.hooks.onCycleEnd(agent, steps, finalResponse)

  if blockedByHook:
    var blocked = blockedRun(
      runId = runId,
      manifestId = lastManifestId,
      usage = runUsage
    )
    return finalizeRunResult(agent, blocked, runStartMs, steps, emitTerminal = emitTerminalEvent)

  if not isDone and agent.config.maxSteps > 0 and steps >= agent.config.maxSteps:
    let limitMsg = "[Limit reached after " & $steps & " steps] " & finalResponse
    var sus = suspendedRun(
      RunCodeMaxSteps,
      limitMsg,
      runId = runId,
      text = finalResponse,
      manifestId = lastManifestId,
      usage = runUsage
    )
    return finalizeRunResult(agent, sus, runStartMs, steps, emitTerminal = emitTerminalEvent)

  var ok = completedRun(
    finalResponse,
    runId = runId,
    manifestId = lastManifestId,
    usage = runUsage
  )
  return finalizeRunResult(agent, ok, runStartMs, steps, emitTerminal = emitTerminalEvent)

proc runReActLoop*(
  agent: Agent,
  prompt: string,
  images: seq[string],
  streaming: bool,
  onChunk: StreamCallback
): Future[string] {.async.} =
  let r = await runReActLoopResult(agent, prompt, images, streaming, onChunk)
  return runResultToLegacyString(r)

# ── 3. Plan-and-Execute Strategy (`emPlanAndExecute`) ──

proc runPlanAndExecuteResult*(
  agent: Agent,
  prompt: string,
  images: seq[string] = @[],
  requestOptions: GenerationOptions = defaultGenerationOptions(),
  forceJsonOverride: bool = false,
  hasRequestOptions: bool = false,
  sessionOwner: string = "",
  streaming: bool = false,
  onChunk: StreamCallback = nil,
  emitTerminalEvent: bool = true,
  executionPromptExtra: string = ""
): Future[RunResult] {.async.} =
  ## Two-phase execution with a shared `runId`. Truncated/failed planning skips ReAct.
  ## Planning stays a complete turn on the common inference path; progressive
  ## transmission applies to execution only. Final responseSchema is cleared for planning.
  ## `executionPromptExtra` (e.g. structured JSON instruction) is applied only on the
  ## execution leg — never during planning.
  var runUsage = TokenUsage()
  let gate = behaviorGate(agent, emPlanAndExecute, streaming = streaming)
  if gate.isSome: return gate.get
  let streamGate = progressiveTransmissionGate(agent, streaming)
  if streamGate.isSome: return streamGate.get
  let acquiredHere = sessionOwner.len == 0
  var lockOwner = sessionOwner
  var holdSession = false
  if acquiredHere:
    lockOwner = agent.name & ":plan:" & $nowUnixMs()
    if not tryAcquireSessionRun(agent.session, lockOwner):
      return blockedRun(
        runId = "run_0",
        code = RunCodeSessionBusy,
        message = "Session is busy with another run."
      )
    holdSession = true
  defer:
    if holdSession:
      releaseSessionRun(agent.session, lockOwner)
  try:
    await agent.ensureSessionStarted(lockOwner)
  except SessionHookError as err:
    return blockedRun(runId = "run_0", code = RunCodeSessionHookFailed, message = err.msg)
  # Clear structured final schema for every planning origin (provider defaults + overrides).
  var planOpts = if hasRequestOptions: agent.sessionRequestOptions(requestOptions)
                 else: makeAgentRequestOptions(agent, clearSchema = true)
  planOpts.responseSchema = nil
  planOpts.schemaName = ""
  if agent.provider == nil:
    return failedRun(
      RunCodeProviderMissing,
      "No LLM provider configured (agent is in offline mode; use runProcedure / runTask or attach a provider).",
      runId = "run_0"
    )
  agent.syncTracerConfig()
  let runStartMs = nowUnixMs()
  let runId = if agent.journal != nil: agent.journal.newRunId() else: "run_0"
  when not NimAgentNoNetwork:
    setProviderCaptureRunId(runId)
    if agent.session != nil:
      setProviderCaptureSessionId(agent.session.sessionId)
  defer:
    when not NimAgentNoNetwork:
      setProviderCaptureRunId("")
      setProviderCaptureSessionId("")

  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekRunStarted,
      runId = runId,
      message = prompt,
      attributes = %*{
        "mode": "emPlanAndExecute",
        "model": agent.config.model,
        "transmission": (if streaming: "progressive" else: "complete"),
        "phase": "planning"
      }
    )

  # Effective (presented) tools only — never the full unfiltered registry.
  var availableTools: seq[string] = @[]
  let effectiveSchema = getEffectiveToolsSchema(agent)
  if effectiveSchema != nil and effectiveSchema.kind == JArray:
    for spec in effectiveSchema:
      let name = spec{"function", "name"}.getStr()
      if name.len > 0:
        availableTools.add(name)
  let toolsHint =
    if availableTools.len > 0: "Available tools: " & availableTools.join(", ") & "."
    else: "No external tools registered."

  let (vectorQuery, skillPrompt, skillNames) = await gatherAuxiliaryContexts(agent, prompt, runId)
  # Phase-scoped planning directive: injected into the planning request only.
  # Never persisted as a turnId=0 system entry (that would replace the host systemPrompt).
  let planDirective = "Create a concise numbered step-by-step plan to solve the user's goal. " &
    toolsHint & " Do not call tools in this phase."
  discard agent.session.appendMessage(userMsg(prompt, images))

  let (built, auxiliaryUsage, _) = await prepareBudgetedInferenceContext(
    agent, runId, step = 0, toolsSchema = nil,
    vectorQuery, skillPrompt, skillNames, phaseInstruction = planDirective
  )
  runUsage += auxiliaryUsage
  if built.manifest.budgetFailureCode.len > 0:
    var sus = suspendedRun(
      built.manifest.budgetFailureCode,
      contextFailure(built.manifest),
      runId = runId,
      manifestId = built.manifest.manifestId,
      usage = runUsage
    )
    return finalizeRunResult(agent, sus, runStartMs, 0, emitTerminal = emitTerminalEvent)

  if agent.presentation != nil and agent.journal != nil:
    discard agent.journal.emitEvent(jekPolicyDecision, runId = runId, attributes = %*{
      "presentationDigest": agent.presentation.digest,
      "phase": "planning",
      "tools": availableTools,
      "fragments": agent.presentation.manifest(availableTools, skillNames)
    })

  # Planning must not be treated as a missing required action / edit stagnation.
  # Behavior presenting is skipped here; afterTurn is not invoked for this phase.

  if agent.hooks.beforeInference != nil:
    let shouldContinue = await agent.hooks.beforeInference(agent, built.messages)
    if not shouldContinue:
      var blocked = blockedRun(
        runId = runId,
        manifestId = built.manifest.manifestId,
        usage = runUsage
      )
      return finalizeRunResult(agent, blocked, runStartMs, 0, emitTerminal = emitTerminalEvent)

  var planText = ""
  var planMsg: Message
  let planInfId = if agent.journal != nil: agent.journal.newActionId("plan") else: "plan_1"
  let planStartMs = nowUnixMs()
  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekInferenceStarted,
      runId = runId,
      actionId = planInfId,
      manifestId = built.manifest.manifestId,
      message = "Plan-and-execute planning phase",
      attributes = %*{
        "phase": "planning",
        "expectsTools": false,
        "messageContentBytes": messageContentBytes(built.messages),
        "estimatedPromptTokens": built.manifest.estimatedPromptTokens
      }
    )
  try:
    agent.reserveInference(runId, planInfId, "planning")
    planMsg = await agent.provider.generate(
      built.messages, toolsSchema = nil, forceJson = false, requestOptions = agent.observedOptions(planOpts, runId, planInfId, "planning", agent.provider))
    agent.totalUsage += planMsg.usage
    runUsage += planMsg.usage
    planText = planMsg.content.strip()
    if agent.hooks.afterInference != nil:
      await agent.hooks.afterInference(agent, planMsg)
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceCompleted,
        runId = runId,
        actionId = planInfId,
        durationMs = max(0'i64, nowUnixMs() - planStartMs),
        usage = planMsg.usage,
        manifestId = built.manifest.manifestId,
        attributes = %*{"phase": "planning", "finishReason": planMsg.finishReason}
      )
      discard agent.journal.emitEvent(
        kind = jekPlanGenerated,
        runId = runId,
        usage = planMsg.usage,
        message = planText,
        attributes = %*{"finishReason": planMsg.finishReason, "phase": "planning"}
      )
  except StorageError:
    raise
  except RunCancelledError:
    raise
  except ProviderSendExhaustedError as e:
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceFailed,
        runId = runId,
        actionId = planInfId,
        durationMs = max(0'i64, nowUnixMs() - planStartMs),
        manifestId = built.manifest.manifestId,
        message = e.msg,
        attributes = %*{"phase": "planning", "code": RunCodeProviderSendExhausted}
      )
    var exh = suspendedRun(
      RunCodeProviderSendExhausted,
      e.msg,
      runId = runId,
      usage = runUsage
    )
    return finalizeRunResult(agent, exh, runStartMs, 0, emitTerminal = emitTerminalEvent)
  except CatchableError as e:
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceFailed,
        runId = runId,
        actionId = planInfId,
        durationMs = max(0'i64, nowUnixMs() - planStartMs),
        manifestId = built.manifest.manifestId,
        message = e.msg,
        attributes = %*{"phase": "planning", "code": RunCodeProviderError}
      )
    if agent.hooks.onError != nil:
      await agent.hooks.onError(agent, e)
    var failed = failedRun(
      RunCodeProviderError,
      "Planning phase failed: " & e.msg,
      runId = runId,
      usage = runUsage
    )
    return finalizeRunResult(agent, failed, runStartMs, 0, emitTerminal = emitTerminalEvent)

  discard agent.session.appendMessage(planMsg)

  if isTruncatedFinishReason(planMsg.finishReason):
    var part = partialRun(
      planText,
      runId = runId,
      usage = runUsage,
      message = "Planning output truncated; ReAct phase skipped."
    )
    return finalizeRunResult(agent, part, runStartMs, 0, emitTerminal = emitTerminalEvent)

  var guidedPrompt =
    if planText.len > 0:
      prompt & "\n\n[Execution Plan]\n" & planText & "\n\nFollow the plan step by step and provide the final answer."
    else:
      prompt
  if executionPromptExtra.len > 0:
    guidedPrompt.add(executionPromptExtra)

  # ReAct continues under the same runId; planning already consumed one provider send.
  # Progressive fragments apply only to the execution phase. Final schema restored via requestOptions.
  var execOpts = if hasRequestOptions: requestOptions else: makeAgentRequestOptions(agent)
  return await runReActLoopResult(
    agent, guidedPrompt, images,
    streaming = streaming, onChunk = onChunk,
    existingRunId = runId,
    priorUsage = runUsage,
    priorProviderSends = 1,
    requestOptions = execOpts,
    forceJsonOverride = forceJsonOverride,
    hasRequestOptions = true,
    sessionOwner = lockOwner,
    emitTerminalEvent = emitTerminalEvent
  )

proc runPlanAndExecute*(
  agent: Agent,
  prompt: string,
  images: seq[string] = @[]
): Future[string] {.async.} =
  let r = await runPlanAndExecuteResult(agent, prompt, images)
  return runResultToLegacyString(r)

# ── Unified Execution Dispatcher & Public Entry Points ──

proc executeResult*(
  agent: Agent,
  prompt: string,
  mode: ExecutionMode,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil,
  requestOptions: GenerationOptions = defaultGenerationOptions(),
  forceJsonOverride: bool = false,
  hasRequestOptions: bool = false,
  sessionOwner: string = ""
): Future[RunResult] {.async.} =
  let acquiredHere = sessionOwner.len == 0
  var lockOwner = sessionOwner
  var holdSession = false
  if acquiredHere:
    lockOwner = agent.name & ":exec:" & $nowUnixMs()
    if not tryAcquireSessionRun(agent.session, lockOwner):
      return blockedRun(
        runId = "run_0",
        code = RunCodeSessionBusy,
        message = "Session is busy with another run."
      )
    holdSession = true
  defer:
    if holdSession:
      releaseSessionRun(agent.session, lockOwner)
  let usageBefore = agent.totalUsage
  let eventsBefore = if agent.journal != nil: agent.journal.events.len else: 0
  let reqOpts = if hasRequestOptions: agent.sessionRequestOptions(requestOptions)
                else: makeAgentRequestOptions(agent)
  let dims = resolveRunDimensions(mode, onChunk, forceJson = forceJsonOverride)
  try:
    case dims.organization
    of emReAct:
      return await runReActLoopResult(
        agent, prompt, images,
        streaming = dims.streaming, onChunk = onChunk,
        requestOptions = reqOpts,
        forceJsonOverride = (forceJsonOverride or dims.form == rfStructured),
        hasRequestOptions = true, sessionOwner = lockOwner)
    of emDirect:
      return await runDirectResult(
        agent, prompt, images, requestOptions = reqOpts,
        forceJsonOverride = forceJsonOverride, hasRequestOptions = true,
        sessionOwner = lockOwner, streaming = dims.streaming, onChunk = onChunk)
    of emPlanAndExecute:
      return await runPlanAndExecuteResult(
        agent, prompt, images, requestOptions = reqOpts,
        forceJsonOverride = forceJsonOverride, hasRequestOptions = true,
        sessionOwner = lockOwner, streaming = dims.streaming, onChunk = onChunk)
    of emStream, emStructured:
      # Unreachable after workOrganization; kept for exhaustiveness.
      return await runReActLoopResult(
        agent, prompt, images,
        streaming = dims.streaming, onChunk = onChunk,
        requestOptions = reqOpts,
        forceJsonOverride = (forceJsonOverride or dims.form == rfStructured),
        hasRequestOptions = true, sessionOwner = lockOwner)
  except ProviderSendExhaustedError, RunCancelledError, ToolOutcomeUnknownError, ToolCallBudgetExhaustedError:
    let e = getCurrentException()
    var runId = "run_0"
    var startedAt = nowUnixMs()
    if agent.journal != nil:
      for i in countdown(agent.journal.events.high, 0):
        let ev = agent.journal.events[i]
        if ev.kind == jekRunStarted and ev.sessionId == agent.session.sessionId:
          runId = ev.runId
          startedAt = ev.timestampMs
          break
    let code =
      if e of RunCancelledError: "run_cancelled"
      elif e of ToolOutcomeUnknownError: "tool_outcome_unknown"
      elif e of ToolCallBudgetExhaustedError: "tool_call_budget_exhausted"
      else: RunCodeProviderSendExhausted
    # A tool/cancellation stop can happen after successful model receipts. Keep
    # their counters, including reported zero, rather than replacing them by an
    # unreported zero while the durable allowance remains charged.
    var knownUsage = TokenUsage(
      promptTokens: max(0, agent.totalUsage.promptTokens - usageBefore.promptTokens),
      completionTokens: max(0, agent.totalUsage.completionTokens - usageBefore.completionTokens),
      totalTokens: max(0, agent.totalUsage.totalTokens - usageBefore.totalTokens),
      cacheTokens: max(0, agent.totalUsage.cacheTokens - usageBefore.cacheTokens),
      reasoningTokens: max(0, agent.totalUsage.reasoningTokens - usageBefore.reasoningTokens),
      isReported: agent.totalUsage.isReported and not usageBefore.isReported)
    if agent.journal != nil:
      for i in eventsBefore ..< agent.journal.events.len:
        if agent.journal.events[i].runId == runId and agent.journal.events[i].usage.isReported:
          knownUsage.counterPresence = combinedPresence(knownUsage, agent.journal.events[i].usage)
          knownUsage.isReported = true
    let manifestId =
      if agent.lastContextManifest.isSome and agent.lastContextManifest.get().runId == runId:
        agent.lastContextManifest.get().manifestId
      else: ""
    var exhausted = suspendedRun(code, e.msg, runId = runId,
      manifestId = manifestId, usage = knownUsage)
    return finalizeRunResult(agent, exhausted, startedAt, 0)


proc execute*(
  agent: Agent,
  prompt: string,
  mode: ExecutionMode,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil
): Future[string] {.async.} =
  ## Executes `prompt` using the specified `ExecutionMode`.
  let r = await executeResult(agent, prompt, mode, images, onChunk)
  return runResultToLegacyString(r)

proc runResult*(
  agent: Agent,
  prompt: string,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil
): Future[RunResult] {.async.} =
  ## Typed entry point. Keeps `agent.executionMode` as work organization.
  ## A non-nil `onChunk` selects progressive transmission without replacing PlanAndExecute
  ## or Direct with ReAct. Legacy `emStream` still means ReAct + progressive.
  return await executeResult(agent, prompt, agent.executionMode, images, onChunk)

proc runAuto*(agent: Agent, prompt: string, onChunk: StreamCallback = nil,
              images: seq[string] = @[]): Future[RunResult] =
  ## Bounded ReAct with progressive delivery and the agent's cancellation token.
  proc deliver(chunk: string): Future[void] {.async.} =
    agent.runCancellation.raiseIfCancelled()
    if onChunk != nil: await onChunk(chunk)
    agent.runCancellation.raiseIfCancelled()
  executeResult(agent, prompt, emReAct, images, deliver)

proc runSync*(
  agent: Agent,
  prompt: string,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil
): RunResult =
  ## Blocking entry point for top-level scripts. Preserves every RunResult status,
  ## diagnostic, usage counter and checkpoint from runResult (including partial).
  ## Do not call from an async callback or a running event loop: await runResult
  ## there instead. This helper drives the selected async backend with waitFor.
  waitFor agent.runResult(prompt, images, onChunk)

proc run*(agent: Agent, prompt: string, images: seq[string] = @[]): Future[string] {.async.} =
  ## Executes a complete agent cycle according to `agent.executionMode` (`emReAct` by default).
  let r = await runResult(agent, prompt, images)
  return runResultToLegacyString(r)

proc runStream*(
  agent: Agent,
  prompt: string,
  onChunk: StreamCallback,
  images: seq[string] = @[]
): Future[string] {.async.} =
  ## Legacy entry: ReAct with progressive transmission (historical `emStream` contract).
  let r = await runReActLoopResult(agent, prompt, images, streaming = true, onChunk = onChunk)
  return runResultToLegacyString(r)

proc chat*(agent: Agent, prompt: string, images: seq[string] = @[]): Future[string] {.async.} =
  ## Conversational alias for `run`.
  return await agent.run(prompt, images)

# ── 4. Typed Structured Output (`runStructured[T]`) ──

proc parseStructuredReply*[T](rawReply: string, targetSchema: JsonNode): T =
  if rawReply.startsWith("Error:"):
    raise newException(ValueError, rawReply)

  let cleaned = stripJsonCodeFence(rawReply)
  let parsed = parseJson(cleaned)
  let schemaErrors = validateNode(parsed, targetSchema)
  if schemaErrors.len > 0:
    raise newException(ValueError, "Structured output failed schema validation: " & schemaErrors.join("; "))

  return parsed.to(T)

proc runStructuredResult(
  agent: Agent,
  prompt: string,
  targetSchema: JsonNode,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil,
  validate: proc(text: string) {.closure.} = nil
): Future[string] {.async.} =
  raiseIfUnsupportedSchema(targetSchema)
  let runStartMs = nowUnixMs()
  let lockOwner = newProviderSendId("structured")
  if not tryAcquireSessionRun(agent.session, lockOwner):
    let busy = blockedRun(runId = "run_0", code = RunCodeSessionBusy,
      message = "Session is busy with another run.")
    emitTerminalRunEvent(agent, busy, runStartMs)
    raise newException(ValueError, busy.message)
  defer: releaseSessionRun(agent.session, lockOwner)
  let reqOpts = makeAgentRequestOptions(
    agent, responseSchema = targetSchema, schemaName = "structured_output")
  let mode = agent.executionMode
  let org = workOrganization(mode)
  let dims = resolveRunDimensions(mode, onChunk, forceJson = true)
  let jsonInstruction =
    "\n\nRespond strictly with valid JSON matching this schema:\n" & $targetSchema
  let structuredPrompt = prompt & jsonInstruction
  let usageBefore = agent.totalUsage
  let eventsBefore = if agent.journal != nil: agent.journal.events.len else: 0
  var structuredRes: RunResult
  try:
    case org
    of emDirect:
      structuredRes = await runDirectResult(
        agent, structuredPrompt, images, requestOptions = reqOpts,
        forceJsonOverride = true, hasRequestOptions = true,
        sessionOwner = lockOwner, streaming = dims.streaming, onChunk = onChunk,
        emitTerminalEvent = false)
    of emPlanAndExecute:
      # Plan on the original user goal; JSON instruction + schema apply only at execution.
      structuredRes = await runPlanAndExecuteResult(
        agent, prompt, images, requestOptions = reqOpts,
        forceJsonOverride = true, hasRequestOptions = true,
        sessionOwner = lockOwner, streaming = dims.streaming, onChunk = onChunk,
        emitTerminalEvent = false,
        executionPromptExtra = jsonInstruction)
    else:
      structuredRes = await runReActLoopResult(
        agent,
        structuredPrompt,
        images = images,
        streaming = dims.streaming,
        onChunk = onChunk,
        requestOptions = reqOpts,
        forceJsonOverride = true,
        hasRequestOptions = true,
        sessionOwner = lockOwner,
        emitTerminalEvent = false
      )
  except ProviderSendExhaustedError, RunCancelledError, ToolOutcomeUnknownError, ToolCallBudgetExhaustedError:
    let e = getCurrentException()
    var runId = "run_0"
    var startedAt = nowUnixMs()
    if agent.journal != nil:
      for i in countdown(agent.journal.events.high, 0):
        let ev = agent.journal.events[i]
        if ev.kind == jekRunStarted and ev.sessionId == agent.session.sessionId:
          runId = ev.runId
          startedAt = ev.timestampMs
          break
    let code =
      if e of RunCancelledError: "run_cancelled"
      elif e of ToolOutcomeUnknownError: "tool_outcome_unknown"
      elif e of ToolCallBudgetExhaustedError: "tool_call_budget_exhausted"
      else: RunCodeProviderSendExhausted
    var knownUsage = TokenUsage(
      promptTokens: max(0, agent.totalUsage.promptTokens - usageBefore.promptTokens),
      completionTokens: max(0, agent.totalUsage.completionTokens - usageBefore.completionTokens),
      totalTokens: max(0, agent.totalUsage.totalTokens - usageBefore.totalTokens),
      cacheTokens: max(0, agent.totalUsage.cacheTokens - usageBefore.cacheTokens),
      reasoningTokens: max(0, agent.totalUsage.reasoningTokens - usageBefore.reasoningTokens),
      isReported: agent.totalUsage.isReported and not usageBefore.isReported)
    if agent.journal != nil:
      for i in eventsBefore ..< agent.journal.events.len:
        if agent.journal.events[i].runId == runId and agent.journal.events[i].usage.isReported:
          knownUsage.counterPresence = combinedPresence(knownUsage, agent.journal.events[i].usage)
          knownUsage.isReported = true
    let manifestId =
      if agent.lastContextManifest.isSome and agent.lastContextManifest.get().runId == runId:
        agent.lastContextManifest.get().manifestId
      else: ""
    var exhausted = suspendedRun(code, e.msg, runId = runId,
      manifestId = manifestId, usage = knownUsage)
    structuredRes = finalizeRunResult(agent, exhausted, startedAt, 0, emitTerminal = false)

  if structuredRes.status == rsCompleted and validate != nil:
    try:
      validate(structuredRes.text)
    except StorageError:
      raise
    except CatchableError as e:
      var failed = structuredRes
      failed.status = rsFailed
      failed.code = "structured_validation_failed"
      failed.message = e.msg
      emitTerminalRunEvent(agent, failed, runStartMs)
      raise

  emitTerminalRunEvent(agent, structuredRes, runStartMs)
  case structuredRes.status
  of rsCompleted: return structuredRes.text
  of rsPartial:
    if structuredRes.code == RunCodeIncompleteStream:
      raise newException(ValueError, structuredRes.code & ": " & structuredRes.message)
    raise newException(ValueError, "Structured output truncated (finish_reason=length)")
  else:
    raise newException(ValueError, structuredRes.code & ": " & structuredRes.message)

proc runStructuredRaw*(
  agent: Agent,
  prompt: string,
  targetSchema: JsonNode,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil
): Future[string] {.async.} =
  ## Runs the agent's configured work organization with a structured result form.
  ## Progressive transmission is optional via `onChunk`. Emits a terminal journal
  ## event for the outcome (including success). Prefer `runStructured[T]` when a
  ## typed value is required — that path validates before emitting success.
  return await runStructuredResult(agent, prompt, targetSchema, images, onChunk)

proc runStructured*[T](
  agent: Agent,
  prompt: string,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil
): Future[T] =
  ## Executes with a compile-time JSON Schema for `T`, validating and deserializing
  ## into a real Nim value. Honours `agent.executionMode` and optional progressive
  ## transmission. Historical default remains ReAct when `executionMode` is ReAct
  ## or the `emStructured` alias. Truncated provider output is rejected.
  ## Terminal journal success is emitted only after typed validation succeeds,
  ## preserving usage / manifest / checkpoint from the real execution result.
  let targetSchema = schemaForType[T]()
  raiseIfUnsupportedSchema(targetSchema)
  proc stepImpl(): Future[T] {.async.} =
    var value: T
    discard await runStructuredResult(agent, prompt, targetSchema, images, onChunk,
      validate = proc(text: string) = value = parseStructuredReply[T](text, targetSchema))
    return value
  return stepImpl()

proc runStructured*[T](
  agent: Agent,
  targetType: typedesc[T],
  prompt: string,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil
): Future[T] =
  ## UFCS-friendly overload (`await agent.runStructured(MyType, prompt)`), mirroring `std/json.to(T)`.
  return runStructured[T](agent, prompt, images, onChunk)
