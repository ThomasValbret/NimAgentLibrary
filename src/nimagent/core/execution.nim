## nimagent - Core Agent Execution Strategies
## ==========================================
## Orchestrates `Session`, `ContextBuilder` (budgeted turn window + `ContextManifest`),
## `Compaction` (80% trigger -> 60% target, non-destructive), dual-representation tool
## artifacts + session-scoped auto `artifactRead` (without mutating shared `ToolRegistry`),
## and `ExecutionJournal` operational events (`sessionId`, `runId`, `actionId`, checkpoints).
## Propagates `StorageError` explicitly whenever a durable `StorageBackend` fails.

import ../adaptation/correction
import ../cognition/[metacognition, postures]
import ./features
import ../utils/digest
import ../utils/provider_send_registry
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
import ../tools/[registry, composition_contract, result_observation]
import ../runtime/errors
import ../runtime/[journal, session_lifecycle]
when not NimAgentNoNetwork:
  import ../utils/http_compat
import ../validation/[json_schema, strict_json]
import ../normalization/[normalizer, final_output]
import ./config
import ./runtime
import ./security
import ./run_result
import std/[strutils, tables, options, json, algorithm]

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
    diagnosticCode*, denialStage*: string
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
  not agent.toolPaused(ArtifactReadToolName) and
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
        if agent.toolPaused(name): continue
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


proc readObservationKeys(agent: Agent, observations: seq[TurnObservation],
    strict = false): seq[string] =
  ## Exact read-only output digests, not semantic equivalence. Ignore request
  ## IDs, argument variation and duplicate observations within a turn.
  if observations.len notin 1..128 or agent.tools == nil: return
  for item in observations:
    if item.state != asCompleted or not agent.tools.hasTool(item.call.name) or
        agent.tools.getTool(item.call.name).effectClass() != teReadOnly or
        item.output.len > 1_048_576 or
        (strict and (item.error != ekNone or item.followupFailed)):
      return @[]
    let key = sha256Hex($item.call.name.len & ":" & item.call.name & item.output)
    if key notin result: result.add(key)
  result.sort()

proc readObservationSignature(agent: Agent, observations: seq[TurnObservation]): string =
  let keys = readObservationKeys(agent, observations)
  if keys.len > 0: result = sha256Hex(keys.join(""))

type EffortReadState = object
  seen: seq[string]
  withoutProgress: int
  saturated: bool

proc observeEffortReads(state: var EffortReadState, keys: seq[string]) =
  ## Bounded run-local progress tracker. A mixed/non-read/failed turn may
  ## change the world: discard the old comparison. Saturation disables the
  ## heuristic rather than evicting facts and manufacturing progress.
  if keys.len == 0:
    state = EffortReadState()
    return
  if state.saturated: return
  var fresh = false
  for key in keys:
    if key notin state.seen:
      if state.seen.len >= 512:
        state = EffortReadState(saturated:true)
        return
      state.seen.add(key)
      fresh = true
  if fresh: state.withoutProgress = 0
  else: state.withoutProgress = min(2, state.withoutProgress + 1)

proc effortReadHint(state: EffortReadState): string =
  if state.withoutProgress == 1 and not state.saturated:
    "The latest read-only results contain no new observations. Change the information need or strategy; do not repeat the same reads without new grounds. Answer if sufficient, or identify the remaining gap."
  else: ""

