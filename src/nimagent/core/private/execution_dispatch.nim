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
  if path.fromModel and (adjustment.receipts.len > 0 or
      (agent.config.normalize and agent.normalizeArguments != nil)):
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
    denial: ToolDenialInfo = ToolDenialInfo(), diagnosticCode = "", denialStage = "",
    contractCategories: seq[string] = @[]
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
    let denialCode = if diagnosticCode.len > 0: diagnosticCode elif denial.denied: "mandate_denied" else: "permission_denied"
    denyAttrs["diagnosticCode"] = %denialCode
    if denialStage.len > 0: denyAttrs["denialStage"] = %denialStage
    if contractCategories.len > 0: denyAttrs["contractCategories"] = %contractCategories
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
      diagnosticCode: denialCode,
      denialStage: denialStage,
      rawOutput: errMsg,
      projectedOutput: "",
      artifactId: "",
      durationMs: 0,
      toolMessage: toolMsg(errMsg, tc.id, tc.name)
    )

  if agent.toolPaused(tc.name):
    return denyTool("Tool paused by the operator", ekSecurity,
      diagnosticCode = "tool_forbidden", denialStage = "operator_pause")
  if agent.presentation != nil and path.fromModel:
    let owner = agent.presentationOwner(tc.name)
    if not agent.presentation.allows(owner,tc.name):
      return denyTool("Tool outside the presented interface", ekSecurity, diagnosticCode="tool_forbidden", denialStage="presentation")
  if adjustment.refusal == "tool_not_presented":
    return denyTool("Tool absent from the current schema", ekSecurity, diagnosticCode="tool_forbidden", denialStage="presentation")
  if adjustment.refusal.len > 0 and adjustment.refusal != "cognitive_not_admitted":
    let hint = if adjustment.repairHint.len > 0: " " & adjustment.repairHint else: ""
    return denyTool("Error: Invalid structured arguments: " & adjustment.refusal & "." & hint,
      ekValidation, diagnosticCode=adjustment.refusal, denialStage="argument_contract",
      contractCategories=adjustment.contractCategories)

  if agent.behavior != nil and path.fromModel and
      tc.name notin agent.behavior.presentedTools:
    if agent.tools == nil or not agent.tools.hasTool(tc.name):
      return denyTool("Unknown tool in active context", ekValidation, diagnosticCode="wrong_tool")
    return denyTool("Tool outside the active decision context", ekSecurity, diagnosticCode="tool_forbidden", denialStage="presentation")

  if tc.name == CognitiveComputeToolName and tc.arguments.len > MaxCognitiveCallBytes:
    return denyTool("Cognitive input exceeds byte ceiling",ekValidation,
      diagnosticCode="cognitive_input_limit")
  var argsNode = newJObject()
  if tc.arguments.strip().len > 0:
    try:
      argsNode = parseJson(tc.arguments)
    except CatchableError as e:
      return denyTool("Error: Invalid JSON arguments: " & e.msg, ekValidation, diagnosticCode="invalid_json", denialStage="argument_contract")

  if argsNode.kind != JObject:
    return denyTool("Error validating tool '" & tc.name & "': arguments must be a JSON object.", ekValidation, diagnosticCode="invalid_argument_type", denialStage="argument_contract")

  let autoRead = (tc.name == ArtifactReadToolName) and isAutoArtifactReadActive(agent)
  let toolExists = agent.tools != nil and agent.tools.hasTool(tc.name)

  if not autoRead and not toolExists:
    return denyTool("Error: Tool '" & tc.name & "' does not exist.", ekValidation, diagnosticCode="wrong_tool")
  if toolExists and agent.tools.getTool(tc.name).owner == CognitiveComputeOwner:
    let name = argsNode{"method"}
    if name == nil or name.kind != JString:
      return denyTool("Cognitive method must be a string",ekValidation,diagnosticCode="invalid_arguments")
    var known = false
    for kind in CognitiveMethod:
      if $kind == name.getStr and kind notin {cgmDirect,cgmResearch}: known = true
    if not known:
      return denyTool("Unknown structured cognitive method",ekValidation,diagnosticCode="invalid_arguments")
    if not agent.cognitiveExecutionAllowed(name.getStr):
      return denyTool("Cognitive computation is outside the attached policy", ekSecurity,
        diagnosticCode="cognitive_method_denied")
    if adjustment.refusal == "cognitive_not_admitted":
      return denyTool("Cognitive calculation was not admitted for this decision; answer directly or use permitted evidence tools",ekValidation,
        diagnosticCode="cognitive_not_admitted")

  if agent.journal != nil:
    for pending in agent.journal.indeterminateActions():
      if pending.effectContractId.len > 0 or pending.effectClass == "teOpaque":
        return denyTool("Reconcile pending transactional effect before another invocation.", ekSecurity)
  if agent.config.requireVerifiedEffects and toolExists and not autoRead and meta.invoke == nil:
    let registered = agent.tools.getTool(tc.name)
    if registered.effectClass == teOpaque:
      return denyTool("Effectful tool requires a versioned probe contract.", ekSecurity)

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
        return denyTool("Shared tool-call budget exhausted", ekConfig, diagnosticCode="tool_call_budget_exhausted")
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
        ekValidation, diagnosticCode=(if "Missing required field" in validationErrors.join(" "): "missing_argument" else: "invalid_arguments"), denialStage="argument_contract"
      )

  if toolExists:
    let tool = agent.tools.getTool(tc.name)
    # A narrowly typed, no-effect locator mismatch is correctable like an
    # invalid schema. Never apply this to writes, required confirmations,
    # or paths rejected by the technical security policy.
    if tool.readArgumentContract != nil and tool.effectClass == teReadOnly and
        not tool.mandatoryConfirmation and tpRequiresConfirmation notin tool.permissions and
        agent.tools.getToolSecurity(tc.name) != secSudo:
      let hint = tool.readArgumentContract(argsNode)
      if hint.len > 0:
        when NimAgentWithSecurity:
          if agent.getToolSecurity(tc.name) in {secStandard, secCognitif, secSudo}:
            let techRes = agent.validator.validateToolCall(tc.name, tool.permissions, argsNode)
            if not techRes.isValid:
              return denyTool("[Security blocked] " & techRes.reason, ekSecurity, denialStage="technical_validator")
        return denyTool(hint, ekValidation, diagnosticCode="invalid_arguments",
          denialStage="argument_contract", contractCategories= @["path_representation"])
    let check = tool.authorizeArgs
    if check != nil:
      let refusal = check(argsNode)
      if refusal.len > 0: return denyTool(refusal, ekSecurity, diagnosticCode="tool_forbidden", denialStage="argument_authorizer")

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
          return denyTool("[Security blocked] " & techRes.reason, ekSecurity, denialStage="technical_validator")

      # 2. Cognitive supervisor LLM reflection (`secCognitif`)
      if effLevel == secCognitif:
        let cogRes = await evaluateCognitiveSecurity(agent.provider, userPrompt, tc.name, tc.arguments,
          requestOptions = agent.observedOptions(agent.sessionRequestOptions(), runId, actId, "supervision", agent.provider), beforeSend = proc() = agent.reserveInference(runId, actId, "supervision"))
        agent.totalUsage += cogRes.usage
        if not cogRes.isValid:
          return denyTool("[Cognitive security supervisor blocked] " & cogRes.reason, ekSecurity, cogRes.usage, denialStage="cognitive_supervisor")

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
      return denyTool("[Blocked by beforeToolCall hook] Tool '" & tc.name & "' execution skipped.", ekSecurity, denialStage="hook")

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
      return some(denyTool("[Mandate denied: mandate_enforcement_disabled] " & reason, ekSecurity, denial = dInfo, denialStage="mandate"))

    if agent.security and agent.mandateCheck != nil:
      let mRes = agent.mandateCheck(agent, tc.name, argsNode)
      if not mRes.allowed:
        let dInfo = mRes.toDenialInfo()
        let prefix =
          if dInfo.code.len > 0: "[Mandate denied: " & dInfo.code & "] "
          else: "[Mandate denied] "
        return some(denyTool(prefix & dInfo.reason, ekSecurity, denial = dInfo, denialStage="mandate"))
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

  # 6. Write-ahead intent. No model supplies the invocation key.
  let target = if autoRead: Tool() else: agent.tools.getTool(tc.name)
  let durable = agent.journal != nil and agent.storage != nil and
    agent.storage.isDurable and agent.storage.strictDurable and
    agent.storage.syncPolicy == sspFsync and agent.journal.storage == agent.storage
  let transactional = target.effectProbe != nil
  let classification = if autoRead: teReadOnly else: target.effectClass
  var prepared: EffectPreparation
  reqAttrs = reqAttrs.copy()
  reqAttrs["effectClass"] = %($classification)
  let effectful = classification != teReadOnly
  # Recording effects is unconditional; persistence is a separate host policy.
  if effectful:
    if agent.journal == nil or agent.storage == nil or
        agent.journal.storage != agent.storage:
      return denyTool("Effect requires matching execution journal and storage", ekSecurity)
    if not durable and (agent.config.requireDurableEffects or agent.storage.isDurable):
      return denyTool("Effect requires strict fsync storage", ekSecurity)
    reqAttrs["effectDurability"] = %(if durable: "fsync" else: "volatile")
    reqAttrs["effectArguments"] = %($argsNode)
  if transactional:
    if agent.journal.indeterminateActions.len > 0:
      return denyTool("Reconcile pending effect before another transactional invocation", ekSecurity)
    reqAttrs = reqAttrs.copy()
    reqAttrs["effectContractId"] = %target.effectContractId
    if target.effectPrepare != nil:
      try:
        prepared = target.effectPrepare(argsNode.copy(), adjustment.guardedPatch)
      except CatchableError as err:
        return denyTool("Effect preparation refused: " & err.msg, ekSecurity)
      if not prepared.skip and (prepared.witness == nil or prepared.witness.kind != JObject):
        return denyTool("Effect preparation did not produce a witness", ekSecurity)
      reqAttrs["effectSkipped"] = %prepared.skip
      if prepared.witness != nil: reqAttrs["effectWitness"] = %($prepared.witness)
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
    if transactional and prepared.skip:
      resultStr = prepared.output
    elif autoRead:
      # Paginated session-scoped artifact read — NEVER recursively externalized!
      resultStr = executeSessionArtifactRead(
        backend = agent.storage,
        sessionId = agent.session.sessionId,
        allowedArtifactIds = agent.session.artifactIds,
        args = argsNode,
        cfg = agent.config.contextBudget.toolProjection
      )
    else:
      let targetTool = target
      if targetTool.preparedAction != nil or targetTool.contextualAction != nil:
        let rec = agent.journal.actions[actId]
        let invoke = if targetTool.preparedAction != nil: targetTool.preparedAction else: targetTool.contextualAction
        resultStr = await invoke(argsNode, ToolInvocationContext(
          traceId: rec.traceId, actionId: actId, intentSeq: rec.intentSeq,
          idempotencyKey: rec.idempotencyKey, attempt: 1,
          preparedWitness: if rec.effectWitness.len > 0: parseJson(rec.effectWitness) else: nil))
      elif adjustment.guardedPatch:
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
    if effectful and (transactional or not (e of ToolEffectNotStartedError)):
      raise newException(ToolOutcomeUnknownError, "Effectful action raised after recorded intent; reconcile before retry")
    if effectful:
      reqAttrs["effectNotStarted"] = %true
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

  if effectful:
    # Record a receipt before any independent confirmation. The existing
    # large-result artifact can be reused; small results get a private receipt.
    let receiptId = if artId.len > 0: artId else:
      agent.storage.putArtifact(agent.session.sessionId, runId,
        actId, tc.name, resultStr, "effect-returned").artifactId
    discard agent.journal.emitEvent(jekToolEffectRecorded, runId = runId,
      actionId = actId, parentActionId = parentActionId, artifactId = receiptId,
      attributes = %*{"receiptSha256": sha256Hex(resultStr)})
  if transactional:
    let rec = agent.journal.actions[actId]
    let invocation = ToolInvocationContext(traceId: rec.traceId, actionId: actId,
      intentSeq: rec.intentSeq, idempotencyKey: rec.idempotencyKey, attempt: 1,
      preparedWitness: prepared.witness)
    var observed: EffectProbeResult
    try:
      if prepared.skip:
        observed = EffectProbeResult(state: epsAbsent, evidence: "Native invocation skipped by recorded preflight")
      else:
        observed = target.effectProbe(invocation, parseJson(rec.effectArguments))
    except CatchableError:
      raise newException(ToolOutcomeUnknownError, "Effect probe failed; reconcile without repeating invocation")
    discard agent.journal.emitEvent(jekToolEffectProbed, runId = runId,
      actionId = actId, attributes = %*{"state": $observed.state, "proof": observed.evidence})
    if (observed.state != epsPresent and not (prepared.skip and observed.state == epsAbsent)) or observed.evidence.strip().len == 0:
      raise newException(ToolOutcomeUnknownError, "Effect has no independent confirmation")
    discard agent.journal.emitEvent(jekToolEffectConfirmed, runId = runId,
      actionId = actId, parentActionId = parentActionId,
      attributes = %*{"proof": observed.evidence, "state": $observed.state})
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
    if observesToolResult(tc.name):
      completionAttrs["toolResultObservation"] = %($observeToolResult(tc.name, resultStr))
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
      state: dispatched.state, error: dispatched.errorKind, diagnosticCode: dispatched.diagnosticCode,
      denialStage: dispatched.denialStage, followupFailed:dispatched.followupFailed),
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
  prompt, runId: string,
  preserveEffortResponse = false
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
    let postsLeft = if preserveEffortResponse: remainingEffortPosts(agent) else: -1
    let sendsLeft = if preserveEffortResponse: finalizationRemaining(agent.session.providerSends) else: -1
    if agent.vectorMemory != nil and agent.config.ragTopK > 0 and
        (not preserveEffortResponse or ((postsLeft < 0 or postsLeft > 2) and
         (sendsLeft < 0 or sendsLeft > 2))):
      var embedding: seq[float]
      if agent.vectorMemory.documents.len > 0:
        let opts = boundedEffortOptions(agent.sessionRequestOptions(), postsLeft, 2)
        embedding = await agent.provider.safeGetEmbedding(prompt, agent.observedOptions(
          opts, runId, agent.receiptActionId("embedding"), "embedding", agent.provider))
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
  phaseInstruction = "", cognitiveTask = "", meta = MetaDecision(),
  computeAttempts = -1, skipCompaction = false,
  finalization = CognitiveFinalizationDecision(),
  postureState: CognitivePostureState = nil, postureActions: seq[string] = @[],
  preserveEffortResponse = false
): Future[tuple[context: BuiltContext, usage: TokenUsage, toolsSchema: JsonNode]] {.async.} =
  var fullToolsSchema = if toolsSchema != nil: copy(toolsSchema) else: nil
  var selectedToolsSchema = fullToolsSchema
  var maxCtx = agent.provider.boundedContextWindow(agent.config.maxContextTokens, agent.config.useDeclaredContextWindow)
  if maxCtx <= 0 and agent.provider != nil:
    maxCtx = await agent.provider.getMaxContextTokens()
  var contextRequest = none(DecisionContextRequest)
  var contextCfg = agent.config.contextBudget
  if vectorQuery.isSome or agent.hasContributors or agent.contextRequestFactory != nil or agent.behavior != nil or agent.presentation != nil or agent.hasCognition:
    var request: DecisionContextRequest
    if agent.contextRequestFactory != nil: request = agent.contextRequestFactory(agent)
    if agent.behavior != nil: agent.behavior.context(agent, request)
    agent.collectContributions(request)
    agent.applyCognition(request,fallbackTask=cognitiveTask,meta=meta)
    if finalization.mode != cfmNone and request.cognition.active:
      request.cognition.finalization = finalization.reason
      request.cognition.computeAdmission = "finalization"
      request.cognition.review = false
    if postureState != nil and agent.hasCognition:
      request.cognition.posture = choosePosture(postureState,agent.cognitivePolicySnapshot.get(),
        request.cognition,postureActions.len>0,finalization)
    if computeAttempts >= 0 and agent.hasCognition and fullToolsSchema != nil:
      let admission = computationAdmission(agent.cognitivePolicySnapshot.get(),
        request.cognition,cognitiveTask,computeAttempts)
      var admitted = newJArray()
      for spec in fullToolsSchema:
        if spec{"function","name"}.getStr == CognitiveComputeToolName and
            agent.tools.hasTool(CognitiveComputeToolName) and
            agent.tools.getTool(CognitiveComputeToolName).owner == CognitiveComputeOwner:
          request.cognition.computeAdmission = admission.reason
          if admission.methods == {}: continue
          var names: seq[string]
          for kind in admission.methods: names.add($kind)
          spec["function"]["parameters"]["properties"]["method"]["enum"] = %names
          # Never override an explicit host presentation's description.
          if agent.presentation == nil:
            spec["function"]["description"] = %cognitiveComputeDescription(admission.methods)
        admitted.add(spec)
      fullToolsSchema = if admitted.len == 0: nil else: admitted
      selectedToolsSchema = fullToolsSchema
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
      contextCfg.reservedOutputTokens =
        if contextCfg.fullOutputReservation: max(contextCfg.reservedOutputTokens, request.reservedOutputTokens)
        else: request.reservedOutputTokens
    if vectorQuery.isSome or agent.hasContributors or request.systemRoleInstruction.len > 0 or agent.contextRequestFactory != nil or (agent.behavior != nil and not agent.behavior.compactContext) or agent.hasCognition:
      contextRequest = some(request)

  let (fixedOverhead, _) = estimateFixedContextOverhead(
    agent.session, agent.provider, selectedToolsSchema, "", skillPrompt, phaseInstruction
  )

  # Budget-driven pre-inference compaction check (80% trigger -> 60% target)
  let compId = agent.receiptActionId("compact")
  var compOutcome: CompactionOutcome
  let compPosts = if preserveEffortResponse: remainingEffortPosts(agent) else: -1
  let compSends = if preserveEffortResponse: finalizationRemaining(agent.session.providerSends) else: -1
  if not skipCompaction and (not preserveEffortResponse or
      ((compPosts < 0 or compPosts > 2) and (compSends < 0 or compSends > 2))):
    try:
      compOutcome = await maybeCompactSession(
        session = agent.session,
        provider = agent.provider,
        maxContextTokens = maxCtx,
        fixedOverheadTokens = fixedOverhead,
        cfg = contextCfg,
        force = false,
        requestOptions = agent.observedOptions(
          boundedEffortOptions(agent.sessionRequestOptions(), compPosts, 2),
          runId, compId, "compaction", agent.provider),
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
        attributes = agent.withPriceIdentity(agent.provider, Message(usage: compOutcome.usage,
            servedProvider: compOutcome.servedProvider), %*{
          "summaryId": s.summaryId,
          "version": s.version,
          "coveredTurnIds": s.coveredTurnIds
        })
      )
    elif compOutcome.fallbackUsed:
      discard agent.journal.emitEvent(
        kind = jekCompactionFallback, actionId = compId,
        runId = runId,
        usage = compOutcome.usage,
        attributes = agent.withPriceIdentity(agent.provider, Message(usage: compOutcome.usage,
            servedProvider: compOutcome.servedProvider), nil),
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
      built.manifest.cognition = cognitionToJson(contextRequest.get.cognition)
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
    if contextRequest.isSome:
      let decision = contextRequest.get().cognition.posture
      if decision.active and (decision.initial or decision.changed or decision.reason == "transition_ceiling"):
        let attrs = postureDecisionJson(decision)
        attrs["step"] = %step
        attrs["baseRoleId"] = %built.manifest.roleId
        attrs["baseRoleRevision"] = %built.manifest.roleRevision
        attrs["observedActions"] = %postureActions
        attrs["method"] = %($contextRequest.get().cognition.primary)
        attrs["contextReady"] = %(built.manifest.budgetFailureCode.len == 0)
        discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,
          manifestId=built.manifest.manifestId,attributes=attrs)
    discard agent.journal.emitEvent(
      kind = jekContextBuilt,
      runId = runId,
      manifestId = built.manifest.manifestId,
      message = "Context built (" & $built.manifest.estimatedPromptTokens & "/" & $built.manifest.usableInputBudget & " tokens, " & $built.manifest.selectedTurnIds.len & " turns)",
      attributes = %*{
        "step": step,
        "roleId": built.manifest.roleId,
        "roleRevision": built.manifest.roleRevision,
        "cognition": (if built.manifest.cognition == nil: newJNull() else: built.manifest.cognition),
        "catalogueLayout": (if built.manifest.catalogueLayout == nil: newJNull() else: built.manifest.catalogueLayout),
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
    if agent.turnSampling != nil:
      agent.turnSampling(result)
      result = agent.sessionRequestOptions(result)
  if clearSchema:
    result.responseSchema = nil
  elif responseSchema != nil:
    result.responseSchema = copy(responseSchema)
    if schemaName.len > 0:
      result.schemaName = schemaName
  elif agent != nil and agent.config.responseSchema != nil:
    result.responseSchema = copy(agent.config.responseSchema)
    result.schemaName = "structured_output"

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
  if run.budgetReport: attrs["budgetReport"] = %true
  if run.finalObject.status != fosNotRequested:
    attrs["finalObjectStatus"] = %($run.finalObject.status)
    attrs["finalObjectLevel"] = %run.finalObject.level
    attrs["finalObjectContract"] = %run.finalObject.contract
    attrs["finalObjectReceiptCount"] = %run.finalObject.receipts.len
    attrs["finalObjectReceipts"] = %run.finalObject.receipts
    # Only the canonical journal and explicitly full exports contain payloads.
    attrs["finalObjectBefore"] = %run.text
    attrs["finalObjectAfter"] = (if run.finalObject.status == fosRefused: newJNull() else: %run.finalObject.text)
    if run.finalObject.code.len > 0:
      attrs["diagnosticCode"] = %run.finalObject.code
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

proc applyFinalPresentation(run: var RunResult, schema: JsonNode,
                            forceJson: bool, settings: NormalizationSettings) =
  if run.status != rsCompleted: return
  let expected = if schema != nil: schema
                 elif forceJson: %*{"type":"object"}
                 else: nil
  if expected != nil:
    run.finalObject = finalPresentation(run.text, expected, settings)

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
  if agent.config.normalize and agent.config.normalizationLevel == nlEnvelope and
      agent.normalizeArguments == nil and agent.session.getFact("_nimagent.normalization") notin ["","off"]:
    return some(suspendedRun("normalization_reattach_required", "Reattach the host normalization registry", runId))
  if agent.presentation != nil and not presentationAllowed(org):
    return some(blockedRun(runId=runId,code="incompatible_module_mode",
      message="Presentation is not available for this work organization"))
  if agent.config.normalize and agent.config.normalizationLevel == nlEnvelope and
      agent.normalizeArguments != nil and not normalizationAllowed(org):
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

