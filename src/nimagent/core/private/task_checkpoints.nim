# ── High-Level Public Entrypoints: `runProcedure`, `exportTaskCheckpoint`, `resumeFromCheckpoint` ──

proc runProcedure*(
  agent: Agent,
  procedure: Procedure,
  policy: TaskPolicy = nil,
  fallbackPolicy: TaskPolicy = nil,
  stopAfterStep: string = "",
  options: TaskExecutionOptions = TaskExecutionOptions()
): Future[TaskRunResult] {.async.} =
  ## Convenience entrypoint for running an executable `Procedure` on `agent`
  ## (defaults to `DeterministicPolicy` and works 100% offline with `newAgent(offline = true)`).
  return await agent.runTask(
    procedure = procedure,
    policy = policy,
    fallbackPolicy = fallbackPolicy,
    stopAfterStep = stopAfterStep,
    options = options
  )

proc exportTaskCheckpoint*(
  agent: Agent,
  state: TaskState,
  checkpointPath: string
) =
  ## Exports a versioned explicit-allowlist checkpoint JSON file for cross-process resumption.
  if agent != nil and agent.session != nil and
      ((agent.session.providerPosts != nil and agent.session.providerPosts.maxPosts > 0) or
       (agent.session.providerSends != nil and agent.session.providerSends.maxPosts > 0)):
    raise newException(ValueError, "Portable task checkpoints do not include the session provider ledger; reopen the original FileStorageBackend to preserve capped session allowances. No checkpoint was exported.")
  exportTaskCheckpointFile(state, (if agent != nil: agent.journal else: nil), checkpointPath)
  if agent != nil and agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekCheckpointExported,
      message = "Exported task checkpoint '" & state.taskId & "' to " & checkpointPath,
      attributes = %*{
        "taskId": state.taskId,
        "procedureId": state.procedureId,
        "checkpointPath": checkpointPath,
        "verifiedSteps": state.verifiedSteps
      }
    )

