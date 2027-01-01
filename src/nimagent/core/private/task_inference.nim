## Extracted pdkRequestInference arm (behaviour-preserving).
type
  InferenceLoopMut* = ref object
    fallbackTriggered*: bool
    activePolicy*: TaskPolicy

proc handleRequestInference*(
  agent: Agent,
  procedure: Procedure,
  activeState: TaskState,
  decision: PolicyDecision,
  runId: string,
  runStartMs: int64,
  mut: InferenceLoopMut,
  options: TaskExecutionOptions,
  providerResolver: ProviderResolver,
  effectiveFallback: TaskPolicy
): Future[Option[TaskRunResult]] {.async.} =
  let normalizationPolicy = agent.config.normalizationSettings

  # A durable reformulation reservation WITHOUT a recorded response consumes the single
  # reformulation right of this decision: the provider may already have received the request,
  # so it is never sent again. Suspend explicitly BEFORE any context assembly, budget
  # reservation or provider invocation. A merely *planned* reformulation falls through and
  # stays subject to the ordinary budgets and permissions below.
  block unresolvedReformulationGuard:
    let guardView = activeState.toView()
    let guardKey = formatRetryDecisionKey(decision.stepName, activeState.budget.toolCallsUsed)
    let unresolvedReason = formatRetryUnresolvedReason(guardView, activeState.budget.toolCallsUsed)
    if unresolvedReason.len > 0:
      let reservation = guardView.getObservation("decision_format_retry_reservation")
      let reservedActionId =
        if reservation.kind == JObject: reservation{"actionId"}.getStr("") else: ""
      let reservedAttempt =
        if reservation.kind == JObject: reservation{"inferenceAttempt"}.getInt(0) else: 0
      let reservedManifestId =
        if reservation.kind == JObject: reservation{"manifestId"}.getStr("") else: ""
      let suspCode =
        if unresolvedReason == "response_received_not_decoded": FormatRetryResponseUnrecoverableCode
        else: FormatRetryUnresolvedCode

      if options.relaunchUnresolvedFormatRetry:
        # Distinct, explicit operator action: consume the right and proceed as an ORDINARY
        # decision (ordinary budgets, permissions and mandate); no further reformulation.
        activeState.mergeObservations(%*{
          "decision_format_retry_state": FormatRetryStateConsumed,
          "decision_format_retry_active": false,
          "decision_format_retry_decision_key": guardKey,
          "decision_format_retry_unresolved_total":
            guardView.getObservationInt("decision_format_retry_unresolved_total", 0) + 1
        })
        syncTaskStateToSession(agent, activeState)
        if agent.journal != nil:
          discard agent.journal.emitEvent(
            kind = jekPolicyDecision,
            runId = runId,
            actionId = reservedActionId,
            manifestId = reservedManifestId,
            message =
              "Operator relaunch acknowledged for step '" & decision.stepName &
              "' (" & unresolvedReason & "): reformulation right consumed, continuing as an ordinary decision.",
            attributes = %*{
              "event": "decision_format_retry_relaunch_acknowledged",
              "decisionKey": guardKey,
              "stepName": decision.stepName,
              "reason": unresolvedReason,
              "reservedActionId": reservedActionId,
              "reservedInferenceAttempt": reservedAttempt
            }
          )
      else:
        let suspReason =
          case unresolvedReason
          of "response_received_not_decoded":
            "The reformulation response for step '" & decision.stepName & "' (inference attempt " &
            $reservedAttempt & ") was received but its decode outcome was never persisted; the " &
            "response body is not stored and cannot be recovered, so the reformulation is NOT re-sent. " &
            "An explicit relaunch is a distinct action from ordinary resume."
          of "legacy_active_retry":
            "Single decision-format reformulation for step '" & decision.stepName &
            "' was active in a legacy state; whether it was sent cannot be established, so no new call is made. " &
            "An explicit relaunch is a distinct action from ordinary resume."
          else:
            "Single decision-format reformulation for step '" & decision.stepName &
            "' was durably reserved (inference attempt " & $reservedAttempt & ") but no response was recorded; " &
            "whether the request reached the provider cannot be established, so no new call is made. " &
            "An explicit relaunch is a distinct action from ordinary resume."
        var suspData =
          if activeState.observations != nil and activeState.observations.kind == JObject:
            activeState.observations.copy()
          else:
            newJObject()
        suspData["decision_format_retry_reservation"] = reservation
        suspData["formatRetryOutcome"] = %unresolvedReason
        let susp = SuspensionInfo(
          code: suspCode,
          reason: suspReason,
          stepName: decision.stepName,
          data: suspData
        )
        activeState.recordedErrors.add(TaskErrorRecord(
          stepName: decision.stepName,
          kind: ekValidation,
          message: suspReason,
          policyId: decision.policyId,
          timestampMs: nowUnixMs()
        ))
        activeState.status = tosSuspended
        activeState.suspension = some(susp)
        syncTaskStateToSession(agent, activeState)
        if agent.journal != nil:
          discard agent.journal.emitEvent(
            kind = jekPolicyDecision,
            runId = runId,
            actionId = reservedActionId,
            manifestId = reservedManifestId,
            message = suspReason,
            attributes = %*{
              "event": "decision_format_retry_unresolved",
              "decisionKey": guardKey,
              "stepName": decision.stepName,
              "reason": unresolvedReason,
              "reservedActionId": reservedActionId,
              "reservedInferenceAttempt": reservedAttempt,
              "legacyState": unresolvedReason == "legacy_active_retry",
              "providerInvoked": false
            }
          )
          discard agent.journal.emitEvent(
            kind = jekTaskSuspended,
            runId = runId,
            actionId = reservedActionId,
            manifestId = reservedManifestId,
            message = suspReason,
            attributes = %*{
              "code": suspCode,
              "formatRetryOutcome": unresolvedReason,
              "stepName": decision.stepName,
              "decisionKey": guardKey
            }
          )
        return some(TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosSuspended,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          summary: suspReason,
          fallbackTriggered: mut.fallbackTriggered,
          state: activeState
        ))

  # Check inference ceiling against `generate` attempts (never reset across policy switches!)
  if activeState.budget.maxInferences > 0 and activeState.budget.inferenceAttempts >= activeState.budget.maxInferences:
    let msg =
      "Task inference budget exhausted (" & $activeState.budget.inferenceAttempts &
      "/" & $activeState.budget.maxInferences & " generate attempts)."
    activeState.status = tosFailed
    activeState.recordedErrors.add(TaskErrorRecord(
      stepName: decision.stepName,
      kind: ekConfig,
      message: msg,
      policyId: decision.policyId,
      timestampMs: nowUnixMs()
    ))
    syncTaskStateToSession(agent, activeState)
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekRunFailed,
        runId = runId,
        durationMs = max(0'i64, nowUnixMs() - runStartMs),
        message = msg
      )
    return some(TaskRunResult(
      taskId: activeState.taskId,
      runId: runId,
      status: tosFailed,
      businessStatus: activeState.businessStatus,
      businessDetail: activeState.businessDetail,
      errorKind: ekConfig,
      errorMessage: msg,
      fallbackTriggered: mut.fallbackTriggered,
      state: activeState
    ))

  var activeProv = agent.provider
  if activeProv == nil and providerResolver != nil:
    let req =
      if mut.activePolicy of LLMProcedurePolicy: LLMProcedurePolicy(mut.activePolicy).capabilityReq
      elif (mut.activePolicy of HybridFallbackPolicy) and (HybridFallbackPolicy(mut.activePolicy).primary of LLMProcedurePolicy):
        LLMProcedurePolicy(HybridFallbackPolicy(mut.activePolicy).primary).capabilityReq
      else:
        CapabilityRequirement(needsTools: true)
    let resolved = providerResolver.selectProvider(req)
    if resolved.isSome:
      activeProv = resolved.get().provider

  let infActId = if agent.journal != nil: agent.journal.newActionId("inf") else: "inf_1"
  let infStartMs = nowUnixMs()
  let hasDecisionContext = decision.decisionContext.isSome or agent.hasContributors or agent.hasCognition or
    agent.config.contextBudget.fullOutputReservation
  var assembledOutcome: DecisionContextOutcome
  var activeManifestId = ""

  if hasDecisionContext:
    var dcReq = if decision.decisionContext.isSome: decision.decisionContext.get()
                else: DecisionContextRequest(
                  stepName: decision.stepName, decisionDirective: decision.inferencePrompt,
                  relevantToolNames: decision.relevantToolNames,
                  systemRoleInstruction: agent.session.systemPrompt & "\nSelect the next admissible action for procedure " & procedure.id)
    if agent.hasContributors:
      agent.collectContributions(dcReq)
    if agent.hasContributors or agent.hasCognition:
      if agent.config.maxContextTokens > 0 and (dcReq.maxContextTokens <= 0 or
          dcReq.maxContextTokens > agent.config.maxContextTokens):
        dcReq.maxContextTokens = agent.config.maxContextTokens
    agent.applyCognition(dcReq, fallbackTask = decision.inferencePrompt,
      inspectDialogue = false, afterObservation = activeState.budget.toolCallsUsed > 0)
    if agent.config.contextBudget.fullOutputReservation:
      let ceiling = activeProv.boundedContextWindow(agent.config.maxContextTokens,
        agent.config.useDeclaredContextWindow)
      if ceiling > 0:
        dcReq.maxContextTokens =
          if dcReq.maxContextTokens > 0: min(dcReq.maxContextTokens, ceiling)
          else: ceiling
    if dcReq.maxContextTokens <= 0 and activeProv != nil:
      dcReq.maxContextTokens = await activeProv.getMaxContextTokens()
    assembledOutcome = assembleDecisionContext(
      req = dcReq,
      session = agent.session,
      provider = activeProv,
      fullToolsSchema = getEffectiveToolsSchema(agent),
      budgetCfg = agent.config.contextBudget,
      runId = runId,
      step = activeState.budget.stepsUsed + 1,
      policyId = decision.policyId,
      inferenceActionId = infActId,
      modelName = agent.config.model
    )
    activeManifestId = assembledOutcome.manifest.manifestId
    agent.lastContextManifest = some(assembledOutcome.manifest)

    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekContextBuilt,
        runId = runId,
        actionId = infActId,
        manifestId = activeManifestId,
        message =
          "Decision context built for '" & assembledOutcome.manifest.decisionPurpose &
          "' (" & $assembledOutcome.manifest.estimatedPromptTokens & "/" &
          $assembledOutcome.manifest.usableInputBudget & " tokens)",
        attributes = buildManifestJournalAttributes(assembledOutcome.manifest, decision.stepName)
      )

    if not assembledOutcome.ok:
      let susp = SuspensionInfo(
        code: assembledOutcome.failureCode,
        reason: assembledOutcome.failureReason,
        stepName: decision.stepName,
        data: buildManifestJournalAttributes(assembledOutcome.manifest, decision.stepName)
      )
      activeState.recordedErrors.add(TaskErrorRecord(
        stepName: decision.stepName,
        kind: ekConfig,
        message: assembledOutcome.failureReason,
        policyId: decision.policyId,
        timestampMs: nowUnixMs()
      ))
      activeState.status = tosSuspended
      activeState.suspension = some(susp)
      syncTaskStateToSession(agent, activeState)
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekTaskSuspended,
          runId = runId,
          actionId = infActId,
          manifestId = activeManifestId,
          message = susp.reason,
          attributes = %*{
            "code": susp.code,
            "stepName": decision.stepName,
            "decisionPurpose": assembledOutcome.manifest.decisionPurpose
          }
        )
      return some(TaskRunResult(
        taskId: activeState.taskId,
        runId: runId,
        status: tosSuspended,
        businessStatus: activeState.businessStatus,
        businessDetail: activeState.businessDetail,
        summary: susp.reason,
        errorKind: ekConfig,
        errorMessage: assembledOutcome.failureReason,
        fallbackTriggered: mut.fallbackTriggered,
        state: activeState
      ))

  var resp: Message
  var inferenceSucceeded = false
  var generateInvoked = false
  try:
    # When no model/provider is resolved, `generate` is never invoked -> consume 0 attempts!
    if activeProv == nil:
      raiseProviderUnavailable(NoActiveProviderErrorMsg, providerName = "none", statusCode = 503)

    # Reserve attempt in TaskState and persist reservation BEFORE calling `generate`.
    # With a durable backend, any persistence failure (`StorageError`) aborts before sending!
    # A planned decision-format reformulation is reserved in the SAME persisted write as the
    # global inference attempt, so the two can never disagree after a crash.
    let reformView = activeState.toView()
    let reformulationReserved =
      reformView.getObservationStr("decision_format_retry_state", "") == FormatRetryStatePlanned and
      reformView.getObservationBool("decision_format_retry_active", false)
    let reformulationKey =
      if reformulationReserved:
        let stored = reformView.getObservationStr("decision_format_retry_decision_key", "")
        if stored.len > 0: stored
        else: formatRetryDecisionKey(decision.stepName, activeState.budget.toolCallsUsed)
      else:
        ""
    let attemptsBeforeReservation = activeState.budget.inferenceAttempts
    let observationsBeforeReservation =
      if activeState.observations != nil: activeState.observations.copy() else: nil
    inc activeState.budget.inferenceAttempts
    if reformulationReserved:
      activeState.mergeObservations(%*{
        "decision_format_retry_state": FormatRetryStateReserved,
        "decision_format_retry_response_received": false,
        "decision_format_retry_decision_key": reformulationKey,
        "decision_format_retry_reservation": {
          "decisionKey": reformulationKey,
          "inferenceAttempt": activeState.budget.inferenceAttempts,
          "actionId": infActId,
          "manifestId": activeManifestId,
          "decisionId": (if hasDecisionContext: assembledOutcome.manifest.decisionId else: ""),
          "stepName": decision.stepName,
          "toolCallsUsed": activeState.budget.toolCallsUsed,
          "reservedAtMs": nowUnixMs()
        }
      })
    try:
      syncTaskStateToSession(agent, activeState)
    except StorageError:
      # Nothing was persisted: restore the in-memory reservation, no provider call is made.
      activeState.budget.inferenceAttempts = attemptsBeforeReservation
      activeState.observations = observationsBeforeReservation
      raise
    if agent.journal != nil:
      if reformulationReserved:
        discard agent.journal.emitEvent(
          kind = jekPolicyDecision,
          runId = runId,
          actionId = infActId,
          manifestId = activeManifestId,
          message =
            "Decision-format reformulation reserved for step '" & decision.stepName &
            "' (inference attempt " & $activeState.budget.inferenceAttempts & ") before provider invocation.",
          attributes = %*{
            "event": "decision_format_retry_reserved",
            "decisionKey": reformulationKey,
            "stepName": decision.stepName,
            "inferenceAttempt": activeState.budget.inferenceAttempts,
            "maxInferences": activeState.budget.maxInferences,
            "decisionId": (if hasDecisionContext: assembledOutcome.manifest.decisionId else: "")
          }
        )
      var startAttrs = %*{
        "taskId": activeState.taskId,
        "procedureId": procedure.id,
        "stepName": decision.stepName,
        "inferenceAttempt": activeState.budget.inferenceAttempts,
        "maxInferences": activeState.budget.maxInferences
      }
      if hasDecisionContext:
        startAttrs["decisionId"] = %assembledOutcome.manifest.decisionId
        startAttrs["decisionPurpose"] = %assembledOutcome.manifest.decisionPurpose
        startAttrs["decisionMode"] = %assembledOutcome.manifest.decisionMode
      discard agent.journal.emitEvent(
        kind = jekInferenceStarted,
        runId = runId,
        actionId = infActId,
        manifestId = activeManifestId,
        message = "Policy inference for step '" & decision.stepName & "'",
        attributes = startAttrs
      )

    generateInvoked = true
    agent.reserveInference(runId, infActId, "procedure", activeProv)
    var taskReqOpts =
      if agent.config.contextBudget.fullOutputReservation: agent.sessionRequestOptions(activeProv.options)
      else: snapshotGenerationOptions(activeProv.options)
    taskReqOpts.sendRegistry = agent.session.providerPosts
    taskReqOpts = agent.observedOptions(taskReqOpts, runId, infActId, "procedure", activeProv)
    agent.session.providerPosts.parent = activeProv.sendRegistry
    if hasDecisionContext:
      resp = await activeProv.generate(
        assembledOutcome.messages,
        toolsSchema = assembledOutcome.toolsSchema,
        forceJson = false,
        requestOptions = taskReqOpts
      )
    else:
      let fullSchema = getEffectiveToolsSchema(agent)
      let effToolsSchema =
        if decision.relevantToolNames.len > 0:
          filterToolsSchemaForDecision(fullSchema, decision.relevantToolNames).filteredSchema
        else:
          fullSchema
      resp = await activeProv.generate(
        @[
          systemMsg("You are driving structured procedure '" & procedure.id & "'. Select the next admissible tool or structured action."),
          userMsg(decision.inferencePrompt)
        ],
        toolsSchema = effToolsSchema,
        forceJson = false,
        requestOptions = taskReqOpts
      )
    inferenceSucceeded = true
  except StorageError:
    raise
  except Exception as e:
    let infDur = max(0'i64, nowUnixMs() - infStartMs)
    let unavailable = isProviderUnavailable(e)
    let errKind = if unavailable: ekProviderUnavailable else: ekLLM

    # 1. Record inference error with full task context (`taskId`, `procedureId`, `stepName`)
    activeState.recordedErrors.add(TaskErrorRecord(
      stepName: decision.stepName,
      kind: errKind,
      message: e.msg,
      policyId: decision.policyId,
      timestampMs: nowUnixMs()
    ))
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceFailed,
        runId = runId,
        actionId = infActId,
        durationMs = infDur,
        message = "Inference failed on task '" & activeState.taskId & "' step '" & decision.stepName & "': " & e.msg,
        attributes = %*{
          "taskId": activeState.taskId,
          "procedureId": procedure.id,
          "stepName": decision.stepName,
          "providerUnavailable": unavailable,
          "generateInvoked": generateInvoked,
          "inferenceAttempts": activeState.budget.inferenceAttempts,
          "inferencesUsed": activeState.budget.inferencesUsed
        }
      )

    # 2. Switch to deterministic fallback ONLY on identified provider unavailability!
    #    Verified steps, observations, and consumed budget remain 100% intact.
    if unavailable and effectiveFallback != nil:
      mut.fallbackTriggered = true
      if mut.activePolicy of HybridFallbackPolicy:
        let hp = HybridFallbackPolicy(mut.activePolicy)
        hp.switchedToFallback = true
        hp.fallbackReason = e.msg
      else:
        mut.activePolicy = effectiveFallback

      activeState.policyId = effectiveFallback.id
      activeState.activeSource = effectiveFallback.source
      syncTaskStateToSession(agent, activeState)

      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekPolicyFallback,
          runId = runId,
          message = "Provider unavailable (" & e.msg & "); switching to fallback policy '" & effectiveFallback.id & "' with preserved budget & verified steps.",
          attributes = %*{
            "taskId": activeState.taskId,
            "fallbackPolicyId": effectiveFallback.id,
            "verifiedSteps": activeState.verifiedSteps,
            "stepsUsed": activeState.budget.stepsUsed,
            "inferenceAttempts": activeState.budget.inferenceAttempts,
            "inferencesUsed": activeState.budget.inferencesUsed,
            "tokensUsed": activeState.budget.tokensUsed.totalTokens
          }
        )
      return none(TaskRunResult)

    if unavailable:
      let susp = SuspensionInfo(
        code: "provider_unavailable",
        reason: "LLM provider unavailable and no fallback policy configured: " & e.msg,
        stepName: decision.stepName,
        data: activeState.observations
      )
      activeState.status = tosSuspended
      activeState.suspension = some(susp)
      syncTaskStateToSession(agent, activeState)
      if agent.journal != nil:
        discard agent.journal.emitEvent(kind = jekTaskSuspended, runId = runId, message = susp.reason)
      return some(TaskRunResult(
        taskId: activeState.taskId,
        runId: runId,
        status: tosSuspended,
        businessStatus: activeState.businessStatus,
        businessDetail: activeState.businessDetail,
        summary: susp.reason,
        errorKind: ekProviderUnavailable,
        errorMessage: e.msg,
        fallbackTriggered: mut.fallbackTriggered,
        state: activeState
      ))

    activeState.status = tosFailed
    syncTaskStateToSession(agent, activeState)
    if agent.journal != nil:
      discard agent.journal.emitEvent(kind = jekRunFailed, runId = runId, message = e.msg)
    return some(TaskRunResult(
      taskId: activeState.taskId,
      runId: runId,
      status: tosFailed,
      businessStatus: activeState.businessStatus,
      businessDetail: activeState.businessDetail,
      errorKind: ekLLM,
      errorMessage: e.msg,
      fallbackTriggered: mut.fallbackTriggered,
      state: activeState
    ))

  if inferenceSucceeded:
    let infDur = max(0'i64, nowUnixMs() - infStartMs)
    inc activeState.budget.inferencesUsed
    inc activeState.budget.stepsUsed
    activeState.budget.tokensUsed += resp.usage
    agent.totalUsage += resp.usage
    # The provider returned: record effective receipt for a reserved reformulation in the
    # same persisted write as the usage accounting (reservation != receipt).
    let respondedToReservation =
      activeState.toView().getObservationStr("decision_format_retry_state", "") == FormatRetryStateReserved
    if respondedToReservation:
      activeState.mergeObservations(%*{
        "decision_format_retry_state": FormatRetryStateAnswered,
        "decision_format_retry_response_received": true
      })
    syncTaskStateToSession(agent, activeState)

    if hasDecisionContext:
      assembledOutcome.manifest.reportedUsage = resp.usage
      agent.lastContextManifest = some(assembledOutcome.manifest)
      if agent.session != nil and agent.session.storage != nil:
        discard agent.session.storage.appendRecord(
          srkContextManifest,
          activeManifestId,
          manifestToJson(assembledOutcome.manifest),
          nowUnixMs()
        )
      if agent.journal != nil:
        var tcNames: seq[string] = @[]
        for tc in resp.toolCalls:
          tcNames.add(tc.name)
        let est = resolveTokenEstimator(activeProv.tokenEstimator)
        discard agent.journal.emitEvent(
          kind = jekInferenceCompleted,
          runId = runId,
          actionId = infActId,
          durationMs = infDur,
          usage = resp.usage,
          manifestId = activeManifestId,
          message =
            "Decision inference completed for '" & assembledOutcome.manifest.decisionPurpose &
            "' (toolCalls=" & $resp.toolCalls.len & ")",
          attributes = agent.withPriceIdentity(activeProv, resp, mergeEstimatorUsageGap(
            %*{
              "decisionId": assembledOutcome.manifest.decisionId,
              "decisionPurpose": assembledOutcome.manifest.decisionPurpose,
              "decisionMode": assembledOutcome.manifest.decisionMode,
              "policyId": decision.policyId,
              "toolCalls": tcNames,
              "reportedUsage": {
                "promptTokens": resp.usage.promptTokens,
                "completionTokens": resp.usage.completionTokens,
                "totalTokens": resp.usage.totalTokens
              }
            },
            est.id,
            assembledOutcome.manifest.estimatedPromptTokens,
            resp.usage
          ))
        )
    else:
      if agent.journal != nil:
        var boundedInfMsg = resp.content.strip()
        if boundedInfMsg.len > 240:
          boundedInfMsg = boundedInfMsg[0 ..< 240] & "..."
        discard agent.journal.emitEvent(
          kind = jekInferenceCompleted,
          runId = runId,
          actionId = infActId,
          durationMs = infDur,
          usage = resp.usage,
          message = boundedInfMsg,
          attributes = agent.withPriceIdentity(activeProv, resp, nil)
        )

    let phaseStr =
      if hasDecisionContext and assembledOutcome.manifest.decisionPurpose.len > 0:
        assembledOutcome.manifest.decisionPurpose
      else:
        decision.stepName

    let decodeRes = decodeLlmDecisionPayload(
      procedure = procedure,
      view = activeState.toView(),
      resp = resp,
      defaultStepName = decision.stepName,
      policyId = decision.policyId, normalization = normalizationPolicy
    )

    let currentDecisionKey = formatRetryDecisionKey(decision.stepName, activeState.budget.toolCallsUsed)
    if respondedToReservation:
      # Decoded in this process: from here on the outcome is persisted by the branch taken
      # (exhausted suspension, valid-decision reset, or non-recoverable suspension).
      activeState.mergeObservations(%*{"decision_format_retry_state": FormatRetryStateDecoded})
    if respondedToReservation and agent.journal != nil:
      # Effective receipt of the reserved reformulation's response (bounded: no raw content).
      discard agent.journal.emitEvent(
        kind = jekPolicyDecision,
        runId = runId,
        actionId = infActId,
        manifestId = activeManifestId,
        message =
          "Decision-format reformulation response received for step '" & decision.stepName &
          "' (" & $decodeRes.kind & ").",
        attributes = %*{
          "event": "decision_format_retry_response_received",
          "decisionKey": activeState.toView().getObservationStr("decision_format_retry_decision_key", currentDecisionKey),
          "stepName": decision.stepName,
          "decodeKind": $decodeRes.kind,
          "finishReason": resp.finishReason
        }
      )

    if decodeRes.kind != lddkValid:
      let curView = activeState.toView()
      let uninterpCount = curView.getObservationInt("uninterpretable_responses_count", 0) + 1
      let storedDecisionKey = curView.getObservationStr("decision_format_retry_decision_key", "")
      var retriesInTurn = curView.getObservationInt("decision_format_retry_attempts_in_turn", 0)
      # A response to a reserved reformulation belongs to the same decision. Otherwise, a
      # different logical decision key means a later independent decision with its own
      # reformulation right. A missing key (legacy state) keeps the exhaustion (conservative).
      if not respondedToReservation and storedDecisionKey.len > 0 and
         storedDecisionKey != currentDecisionKey:
        retriesInTurn = 0
      let decisionKeyForState =
        if respondedToReservation and storedDecisionKey.len > 0: storedDecisionKey
        else: currentDecisionKey
      let infCeilingHit =
        activeState.budget.maxInferences > 0 and
        activeState.budget.inferenceAttempts >= activeState.budget.maxInferences
      let tokCeilingHit =
        activeState.budget.maxTotalTokens > 0 and
        activeState.budget.tokensUsed.totalTokens >= activeState.budget.maxTotalTokens
      let stepCeilingHit =
        activeState.budget.maxSteps > 0 and
        activeState.budget.stepsUsed >= activeState.budget.maxSteps
      let budgetCeilingHit = infCeilingHit or tokCeilingHit or stepCeilingHit

      if options.maxDecisionFormatRetries > 0 and decodeRes.recoverableFormatError:
        if retriesInTurn < options.maxDecisionFormatRetries and not budgetCeilingHit:
          let retriesTotal = curView.getObservationInt("decision_format_retries_total", 0) + 1
          let allowedList =
            if decision.decisionContext.isSome: decision.decisionContext.get().relevantToolNames
            else: decision.relevantToolNames
          var allowedArr = newJArray()
          for tn in allowedList:
            allowedArr.add(%tn)
          activeState.mergeObservations(%*{
            "uninterpretable_responses_count": uninterpCount,
            "decision_format_retries_total": retriesTotal,
            "decision_format_retry_active": true,
            "decision_format_retry_state": FormatRetryStatePlanned,
            "decision_format_retry_decision_key": decisionKeyForState,
            "decision_format_retry_response_received": false,
            "decision_format_retry_reservation": newJNull(),
            "decision_format_retry_attempts_in_turn": retriesInTurn + 1,
            "decision_format_retry_step": decision.stepName,
            "decision_format_retry_phase": phaseStr,
            "decision_format_retry_failure_kind": $decodeRes.kind,
            "decision_format_retry_reason": decodeRes.shortReason,
            "decision_format_retry_allowed_tools": allowedArr,
            "last_decision_format_failure_kind": $decodeRes.kind,
            "last_decision_format_failure_reason": decodeRes.shortReason
          })
          activeState.recordedErrors.add(TaskErrorRecord(
            stepName: decision.stepName,
            kind: ekValidation,
            message: "[format:" & $decodeRes.kind & "] " & decodeRes.shortReason,
            policyId: decision.policyId,
            timestampMs: nowUnixMs()
          ))
          syncTaskStateToSession(agent, activeState)
          if agent.journal != nil:
            discard agent.journal.emitEvent(
              kind = jekPolicyDecision,
              runId = runId,
              actionId = infActId,
              manifestId = activeManifestId,
              message = "Recoverable LLM decision format error (" & $decodeRes.kind & "); scheduling single reformulation retry.",
              attributes = %*{
                "event": "decision_format_failure",
                "failureKind": $decodeRes.kind,
                "shortReason": decodeRes.shortReason,
                "phase": phaseStr,
                "stepName": decision.stepName,
                "manifestId": activeManifestId,
                "finishReason": resp.finishReason,
                "formatRetryScheduled": true,
                "retryAttempt": retriesInTurn + 1,
                "maxRetries": options.maxDecisionFormatRetries
              }
            )
            discard agent.journal.emitEvent(
              kind = jekPolicyDecision,
              runId = runId,
              actionId = infActId,
              manifestId = activeManifestId,
              message = "Decision-format reformulation planned (not reserved, nothing sent yet).",
              attributes = %*{
                "event": "decision_format_retry_planned",
                "decisionKey": decisionKeyForState,
                "stepName": decision.stepName,
                "failureKind": $decodeRes.kind,
                "retryAttempt": retriesInTurn + 1,
                "maxRetries": options.maxDecisionFormatRetries
              }
            )
          return none(TaskRunResult)

        # Retry cannot proceed: either retry quota for this decision was already consumed or budget ceiling was reached
        let outcomeLabel =
          if retriesInTurn >= options.maxDecisionFormatRetries: "retry_exhausted"
          else: "blocked_by_budget"
        let suspCode =
          if retriesInTurn < options.maxDecisionFormatRetries and budgetCeilingHit:
            if infCeilingHit: "inference_budget_exhausted"
            elif tokCeilingHit: "token_budget_exhausted"
            else: "step_budget_exhausted"
          else:
            "uninterpretable_llm_decision"
        let suspReason =
          if suspCode != "uninterpretable_llm_decision":
            "Cannot retry uninterpretable LLM decision (" & $decodeRes.kind & ": " & decodeRes.shortReason &
            ") because " & suspCode & "."
          else:
            "Uninterpretable LLM decision after format retry (" & $decodeRes.kind & "): " & decodeRes.shortReason

        activeState.mergeObservations(%*{
          "uninterpretable_responses_count": uninterpCount,
          "decision_format_retry_active": false,
          "decision_format_retry_decision_key": decisionKeyForState,
          "decision_format_retry_attempts_in_turn": retriesInTurn,
          "last_decision_format_failure_kind": $decodeRes.kind,
          "last_decision_format_failure_reason": decodeRes.shortReason
        })
        var suspData =
          if activeState.observations != nil and activeState.observations.kind == JObject:
            activeState.observations.copy()
          else:
            newJObject()
        suspData["decisionDecodeKind"] = %($decodeRes.kind)
        suspData["decisionDecodeReason"] = %decodeRes.shortReason
        suspData["finishReason"] = %resp.finishReason
        suspData["formatRetryOutcome"] = %outcomeLabel

        let susp = SuspensionInfo(
          code: suspCode,
          reason: suspReason,
          stepName: decision.stepName,
          data: suspData
        )
        activeState.recordedErrors.add(TaskErrorRecord(
          stepName: decision.stepName,
          kind: ekValidation,
          message: suspReason,
          policyId: decision.policyId,
          timestampMs: nowUnixMs()
        ))
        activeState.status = tosSuspended
        activeState.suspension = some(susp)
        syncTaskStateToSession(agent, activeState)
        if agent.journal != nil:
          discard agent.journal.emitEvent(
            kind = jekPolicyDecision,
            runId = runId,
            actionId = infActId,
            manifestId = activeManifestId,
            message = suspReason,
            attributes = %*{
              "event": "decision_format_failure",
              "failureKind": $decodeRes.kind,
              "shortReason": decodeRes.shortReason,
              "phase": phaseStr,
              "stepName": decision.stepName,
              "manifestId": activeManifestId,
              "finishReason": resp.finishReason,
              "formatRetryScheduled": false,
              "formatRetryOutcome": outcomeLabel
            }
          )
          discard agent.journal.emitEvent(
            kind = jekTaskSuspended,
            runId = runId,
            actionId = infActId,
            manifestId = activeManifestId,
            message = suspReason,
            attributes = %*{
              "code": suspCode,
              "decisionDecodeKind": $decodeRes.kind,
              "formatRetryOutcome": outcomeLabel,
              "stepName": decision.stepName
            }
          )
        return some(TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosSuspended,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          summary: suspReason,
          fallbackTriggered: mut.fallbackTriggered,
          state: activeState
        ))
      else:
        activeState.mergeObservations(%*{
          "uninterpretable_responses_count": uninterpCount,
          "last_decision_format_failure_kind": $decodeRes.kind,
          "last_decision_format_failure_reason": decodeRes.shortReason
        })
        syncTaskStateToSession(agent, activeState)

    let parsedDecision = decodeRes.decision
    if decodeRes.kind == lddkValid:
      let curView = activeState.toView()
      if curView.getObservationInt("decision_format_retry_attempts_in_turn", 0) > 0 or
         curView.getObservationBool("decision_format_retry_active", false) or
         curView.getObservationStr("decision_format_retry_state", "").len > 0:
        let prevKind = curView.getObservationStr("decision_format_retry_failure_kind", "")
        let resolvedTool =
          if parsedDecision.kind == pdkExecuteTool: parsedDecision.toolAction.toolName
          else: $parsedDecision.kind
        activeState.mergeObservations(%*{
          "decision_format_retry_active": false,
          "decision_format_retry_attempts_in_turn": 0,
          "decision_format_retry_reason": "",
          "decision_format_retry_allowed_tools": newJArray(),
          "decision_format_retry_state": "",
          "decision_format_retry_decision_key": "",
          "decision_format_retry_response_received": false,
          "decision_format_retry_reservation": newJNull()
        })
        # NO immediate durable write here: the reset stays in memory and is made durable by the
        # existing write that records this decision's outcome (tool execution/denial, completion
        # or suspension). Until then a crash must still find the consumed reservation durably
        # recorded, so resume suspends instead of asking the provider again.
        if agent.journal != nil:
          discard agent.journal.emitEvent(
            kind = jekPolicyDecision,
            runId = runId,
            actionId = infActId,
            manifestId = activeManifestId,
            message = "Format reformulation retry produced valid structured decision (" & resolvedTool & ").",
            attributes = %*{
              "event": "decision_format_retry_resolved",
              "previousFailureKind": prevKind,
              "phase": phaseStr,
              "stepName": decision.stepName,
              "manifestId": activeManifestId,
              "resolvedAction": resolvedTool,
              "outcome": "recovered_structured_decision"
            }
          )

    if parsedDecision.kind == pdkExecuteTool:
      if hasDecisionContext:
        let allowedForDecision = if decision.decisionContext.isSome: decision.decisionContext.get().relevantToolNames
                                 else: decision.relevantToolNames
        if allowedForDecision.len > 0 and parsedDecision.toolAction.toolName notin allowedForDecision:
          let argsNode =
            if parsedDecision.toolAction.arguments != nil: parsedDecision.toolAction.arguments
            else: newJObject()
          var denialInfo = ToolDenialInfo(
            denied: true,
            scope: msTool,
            code: "tool_outside_decision_scope",
            subject: parsedDecision.toolAction.toolName,
            reason:
              "Tool '" & parsedDecision.toolAction.toolName &
              "' is not permitted for decision '" & assembledOutcome.manifest.decisionPurpose &
              "' (allowed: " & allowedForDecision.join(", ") & ").",
            evaluatedAtMs: nowUnixMs()
          )
          if agent.mandateCheck != nil:
            let mcRes = agent.mandateCheck(
              agent,
              parsedDecision.toolAction.toolName,
              argsNode
            )
            if not mcRes.allowed:
              denialInfo = mcRes.toDenialInfo()
              denialInfo.reason = "[Mandate denied: " & mcRes.code & "] " & mcRes.reason
          let denyMsg = denialInfo.reason
          inc activeState.budget.toolCallsUsed
          let denyActId =
            if agent.journal != nil: agent.journal.newActionId("act")
            else: "act_denied_" & $activeState.budget.toolCallsUsed
          if agent.journal != nil:
            discard agent.journal.emitEvent(
              kind = jekToolRequested,
              runId = runId,
              actionId = denyActId,
              parentActionId = infActId,
              manifestId = activeManifestId,
              message = "Tool requested by LLM outside decision scope",
              attributes = %*{
                "toolCallId": "decision_guard",
                "toolName": parsedDecision.toolAction.toolName,
                "arguments": $argsNode
              }
            )
            discard agent.journal.emitEvent(
              kind = jekToolDenied,
              runId = runId,
              actionId = denyActId,
              parentActionId = infActId,
              manifestId = activeManifestId,
              message = denyMsg,
              attributes = %*{
                "toolName": parsedDecision.toolAction.toolName,
                "denial": denialInfoToJson(denialInfo)
              }
            )
          activeState.recordedErrors.add(TaskErrorRecord(
            stepName: decision.stepName,
            kind: ekSecurity,
            message: denyMsg,
            policyId: decision.policyId,
            timestampMs: nowUnixMs()
          ))
          activeState.stepAttempts.add(StepAttemptRecord(
            stepName: decision.stepName,
            actionId: denyActId,
            toolCallId: "decision_guard",
            toolName: parsedDecision.toolAction.toolName,
            arguments: $argsNode,
            decisionSource: dsLLM,
            state: asDenied,
            denial: some(denialInfo),
            rawOutput: denyMsg,
            verified: false,
            timestampMs: nowUnixMs()
          ))
          syncTaskStateToSession(agent, activeState)
          if options.allowAdaptiveDenialRecovery and denialInfo.scope != msMandateExpired:
            return none(TaskRunResult)
          activeState.status = tosFailed
          if agent.journal != nil:
            discard agent.journal.emitEvent(kind = jekRunFailed, runId = runId, message = denyMsg)
          return some(TaskRunResult(
            taskId: activeState.taskId,
            runId: runId,
            status: tosFailed,
            businessStatus: activeState.businessStatus,
            businessDetail: activeState.businessDetail,
            errorKind: ekSecurity,
            errorMessage: denyMsg,
            fallbackTriggered: mut.fallbackTriggered,
            state: activeState
          ))
      let execRes = await executeValidatedToolDecision(
        agent = agent,
        procedure = procedure,
        state = activeState,
        decision = parsedDecision,
        runId = runId,
        parentActionId = infActId
      )
      syncTaskStateToSession(agent, activeState)
      if not execRes.ok:
        if execRes.state == asStartedIndeterminate:
          return some(unknownToolTaskResult(agent, activeState, runId, execRes.errMsg, mut.fallbackTriggered))
        var mandateExpiredDenied = false
        if activeState.stepAttempts.len > 0:
          let lastAtt = activeState.stepAttempts[^1]
          if lastAtt.denial.isSome and lastAtt.denial.get().scope == msMandateExpired:
            mandateExpiredDenied = true
        if options.allowAdaptiveDenialRecovery and
           execRes.state == asDenied and
           execRes.errKind == ekSecurity and
           not mandateExpiredDenied:
          return none(TaskRunResult)
        activeState.status = tosFailed
        if agent.journal != nil:
          discard agent.journal.emitEvent(kind = jekRunFailed, runId = runId, message = execRes.errMsg)
        return some(TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosFailed,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          errorKind: execRes.errKind,
          errorMessage: execRes.errMsg,
          fallbackTriggered: mut.fallbackTriggered,
          state: activeState
        ))
    elif parsedDecision.kind == pdkVerifyResult:
      let vStepOpt = procedure.findStep(parsedDecision.stepName)
      if vStepOpt.isNone or vStepOpt.get().verify == nil:
        let msg = "Cannot verify step '" & parsedDecision.stepName & "': step or verify check missing."
        activeState.status = tosFailed
        syncTaskStateToSession(agent, activeState)
        return some(TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosFailed,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          errorKind: ekConfig,
          errorMessage: msg,
          fallbackTriggered: mut.fallbackTriggered,
          state: activeState
        ))
      let vStep = vStepOpt.get()
      let vView = activeState.toView()
      if vStep.isApplicable != nil and not vStep.isApplicable(vView):
        let msg = "Preconditions for step '" & vStep.name & "' are not satisfied."
        activeState.status = tosFailed
        syncTaskStateToSession(agent, activeState)
        return some(TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosFailed,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          errorKind: ekValidation,
          errorMessage: msg,
          fallbackTriggered: mut.fallbackTriggered,
          state: activeState
        ))
      let vLastAtt = vView.latestUnverifiedAttempt(vStep.name)
      let vProdActId = if vLastAtt.isSome: vLastAtt.get().actionId else: ""
      let vOutcome = vStep.verify(vView, vLastAtt)
      applyStepCheckOutcome(agent, activeState, vStep.name, vOutcome, producerActionId = vProdActId)
      if vOutcome.suspendReason.len > 0:
        let susp = SuspensionInfo(
          code: (if vOutcome.suspendCode.len > 0: vOutcome.suspendCode else: "observation_out_of_scope"),
          reason: vOutcome.suspendReason,
          stepName: vStep.name,
          inputRef: vOutcome.suspendInputRef,
          data: (if vOutcome.suspendData != nil: vOutcome.suspendData else: activeState.observations)
        )
        activeState.status = tosSuspended
        activeState.suspension = some(susp)
        syncTaskStateToSession(agent, activeState)
        return some(TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosSuspended,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          summary: susp.reason,
          primaryArtifactRef: susp.inputRef,
          fallbackTriggered: mut.fallbackTriggered,
          state: activeState
        ))
      if not vOutcome.passed:
        activeState.status = tosFailed
        syncTaskStateToSession(agent, activeState)
        return some(TaskRunResult(
          taskId: activeState.taskId,
          runId: runId,
          status: tosFailed,
          businessStatus: activeState.businessStatus,
          businessDetail: activeState.businessDetail,
          errorKind: ekValidation,
          errorMessage: vOutcome.detail,
          fallbackTriggered: mut.fallbackTriggered,
          state: activeState
        ))
      markStepVerifiedInState(activeState, vStep.name)
      syncTaskStateToSession(agent, activeState)
    elif parsedDecision.kind == pdkSuspend:
      activeState.status = tosSuspended
      activeState.suspension = some(parsedDecision.suspension)
      syncTaskStateToSession(agent, activeState)
      if agent.journal != nil:
        discard agent.journal.emitEvent(kind = jekTaskSuspended, runId = runId, message = parsedDecision.suspension.reason)
      return some(TaskRunResult(
        taskId: activeState.taskId,
        runId: runId,
        status: tosSuspended,
        businessStatus: activeState.businessStatus,
        businessDetail: activeState.businessDetail,
        summary: parsedDecision.suspension.reason,
        fallbackTriggered: mut.fallbackTriggered,
        state: activeState
      ))
    elif parsedDecision.kind == pdkFail:
      activeState.status = tosFailed
      syncTaskStateToSession(agent, activeState)
      if agent.journal != nil:
        discard agent.journal.emitEvent(kind = jekRunFailed, runId = runId, message = parsedDecision.failReason)
      return some(TaskRunResult(
        taskId: activeState.taskId,
        runId: runId,
        status: tosFailed,
        businessStatus: activeState.businessStatus,
        businessDetail: activeState.businessDetail,
        errorKind: parsedDecision.failErrorKind,
        errorMessage: parsedDecision.failReason,
        fallbackTriggered: mut.fallbackTriggered,
        state: activeState
      ))

  return none(TaskRunResult)
