## Executable cognitive methods for explicitly structured host inputs.
## Reuses Procedure / TaskState / runTask; no nested agent loop or model call.
import std/[json, options, strutils, sets]
import ../utils/async_compat
import ../core/[procedure, task_runtime, runtime]
import ./catalog

const
  MaxCognitiveItems* = 64
  MaxCognitiveAtomBytes* = 256
  MaxCognitiveInputBytes* = 128 * 1024
  CognitiveProcedureVersion* = 1
  CognitiveProcedureSteps* = 4 ## Three verified stages plus completion turn.
  InputKey = "cognitive_input_sha256"
  ResultKey = "cognitive_result"
  AuditKey = "cognitive_audited"

type
  CognitiveProcedure* = ref object
    kind: CognitiveMethod
    recipe: Procedure

  DeductionRule* = object
    id*, conclusion*: string
    premises*: seq[string]

  DependencyItem* = object
    id*: string
    requires*: seq[string]

  CognitiveObservation* = object
    id*, value*, evidenceRef*: string

  CognitivePrediction* = object
    observationId*, value*: string

  CognitiveHypothesis* = object
    id*: string
    predictions*: seq[CognitivePrediction]

  CognitiveCriterion* = object
    id*, expected*, observed*, evidenceRef*: string
    available*: bool

proc checkedText(value: string) =
  if value.len == 0 or value.len > MaxCognitiveAtomBytes or value != value.strip:
    raise newException(ValueError, "Expected bounded nonempty cognitive input")
  for ch in value:
    if ord(ch) < 32 or ord(ch) == 127:
      raise newException(ValueError, "Control character in cognitive input")

proc checkCount(count: int, allowEmpty = false) =
  if count > MaxCognitiveItems or (count == 0 and not allowEmpty):
    raise newException(ValueError, "Invalid cognitive collection size")

proc uniqueId(seen: var HashSet[string], id: string) =
  checkedText(id)
  if seen.containsOrIncl(id): raise newException(ValueError, "Duplicate cognitive identifier")

proc stringsNode(values: openArray[string]): JsonNode =
  checkCount(values.len, true)
  var seen = initHashSet[string]()
  result = newJArray()
  for value in values:
    uniqueId(seen,value)
    result.add(%value)

proc deduct(input: JsonNode): JsonNode =
  var known = initHashSet[string]()
  let derived = newJArray()
  for fact in input["facts"]:
    known.incl(fact.getStr)
  # Positive, finite Horn rules: each productive pass adds a new conclusion.
  # At most the number of rules can add distinct facts.
  for round in 0..<input["rules"].len:
    var changed = false
    for rule in input["rules"]:
      let conclusion = rule["conclusion"].getStr
      if conclusion in known: continue
      var applies = true
      for premise in rule["premises"]:
        if premise.getStr notin known: applies = false
      if applies:
        known.incl(conclusion)
        derived.add(%*{"fact":conclusion,"rule":rule["id"],"premises":rule["premises"]})
        changed = true
    if not changed: break
  let query = input["query"].getStr
  let entailed = query in known
  %*{"method":"deduction","status":(if entailed: "entailed" else: "not_entailed"),
    "query":query,"given_facts":input["facts"],"derivations":derived}

proc decompose(input: JsonNode): JsonNode =
  var scheduled = initHashSet[string]()
  let waves = newJArray()
  let items = input["items"]
  for round in 0..<items.len:
    var ready: seq[string]
    for item in items:
      let id = item["id"].getStr
      if id in scheduled: continue
      var satisfied = true
      for dependency in item["requires"]:
        if dependency.getStr notin scheduled: satisfied = false
      if satisfied: ready.add(id)
    if ready.len == 0: break
    waves.add(%ready)
    for id in ready: scheduled.incl(id)
  var blocked: seq[string]
  for item in items:
    if item["id"].getStr notin scheduled: blocked.add(item["id"].getStr)
  %*{"method":"decomposition","status":(if blocked.len == 0: "ordered" else: "cycle_or_blocked"),
    "waves":waves,"blocked":blocked}