proc metaObservation(agent: Agent, observations: seq[TurnObservation]): MetaObservation =
  ## Do not infer success, denial, or contradiction from prose tool output.
  if agent.journal.indeterminateActions.len > 0:
    return MetaObservation(trigger:mtUnresolved,signature:"unresolved")
  for item in observations:
    if item.state notin {asCompleted,asDenied,asFailed}:
      return MetaObservation(trigger:mtUnresolved,signature:"unresolved")
  for item in observations:
    if item.state in {asDenied,asFailed} and item.error == ekSecurity:
      return MetaObservation(trigger:mtAuthorityDenied,signature:"authority")
  for item in observations:
    if item.state == asDenied and item.diagnosticCode == "tool_call_budget_exhausted":
      return MetaObservation(trigger:mtBudget,signature:"budget")
  if observations.len notin 1..128: return
  var keys: seq[string]
  var trigger = mtNone
  # Only an entirely non-executed argument-repair batch gets an attempt
  # identity. A successful sibling or failed effect must not buy another retry.
  var repairOnly = true
  for item in observations:
    if item.state != asDenied or item.error != ekValidation or item.denialStage != "argument_contract":
      repairOnly = false
  for item in observations:
    if item.state == asDenied and item.error == ekValidation:
      trigger = mtContractFailure
    elif item.state in {asFailed,asDenied} and trigger != mtContractFailure:
      trigger = mtKnownFailure
    if item.state in {asDenied,asFailed}:
      # Only no-effect argument-contract denials may be distinguished by the
      # actual correction attempt. Never expose this signature or hash private
      # arguments into the journal; the controller also caps changing failures.
      let attempt = if repairOnly and item.call.arguments.len <= 65536:
          sha256Hex(item.call.arguments) else: ""
      keys.add(sha256Hex($item.call.name.len & ":" & item.call.name &
        ":" & $item.error & ":" & item.diagnosticCode & ":" & item.denialStage & ":" & attempt))
  if trigger != mtNone:
    # A completed sibling does not erase a refusal, but do not claim a failed
    # effect is a safe retry. Repeated failure is a bounded stopping signal.
    keys.sort()
    return MetaObservation(trigger:trigger,signature:sha256Hex(keys.join("")))
  let signature = readObservationSignature(agent,observations)
  if signature.len > 0:
    return MetaObservation(trigger:mtRepeatedRead,signature:signature)


proc finalizationRemaining(reg: ProviderSendRegistry): int =
  ## A conservative snapshot including explicit provider-wide ancestors.
  ## Reservations still happen through the authoritative registry.
  result = -1
  var current = reg
  var depth = 0
  while current != nil:
    inc depth
    if depth > 64: return 0
    if current.maxPosts > 0:
      let left = max(0,current.maxPosts-current.reservedCount())
      result = if result < 0: left else: min(result,left)
    current = current.parent

proc remainingEffortPosts(agent: Agent): int =
  result = finalizationRemaining(agent.session.providerPosts)
  let providerPosts = if agent.provider == nil: -1 else: finalizationRemaining(agent.provider.sendRegistry)
  if providerPosts >= 0:
    result = if result < 0: providerPosts else: min(result, providerPosts)

proc boundedEffortOptions(options: GenerationOptions, postsLeft, preserve: int): GenerationOptions =
  ## Limit retry attempts so a known finite POST ceiling leaves the requested
  ## number of slots. Still only an advisory snapshot; reservations are atomic
  ## in the existing registry, and shared work may consume the remainder.
  result = options
  if postsLeft >= 0:
    result.maxRetries = min(result.maxRetries, max(0, postsLeft - preserve - 1))

proc effortFinalization(lastStep: bool, inferences, posts, tools: int,
    stalled, batchRefused, hasWork: bool): CognitiveFinalizationDecision =
  if not hasWork or inferences == 0 or posts == 0: return
  if tools == 0 or batchRefused:
    result.reason = if batchRefused: "tool_batch_limit" else: "tool_limit"
  elif stalled:
    result.reason = "read_stagnation"
  elif lastStep:
    result.reason = "step_limit"
  elif inferences == 1:
    result.reason = "inference_limit"
  elif posts == 1:
    result.reason = "post_limit"
  if result.reason.len > 0: result.mode = cfmReport

proc settledFinalizationActions(agent: Agent, observations: seq[TurnObservation]): seq[string] =
  if observations.len notin 1..128 or agent.journal == nil or
      agent.journal.indeterminateActions.len > 0: return
  for item in observations:
    if item.state != asCompleted or item.error != ekNone or item.followupFailed or
        item.actionId.len == 0: return @[]
    result.add(item.actionId)

include ./private/execution_dispatch

