## Opt-in behavior binding for the existing agent. No provider queries are made here.
import std/[json, strutils, algorithm, options]
import ./adaptation/selection
import ./core/runtime
import ./providers/base
import ./context/task_assembler
import ./runtime/errors
import ./utils/digest
export selection

type ResultClassifier* = proc(output: string): ObservationKind {.closure.}

proc profileOf*(provider: LLMProvider, protocol = "", snapshot = "",
                configuration = "", quantization = "", engine = ""): ModelProfile =
  if provider == nil: raise newException(ValueError, "A provider is required")
  result.identity = ModelIdentity(provider: provider.providerKind(), model: provider.resolvedModel(),
    endpoint: provider.modelSelectionId(), protocol: protocol, snapshot: snapshot,
    configuration: configuration, settingsDigest: sha256Hex($provider.behaviorSettings()), quantization: quantization, engine: engine)
  result.facts.add CapabilityFact(name: "toolCalling", value: $provider.supportsTools(),
    source: csDeclared, evidence: "adapter")

proc requireBehaviorIdle*(agent: Agent) =
  if agent == nil or agent.session == nil or agent.journal == nil or agent.session.advancingGoal or
      agent.session.isSessionRunBusy or agent.journal.indeterminateActions.len > 0:
    raise newException(ValueError, "Behavior changes require an idle, reconciled session")

proc canonical(node: JsonNode): JsonNode =
  case node.kind
  of JObject:
    var keys: seq[string]
    for key in node.keys: keys.add(key)
    keys.sort()
    result = newJObject()
    for key in keys: result[key] = canonical(node[key])
  of JArray:
    result = newJArray()
    for item in node: result.add(canonical(item))
  else: result = node

proc proposalKey(arguments: string): string =
  try: sha256Hex($canonical(parseJson(arguments)))
  except ValueError: sha256Hex(arguments)

proc configureBehavior*(agent: Agent, policy: AdaptivePolicy, task: TaskProfile,
    profile = ModelProfile(), available = @["standard"], fallback = "standard",
    classify: ResultClassifier = nil): Selection {.discardable.} =
  agent.requireBehaviorIdle()
  let bound = agent.provider
  let model = if profile == ModelProfile(): profileOf(bound) else: profile
  proc matches(a: Agent): bool =
    a.provider == bound and bound != nil and model.identity.provider == bound.providerKind() and
      model.identity.model == bound.resolvedModel() and model.identity.endpoint == bound.modelSelectionId() and
      model.identity.settingsDigest == sha256Hex($bound.behaviorSettings())
  if not matches(agent): raise newException(ValueError, "Profile does not match selected adapter")
  let chosen = selectBehavior(policy, model, task, available, fallback)
  if (chosen.requiredAction.len > 0 or chosen.tools.len > 0) and not bound.supportsTools():
    raise newException(ValueError, "Adapter does not support required tools")
  let identity = chosen.identityKey
  var binding = BehaviorBinding()
  binding.context = proc(a: Agent, request: var DecisionContextRequest) =
    if not matches(a): raise newException(ValueError, "Reattach behavior after provider change")
    if chosen.contextLimit > 0 and (request.maxContextTokens <= 0 or request.maxContextTokens > chosen.contextLimit):
      request.maxContextTokens = chosen.contextLimit
    if chosen.tools.len > 0:
      if request.relevantToolNames.len > 0:
        for name in chosen.tools:
          if name notin request.relevantToolNames:
            raise newException(ValueError, "Task tools conflict with host context filter")
      request.relevantToolNames = chosen.tools
    if chosen.instruction.len > 0:
      request.systemRoleInstruction.add("\n" & chosen.instruction)
  binding.presenting = proc(a: Agent, runId: string, schema: JsonNode) =
    var names: seq[string]
    if schema != nil:
      for spec in schema: names.add(spec{"function","name"}.getStr)
    if chosen.requiredAction.len > 0 and chosen.requiredAction notin names:
      raise newException(ValueError, "Required tool absent from active schema")
    for name in chosen.tools:
      if name notin names: raise newException(ValueError, "Task tool unavailable")
    discard a.journal.emitEvent(jekPolicyDecision, runId = runId, attributes = %*{
      "policy":AdaptationVersion,"rule":chosen.rule,"mode": $chosen.mode,"technique":chosen.technique,
      "identityKey":identity,"decisionDigest":sha256Hex($decisionJson(chosen)),
      "schemaDigest":sha256Hex(if schema == nil: "null" else: $schema),"tools":names})
  binding.afterTurn = proc(a: Agent, runId: string, actions: seq[TurnObservation]): TurnAdvice =
    if chosen.mode != pmReactive: return
    let scope = if a.session.advancingGoalId.len > 0: a.session.advancingGoalId else: runId
    var reminderUsed, performed: bool
    var failures: seq[string]
    for event in a.journal.events:
      if event.kind != jekPolicyDecision or event.attributes{"scope"}.getStr != scope or
          event.attributes{"policy"}.getStr != AdaptationVersion: continue
      case event.attributes{"observation"}.getStr
      of "obProgress":
        if event.attributes{"tool"}.getStr == chosen.requiredAction:
          performed = true
          failures.setLen(0)
      of "obFormatRefusal": failures.add(event.attributes{"proposal"}.getStr)
      of "obFinalMissingAction": reminderUsed = true
      else: discard
    if a.journal.indeterminateActions.len > 0: return TurnAdvice(suspension: "tool_outcome_unknown")
    if actions.len == 0 and chosen.requiredAction.len > 0 and not performed:
      let reaction = react(chosen.mode, obFinalMissingAction, reminderUsed = reminderUsed)
      discard a.journal.emitEvent(jekPolicyDecision, runId = runId, attributes = %*{
        "policy":AdaptationVersion,"scope":scope,"observation": $obFinalMissingAction,"reaction": $reaction})
      if reaction == arSuspend: return TurnAdvice(suspension: "required_action_unobserved")
      return TurnAdvice(reminder: "The required action has no confirmed result. Use the structured " &
        chosen.requiredAction & " tool if permitted, or explain the blocking condition.")
    for action in actions:
      let obs =
        if action.state == asDenied:
          (if action.error == ekValidation: obFormatRefusal else: obDenied)
        elif action.state != asCompleted: obUnknown
        elif action.call.name == chosen.requiredAction and classify != nil: classify(action.output)
        else: obProgress
      let key = sha256Hex(action.call.name & "\x00" & proposalKey(action.call.arguments))
      let reaction = react(chosen.mode, obs, repeated = key in failures)
      if obs == obFormatRefusal: failures.add(key)
      elif obs == obProgress and action.call.name == chosen.requiredAction: failures.setLen(0)
      discard a.journal.emitEvent(jekPolicyDecision, runId = runId, attributes = %*{
        "policy":AdaptationVersion,"scope":scope,"observation": $obs,"reaction": $reaction,
        "proposal":key,"tool":(if action.error == ekSecurity: "" else: action.call.name),"observedAction":action.actionId})
      if reaction == arSuspend: result.suspension = "review_" & $obs
  agent.session.setFact(BehaviorFact, sha256Hex($decisionJson(chosen)))
  agent.behavior = binding
  result = chosen

