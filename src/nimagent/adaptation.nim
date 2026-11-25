## Opt-in behavior binding for the existing agent. No provider queries are made here.
import std/[json, algorithm, sets, tables]
import ./adaptation/[selection, correction]
import ./core/[runtime, run_result]
import ./providers/base
import ./context/task_assembler
import ./runtime/errors
import ./messages
import ./utils/digest
export selection, correction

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

proc remaining(reg: ProviderSendRegistry): int =
  if reg == nil or reg.maxPosts == 0: -1 else: max(0,reg.maxPosts - reg.reservedCount)

proc diagnoseAction(item: TurnObservation, required: string, legacy: ResultClassifier,
    hook: DiagnosticHook): Diagnosis =
  if item.state == asDenied:
    if item.error == ekValidation:
      let code = if item.diagnosticCode.len > 0: item.diagnosticCode else: "invalid_arguments"
      return observation(ofContract, code, efNone, (if code == "wrong_tool": ccUseInterface else: ccFixFormat), osDispatch)
    return observation(ofSecurity, item.diagnosticCode, efNone, ccStop, osDispatch)
  if item.state != asCompleted: return observation(ofUnknown,"unknown_effect",efUnknown,ccReconcile)
  if hook != nil: return hook(item.call.name,item.output)
  if legacy != nil and item.call.name == required:
    case legacy(item.output)
    of obDenied: return observation(ofSecurity,"permission_denied",efNone,ccStop)
    of obFormatRefusal: return observation(ofContract,"invalid_arguments",efNone,ccFixFormat)
    of obUnknown, obFinalMissingAction: return observation(ofUnknown,"unknown_effect",efUnknown,ccReconcile)
    of obProgress: discard
  observation(ofState,"tool_completed",efObserved,ccContinue)

