## nimagent - Core Agent Execution Strategies
## ==========================================
## Orchestrates `Session`, `ContextBuilder` (budgeted turn window + `ContextManifest`),
## `Compaction` (80% trigger -> 60% target, non-destructive), dual-representation tool
## artifacts + session-scoped auto `artifactRead` (without mutating shared `ToolRegistry`),
## and `ExecutionJournal` operational events (`sessionId`, `runId`, `actionId`, checkpoints).
## Propagates `StorageError` explicitly whenever a durable `StorageBackend` fails.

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
import ../tools/registry
import ../runtime/errors
import ../runtime/journal
import ../validation/json_schema
import ./config
import ./runtime
import ./security
import std/[strutils, tables, options]

when NimAgentWithSecurity:
  import ../tools/permissions

when NimAgentWithRag:
  import ../memory/vector_memory

when NimAgentWithSkills:
  import ../skills/skill_manager

export ExecutionMode, parseExecutionMode

type
  ToolDispatchResult* = object
    actionId*: string
    toolCallId*: string
    toolName*: string
    state*: ActionState       ## asCompleted, asDenied, asFailed
    errorKind*: ErrorKind     ## ekNone, ekSecurity, ekValidation, ekTool, ekConfig
    denial*: ToolDenialInfo   ## Minimal structured denial metadata on security/mandate refusal
    rawOutput*: string
    projectedOutput*: string
    artifactId*: string
    durationMs*: int64
    toolMessage*: Message

  ExecutedToolEntry = object
    rawMsg: Message
    projectedContent: string
    artifactId: string

# ── Effective Session Tool Resolution (Never Mutates Shared `agent.tools`!) ──

proc canAgentReadArtifacts*(agent: Agent): bool =
  if agent.tools != nil and agent.tools.hasTool(ArtifactReadToolName):
    return true
  return agent.config.contextBudget.toolProjection.autoArtifactRead

proc isAutoArtifactReadActive*(agent: Agent): bool =
  ## True when session-scoped `artifactRead` should be exposed automatically:
  ## enabled in config, at least one artifact exists in this session, and no
  ## custom `artifactRead` tool is already registered on `agent.tools`.
  agent.config.contextBudget.toolProjection.autoArtifactRead and
  agent.session != nil and
  agent.session.artifactIds.len > 0 and
  (agent.tools == nil or not agent.tools.hasTool(ArtifactReadToolName))