proc abduct(input: JsonNode): JsonNode =
  let assessments = newJArray()
  var leading: seq[string]
  var bestMatches = 0
  for candidate in input["hypotheses"]:
    var matched, contradicted, unobserved, unexplained: seq[string]
    var predicted = initHashSet[string]()
    for prediction in candidate["predictions"]:
      let id = prediction["observation_id"].getStr
      predicted.incl(id)
      var found = false
      for observation in input["observations"]:
        if observation["id"].getStr != id: continue
        found = true
        if observation["value"].getStr == prediction["value"].getStr:
          matched.add(id)
        else: contradicted.add(id)
        break
      if not found: unobserved.add(id)
    for observation in input["observations"]:
      if observation["id"].getStr notin predicted: unexplained.add(observation["id"].getStr)
    let id = candidate["id"].getStr
    assessments.add(%*{"id":id,"matched":matched,"contradicted":contradicted,
      "unobserved":unobserved,"unexplained":unexplained})
    # Never prefer a contradicted candidate or invent a posterior probability.
    if contradicted.len == 0 and matched.len > 0:
      if matched.len > bestMatches:
        bestMatches = matched.len
        leading = @[id]
      elif matched.len == bestMatches:
        leading.add(id)
  let status = if leading.len == 0: "unresolved"
               elif leading.len == 1: "leading_hypothesis"
               else: "ambiguous"
  %*{"method":"abduction","status":status,"leading":leading,
    "assessments":assessments,"observations":input["observations"]}

proc verifyCriteria(input: JsonNode): JsonNode =
  let assessments = newJArray()
  var contradicted, unknown = false
  for criterion in input["criteria"]:
    let available = criterion["available"].getBool
    let matches = available and criterion["expected"] == criterion["observed"]
    let status = if not available: "unverified"
                 elif matches: "supported"
                 else: "contradicted"
    if not available: unknown = true
    elif not matches: contradicted = true
    assessments.add(%*{"id":criterion["id"],"status":status,
      "expected":criterion["expected"],"observed":criterion["observed"],
      "evidence_ref":criterion["evidence_ref"]})
  let status = if contradicted: "contradicted"
               elif unknown: "unverified"
               else: "supported"
  %*{"method":"verification","status":status,"criteria":assessments}