proc validateCheckpointSessionCompatibility(
  agent: Agent,
  rawJson: JsonNode,
  restoredState: TaskState,
  importedActions: seq[ActionRecord]
): string =
  ## Read-only pre-flight check verifying session compatibility and same-session
  ## action/state monotonicity BEFORE any mutation of `agent.session`, `agent.journal`,
  ## or `agent.storage`. Returns the validated `sessionId` to bind on `agent`.
  let cpSessionId =
    if rawJson != nil and rawJson.hasKey("sessionId") and rawJson["sessionId"].kind == JString:
      rawJson["sessionId"].getStr().strip()
    else:
      ""

  if agent == nil:
    return cpSessionId

  if restoredState.budget.inferenceAttempts > 0 and
      (agent.config.maxProviderPosts > 0 or agent.config.maxProviderSends > 0) and
      (agent.session == nil or agent.session.providerSends == nil or
       agent.session.providerSends.reservedCount == 0):
    raiseCheckpointError(ckSessionMismatch,
      "Portable checkpoint lacks the session provider reservation ledger; remaining allowance is unknown. Reopen the original FileStorageBackend before enforcing session ceilings.")

  var clueSessionId = ""
  for act in importedActions:
    let aSid = act.sessionId.strip()
    if aSid.len > 0:
      if cpSessionId.len > 0 and aSid != cpSessionId:
        raiseCheckpointError(
          ckSessionMismatch,
          "Checkpoint action '" & act.actionId & "' carries sessionId '" & aSid &
          "' incompatible with checkpoint sessionId '" & cpSessionId & "'."
        )
      if clueSessionId.len > 0 and clueSessionId != aSid:
        raiseCheckpointError(
          ckSessionMismatch,
          "Checkpoint contains conflicting action sessionIds '" & clueSessionId & "' and '" & aSid & "'."
        )
      clueSessionId = aSid

  if agent.storage != nil:
    for _, art in restoredState.artifacts.pairs:
      if art.kind == "storage_artifact" and agent.storage.hasArtifact(art.artifactId):
        let metaOpt = agent.storage.getArtifactMeta(art.artifactId)
        if metaOpt.isSome:
          let mSid = metaOpt.get().sessionId.strip()
          if mSid.len > 0:
            if cpSessionId.len > 0 and mSid != cpSessionId:
              raiseCheckpointError(
                ckSessionMismatch,
                "Checkpoint storage artifact '" & art.artifactId & "' belongs to session '" &
                mSid & "', incompatible with checkpoint sessionId '" & cpSessionId & "'."
              )
            if clueSessionId.len > 0 and clueSessionId != mSid:
              raiseCheckpointError(
                ckSessionMismatch,
                "Checkpoint storage artifact '" & art.artifactId & "' sessionId '" &
                mSid & "' conflicts with '" & clueSessionId & "'."
              )
            clueSessionId = mSid

  let storageFixedSid = if agent.storage != nil: agent.storage.fixedSessionId() else: ""
  let storageHasState = agent.storage != nil and agent.storage.hasStoredState()
  let sessHasState = agent.session != nil and agent.session.hasSessionState()
  let sessPinned = agent.session != nil and agent.session.hasPinnedSessionId()
  let sessSid = if agent.session != nil: agent.session.sessionId.strip() else: ""
  let journalHasState = agent.journal != nil and agent.journal.hasJournalState()
  let journalPinned = agent.journal != nil and agent.journal.hasPinnedSessionId()
  let journalSid =
    if agent.journal != nil and agent.journal.sessionId != "default":
      agent.journal.sessionId.strip()
    else:
      ""

  if storageFixedSid.len > 0:
    if sessSid.len > 0 and (sessPinned or sessHasState) and sessSid != storageFixedSid:
      raiseCheckpointError(
        ckSessionMismatch,
        "Destination session '" & sessSid &
        "' conflicts with durable storage session '" & storageFixedSid & "'."
      )
    if journalSid.len > 0 and (journalPinned or journalHasState) and journalSid != storageFixedSid:
      raiseCheckpointError(
        ckSessionMismatch,
        "Destination journal '" & journalSid &
        "' conflicts with durable storage session '" & storageFixedSid & "'."
      )

  if sessSid.len > 0 and journalSid.len > 0 and sessSid != journalSid:
    if (sessPinned or sessHasState) and (journalPinned or journalHasState):
      raiseCheckpointError(
        ckSessionMismatch,
        "Destination session '" & sessSid & "' and journal '" & journalSid &
        "' have conflicting session identities."
      )

  let destHasState = journalHasState or sessHasState or storageHasState
  let destIdentityFixed = destHasState or storageFixedSid.len > 0 or sessPinned or journalPinned
  let destEffectiveSid =
    if storageFixedSid.len > 0: storageFixedSid
    elif sessPinned or sessHasState: sessSid
    elif journalPinned or journalHasState: journalSid
    elif sessSid.len > 0: sessSid
    else: journalSid

  # Historical v1 checkpoint without top-level `sessionId`:
  # Allowed ONLY onto an unused destination (`destHasState == false`), and never allowed
  # to mix into or overwrite any already-used destination whose session identity may differ.
  if cpSessionId.len == 0:
    if clueSessionId.len > 0 and destIdentityFixed and destEffectiveSid.len > 0 and
       clueSessionId != destEffectiveSid:
      raiseCheckpointError(
        ckSessionMismatch,
        "Historical checkpoint indirect session clue '" & clueSessionId &
        "' conflicts with destination session '" & destEffectiveSid & "'."
      )
    if destHasState:
      raiseCheckpointError(
        ckSessionMismatch,
        "Cannot import historical checkpoint without 'sessionId' into already-used session '" &
        destEffectiveSid & "'."
      )
    if clueSessionId.len > 0 and not destIdentityFixed:
      return clueSessionId
    return destEffectiveSid

  # Checkpoint with explicit `sessionId`:
  if destIdentityFixed and destEffectiveSid.len > 0 and destEffectiveSid != cpSessionId:
    raiseCheckpointError(
      ckSessionMismatch,
      "Checkpoint session '" & cpSessionId &
      "' is incompatible with destination session '" & destEffectiveSid & "'."
    )

  if destHasState:
    if agent.journal != nil:
      for ev in agent.journal.events:
        let evSid = ev.sessionId.strip()
        if evSid.len > 0 and evSid != cpSessionId:
          raiseCheckpointError(
            ckSessionMismatch,
            "Destination journal contains event '" & ev.eventId & "' from session '" &
            evSid & "', incompatible with checkpoint session '" & cpSessionId & "'."
          )
      for _, existing in agent.journal.actions.pairs:
        let exSid = existing.sessionId.strip()
        if exSid.len > 0 and exSid != cpSessionId:
          raiseCheckpointError(
            ckSessionMismatch,
            "Destination journal contains action '" & existing.actionId & "' from session '" &
            exSid & "', incompatible with checkpoint session '" & cpSessionId & "'."
          )

      var importedActionIds = initTable[string, bool]()
      for act in importedActions:
        importedActionIds[act.actionId] = true
        if agent.journal.actions.hasKey(act.actionId):
          var boundAct = act
          boundAct.sessionId = cpSessionId
          let existing = agent.journal.actions[act.actionId]
          if not sameActionRecord(existing, boundAct):
            raiseCheckpointError(
              ckInconsistentState,
              "Checkpoint action '" & act.actionId &
              "' conflicts with existing ActionRecord in session '" & cpSessionId & "'."
            )

      for localActId, _ in agent.journal.actions.pairs:
        if not importedActionIds.hasKey(localActId):
          raiseCheckpointError(
            ckInconsistentState,
            "Checkpoint for session '" & cpSessionId &
            "' is older than local journal state (missing local action '" & localActId & "')."
          )

    if agent.session != nil and agent.session.workingMemory.structuredFacts.hasKey("task_state_json"):
      let rawLocalTask = agent.session.workingMemory.structuredFacts["task_state_json"]
      if rawLocalTask.strip().len > 0:
        var localTaskJson: JsonNode = nil
        try:
          localTaskJson = parseJson(rawLocalTask)
        except CatchableError:
          localTaskJson = nil
        if localTaskJson != nil and localTaskJson.kind == JObject:
          let localTaskId = localTaskJson{"taskId"}.getStr("").strip()
          if localTaskId.len > 0 and localTaskId != restoredState.taskId:
            raiseCheckpointError(
              ckInconsistentState,
              "Destination session '" & cpSessionId & "' already holds state for task '" &
              localTaskId & "' (cannot overwrite with checkpoint task '" & restoredState.taskId & "')."
            )
          if localTaskJson.hasKey("budget") and localTaskJson["budget"].kind == JObject:
            let lb = localTaskJson["budget"]
            let localStepsUsed = lb{"stepsUsed"}.getInt(0)
            let localToolCallsUsed = lb{"toolCallsUsed"}.getInt(0)
            let localInfAttempts = lb{"inferenceAttempts"}.getInt(0)
            let localInfUsed = lb{"inferencesUsed"}.getInt(0)
            let localTotalTok =
              if lb.hasKey("tokensUsed") and lb["tokensUsed"].kind == JObject:
                lb["tokensUsed"]{"totalTokens"}.getInt(0)
              else:
                0
            if localStepsUsed > restoredState.budget.stepsUsed or
               localToolCallsUsed > restoredState.budget.toolCallsUsed or
               localInfAttempts > restoredState.budget.inferenceAttempts or
               localInfUsed > restoredState.budget.inferencesUsed or
               localTotalTok > restoredState.budget.tokensUsed.totalTokens:
              raiseCheckpointError(
                ckInconsistentState,
                "Checkpoint for task '" & restoredState.taskId &
                "' is older than local state in session '" & cpSessionId & "'."
              )
          if localTaskJson.hasKey("stepAttempts") and localTaskJson["stepAttempts"].kind == JArray and
             localTaskJson["stepAttempts"].len > restoredState.stepAttempts.len:
            raiseCheckpointError(
              ckInconsistentState,
              "Checkpoint for task '" & restoredState.taskId &
              "' has fewer stepAttempts than local state in session '" & cpSessionId & "'."
            )
          if localTaskJson.hasKey("recordedErrors") and localTaskJson["recordedErrors"].kind == JArray and
             localTaskJson["recordedErrors"].len > restoredState.recordedErrors.len:
            raiseCheckpointError(
              ckInconsistentState,
              "Checkpoint for task '" & restoredState.taskId &
              "' has fewer recordedErrors than local state in session '" & cpSessionId & "'."
            )
          let localStatus = localTaskJson{"status"}.getStr("")
          if localStatus in ["tosCompleted", "tosFailed"] and
             restoredState.status notin {tosCompleted, tosFailed}:
            raiseCheckpointError(
              ckInconsistentState,
              "Checkpoint for task '" & restoredState.taskId &
              "' is older than already-terminated local state ('" & localStatus &
              "') in session '" & cpSessionId & "'."
            )

  return cpSessionId