proc getEffectiveToolsSchema*(agent: Agent): JsonNode =
  ## Builds the JSON tools schema for the current inference call without mutating `agent.tools`.
  var arr = newJArray()
  if agent.tools != nil and agent.tools.tools.len > 0:
    let baseSchema = agent.tools.getToolsSchema()
    if baseSchema != nil and baseSchema.kind == JArray:
      for item in baseSchema:
        arr.add(item)

  if isAutoArtifactReadActive(agent):
    arr.add(%*{
      "type": "function",
      "function": {
        "name": ArtifactReadToolName,
        "description": "Read a paginated line/byte slice or filter lines inside a large tool output artifact stored in this session.",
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
    of secAlways:
      return true

proc dispatchToolCall*(
  agent: Agent,
  tc: ToolCall,
  userPrompt: string,
  runId: string,
  parentActionId: string = "",
  decisionSource: string = "llm",
  targetCriterion: string = ""
): Future[ToolDispatchResult] {.async.} =
  ## Shared tool validation, security/permission check, JSON Schema check, call-time mandate check,
  ## journaling, execution, and dual artifact projection pipeline used identically for LLM,
  ## deterministic procedure, and classifier tool invocations.
  let actId = if agent.journal != nil: agent.journal.newActionId("act") else: "act_0"
  var reqAttrs = %*{
    "toolCallId": tc.id,
    "toolName": tc.name,
    "arguments": tc.arguments,
    "decisionSource": decisionSource
  }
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
    denial: ToolDenialInfo = ToolDenialInfo()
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
      rawOutput: errMsg,
      projectedOutput: "",
      artifactId: "",
      durationMs: 0,
      toolMessage: toolMsg(errMsg, tc.id, tc.name)
    )

  var argsNode = newJObject()
  if tc.arguments.strip().len > 0:
    try:
      argsNode = parseJson(tc.arguments)
    except CatchableError as e:
      return denyTool("Error: Invalid JSON arguments: " & e.msg, ekValidation)

  if argsNode.kind != JObject:
    return denyTool("Error validating tool '" & tc.name & "': arguments must be a JSON object.", ekValidation)

  let autoRead = (tc.name == ArtifactReadToolName) and isAutoArtifactReadActive(agent)
  let toolExists = agent.tools != nil and agent.tools.hasTool(tc.name)

  if not autoRead and not toolExists:
    return denyTool("Error: Tool '" & tc.name & "' does not exist.", ekValidation)

  when NimAgentWithSecurity:
    if not autoRead:
      let toolPerms = agent.tools.getTool(tc.name).permissions
      let effLevel = agent.getToolSecurity(tc.name)

      # 1. Technical security validation (`secStandard` & `secCognitif`)
      if effLevel in {secStandard, secCognitif}:
        let techRes = agent.validator.validateToolCall(tc.name, toolPerms, argsNode)
        if not techRes.isValid:
          return denyTool("[Security blocked] " & techRes.reason, ekSecurity)

      # 2. Cognitive supervisor LLM reflection (`secCognitif`)
      if effLevel == secCognitif:
        let cogRes = await evaluateCognitiveSecurity(agent.provider, userPrompt, tc.name, tc.arguments)
        agent.totalUsage += cogRes.usage
        if not cogRes.isValid:
          return denyTool("[Cognitive security supervisor blocked] " & cogRes.reason, ekSecurity, cogRes.usage)

      # 3. Human-in-the-loop confirmation
      if requiresHumanConfirmation(effLevel, tc.name, toolPerms):
        if agent.confirmationHandler == nil:
          return denyTool(
            "[Confirmation required] Tool '" & tc.name & "' requires human approval under " & $effLevel & ".",
            ekSecurity
          )
        let reason = "Confirmation required for tool '" & tc.name & "' (" & $effLevel & ")"
        let approved = await agent.confirmationHandler(agent, tc.name, argsNode, reason)
        if not approved:
          return denyTool("[Denied by user confirmation] Tool '" & tc.name & "' was not approved.", ekSecurity)

  # 4. JSON Schema argument validation (checked BEFORE starting tool execution!)
  let targetSchema =
    if autoRead: artifactReadSchema()
    else: agent.tools.getTool(tc.name).schema
  if targetSchema != nil and targetSchema.kind == JObject and targetSchema.len > 0:
    let validationErrors = validateToolArguments(argsNode, targetSchema)
    if validationErrors.len > 0:
      return denyTool(
        "Error validating arguments for tool '" & tc.name & "': " & validationErrors.join("; "),
        ekValidation
      )

  # 5. Runtime hook: `beforeToolCall`
  if agent.hooks.beforeToolCall != nil:
    let shouldCall = await agent.hooks.beforeToolCall(agent, tc.name, argsNode)
    if not shouldCall:
      return denyTool("[Blocked by beforeToolCall hook] Tool '" & tc.name & "' execution skipped.", ekSecurity)

  # 5b. Call-time mandate & permission enforcement (`agent.mandateCheck`, evaluated right before execution!)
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
    return denyTool("[Mandate denied: mandate_enforcement_disabled] " & reason, ekSecurity, denial = dInfo)

  if agent.security and agent.mandateCheck != nil:
    let mRes = agent.mandateCheck(agent, tc.name, argsNode)
    if not mRes.allowed:
      let dInfo = mRes.toDenialInfo()
      let prefix =
        if dInfo.code.len > 0: "[Mandate denied: " & dInfo.code & "] "
        else: "[Mandate denied] "
      return denyTool(prefix & dInfo.reason, ekSecurity, denial = dInfo)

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
      resultStr = await targetTool.action(argsNode)
  except StorageError:
    raise
  except CatchableError as e:
    let dur = max(0'i64, nowUnixMs() - tStart)
    resultStr = "Error executing tool '" & tc.name & "': " & e.msg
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
      state: asFailed,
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

  # Artifact (if any) is ALREADY published on disk before `jekToolCompleted` or `SessionEntry` references it!
  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekToolCompleted,
      runId = runId,
      actionId = actId,
      parentActionId = parentActionId,
      durationMs = dur,
      artifactId = artId,
      message = "Completed tool: " & tc.name,
      attributes = reqAttrs
    )

  # 8. Runtime hook: `afterToolCall` (receives full result string)
  if agent.hooks.afterToolCall != nil:
    await agent.hooks.afterToolCall(agent, tc.name, resultStr)

  return ToolDispatchResult(
    actionId: actId,
    toolCallId: tc.id,
    toolName: tc.name,
    state: asCompleted,
    errorKind: ekNone,
    rawOutput: resultStr,
    projectedOutput: projStr,
    artifactId: artId,
    durationMs: dur,
    toolMessage: toolMsg((if projStr.len > 0: projStr else: resultStr), tc.id, tc.name)
  )

proc executeSingleToolCallInternal(
  agent: Agent,
  tc: ToolCall,
  userPrompt: string,
  runId: string,
  parentActionId: string = ""
): Future[ExecutedToolEntry] {.async.} =
  let dispatched = await dispatchToolCall(agent, tc, userPrompt, runId, parentActionId, decisionSource = "llm")
  return ExecutedToolEntry(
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
  prompt: string
): Future[tuple[rag: string, ragIds: seq[string], skills: string, skillNames: seq[string]]] {.async.} =
  var skillPrompt = ""
  var sNames: seq[string] = @[]
  when NimAgentWithSkills:
    if agent.skills != nil:
      skillPrompt = agent.skills.getSkillPrompt()
      for sk in agent.skills.skills:
        sNames.add(sk.name)

  var ragPrompt = ""
  var rIds: seq[string] = @[]
  when NimAgentWithRag:
    if agent.vectorMemory != nil and agent.vectorMemory.documents.len > 0:
      let topK = max(1, agent.config.ragTopK)
      let hits = await agent.vectorMemory.search(agent.provider, prompt, topK = topK)
      if hits.len > 0:
        var parts: seq[string] = @[]
        for idx, hit in hits:
          let srcLabel = hit.document.id
          if srcLabel.len > 0 and srcLabel notin rIds:
            rIds.add(srcLabel)
          parts.add("[" & $(idx + 1) & "] (" & srcLabel & ") " & hit.document.text)
        ragPrompt = parts.join("\n\n")

  return (ragPrompt, rIds, skillPrompt, sNames)

proc prepareBudgetedInferenceContext(
  agent: Agent,
  runId: string,
  step: int,
  toolsSchema: JsonNode,
  ragPrompt: string,
  ragIds: seq[string],
  skillPrompt: string,
  skillNames: seq[string]
): Future[BuiltContext] {.async.} =
  var maxCtx = agent.config.maxContextTokens
  if maxCtx <= 0 and agent.provider != nil:
    maxCtx = await agent.provider.getMaxContextTokens()
    agent.config.maxContextTokens = maxCtx

  let (fixedOverhead, _) = estimateFixedContextOverhead(
    agent.session, agent.provider, toolsSchema, ragPrompt, skillPrompt
  )

  # Budget-driven pre-inference compaction check (80% trigger -> 60% target)
  let compOutcome = await maybeCompactSession(
    session = agent.session,
    provider = agent.provider,
    maxContextTokens = maxCtx,
    fixedOverheadTokens = fixedOverhead,
    cfg = agent.config.contextBudget,
    force = false
  )
  agent.totalUsage += compOutcome.usage

  if compOutcome.triggered and agent.journal != nil:
    if compOutcome.succeeded and compOutcome.summary.isSome:
      let s = compOutcome.summary.get()
      discard agent.journal.emitEvent(
        kind = jekCompactionCompleted,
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
        kind = jekCompactionFallback,
        runId = runId,
        usage = compOutcome.usage,
        message = "Compaction fallback used: " & compOutcome.error
      )

  let built = buildContextView(
    session = agent.session,
    provider = agent.provider,
    maxContextTokens = maxCtx,
    cfg = agent.config.contextBudget,
    toolsSchema = toolsSchema,
    ragContext = ragPrompt,
    ragSourceIds = ragIds,
    skillsContext = skillPrompt,
    skillNames = skillNames,
    runId = runId,
    step = step,
    modelName = agent.config.model,
    compactionTriggered = compOutcome.triggered,
    compactionFallbackUsed = compOutcome.fallbackUsed
  )

  agent.lastContextManifest = some(built.manifest)

  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekContextBuilt,
      runId = runId,
      manifestId = built.manifest.manifestId,
      message = "Context built (" & $built.manifest.estimatedPromptTokens & "/" & $built.manifest.usableInputBudget & " tokens, " & $built.manifest.selectedTurnIds.len & " turns)",
      attributes = %*{
        "step": step,
        "selectedTurns": built.manifest.selectedTurnIds,
        "omittedTurns": built.manifest.omittedTurnIds,
        "summaryVersion": built.manifest.summaryVersion,
        "artifactRefs": built.manifest.artifactRefs
      }
    )

  return built

proc saveEndCheckpoint(agent: Agent, runId: string, step: int) =
  if agent.journal == nil or agent.session == nil:
    return
  let lastEntryId = if agent.session.entries.len > 0: agent.session.entries[^1].messageId else: ""
  let lastManId = if agent.lastContextManifest.isSome: agent.lastContextManifest.get().manifestId else: ""
  let sumVer = if agent.session.latestSummary().isSome: agent.session.latestSummary().get().version else: 0
  discard agent.journal.saveCheckpoint(
    runId = runId,
    step = step,
    lastEntryId = lastEntryId,
    lastManifestId = lastManId,
    summaryVersion = sumVer
  )

# ── 1. Direct Single-Shot Execution (`emDirect`) ──

proc runDirect*(
  agent: Agent,
  prompt: string,
  images: seq[string] = @[]
): Future[string] {.async.} =
  ## Executes a single-pass LLM inference without exposing or looping over tools.
  if agent.provider == nil:
    return "Error: No LLM provider configured (agent is in offline mode; use runProcedure / runTask or attach a provider)."
  agent.syncTracerConfig()
  let runStartMs = nowUnixMs()
  let runId = if agent.journal != nil: agent.journal.newRunId() else: "run_0"

  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekRunStarted,
      runId = runId,
      message = prompt,
      attributes = %*{"mode": "emDirect", "model": agent.config.model}
    )

  let (ragPrompt, ragIds, skillPrompt, skillNames) = await gatherAuxiliaryContexts(agent, prompt)
  discard agent.session.appendMessage(userMsg(prompt, images))

  let built = await prepareBudgetedInferenceContext(
    agent, runId, step = 1, toolsSchema = nil,
    ragPrompt, ragIds, skillPrompt, skillNames
  )

  if agent.hooks.beforeInference != nil:
    let shouldContinue = await agent.hooks.beforeInference(agent, built.messages)
    if not shouldContinue:
      saveEndCheckpoint(agent, runId, 1)
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekRunCompleted,
          runId = runId,
          durationMs = max(0'i64, nowUnixMs() - runStartMs),
          manifestId = built.manifest.manifestId,
          message = "Inference blocked by hook"
        )
      return ""

  let infActId = if agent.journal != nil: agent.journal.newActionId("inf") else: "inf_1"
  let infStartMs = nowUnixMs()
  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekInferenceStarted,
      runId = runId,
      actionId = infActId,
      manifestId = built.manifest.manifestId,
      message = "Direct inference step 1"
    )

  var response: Message
  try:
    response = await agent.provider.generate(
      built.messages,
      toolsSchema = nil,
      forceJson = agent.forceJson
    )
    agent.totalUsage += response.usage
  except StorageError:
    raise
  except CatchableError as e:
    let infDur = max(0'i64, nowUnixMs() - infStartMs)
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceFailed,
        runId = runId,
        actionId = infActId,
        durationMs = infDur,
        manifestId = built.manifest.manifestId,
        message = e.msg
      )
      discard agent.journal.emitEvent(
        kind = jekRunFailed,
        runId = runId,
        durationMs = max(0'i64, nowUnixMs() - runStartMs),
        message = e.msg
      )
    if agent.hooks.onError != nil:
      await agent.hooks.onError(agent, e)
    return "Error: " & e.msg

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

  discard agent.session.appendMessage(response)
  let finalResponse = response.content

  if agent.hooks.onCycleEnd != nil:
    await agent.hooks.onCycleEnd(agent, 1, finalResponse)

  if agent.config.autoSaveMemory:
    agent.memory.saveToDisk(agent.config.autoSavePath)

  saveEndCheckpoint(agent, runId, 1)
  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekRunCompleted,
      runId = runId,
      durationMs = max(0'i64, nowUnixMs() - runStartMs),
      manifestId = built.manifest.manifestId,
      message = finalResponse
    )

  return finalResponse

# ── 2. Core ReAct Loop (`emReAct` & `emStream`) ──

proc runReActLoop*(
  agent: Agent,
  prompt: string,
  images: seq[string],
  streaming: bool,
  onChunk: StreamCallback
): Future[string] {.async.} =
  if agent.provider == nil:
    return "Error: No LLM provider configured (agent is in offline mode; use runProcedure / runTask or attach a provider)."
  agent.syncTracerConfig()
  let runStartMs = nowUnixMs()
  let runId = if agent.journal != nil: agent.journal.newRunId() else: "run_0"

  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekRunStarted,
      runId = runId,
      message = prompt,
      attributes = %*{"mode": (if streaming: "emStream" else: "emReAct"), "model": agent.config.model}
    )

  let (ragPrompt, ragIds, skillPrompt, skillNames) = await gatherAuxiliaryContexts(agent, prompt)
  discard agent.session.appendMessage(userMsg(prompt, images))

  var isDone = false
  var steps = 0
  var finalResponse = ""

  while not isDone and (agent.config.maxSteps <= 0 or steps < agent.config.maxSteps):
    steps += 1

    let toolsSchema = getEffectiveToolsSchema(agent)
    let built = await prepareBudgetedInferenceContext(
      agent, runId, step = steps, toolsSchema = toolsSchema,
      ragPrompt, ragIds, skillPrompt, skillNames
    )

    if agent.hooks.beforeInference != nil:
      let shouldContinue = await agent.hooks.beforeInference(agent, built.messages)
      if not shouldContinue:
        break

    let infActId = if agent.journal != nil: agent.journal.newActionId("inf") else: "inf_" & $steps
    let infStartMs = nowUnixMs()
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceStarted,
        runId = runId,
        actionId = infActId,
        manifestId = built.manifest.manifestId,
        message = "ReAct inference step " & $steps
      )

    var response: Message
    try:
      if streaming:
        response = await agent.provider.generateStream(
          built.messages,
          onChunk = onChunk,
          toolsSchema = toolsSchema,
          forceJson = agent.forceJson
        )
      else:
        response = await agent.provider.generate(
          built.messages,
          toolsSchema = toolsSchema,
          forceJson = agent.forceJson
        )
      agent.totalUsage += response.usage
    except StorageError:
      raise
    except CatchableError as e:
      let infDur = max(0'i64, nowUnixMs() - infStartMs)
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekInferenceFailed,
          runId = runId,
          actionId = infActId,
          durationMs = infDur,
          manifestId = built.manifest.manifestId,
          message = e.msg
        )
        discard agent.journal.emitEvent(
          kind = jekRunFailed,
          runId = runId,
          durationMs = max(0'i64, nowUnixMs() - runStartMs),
          message = e.msg
        )
      if agent.hooks.onError != nil:
        await agent.hooks.onError(agent, e)
      return "Error: " & e.msg

    let infDur = max(0'i64, nowUnixMs() - infStartMs)
    var traceSummary = response.content
    for tc in response.toolCalls:
      traceSummary &= "\nTool: " & tc.name & " Args: " & tc.arguments

    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekInferenceCompleted,
        runId = runId,
        actionId = infActId,
        durationMs = infDur,
        usage = response.usage,
        manifestId = built.manifest.manifestId,
        message = traceSummary
      )

    if agent.hooks.afterInference != nil:
      await agent.hooks.afterInference(agent, response)

    if response.toolCalls.len > 0:
      discard agent.session.appendMessage(response)

      if agent.config.parallelToolCalls and response.toolCalls.len > 1:
        var pendingFutures: seq[Future[ExecutedToolEntry]] = @[]
        for tc in response.toolCalls:
          pendingFutures.add(executeSingleToolCallInternal(agent, tc, prompt, runId, parentActionId = infActId))
        for fut in pendingFutures:
          let item = await fut
          discard agent.session.appendMessage(item.rawMsg, item.projectedContent, item.artifactId)
      else:
        for tc in response.toolCalls:
          let item = await executeSingleToolCallInternal(agent, tc, prompt, runId, parentActionId = infActId)
          discard agent.session.appendMessage(item.rawMsg, item.projectedContent, item.artifactId)
    else:
      discard agent.session.appendMessage(response)
      finalResponse = response.content
      isDone = true

    saveEndCheckpoint(agent, runId, steps)

    if agent.hooks.onCycleEnd != nil:
      await agent.hooks.onCycleEnd(agent, steps, finalResponse)

  if not isDone and agent.config.maxSteps > 0 and steps >= agent.config.maxSteps:
    finalResponse = "[Limit reached after " & $steps & " steps] " & finalResponse

  if agent.config.autoSaveMemory:
    agent.memory.saveToDisk(agent.config.autoSavePath)

  if agent.journal != nil:
    discard agent.journal.emitEvent(
      kind = jekRunCompleted,
      runId = runId,
      durationMs = max(0'i64, nowUnixMs() - runStartMs),
      message = finalResponse
    )

  return finalResponse

# ── 3. Plan-and-Execute Strategy (`emPlanAndExecute`) ──

proc runPlanAndExecute*(
  agent: Agent,
  prompt: string,
  images: seq[string] = @[]
): Future[string] {.async.} =
  ## Two-phase execution:
  ## 1) Generates a concise step-by-step action plan aware of registered tools.
  ## 2) Executes the plan via the ReAct loop to produce the final answer.
  if agent.provider == nil:
    return "Error: No LLM provider configured (agent is in offline mode; use runProcedure / runTask or attach a provider)."
  agent.syncTracerConfig()
  var availableTools: seq[string] = @[]
  if agent.tools != nil:
    for tName in agent.tools.tools.keys:
      availableTools.add(tName)
  if isAutoArtifactReadActive(agent):
    availableTools.add(ArtifactReadToolName)

  let toolsHint =
    if availableTools.len > 0: "Available tools: " & availableTools.join(", ") & "."
    else: "No external tools registered."

  let planningContext = @[
    systemMsg("Create a concise numbered step-by-step plan to solve the user's goal. " & toolsHint),
    userMsg(prompt, images)
  ]

  var planText = ""
  try:
    let planMsg = await agent.provider.generate(planningContext, toolsSchema = nil, forceJson = false)
    agent.totalUsage += planMsg.usage
    planText = planMsg.content.strip()
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekPlanGenerated,
        usage = planMsg.usage,
        message = planText
      )
  except StorageError:
    raise
  except CatchableError as e:
    if agent.journal != nil:
      discard agent.journal.emitEvent(
        kind = jekRunFailed,
        message = "Planning phase failed: " & e.msg
      )
    if agent.hooks.onError != nil:
      await agent.hooks.onError(agent, e)
    return "Error: " & e.msg

  let guidedPrompt =
    if planText.len > 0:
      prompt & "\n\n[Execution Plan]\n" & planText & "\n\nFollow the plan step by step and provide the final answer."
    else:
      prompt

  return await runReActLoop(agent, guidedPrompt, images, streaming = false, onChunk = nil)

# ── Unified Execution Dispatcher & Public Entry Points ──

proc execute*(
  agent: Agent,
  prompt: string,
  mode: ExecutionMode,
  images: seq[string] = @[],
  onChunk: StreamCallback = nil
): Future[string] {.async.} =
  ## Executes `prompt` using the specified `ExecutionMode`.
  case mode
  of emReAct:
    return await runReActLoop(agent, prompt, images, streaming = false, onChunk = nil)
  of emDirect:
    return await runDirect(agent, prompt, images)
  of emPlanAndExecute:
    return await runPlanAndExecute(agent, prompt, images)
  of emStream:
    return await runReActLoop(agent, prompt, images, streaming = true, onChunk = onChunk)
  of emStructured:
    let prevForce = agent.forceJson
    agent.forceJson = true
    try:
      let structuredOut = await runReActLoop(agent, prompt, images, streaming = false, onChunk = nil)
      agent.forceJson = prevForce
      return structuredOut
    except Exception:
      agent.forceJson = prevForce
      raise

proc run*(agent: Agent, prompt: string, images: seq[string] = @[]): Future[string] {.async.} =
  ## Executes a complete agent cycle according to `agent.executionMode` (`emReAct` by default).
  return await execute(agent, prompt, agent.executionMode, images)

proc runStream*(
  agent: Agent,
  prompt: string,
  onChunk: StreamCallback,
  images: seq[string] = @[]
): Future[string] {.async.} =
  ## Executes a complete ReAct cycle while streaming incremental text tokens to `onChunk`.
  return await runReActLoop(agent, prompt, images, streaming = true, onChunk = onChunk)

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

proc runStructuredRaw*(
  agent: Agent,
  prompt: string,
  targetSchema: JsonNode,
  images: seq[string] = @[]
): Future[string] {.async.} =
  let prevSchema = agent.provider.options.responseSchema
  let prevForceJson = agent.forceJson

  agent.provider.options.responseSchema = targetSchema
  agent.forceJson = true
  try:
    let structuredRes = await runReActLoop(
      agent,
      prompt & "\n\nRespond strictly with valid JSON matching this schema:\n" & $targetSchema,
      images = images,
      streaming = false,
      onChunk = nil
    )
    agent.provider.options.responseSchema = prevSchema
    agent.forceJson = prevForceJson
    return structuredRes
  except Exception:
    agent.provider.options.responseSchema = prevSchema
    agent.forceJson = prevForceJson
    raise

proc runStructured*[T](
  agent: Agent,
  prompt: string,
  images: seq[string] = @[]
): Future[T] =
  ## Executes the agent with a strict JSON Schema generated at compile time from `T`,
  ## validates the resulting JSON against the schema, and deserializes it into `T`.
  let targetSchema = schemaForType[T]()
  proc stepImpl(): Future[T] {.async.} =
    let rawReply = await runStructuredRaw(agent, prompt, targetSchema, images)
    return parseStructuredReply[T](rawReply, targetSchema)
  return stepImpl()

proc runStructured*[T](
  agent: Agent,
  targetType: typedesc[T],
  prompt: string,
  images: seq[string] = @[]
): Future[T] =
  ## UFCS-friendly overload (`await agent.runStructured(MyType, prompt)`), mirroring `std/json.to(T)`.
  return runStructured[T](agent, prompt, images)