proc buildCognitiveProcedure(kind: CognitiveMethod, input: JsonNode,
    evaluate: proc(input: JsonNode): JsonNode {.closure.}): CognitiveProcedure =
  # The host-provided structured input is copied and bound to the procedure ID.
  # The runtime persists only the verified stages and their observations.
  let serialized = $input
  if serialized.len > MaxCognitiveInputBytes:
    raise newException(ValueError, "Cognitive input exceeds total byte ceiling")
  let sealed = parseJson(serialized)
  let digest = sha256Hex(serialized)
  let recipeId = "cognitive." & $kind & "." & digest
  proc stateError(view: TaskStateView, baseDir: string): Option[string] =
    if view.procedureId != recipeId or view.procedureVersion != CognitiveProcedureVersion:
      return some("Cognitive input or procedure revision changed")
    let ordered = ["bind_inputs","evaluate","audit"]
    if view.stepAttempts.len != 0 or view.budget.inferenceAttempts != 0 or
        view.budget.inferencesUsed != 0:
      return some("Unexpected tool or inference attempt in structured computation")
    if view.verifiedSteps.len > ordered.len:
      return some("Unexpected cognitive steps")
    for i, step in view.verifiedSteps:
      if step != ordered[i]: return some("Invalid cognitive stage order")
    if view.isStepVerified("bind_inputs"):
      if view.getObservationStr(InputKey) != digest:
        return some("Cognitive input fingerprint mismatch")
    elif view.hasObservation(InputKey):
      return some("Unbound cognitive input")
    if view.isStepVerified("evaluate"):
      if view.getObservation(ResultKey) != evaluate(sealed):
        return some("Cognitive result does not match the bound inputs")
    elif view.hasObservation(ResultKey):
      return some("Unverified cognitive result")
    if view.isStepVerified("audit"):
      if not view.getObservationBool(AuditKey):
        return some("Cognitive audit missing")
    elif view.hasObservation(AuditKey):
      return some("Premature cognitive audit")
    none(string)

  let steps = @[
    newProcedureStep("bind_inputs","Bind the finite structured input",
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("bind_inputs"),
      verify = proc(v: TaskStateView, last: Option[StepAttemptRecord]): StepCheckOutcome =
        let invalid = stateError(v,"")
        if invalid.isSome: return failCheckOutcome(invalid.get)
        passOutcome("Cognitive input bound", observations = %*{"cognitive_input_sha256":digest},
          criterion = "cognitive_input_bound", proofVersion = digest)),
    newProcedureStep("evaluate","Compute the method-specific result",
      isApplicable = proc(v: TaskStateView): bool = v.isStepVerified("bind_inputs"),
      verify = proc(v: TaskStateView, last: Option[StepAttemptRecord]): StepCheckOutcome =
        let invalid = stateError(v,"")
        if invalid.isSome: return failCheckOutcome(invalid.get)
        passOutcome("Bounded cognitive computation", observations = %*{"cognitive_result":evaluate(sealed)},
          criterion = "cognitive_computation")),
    newProcedureStep("audit","Recompute and compare the structured result",
      isApplicable = proc(v: TaskStateView): bool = v.isStepVerified("evaluate"),
      verify = proc(v: TaskStateView, last: Option[StepAttemptRecord]): StepCheckOutcome =
        let invalid = stateError(v,"")
        if invalid.isSome: return failCheckOutcome(invalid.get)
        passOutcome("Result matches the bound computation", observations = %*{"cognitive_audited":true},
          criterion = "cognitive_result_consistency"))]
  let complete = proc(v: TaskStateView): StepCheckOutcome =
    let invalid = stateError(v,"")
    if invalid.isSome: return failCheckOutcome(invalid.get)
    if not v.isStepVerified("audit"): return failCheckOutcome("Cognitive audit not completed")
    let computed = v.getObservation(ResultKey)
    let status = computed["status"].getStr
    # Successful computation is distinct from a positive business conclusion.
    var business = none(bool)
    case kind
    of cgmDeduction: business = if status == "entailed": some(true) else: none(bool)
    of cgmDecomposition: business = some(status == "ordered")
    of cgmVerification:
      if status == "supported": business = some(true)
      elif status == "contradicted": business = some(false)
    else: discard
    passOutcome("Cognitive result: " & status, businessPassed = business,
      criterion = "cognitive_result_consistency")
  CognitiveProcedure(kind:kind, recipe:newProcedure(recipeId,
    "Execute bounded " & $kind, steps, version = CognitiveProcedureVersion,
    globalVerify = complete, validateState = stateError))

proc deductionProcedure*(facts: openArray[string], rules: openArray[DeductionRule],
    query: string): CognitiveProcedure =
  checkedText(query)
  checkCount(rules.len,true)
  let encodedRules = newJArray()
  var ids = initHashSet[string]()
  for rule in rules:
    uniqueId(ids,rule.id)
    checkedText(rule.conclusion)
    checkCount(rule.premises.len)
    encodedRules.add(%*{"id":rule.id,"conclusion":rule.conclusion,"premises":stringsNode(rule.premises)})
  buildCognitiveProcedure(cgmDeduction,
    %*{"facts":stringsNode(facts),"rules":encodedRules,"query":query}, deduct)

proc decompositionProcedure*(items: openArray[DependencyItem]): CognitiveProcedure =
  checkCount(items.len)
  var ids = initHashSet[string]()
  for item in items: uniqueId(ids,item.id)
  let encoded = newJArray()
  for item in items:
    for dependency in item.requires:
      if dependency notin ids: raise newException(ValueError,"Unknown dependency")
    encoded.add(%*{"id":item.id,"requires":stringsNode(item.requires)})
  buildCognitiveProcedure(cgmDecomposition,%*{"items":encoded},decompose)

