proc finalSchemaRefusal(schema: JsonNode): Option[RunResult] =
  if schema != nil:
    try:
      requireStructuralSchema(schema)
    except ValueError as err:
      var refused = blockedRun("run_0", "unsupported_final_schema", err.msg)
      refused.finalObject.status = fosRefused
      refused.finalObject.code = refused.code
      return some(refused)
  none(RunResult)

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
  emitTerminalEvent: bool = true,
  normalization: Option[NormalizationSettings] = none(NormalizationSettings)
): Future[RunResult] {.async.} =
  ## Typed single-pass LLM inference without tool looping.
  let normalizationPolicy = if normalization.isSome: normalization.get else: agent.config.normalizationSettings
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
  if pendingEffectsNeedReconciliation(agent, lockOwner):
    return blockedRun(runId = "run_0", code = "effect_requires_reconciliation",
      message = "Pending effect probed; explicit progress reconciliation required before resuming.")
  try:
    await agent.ensureSessionStarted(lockOwner)
  except SessionHookError as err:
    return blockedRun(runId = "run_0", code = RunCodeSessionHookFailed, message = err.msg)
  let reqOpts = if hasRequestOptions: agent.sessionRequestOptions(requestOptions)
                else: makeAgentRequestOptions(agent)
  let refusal = finalSchemaRefusal(reqOpts.responseSchema)
  if refusal.isSome: return refusal.get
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
  let forceJson = forceJsonOverride or agent.forceJson or reqOpts.responseSchema != nil

  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekRunStarted,
      runId = runId,
      message = prompt,
      attributes = %*{
        "mode": "emDirect",
        "model": agent.config.model,
        "provider": agent.provider.providerKind(),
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
    let est = effectiveTokenEstimator(agent.provider)
    discard agent.journal.emitEvent(
      kind = jekInferenceCompleted,
      runId = runId,
      actionId = infActId,
      durationMs = infDur,
      usage = response.usage,
      manifestId = built.manifest.manifestId,
      message = response.content,
      attributes = agent.withPriceIdentity(agent.provider, response, mergeEstimatorUsageGap(
        newJObject(),
        est.id,
        built.manifest.estimatedPromptTokens,
        response.usage
      ))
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
  if emitTerminalEvent: ok.applyFinalPresentation(reqOpts.responseSchema, forceJson, normalizationPolicy)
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
  emitTerminalEvent: bool = true,
  normalization: Option[NormalizationSettings] = none(NormalizationSettings)
): Future[RunResult] {.async.} =
  let normalizationPolicy = if normalization.isSome: normalization.get else: agent.config.normalizationSettings
  let customNormalizer = if normalizationPolicy.level == nlEnvelope and normalizationPolicy.enabled:
                           agent.normalizeArguments else: nil
  let normalizationRules = configuredCallNormalization(normalizationPolicy)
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
  if pendingEffectsNeedReconciliation(agent, lockOwner):
    return blockedRun(runId = "run_0", code = "effect_requires_reconciliation",
      message = "Pending effect probed; explicit progress reconciliation required before resuming.")
  try:
    await agent.ensureSessionStarted(lockOwner)
  except SessionHookError as err:
    return blockedRun(runId = "run_0", code = RunCodeSessionHookFailed, message = err.msg)
  let reqOpts = if hasRequestOptions: agent.sessionRequestOptions(requestOptions)
                else: makeAgentRequestOptions(agent)
  let refusal = finalSchemaRefusal(reqOpts.responseSchema)
  if refusal.isSome: return refusal.get
  let forceJson = forceJsonOverride or agent.forceJson or reqOpts.responseSchema != nil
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
        "provider": agent.provider.providerKind(),
        "transmission": (if streaming: "progressive" else: "complete"),
        "form": (if forceJson: "structured" else: "text"),
        "legacyAlias": (if streaming: "emStream" else: "")
      }
    )

  # Explicit adaptation retains ownership of its existing completion contract.
  let effort = if agent.behavior == nil: agent.config.effectiveEffortComponents() else: {}
  let effortEnabled = effort != {}
  let effortReserve = ecReserveReport in effort
  let effortReadTracking = ecReadHints in effort or ecStagnationReport in effort
  let effortPreserve = effortReserve or ecStagnationReport in effort
  let (vectorQuery, skillPrompt, skillNames) = await gatherAuxiliaryContexts(agent, prompt, runId,
    preserveEffortResponse=effortPreserve)
  discard agent.session.appendMessage(userMsg(prompt, images))

  var isDone = false
  var steps = 0
  var finalResponse = ""
  var lastManifestId = ""
  var providerSends = priorProviderSends
  var blockedByHook = false
  let repeatLimit = agent.config.maxRepeatedReadTurns
  var previousReadSignature = ""
  var repeatedReadTurns = 0
  var effortReads: EffortReadState
  var effortBatchRefused = false
  var effortBatchReplanned = false
  var effortBatchReplanPending = false
  var effortHadTools = false
  let metaEnabled = agent.hasMetacognition
  var metaState: MetaState
  var meta: MetaDecision
  var computeAttempts = 0
  let cognitivePolicy = agent.cognitivePolicySnapshot()
  # Explicit adaptation owns its completion contract; do not override it.
  let finalizeEnabled = cognitivePolicy.isSome and cognitivePolicy.get().finalization and agent.behavior == nil
  var finalizationActions: seq[string]
  # A validation refusal is not a request for more workspace work. The
  # separately authorized retry spends an ordinary inference slot, with no
  # tools or automatic transport retry. It never replaces explicit adaptation.
  let retryLimit = if normalizationPolicy.enabled and forceJson and not streaming and
      agent.behavior == nil: agent.config.structuredResponseRetries else: 0
  var structuredRetries = 0
  let truncationRetryLimit = if agent.executionMode == emReAct and not streaming and not forceJson and
      agent.behavior == nil: agent.config.truncatedResponseRetries else: 0
  var truncationRetries = 0
  var truncationRetryPending = false
  var retryPending = false
  var retryCode = ""
  # Like finalization, explicit adaptation owns its strategy contract.
  let postureState = if cognitivePolicy.isSome and cognitivePolicy.get().polymorphism and agent.behavior == nil:
      newCognitivePostureState() else: nil
  var postureActions: seq[string]

  while not isDone and (agent.config.maxSteps <= 0 or steps < agent.config.maxSteps):
    steps += 1

    var finalization: CognitiveFinalizationDecision
    var reserveLastResponse = false
    var remainingInferences = -1
    var remainingPosts = -1
    var remainingTools = -1
    let lastStep = agent.config.maxSteps > 0 and steps >= agent.config.maxSteps
    if finalizeEnabled or effortEnabled:
      remainingInferences = finalizationRemaining(agent.session.providerSends)
      remainingPosts = remainingEffortPosts(agent)
      reserveLastResponse = remainingInferences == 1 or remainingPosts == 1
      if effortEnabled:
        agent.runCancellation.raiseIfCancelled()
        remainingTools = finalizationRemaining(agent.toolCallBudget)
        if agent.journal.indeterminateActions.len > 0:
          var stopped = suspendedRun("tool_outcome_unknown",
            "Reconcile the uncertain action before resuming.",runId,finalResponse,lastManifestId,runUsage)
          return finalizeRunResult(agent,stopped,runStartMs,steps-1,emitTerminal=emitTerminalEvent)
        if remainingInferences == 0 or remainingPosts == 0:
          var stopped = suspendedRun(RunCodeProviderSendExhausted,
            "No remaining inference or POST allowance; no final report can be sent.",
            runId,finalResponse,lastManifestId,runUsage)
          return finalizeRunResult(agent,stopped,runStartMs,steps-1,emitTerminal=emitTerminalEvent)
        if effortPreserve:
          reserveLastResponse = reserveLastResponse or lastStep or
            remainingInferences == 2 or remainingPosts == 2
        elif not finalizeEnabled:
          reserveLastResponse = false
      if finalizeEnabled and agent.journal.indeterminateActions.len == 0:
        finalization = decideCognitiveFinalization(cognitivePolicy.get(),
          CognitiveFinalizationInput(task:prompt,runId:runId,actionIds:finalizationActions),
          lastStep,remainingInferences,remainingPosts)
    var toolsSchema = if finalization.mode != cfmNone: nil else: getEffectiveToolsSchema(agent)
    if effortEnabled and finalization.mode == cfmNone:
      finalization = effortFinalization(effortReserve and lastStep,
        (if effortReserve: remainingInferences else: -1),
        (if effortReserve: remainingPosts else: -1),
        (if effortReserve: remainingTools else: -1),
        ecStagnationReport in effort and effortReads.withoutProgress >= 2,
        effortReserve and effortBatchRefused,
        effortHadTools or (toolsSchema != nil and toolsSchema.len > 0))
    if retryPending:
      # Hooks or another authorized consumer may have changed shared state
      # between turns. Never reserve a retry against a depleted allowance.
      agent.runCancellation.raiseIfCancelled()
      if agent.journal.indeterminateActions.len > 0:
        var stopped = suspendedRun("tool_outcome_unknown",
          "Reconcile the uncertain action before resuming.",runId,finalResponse,lastManifestId,runUsage)
        return finalizeRunResult(agent,stopped,runStartMs,steps-1,emitTerminal=emitTerminalEvent)
      if finalizationRemaining(agent.session.providerSends) == 0 or remainingEffortPosts(agent) == 0:
        var stopped = suspendedRun(RunCodeProviderSendExhausted,
          "No remaining inference or POST allowance for structured response retry.",
          runId,finalResponse,lastManifestId,runUsage)
        return finalizeRunResult(agent,stopped,runStartMs,steps-1,emitTerminal=emitTerminalEvent)
      finalization = CognitiveFinalizationDecision(mode:cfmAnswer,reason:"structured_validation_retry")
    let finalTurn = finalization.mode != cfmNone
    if finalTurn: toolsSchema = nil
    var phase = if finalizeEnabled or effortEnabled:
        cognitiveFinalizationInstruction(finalization,finalizationActions.len>0)
      else: ""
    if retryPending:
      phase = "Structured response retry. The SDK rejected the previous final response (" &
        retryCode & "). Emit exactly one complete value matching the original response schema. " &
        "Use only established evidence, do not invent facts or claim unverified success. " &
        "Do not repeat work, call tools, or add explanatory text outside the requested value."
    if effortEnabled and finalTurn and finalization.mode == cfmReport:
      case finalization.reason
      of "tool_batch_limit":
        phase.add("\nThe requested tool batch exceeded the remaining allowance and was not executed.")
      of "tool_limit":
        phase.add("\nThe shared tool-call allowance is exhausted.")
      of "read_stagnation":
        phase.add("\nRepeated read-only results made no new observable progress.")
      else: discard
    if effortEnabled and not finalTurn:
      let hint = if ecReadHints in effort: effortReadHint(effortReads) else: ""
      if hint.len > 0:
        if phase.len > 0: phase.add("\n")
        phase.add(hint)
      if ecBudgetHints in effort and toolsSchema != nil and toolsSchema.len > 0:
        if remainingTools >= 0:
          if phase.len > 0: phase.add("\n")
          phase.add("At most " & $remainingTools & " shared tool calls remain. Request only necessary actions that fit; nested actions also consume this allowance.")
        if agent.config.maxSteps > 0:
          if phase.len > 0: phase.add("\n")
          phase.add("At most " & $(agent.config.maxSteps - steps + 1) & " ReAct turns remain, including this turn. Leave room to answer.")
        if remainingInferences >= 0 or remainingPosts >= 0:
          if phase.len > 0: phase.add("\n")
          phase.add("Remaining shared inference / POST slots (unlimited = -1): " &
            $remainingInferences & " / " & $remainingPosts & ".")
    let (built, auxiliaryUsage, preparedToolsSchema) = await prepareBudgetedInferenceContext(
      agent, runId, step = steps, toolsSchema = toolsSchema,
      vectorQuery, skillPrompt, skillNames, phaseInstruction=phase,cognitiveTask=prompt, meta=meta,
      computeAttempts=computeAttempts,skipCompaction=finalTurn or reserveLastResponse,
      finalization=finalization,postureState=postureState,postureActions=postureActions,
      preserveEffortResponse=effortPreserve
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

    if finalTurn or finalization.checkFailed:
      discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,manifestId=lastManifestId,
        attributes= %*{"policy":"nimagent/finalization/1","mode": $finalization.mode,
          "reason":finalization.reason,"checkFailed":finalization.checkFailed,
          "observedActions":finalizationActions,"step":steps,"toolsWithheld":finalTurn})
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
    var turnOpts = if effortPreserve:
        boundedEffortOptions(reqOpts,remainingEffortPosts(agent),
          (if finalTurn or toolsSchema == nil or toolsSchema.len == 0: 0 else: 1))
      else: reqOpts
    if retryPending or truncationRetryPending: turnOpts.maxRetries = 0
    try:
      agent.reserveInference(runId, infActId)
      if streaming:
        response = await agent.provider.generateStream(
          built.messages,
          onChunk = onChunk,
          toolsSchema = toolsSchema,
          forceJson = forceJson,
          requestOptions = agent.observedOptions(turnOpts, runId, infActId, "inference", agent.provider)
        )
      else:
        response = await agent.provider.generate(
          built.messages,
          toolsSchema = toolsSchema,
          forceJson = forceJson,
          requestOptions = agent.observedOptions(turnOpts, runId, infActId, "inference", agent.provider)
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
    var traceSummary = if customNormalizer == nil: response.content else: ""
    for tc in response.toolCalls:
      if customNormalizer != nil: break
      traceSummary &= "\nTool: " & tc.name & " Args: " & tc.arguments

    if agent.journal != nil:
      let est = effectiveTokenEstimator(agent.provider)
      discard agent.journal.emitEvent(
        kind = jekInferenceCompleted,
        runId = runId,
        actionId = infActId,
        durationMs = infDur,
        usage = response.usage,
        manifestId = built.manifest.manifestId,
        message = traceSummary,
        attributes = agent.withPriceIdentity(agent.provider, response, mergeEstimatorUsageGap(
          %*{"finishReason": response.finishReason},
          est.id,
          built.manifest.estimatedPromptTokens,
          response.usage
        ))
      )

    if agent.hooks.afterInference != nil:
      await agent.hooks.afterInference(agent, response)
    agent.runCancellation.raiseIfCancelled()

    # Truncation must be handled before any tool effect. Opt-in recovery
    # consumes a fresh ordinary turn; no prefix or partial call is executed.
    truncationRetryPending = false
    if isTruncatedFinishReason(response.finishReason):
      if truncationRetries < truncationRetryLimit and not finalTurn and not retryPending and
          not effortBatchReplanPending and response.role == Role.Assistant and
          (agent.config.maxSteps <= 0 or steps < agent.config.maxSteps) and
          finalizationRemaining(agent.session.providerSends) != 0 and
          remainingEffortPosts(agent) != 0 and agent.journal.indeterminateActions.len == 0:
        inc truncationRetries
        truncationRetryPending = true
        # The inference event retains the received response for private diagnostics.
        # Do not place the potentially very long, incomplete answer or tool protocol
        # pair in the next prompt. Established prior messages and effects remain.
        discard agent.session.appendMessage(assistantMsg("[SDK: previous output was truncated; no calls from it were executed.]"),
          runId=runId,actionId=infActId)
        discard agent.session.appendMessage(userMsg(
          "[SDK truncation feedback; not a new user request] Continue the original task from the established evidence. " &
          "The previous incomplete response and all its tool calls were withheld. " &
          "Use a short decision: make one necessary complete tool call or give a concise final answer if the task is done. " &
          "Do not repeat already executed work or claim that withheld calls ran."), runId=runId,actionId=infActId)
        if agent.journal != nil:
          discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,manifestId=lastManifestId,
            actionId=infActId,attributes= %*{"policy":"nimagent/truncation_retry/1",
              "event":"output_truncation_retry","attempt":truncationRetries,"step":steps,
              "withheldCalls":response.toolCalls.len})
        discard saveEndCheckpoint(agent,runId,steps)
        if agent.hooks.onCycleEnd != nil:
          await agent.hooks.onCycleEnd(agent,steps,"")
        agent.runCancellation.raiseIfCancelled()
        continue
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
    # A model that abandons a refused batch by answering instead of making
    # a new action has produced only a report, not a recovered tool turn.
    # Preserve the suspension contract even though it was offered tools.
    let batchReplanAbandoned = effortBatchReplanPending and
      not finalTurn and response.toolCalls.len == 0
    if not batchReplanAbandoned and retryLimit > structuredRetries and response.toolCalls.len == 0 and
        finalization.mode != cfmReport and
        (agent.config.maxSteps <= 0 or steps < agent.config.maxSteps) and
        finalizationRemaining(agent.session.providerSends) != 0 and
        remainingEffortPosts(agent) != 0 and agent.journal.indeterminateActions.len == 0:
      var candidate = completedRun(response.content,runId,lastManifestId,runUsage)
      candidate.applyFinalPresentation(reqOpts.responseSchema,forceJson,normalizationPolicy)
      if candidate.finalObject.status == fosRefused and candidate.finalObject.code in
          ["invalid_json","invalid_arguments","invalid_envelope","duplicate_argument"]:
        finalResponse = response.content
        discard agent.session.appendMessage(response,runId=runId,actionId=infActId)
        retryCode = candidate.finalObject.code
        inc structuredRetries
        retryPending = true
        # The provenance is explicit: this continuation is generated by the
        # SDK, not a second user mission. Also avoids assistant prefilling on
        # providers which interpret a trailing assistant message that way.
        discard agent.session.appendMessage(userMsg(
          "[SDK validation feedback; not a new user request] Reissue the previous final answer " &
          "as a single schema-valid JSON value. Validation code: " & retryCode &
          ". Preserve established facts and uncertainty; no new work."),
          runId=runId,actionId=infActId)
        discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,manifestId=lastManifestId,
          actionId=infActId,attributes= %*{"policy":"nimagent/structured_retry/1",
            "diagnosticCode":retryCode,"attemptId": $structuredRetries,"step":steps,
            "finalObjectStatus": $candidate.finalObject.status,
            "finalObjectLevel":candidate.finalObject.level,
            "finalObjectContract":candidate.finalObject.contract,
            "finalObjectReceiptCount":candidate.finalObject.receipts.len,
            "finalObjectReceipts":candidate.finalObject.receipts,
            "finalObjectBefore":response.content,"finalObjectAfter":newJNull()})
        discard saveEndCheckpoint(agent,runId,steps)
        if agent.hooks.onCycleEnd != nil:
          await agent.hooks.onCycleEnd(agent,steps,finalResponse)
        agent.runCancellation.raiseIfCancelled()
        continue
    if finalTurn or batchReplanAbandoned:
      # Like Direct, never retain an unanswered tool-call protocol pair.
      # The inference event retains the received decision for diagnostics.
      discard agent.session.appendMessage(
        if response.toolCalls.len > 0: truncatedContent(response,Role.Assistant) else: response)
      finalResponse = response.content
      discard saveEndCheckpoint(agent,runId,steps)
      if agent.hooks.onCycleEnd != nil:
        await agent.hooks.onCycleEnd(agent,steps,finalResponse)
      agent.runCancellation.raiseIfCancelled()
      if response.toolCalls.len > 0:
        discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,manifestId=lastManifestId,
          attributes= %*{"policy":"nimagent/finalization/1","reason":"unexpected_tool_call",
            "step":steps,"withheldCalls":response.toolCalls.len})
        var stopped = suspendedRun(RunCodeFinalizationToolCall,
          "A tool call was withheld during the answer-only phase.",runId,
          finalResponse,lastManifestId,runUsage)
        return finalizeRunResult(agent,stopped,runStartMs,steps,emitTerminal=emitTerminalEvent)
      if finalization.mode == cfmReport or batchReplanAbandoned:
        let reason = if batchReplanAbandoned: "tool_batch_limit" else: finalization.reason
        if batchReplanAbandoned and agent.journal != nil:
          discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,manifestId=lastManifestId,
            attributes= %*{"policy":"nimagent/effort/1","reason":"tool_batch_limit",
              "suspend":true,"step":steps})
        let code = case reason
          of "step_limit": RunCodeMaxSteps
          of "tool_limit","tool_batch_limit": "tool_call_budget_exhausted"
          of "read_stagnation": RunCodeReadStagnation
          else: RunCodeProviderSendExhausted
        var stopped = suspendedRun(code,
          "Final budgeted report; the mandate remains suspended. " & finalResponse,
          runId,finalResponse,lastManifestId,runUsage)
        stopped.budgetReport = true
        return finalizeRunResult(agent,stopped,runStartMs,steps,emitTerminal=emitTerminalEvent)
      # A trusted host readiness check authorized answering, not verified success.
      var answered = completedRun(finalResponse,runId,lastManifestId,runUsage)
      if emitTerminalEvent: answered.applyFinalPresentation(reqOpts.responseSchema, forceJson, normalizationPolicy)
      return finalizeRunResult(agent,answered,runStartMs,steps,emitTerminal=emitTerminalEvent)
    effortBatchReplanPending = false
    if effortEnabled and response.toolCalls.len > 0:
      effortHadTools = true
      let available = finalizationRemaining(agent.toolCallBudget)
      if effortReserve and available >= 0 and response.toolCalls.len > available:
        # Refuse the whole oversized direct batch before any intent or effect;
        # never manufacture replies or arbitrarily execute a subset.
        # A recoverable sizing mistake is not a denied authority or an unknown
        # effect. One fresh decision may resize the batch, but only if both
        # an action turn and a report turn fit the existing envelope.
        # Neither the rejected batch nor a subset of it is dispatched.
        let sendsLeft = finalizationRemaining(agent.session.providerSends)
        let postsLeft = remainingEffortPosts(agent)
        let canReplan = not effortBatchReplanned and available > 0 and
          (agent.config.maxSteps <= 0 or agent.config.maxSteps - steps >= 2) and
          (sendsLeft < 0 or sendsLeft >= 2) and (postsLeft < 0 or postsLeft >= 2) and
          agent.journal.indeterminateActions.len == 0
        effortBatchRefused = not canReplan
        discard agent.session.appendMessage(truncatedContent(response,Role.Assistant))
        if canReplan:
          effortBatchReplanned = true
          effortBatchReplanPending = true
          discard agent.session.appendMessage(userMsg(
            "[SDK budget feedback; not a new user request] No calls in the previous batch were executed. " &
            "At most " & $available & " tool calls remain. Request a smaller, necessary batch " &
            "within the existing authority and leave room for the final answer. " &
            "Do not repeat the rejected batch. If you cannot proceed, report the partial evidence and missing work."), runId=runId,actionId=infActId)
        discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,manifestId=lastManifestId,
          attributes= %*{"policy":"nimagent/effort/1","reason":"tool_batch_limit",
            "requestedCalls":response.toolCalls.len,"remainingTools":available,"step":steps,
            "revise":canReplan,"reportNext":not canReplan})
        discard saveEndCheckpoint(agent,runId,steps)
        if agent.hooks.onCycleEnd != nil:
          await agent.hooks.onCycleEnd(agent,steps,response.content)
        agent.runCancellation.raiseIfCancelled()
        continue
    var originals: seq[OriginalToolArguments]
    var adjustments: seq[CallAdjustment]
    template preparedAt(i: int): CallAdjustment =
      (if adjustments.len == 0: CallAdjustment() else: adjustments[i])
    let ordinaryGate = customNormalizer != nil or agent.presentation != nil
    if response.toolCalls.len > 0:
      adjustments.setLen(response.toolCalls.len)
      for i, call in response.toolCalls:
        let compute = call.name == CognitiveComputeToolName and agent.hasCognition and
          agent.tools.hasTool(call.name) and agent.tools.getTool(call.name).owner == CognitiveComputeOwner
        if compute:
          inc computeAttempts
          if computeAttempts > cognitiveComputeCeiling(agent.cognitivePolicySnapshot.get()):
            adjustments[i].refusal = "cognitive_not_admitted"
            continue
        # Default normalization is not an additional authority gate: unknown tools
        # still reach the established dispatcher; explicit presentation/custom gates do.
        adjustments[i].refusal = if compute and not ordinaryGate:
          "cognitive_not_admitted" elif ordinaryGate: "tool_not_presented" else: ""
        if toolsSchema == nil: continue
        for spec in toolsSchema:
          if spec{"function","name"}.getStr == call.name:
            if compute and call.arguments.len <= MaxCognitiveCallBytes:
              try:
                let args = parseJson(call.arguments)
                let methodName = args{"method"}
                let choices = spec{"function","parameters","properties","method","enum"}
                if methodName != nil and methodName.kind == JString and choices != nil:
                  var admitted = false
                  for choice in choices:
                    if choice == methodName: admitted = true
                  if not admitted:
                    adjustments[i].refusal = "cognitive_not_admitted"
                    break
              except CatchableError: discard # Existing dispatcher diagnoses malformed JSON.
            let guarded = agent.tools.hasTool(call.name) and agent.tools.getTool(call.name).guardedPatchAction != nil
            let integerFields = if normalizationPolicy.enabled and normalizationPolicy.level == nlEnvelope and
                agent.tools.hasTool(call.name) and agent.tools.getTool(call.name).effectClass == teReadOnly:
                agent.tools.getTool(call.name).integerStringFields
              else: @[]
            var prepared = if customNormalizer != nil:
                             customNormalizer(call,spec{"function","parameters"},guarded)
                           else:
                             normalizationRules.normalizeCall(call,spec{"function","parameters"},guarded,integerFields)
            # No extra policy event for unchanged default arguments. Actual
            # transformations/refusals and explicit registries remain auditable.
            if customNormalizer == nil and prepared.refusal.len == 0 and prepared.arguments == call.arguments:
              prepared.receipts.setLen(0)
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

      let toolEventStart = if agent.journal!=nil: agent.journal.events.len else: 0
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
            if repeatLimit > 0 or metaEnabled or finalizeEnabled or effortEnabled or postureState != nil: observations.add(item.observation)
            discard agent.session.appendMessage(item.rawMsg, item.projectedContent, item.artifactId,
              runId=runId, actionId=item.observation.actionId)
          except CatchableError as err:
            if firstError == nil: firstError = err
        if firstError != nil: raise firstError
      else:
        for i, tc in response.toolCalls:
          let item = await executeSingleToolCallInternal(agent, tc, prompt, runId, parentActionId = infActId, adjustment=preparedAt(i))
          if agent.behavior != nil or repeatLimit > 0 or metaEnabled or finalizeEnabled or effortEnabled or postureState != nil: observations.add(item.observation)
          discard agent.session.appendMessage(item.rawMsg, item.projectedContent, item.artifactId,
            runId=runId, actionId=item.observation.actionId)
      # Auxiliary inferences inside a governed tool composition share session
      # reservations. Count their actual reported usage in the enclosing result
      # exactly once, without re-adding it to agent.totalUsage.
      if agent.journal!=nil:
        for i in toolEventStart..<agent.journal.events.len:
          let ev=agent.journal.events[i]
          if ev.runId==runId and ev.kind==jekInferenceCompleted and
              ev.attributes!=nil and ev.attributes{"auxiliaryToolInference"}.getBool():
            runUsage += ev.usage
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

    if repeatLimit > 0:
      let signature = readObservationSignature(agent, observations)
      if signature.len == 0:
        repeatedReadTurns = 0
      elif signature == previousReadSignature:
        inc repeatedReadTurns
      else:
        repeatedReadTurns = 1
      previousReadSignature = signature
      if repeatedReadTurns >= repeatLimit:
        # All calls in the last turn have settled and their messages have
        # been persisted. Do not retry, invent an answer or skip reconciliation.
        if agent.journal != nil:
          discard agent.journal.emitEvent(jekPolicyDecision, runId=runId,
            attributes= %*{"policy":"read_observation_stagnation_v1",
              "reason":RunCodeReadStagnation,"consecutiveTurns":repeatedReadTurns})
        var stopped = suspendedRun(RunCodeReadStagnation,
          "Repeated read-only observations without new results; review the strategy before resuming.",
          runId, finalResponse, lastManifestId, runUsage)
        return finalizeRunResult(agent, stopped, runStartMs, steps, emitTerminal = emitTerminalEvent)

    if metaEnabled:
      meta = observeMetacognition(metaState,metaObservation(agent,observations))
      if meta.revise or meta.suspend:
        let attrs = metaDecisionJson(meta)
        attrs["step"] = %steps
        attrs["observedActions"] = newJArray()
        for item in observations: attrs["observedActions"].add(%item.actionId)
        if built.manifest.cognition != nil:
          attrs["previousMethod"] = %built.manifest.cognition{"primary"}.getStr()
        discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,
          manifestId=lastManifestId,attributes=attrs)
      if meta.suspend:
        let reason = case meta.trigger
          of mtAuthorityDenied: "An action was denied; clarify or obtain explicit host authorization before resuming. Do not substitute the refused effect."
          of mtUnresolved: "Reconcile the uncertain action before resuming."
          of mtBudget: "The shared tool-call allowance is exhausted. Resume only with an authorized budget."
          else: "Repeated observations or failures without a changed strategy; review the mandate before resuming."
        var stopped = suspendedRun(meta.code,reason,runId,finalResponse,lastManifestId,runUsage)
        return finalizeRunResult(agent,stopped,runStartMs,steps,emitTerminal=emitTerminalEvent)

    # Reached only after all dispatches, hooks and explicit stop rules settled.
    if effortEnabled and observations.len > 0:
      let signal = metaObservation(agent,observations)
      if signal.trigger == mtUnresolved or
          (ecAuthorityStop in effort and signal.trigger == mtAuthorityDenied):
        let code = if signal.trigger == mtUnresolved: "tool_outcome_unknown" else: "cognitive_authority_denied"
        if agent.journal != nil:
          discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,manifestId=lastManifestId,
            attributes= %*{"policy":"nimagent/effort/1",
              "reason": (if signal.trigger == mtUnresolved: "unresolved" else: "authority_denied"),
              "suspend":true,"step":steps})
        var stopped = suspendedRun(code,
          "An unresolved or refused action requires reconciliation or explicit authorization.",
          runId,finalResponse,lastManifestId,runUsage)
        return finalizeRunResult(agent,stopped,runStartMs,steps,emitTerminal=emitTerminalEvent)
      if effortReadTracking:
        observeEffortReads(effortReads, readObservationKeys(agent,observations,strict=true))
        if effortReads.withoutProgress > 0:
          discard agent.journal.emitEvent(jekPolicyDecision,runId=runId,manifestId=lastManifestId,
            attributes= %*{"policy":"nimagent/effort/1","reason":"read_no_progress",
              "consecutiveTurns":effortReads.withoutProgress,"step":steps,
              "reportNext":ecStagnationReport in effort and effortReads.withoutProgress >= 2})
    if finalizeEnabled or effortEnabled:
      finalizationActions = settledFinalizationActions(agent,observations)
    if postureState != nil:
      postureActions = settledFinalizationActions(agent,observations)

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
  if emitTerminalEvent: ok.applyFinalPresentation(reqOpts.responseSchema, forceJson, normalizationPolicy)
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