proc importTaskCheckpoint*(
  agent: Agent,
  checkpointPath: string,
  procedures: ProcedureRegistry,
  resumeBaseDir: string
): tuple[procedure: Procedure, state: TaskState] =
  ## Validates and imports a checkpoint file into `agent` BEFORE executing any tool.
  ## Raises `CheckpointCompatibilityError` on unsupported version, malformed payload,
  ## missing procedure/version, missing registered tool, session incompatibility,
  ## conflicting/stale action state, or inaccessible artifact.
  var rawJson: JsonNode
  try:
    rawJson = parseFile(checkpointPath)
  except CatchableError as e:
    raiseCheckpointError(
      ckMalformedPackage,
      "Failed to read or parse checkpoint JSON '" & checkpointPath & "': " & e.msg
    )

  let (procDef, restoredState, importedActions) = validateAndLoadCheckpoint(
    node = rawJson,
    procedures = procedures,
    tools = (if agent != nil: agent.tools else: nil),
    resumeBaseDir = resumeBaseDir,
    storage = (if agent != nil: agent.storage else: nil)
  )

  let targetSessionId = validateCheckpointSessionCompatibility(
    agent = agent,
    rawJson = rawJson,
    restoredState = restoredState,
    importedActions = importedActions
  )

  if agent != nil:
    if targetSessionId.len > 0:
      if agent.session != nil:
        agent.session.bindImportedSessionId(targetSessionId)
      if agent.journal != nil:
        agent.journal.bindImportedSessionId(targetSessionId)

    if agent.journal != nil:
      let effectiveSid =
        if targetSessionId.len > 0: targetSessionId
        else: agent.journal.sessionId
      for act in importedActions:
        var boundAct = act
        boundAct.sessionId = effectiveSid
        agent.journal.restoreImportedAction(boundAct)

      discard agent.journal.emitEvent(
        kind = jekCheckpointImported,
        message = "Imported task checkpoint '" & restoredState.taskId & "' from " & checkpointPath,
        attributes = %*{
          "taskId": restoredState.taskId,
          "procedureId": procDef.id,
          "verifiedSteps": restoredState.verifiedSteps,
          "importedActionsCount": importedActions.len
        }
      )

  syncTaskStateToSession(agent, restoredState)
  return (procDef, restoredState)

proc resumeFromCheckpoint*(
  agent: Agent,
  checkpointPath: string,
  procedures: ProcedureRegistry,
  resumeBaseDir: string,
  policy: TaskPolicy = nil,
  fallbackPolicy: TaskPolicy = nil,
  stopAfterStep: string = "",
  options: TaskExecutionOptions = TaskExecutionOptions()
): Future[TaskRunResult] {.async.} =
  ## Imports and validates `checkpointPath` against `procedures`, `agent.tools`,
  ## and `resumeBaseDir` BEFORE executing any tool, then resumes the task to completion.
  let (procDef, restoredState) = importTaskCheckpoint(
    agent = agent,
    checkpointPath = checkpointPath,
    procedures = procedures,
    resumeBaseDir = resumeBaseDir
  )
  let resumePolicy: TaskPolicy =
    if policy != nil: policy
    else: newDeterministicPolicy(id = restoredState.policyId)

  return await agent.runTask(
    procedure = procDef,
    policy = resumePolicy,
    state = restoredState,
    fallbackPolicy = fallbackPolicy,
    stopAfterStep = stopAfterStep,
    options = options
  )