proc disableBehavior*(agent: Agent) =
  ## Explicit host decision between runs. Provider and tool ledgers are untouched.
  agent.requireBehaviorIdle()
  agent.session.setFact(BehaviorFact, "")
  agent.behavior = nil

proc observedTask*(agent: Agent, task: TaskProfile, previousRun: string): TaskProfile =
  ## The host identifies the preceding run. Only a recorded repeated refusal
  ## qualifies as a condition for a subsequent idle selection.
  agent.requireBehaviorIdle()
  result = task
  var terminal, repeat: bool
  for event in agent.journal.events:
    if event.runId != previousRun: continue
    if event.kind == jekRunCompleted: terminal = true
    if event.kind == jekPolicyDecision and event.attributes{"policy"}.getStr == AdaptationVersion and
        event.attributes{"tool"}.getStr == task.requiredAction and
        event.attributes{"observation"}.getStr == $obFormatRefusal and
        event.attributes{"reaction"}.getStr == $arSuspend: repeat = true
  if not terminal: raise newException(ValueError, "Completed run receipt required")
  if repeat: result.facts.add TaskFact(name: "repeatedRefusal", value: "true", source: tsObserved)

proc experience*(agent: Agent, runId, sourceSha, taskId: string): JsonNode =
  ## Allowlist projection for offline evaluation. Financial and cache absence stays null.
  var events = newJArray()
  for event in agent.journal.events:
    if event.runId != runId: continue
    var row = %*{"id":event.eventId,"kind": $event.kind,"ms":event.durationMs,
      "actionId":event.actionId,"manifest":event.manifestId}
    for key in ["policy","mode","rule","identityKey","decisionDigest","schemaDigest","proposal",
        "observation","reaction","estimatedPromptTokens","schemaBytes","finishReason","errorKind","status"]:
      if event.attributes.hasKey(key): row[key] = event.attributes[key]
    if event.kind == jekInferenceCompleted:
      row["tokens"] = if event.usage.isReported: %event.usage.totalTokens else: newJNull()
      row["cacheTokens"] = if event.usage.cacheTokens > 0: %event.usage.cacheTokens else: newJNull()
    events.add(row)
  %*{"version":1,"sourceSha":sourceSha,"session":agent.session.sessionId,"taskId":taskId,
     "runId":runId,"cost":newJNull(),"events":events}
