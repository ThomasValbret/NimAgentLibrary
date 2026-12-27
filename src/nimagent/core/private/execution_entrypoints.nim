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
  executionPromptExtra: string = "",
  normalization: Option[NormalizationSettings] = none(NormalizationSettings)
): Future[RunResult] {.async.} =
  ## Two-phase execution with a shared `runId`. Truncated/failed planning skips ReAct.
  ## Planning stays a complete turn on the common inference path; progressive
  ## transmission applies to execution only. Final responseSchema is cleared for planning.
  ## `executionPromptExtra` (e.g. structured JSON instruction) is applied only on the
  ## execution leg — never during planning.
  let normalizationPolicy = if normalization.isSome: normalization.get else: agent.config.normalizationSettings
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
  if pendingEffectsNeedReconciliation(agent, lockOwner):
    return blockedRun(runId = "run_0", code = "effect_requires_reconciliation",
      message = "Pending effect probed; explicit progress reconciliation required before resuming.")
  try:
    await agent.ensureSessionStarted(lockOwner)
  except SessionHookError as err:
    return blockedRun(runId = "run_0", code = RunCodeSessionHookFailed, message = err.msg)
  let execOpts = if hasRequestOptions: agent.sessionRequestOptions(requestOptions)
                 else: makeAgentRequestOptions(agent)
  let refusal = schemaRoute(agent.provider, execOpts, streaming).refusal
  if refusal.isSome: return refusal.get
  # Clear structured final schema for every planning origin (provider defaults + overrides).
  var planOpts = snapshotGenerationOptions(execOpts)
  planOpts.responseSchema = nil
  planOpts.schemaPolicy = spAdapterDefault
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
      let est = effectiveTokenEstimator(agent.provider)
      discard agent.journal.emitEvent(
        kind = jekInferenceCompleted,
        runId = runId,
        actionId = planInfId,
        durationMs = max(0'i64, nowUnixMs() - planStartMs),
        usage = planMsg.usage,
        manifestId = built.manifest.manifestId,
        attributes = mergeEstimatorUsageGap(
          %*{"phase": "planning", "finishReason": planMsg.finishReason},
          est.id,
          built.manifest.estimatedPromptTokens,
          planMsg.usage
        )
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
    emitTerminalEvent = emitTerminalEvent, normalization = some(normalizationPolicy)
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

proc parseStructuredReply*[T](rawReply: string, targetSchema: JsonNode,
                             level = nlEnvelope): T =
  ## Standalone equivalent of the default typed response boundary.
  let settings = NormalizationSettings(enabled: true, level: level, maxBytes: 64 * 1024)
  let presented = finalPresentation(rawReply, targetSchema, settings)
  if presented.status == fosRefused:
    raise newException(ValueError, "Structured output failed validation: " & presented.code)
  return parseStrictValue(presented.text).to(T)

proc runStructuredResult(
  agent: Agent,
  prompt: string,
  targetSchema: JsonNode,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil,
  schemaPolicy: SchemaPolicy = spAdapterDefault,
  validate: proc(text: string) {.closure.} = nil
): Future[string] {.async.} =
  requireStructuralSchema(targetSchema)
  let normalizationPolicy = agent.config.normalizationSettings
  let runStartMs = nowUnixMs()
  let lockOwner = newProviderSendId("structured")
  if not tryAcquireSessionRun(agent.session, lockOwner):
    let busy = blockedRun(runId = "run_0", code = RunCodeSessionBusy,
      message = "Session is busy with another run.")
    emitTerminalRunEvent(agent, busy, runStartMs)
    raise newException(ValueError, busy.message)
  defer: releaseSessionRun(agent.session, lockOwner)
  var reqOpts = makeAgentRequestOptions(
    agent, responseSchema = targetSchema, schemaName = "structured_output")
  if schemaPolicy != spAdapterDefault: reqOpts.schemaPolicy = schemaPolicy
  let mode = agent.executionMode
  let org = workOrganization(mode)
  let dims = resolveRunDimensions(mode, onChunk, forceJson = true)
  let jsonInstruction = if reqOpts.schemaPolicy != spAdapterDefault: "" else:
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
        emitTerminalEvent = false, normalization = some(normalizationPolicy))
    of emPlanAndExecute:
      # Plan on the original user goal; JSON instruction + schema apply only at execution.
      structuredRes = await runPlanAndExecuteResult(
        agent, prompt, images, requestOptions = reqOpts,
        forceJsonOverride = true, hasRequestOptions = true,
        sessionOwner = lockOwner, streaming = dims.streaming, onChunk = onChunk,
        emitTerminalEvent = false,
        executionPromptExtra = jsonInstruction, normalization = some(normalizationPolicy))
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
        emitTerminalEvent = false, normalization = some(normalizationPolicy)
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

  structuredRes.applyFinalPresentation(reqOpts.responseSchema, true, normalizationPolicy)
  if structuredRes.status == rsCompleted and validate != nil:
    try:
      if structuredRes.finalObjectRefused:
        raise newException(ValueError, "Structured output failed validation: " & structuredRes.finalObject.code)
      validate(structuredRes.presentedText)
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
  onChunk: StreamCallback = nil,
  schemaPolicy: SchemaPolicy = spAdapterDefault
): Future[string] {.async.} =
  ## Runs the agent's configured work organization with a structured result form.
  ## An invalid contract raises ValueError before planning or inference.
  ## Progressive transmission is optional via `onChunk`. Emits a terminal journal
  ## event for the outcome (including structural assessment) but returns the
  ## raw received text, even when the structure was refused. Prefer
  ## `runStructured[T]` for validated, deserialized values.
  return await runStructuredResult(agent, prompt, targetSchema, images, onChunk, schemaPolicy)

proc runStructured*[T](
  agent: Agent,
  prompt: string,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil,
  schemaPolicy: SchemaPolicy = spAdapterDefault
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
    discard await runStructuredResult(agent, prompt, targetSchema, images, onChunk, schemaPolicy,
      validate = proc(text: string) =
        # No second permissive fence stripper: the selected normalization level
        # and strict parser have already accepted this exact representation.
        value = parseStrictValue(text).to(T))
    return value
  return stepImpl()

proc runStructured*[T](
  agent: Agent,
  targetType: typedesc[T],
  prompt: string,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil,
  schemaPolicy: SchemaPolicy = spAdapterDefault
): Future[T] =
  ## UFCS-friendly overload (`await agent.runStructured(MyType, prompt)`), mirroring `std/json.to(T)`.
  return runStructured[T](agent, prompt, images, onChunk, schemaPolicy)