proc probePendingEffect*(agent: Agent, actionId: string, sessionOwner = ""): EffectProbeResult =
  ## Host-only probe. A verified effect is not yet a verified business step.
  ## Retain the pending action until a procedure or the explicit host
  ## reconciliation commits its progress. Never dispatch the effect again.
  if agent == nil or agent.journal == nil:
    raise newException(ValueError, "Effect probing requires a journal")
  let owner = if sessionOwner.len > 0: sessionOwner else: newProviderSendId("probe")
  if not tryAcquireSessionRun(agent.session, owner):
    raise newException(ValueError, "Effect probing requires ownership of the session")
  defer: releaseSessionRun(agent.session, owner)
  if not agent.journal.actions.hasKey(actionId):
    raise newException(ValueError, "Unknown action")
  let rec = agent.journal.actions[actionId]
  if rec.state != asStartedIndeterminate or rec.idempotencyKey.len == 0:
    raise newException(ValueError, "No pending invocation")
  if rec.effectClass == "teOpaque" or rec.effectContractId.len == 0:
    return EffectProbeResult(state: epsUnknown, evidence: "No destination-specific proof contract")
  if not agent.tools.hasTool(rec.toolName): return EffectProbeResult(state: epsUnknown)
  let tool = agent.tools.getTool(rec.toolName)
  if tool.effectProbe == nil or tool.effectContractId != rec.effectContractId:
    return EffectProbeResult(state: epsUnknown)
  let args = parseJson(rec.effectArguments)
  if tool.schema != nil and tool.schema.kind == JObject and tool.schema.len > 0 and
      validateToolArguments(args, tool.schema).len > 0:
    return EffectProbeResult(state: epsUnknown)
  if tool.authorizeArgs != nil and tool.authorizeArgs(args).len > 0:
    return EffectProbeResult(state: epsUnknown)
  if agent.mandateRequired and (not agent.security or agent.mandateCheck == nil):
    return EffectProbeResult(state: epsUnknown)
  if agent.mandateCheck != nil and not agent.mandateCheck(agent, rec.toolName, args).allowed:
    return EffectProbeResult(state: epsUnknown)
  if rec.effectConfirmed:
    return EffectProbeResult(state: (if rec.effectOutcome == "epsAbsent": epsAbsent else: epsPresent), evidence: rec.effectEvidence)
  let ctx = ToolInvocationContext(traceId: rec.traceId, actionId: rec.actionId,
    intentSeq: rec.intentSeq, idempotencyKey: rec.idempotencyKey, attempt: 1,
    preparedWitness: (if rec.effectWitness.len > 0: parseJson(rec.effectWitness) else: nil))
  try:
    if rec.effectSkipped:
      result = EffectProbeResult(state: epsAbsent, evidence: "Native invocation skipped by durable preflight")
    else: result = tool.effectProbe(ctx, args)
  except CatchableError:
    result = EffectProbeResult(state: epsUnknown)
  if result.evidence.strip().len == 0: result.state = epsUnknown
  discard agent.journal.emitEvent(jekToolEffectProbed, runId = rec.runId,
    actionId = actionId, attributes = %*{"state": $result.state, "proof": result.evidence})
  if result.state == epsPresent or (rec.effectSkipped and result.state == epsAbsent):
    if not rec.effectRecorded:
      discard agent.journal.emitEvent(jekToolEffectRecorded, runId = rec.runId,
        actionId = actionId, attributes = %*{"recovered": true, "proof": result.evidence})
    discard agent.journal.emitEvent(jekToolEffectConfirmed, runId = rec.runId,
      actionId = actionId, attributes = %*{"proof": result.evidence, "state": $result.state})

proc pendingEffectsNeedReconciliation(agent: Agent, sessionOwner: string): bool =
  if agent.journal != nil:
    for act in agent.journal.indeterminateActions():
      if act.effectContractId.len > 0 or act.effectClass == "teOpaque":
        discard agent.probePendingEffect(act.actionId, sessionOwner)
        result = true

include ./private/execution_loops
include ./private/execution_entrypoints