proc abductionProcedure*(observations: openArray[CognitiveObservation],
    hypotheses: openArray[CognitiveHypothesis]): CognitiveProcedure =
  checkCount(observations.len,true)
  checkCount(hypotheses.len)
  var observationIds = initHashSet[string]()
  var candidateIds = initHashSet[string]()
  let encodedObservations = newJArray()
  for observation in observations:
    uniqueId(observationIds,observation.id)
    checkedText(observation.value)
    checkedText(observation.evidenceRef)
    encodedObservations.add(%*{"id":observation.id,"value":observation.value,
      "evidence_ref":observation.evidenceRef})
  let encodedHypotheses = newJArray()
  for candidate in hypotheses:
    uniqueId(candidateIds,candidate.id)
    checkCount(candidate.predictions.len)
    var predictions = initHashSet[string]()
    let encoded = newJArray()
    for prediction in candidate.predictions:
      uniqueId(predictions,prediction.observationId)
      checkedText(prediction.value)
      encoded.add(%*{"observation_id":prediction.observationId,"value":prediction.value})
    encodedHypotheses.add(%*{"id":candidate.id,"predictions":encoded})
  buildCognitiveProcedure(cgmAbduction,
    %*{"observations":encodedObservations,"hypotheses":encodedHypotheses},abduct)

proc verificationProcedure*(criteria: openArray[CognitiveCriterion]): CognitiveProcedure =
  checkCount(criteria.len)
  var ids = initHashSet[string]()
  let encoded = newJArray()
  for criterion in criteria:
    uniqueId(ids,criterion.id)
    checkedText(criterion.expected)
    if criterion.available:
      checkedText(criterion.observed)
      checkedText(criterion.evidenceRef)
    elif criterion.observed.len != 0 or criterion.evidenceRef.len != 0:
      raise newException(ValueError,"Unavailable observation cannot claim evidence")
    encoded.add(%*{"id":criterion.id,"expected":criterion.expected,
      "observed":criterion.observed,"available":criterion.available,"evidence_ref":criterion.evidenceRef})
  buildCognitiveProcedure(cgmVerification,%*{"criteria":encoded},verifyCriteria)

proc cognitiveProcedureDefinition*(spec: CognitiveProcedure): Procedure =
  ## For the existing checkpoint registry/recovery API; trusted host only.
  if spec == nil: raise newException(ValueError,"Cognitive procedure required")
  spec.recipe

proc runCognitiveProcedure*(agent: Agent, spec: CognitiveProcedure,
    state: TaskState = nil, maxSteps = CognitiveProcedureSteps,
    stopAfterStep = ""): Future[TaskRunResult] {.async.} =
  ## Explicit host entry point; no implicit ReAct takeover, no extra provider.
  ## Existing session hooks remain governed by their ordinary task budget.
  if spec == nil or not agent.cognitiveMethodAllowed(spec.kind):
    raise newException(ValueError,"Cognitive method not authorized by host policy")
  if maxSteps <= 0 or maxSteps > CognitiveProcedureSteps:
    raise newException(ValueError,"Invalid cognitive step ceiling")
  let ceiling = if agent.config.maxSteps > 0: min(maxSteps,agent.config.maxSteps)
                else: maxSteps
  let active = if state == nil:
      newTaskState(spec.recipe, budget = initTaskBudget(maxSteps = ceiling,
        maxToolCalls = 1, maxInferences = 1))
    else: state
  let invalid = spec.recipe.validateState(active.toView(),"")
  if invalid.isSome: raise newException(ValueError,invalid.get)
  if active.status != tosCompleted and active.businessStatus != bcsNotApplicable:
    raise newException(ValueError,"Premature cognitive business verdict")
  if active.budget.maxSteps <= 0 or active.budget.maxSteps > ceiling or
      active.budget.stepsUsed < active.verifiedSteps.len or
      active.budget.stepsUsed > active.budget.maxSteps or
      active.budget.maxToolCalls != 1 or active.budget.maxInferences != 1 or
      active.budget.toolCallsUsed < 0 or active.budget.toolCallsUsed > 1:
    raise newException(ValueError,"Invalid or expanded cognitive task budget")
  return await agent.runTask(spec.recipe,state = active,stopAfterStep = stopAfterStep)

proc cognitiveResult*(spec: CognitiveProcedure, execution: TaskRunResult): JsonNode =
  ## Only a completed and consistent computation is returned as final.
  if spec == nil or execution.status != tosCompleted or execution.state == nil:
    return newJNull()
  let view = execution.state.toView()
  if not view.isStepVerified("audit") or spec.recipe.validateState(view,"").isSome:
    return newJNull()
  view.getObservation(ResultKey).copy()