proc configureBehavior*(agent: Agent, policy: AdaptivePolicy, task: TaskProfile,
    profile = ModelProfile(), available = @["standard"], fallback = "standard",
    classify: ResultClassifier = nil, diagnose: DiagnosticHook = nil): Selection {.discardable.} =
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
  var binding = BehaviorBinding(compactContext: chosen.tools.len == 0 and chosen.instruction.len == 0)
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
    let instruction = if a.presentation == nil: chosen.instruction
                      else: a.presentation.fragment("adaptation","adaptation.instruction",chosen.instruction)
    if instruction.len > 0: request.systemRoleInstruction.add("\n" & instruction)
  binding.presenting = proc(a: Agent, runId: string, schema: JsonNode) =
    var names: seq[string]
    if schema != nil:
      for spec in schema: names.add(spec{"function","name"}.getStr)
    a.behavior.presentedTools = names
    if chosen.requiredAction.len > 0 and chosen.requiredAction notin names:
      raise newException(ValueError, "Required tool absent from active schema")
    for name in chosen.tools:
      if name notin names: raise newException(ValueError, "Task tool unavailable")
    discard a.journal.emitEvent(jekPolicyDecision, runId = runId, attributes = %*{
      "policy":AdaptationVersion,"rule":chosen.rule,"mode": $chosen.mode,"technique":chosen.technique,
      "identityKey":identity,"decisionDigest":sha256Hex($decisionJson(chosen)),
      "schemaDigest":sha256Hex(if schema == nil: "null" else: $schema),"tools":names})
  if chosen.mode == pmReactive:
    binding.assessResult = proc(a: Agent, runId: string, item: TurnObservation): Diagnosis =
      # Consult the host decoder once, while the journal action is still in flight.
      # A crash or unknown effect stays reconcilable via the existing action ledger.
      try:
        result = diagnoseAction(item, chosen.requiredAction, classify, diagnose)
      except CatchableError:
        result = observation(ofUnknown,"unreadable_result",efUnknown,ccReconcile)
      if decideCorrection(result,CorrectionContext()).action == ccReconcile:
        discard a.journal.emitEvent(jekPolicyDecision,runId=runId,attributes= %*{
          "policy":AdaptationVersion,"observedAction":item.actionId,"code":result.code,
          "source": $result.source,"family": $result.family,"effect": $efUnknown,"reaction": $ccReconcile})
        raise newException(ToolOutcomeUnknownError,"Reconcile action " & item.actionId & " before another attempt")
  binding.verifierResult = proc(a: Agent, runId, status: string, refs: seq[string]) =
    let d = if status == "clarification": observation(ofBusiness,"missing_information",efObserved,ccClarify,osVerifier)
            else: verificationDiagnosis(status == "passed",status != "unverifiable", status == "partial")
    let digest = sha256Hex($(%refs))
    var lastVerdict = ""
    for event in a.journal.events:
      if event.kind == jekPolicyDecision and event.attributes{"scope"}.getStr == a.session.advancingGoalId and
          event.attributes{"source"}.getStr == $osVerifier:
        lastVerdict = event.attributes{"code"}.getStr
    let progress = d.correction == ccComplete or (status == "partial" and refs.len > 0 and lastVerdict != d.code)
    discard a.journal.emitEvent(jekPolicyDecision,runId=runId,attributes= %*{
      "policy":AdaptationVersion,"scope":a.session.advancingGoalId,"family": $d.family,"source": $d.source,
      "effect": $d.effect,"code":d.code,"reaction": $d.correction,"proofDigest":digest,"progress":progress})
  binding.afterTurn = proc(a: Agent, runId: string, actions: seq[TurnObservation]): TurnAdvice =
    if chosen.mode != pmReactive: return
    let scope = if a.session.advancingGoalId.len > 0: a.session.advancingGoalId else: runId
    if a.journal.indeterminateActions.len > 0: return TurnAdvice(suspension: "tool_outcome_unknown", resumeCondition:resumeCondition(ccReconcile))
    var reminderUsed, performed: bool
    var evidence, delivered: HashSet[string]
    var failures: CountTable[string]
    var withoutProgress, feedbackCount: int
    for event in a.journal.events:
      let attrs = event.attributes
      if event.kind != jekPolicyDecision or attrs{"scope"}.getStr != scope: continue
      if attrs{"policy"}.getStr == "nimagent/adaptation/1":
        if attrs{"observation"}.getStr == "obFinalMissingAction": reminderUsed = true
        if attrs{"observation"}.getStr == "obProgress" and attrs{"tool"}.getStr == chosen.requiredAction:
          performed = true
        continue
      if attrs{"policy"}.getStr != AdaptationVersion: continue
      if attrs{"requiredAction"}.getStr == chosen.requiredAction and attrs{"performed"}.getBool: performed = true
      if attrs{"source"}.getStr == $osVerifier and attrs{"reaction"}.getStr == $ccRevise:
        performed = false
      if attrs{"code"}.getStr == "missing_action": reminderUsed = true
      let ev = attrs{"evidence"}.getStr
      if ev.len > 0: evidence.incl(ev)
      if attrs{"progress"}.getBool:
        failures.clear()
        withoutProgress = 0
        delivered.clear()
      if attrs{"failedAttempt"}.getBool:
        failures.inc(attrs{"signature"}.getStr)
        inc withoutProgress
      if attrs{"feedbackBytes"}.getInt > 0:
        delivered.incl(attrs{"code"}.getStr)
        inc feedbackCount

    let sends = remaining(a.session.providerSends)
    let toolsLeft = remaining(a.toolCallBudget)
    if actions.len == 0:
      if chosen.requiredAction.len == 0 or performed: return
      let hint = correctiveHint(CorrectiveDecision(action:ccUseInterface))
      let limited = sends == 0 or toolsLeft == 0
      let ask = not reminderUsed and not limited
      discard a.journal.emitEvent(jekPolicyDecision,runId=runId,attributes= %*{
        "policy":AdaptationVersion,"scope":scope,"family": $ofBusiness,"code":"missing_action",
        "effect": $efNone,"source": $osRuntime,"reaction":(if ask: $ccUseInterface elif limited: $ccReportLimit else: $ccClarify),
        "feedbackBytes":(if ask: hint.len else: 0),"remainingSends":sends,"remainingTools":toolsLeft})
      if ask: return TurnAdvice(reminder:hint)
      if sends == 0: return TurnAdvice(suspension: RunCodeProviderSendExhausted, resumeCondition:resumeCondition(ccReportLimit))
      if toolsLeft == 0: return TurnAdvice(suspension: "tool_call_budget_exhausted", resumeCondition:resumeCondition(ccReportLimit))
      return TurnAdvice(suspension:"required_action_unobserved", resumeCondition:resumeCondition(ccClarify))
    var pending = -1
    var rows: seq[JsonNode]
    for item in actions:
      let d = if item.state == asDenied: diagnoseAction(item,chosen.requiredAction,classify,diagnose)
              else: item.diagnosis
      let isRequired = item.call.name == chosen.requiredAction
      let ev = if d.evidence.len > 0: sha256Hex(item.call.name & "\x00" & d.evidence) else: ""
      let progress = d.effect == efApplied or (d.effect == efObserved and ev.len > 0 and not evidence.containsOrIncl(ev))
      if progress:
        failures.clear()
        withoutProgress = 0
        delivered.clear()
      let signature = sha256Hex(chosen.technique & "\x00" & item.call.name & "\x00" & proposalKey(item.call.arguments) & "\x00" & d.code)
      let decision = decideCorrection(d, CorrectionContext(identicalRefusals:failures[signature],
        failuresWithoutProgress:withoutProgress, remainingSends:sends, remainingTools:toolsLeft))
      let failed = d.correction in {ccFixFormat,ccRead,ccRefresh,ccClarify,ccRevise,ccUseInterface}
      if failed:
        failures.inc(signature)
        inc withoutProgress
      let row = %*{"policy":AdaptationVersion,"scope":scope,"requiredAction":chosen.requiredAction,
        "performed":isRequired and (d.effect in {efApplied,efObserved} or d.code == "no_change"),
        "family": $d.family,"code":d.code,"effect": $d.effect,"source": $d.source,
        "evidence":ev,"progress":progress,"failedAttempt":failed,"signature":signature,
        "observedAction":item.actionId,"tool":(if d.family == ofSecurity: "" else: item.call.name),
        "reaction": $decision.action,"reason":decision.reason,"identicalPrior":decision.context.identicalRefusals,
        "remainingSends":sends,"remainingTools":toolsLeft,"feedbackBytes":0}
      rows.add(row)
      if decision.suspend:
        # A benign sibling cannot override a denial or an unknown effect.
        if result.suspension.len == 0 or (d.family == ofSecurity and result.suspension != "tool_outcome_unknown"):
          result.suspension = decision.reason
          result.resumeCondition = resumeCondition(decision.action)
        if decision.action == ccReconcile:
          result.suspension = "tool_outcome_unknown"
          result.resumeCondition = resumeCondition(ccReconcile)
      elif not policy.minimalFeedback and feedbackCount < 3 and d.code notin delivered and sends != 0:
        let hint = correctiveHint(decision)
        if hint.len > 0 and pending < 0:
          result.reminder = hint
          pending = rows.high
    if result.suspension.len > 0: result.reminder = ""
    elif pending >= 0: rows[pending]["feedbackBytes"] = %result.reminder.len
    for row in rows:
      discard a.journal.emitEvent(jekPolicyDecision,runId=runId,attributes=row)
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
  result.facts = @[]
  for fact in task.facts:
    if fact.name != "repeatedRefusal": result.facts.add(fact)
  var terminal, repeat: bool
  for event in agent.journal.events:
    if event.runId != previousRun: continue
    if event.kind == jekRunCompleted: terminal = true
    if event.kind == jekPolicyDecision and event.attributes{"policy"}.getStr == AdaptationVersion and
        event.attributes{"tool"}.getStr == task.requiredAction and
        event.attributes{"reason"}.getStr == "stagnation": repeat = true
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
        "observation","family","code","effect","source","reaction","feedbackBytes","observedAction","reason","estimatedPromptTokens","schemaBytes","finishReason","errorKind","status"]:
      if event.attributes.hasKey(key): row[key] = event.attributes[key]
    if event.kind in {jekInferenceFailed,jekRunFailed,jekRunCompleted} and event.attributes{"code"}.getStr.len > 0:
      let d = executionDiagnosis(event.attributes{"code"}.getStr)
      if d.family == ofExecution:
        row["family"] = %($d.family)
        row["reaction"] = %($d.correction)
    if event.kind == jekInferenceCompleted:
      row["tokens"] = if event.usage.hasCounter(ucTotal): %event.usage.totalTokens else: newJNull()
      row["cacheTokens"] = if event.usage.cacheTokens > 0: %event.usage.cacheTokens else: newJNull()
    events.add(row)
  %*{"version":1,"sourceSha":sourceSha,"session":agent.session.sessionId,"taskId":taskId,
     "runId":runId,"cost":newJNull(),"events":events}
