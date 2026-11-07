## nimagent - Executable Procedures, Task State, Policies & Versioned Checkpoints
## ==============================================================================
## Provides a model-independent procedural execution contract:
## - `Procedure` & `ProcedureStep`: named steps answering applicability, proposed
##   registered tool action, objective verification check, and optional passive
##   reconciliation probe for interrupted indeterminate actions.
## - `TaskState` & `TaskStateView`: retains goal, procedure identity, observations,
##   verified steps, artifact references, correlated action attempts, and cumulative
##   `TaskBudget` (never reset across policy switches).
## - `TaskPolicy` & `PolicyDecision`: unified contract shared by `DeterministicPolicy`,
##   `LLMProcedurePolicy`, `HybridFallbackPolicy`, and future `ClassifierHook`s.
## - Explicit-allowlist versioned checkpoint export/import (`CurrentTaskCheckpointVersion = 1`)
##   guaranteeing zero provider credential leakage and strict pre-execution validation.
## - `ProviderResolver` extension point decoupling task state from model hosting
##   (`mbkOffline`, `mbkLocalService`, `mbkRemoteApi`, `mbkLocalWeights`).

{.warning[LockLevel]: off.}

import std/[json, tables, options, strutils, os, pathnorm]
import ../messages
import ../providers/base
import ../tools/registry
import ../storage/backend
import ../runtime/errors
import ../runtime/journal

const
  CurrentTaskCheckpointVersion* = 1

type
  TaskOutcomeStatus* = enum
    tosCompleted           ## Mission executed and global verification passed
    tosSuspended           ## Paused cleanly with structured reason and resumable state
    tosNeedsReconciliation ## Interrupted action has indeterminate effect (`asStartedIndeterminate`) requiring reconciliation
    tosFailed              ## Execution failed (permission denied, invalid args, tool error, budget exhausted, etc.)

  BusinessCheckStatus* = enum
    bcsNotApplicable       ## Procedure does not compute a separate domain pass/fail verdict
    bcsPassed              ## Domain/business check passed (e.g. observed mode == expected "test")
    bcsFailed              ## Diagnostic mission succeeded, and its verified report indicates domain check failed

  DecisionSource* = enum
    dsDeterministic        ## Rule / precondition policy
    dsLLM                  ## LLM provider inference
    dsClassifier           ## Future local classifier / advisor hook

  PolicyDecisionKind* = enum
    pdkExecuteTool         ## Validate tool, args, permissions & budget, then journal and execute
    pdkVerifyResult        ## Run step verification check and mark step verified if passed
    pdkRequestInference    ## Invoke configured/resolved LLM provider for step decision
    pdkProposeComplete     ## Run global completion check before returning mission success
    pdkSuspend             ## Persist structured suspension reason and resumable references
    pdkFail                ## Fail explicitly while preserving acquired observations and artifacts

  ModelBackendKind* = enum
    mbkOffline             ## No model backend (pure deterministic execution)
    mbkLocalService        ## Local daemon / HTTP server (Ollama, llama.cpp, LM Studio)
    mbkRemoteApi           ## Hosted remote API (OpenAI, Anthropic, Gemini)
    mbkLocalWeights        ## Embedded / in-process local weights (future extension)

  CapabilityRequirement* = object
    needsTools*: bool
    needsVision*: bool
    needsStructuredJson*: bool
    minContextTokens*: int
    preferredBackend*: ModelBackendKind

  ResolvedProvider* = object
    provider*: LLMProvider
    backendKind*: ModelBackendKind
    providerId*: string

  ProviderResolver* = ref object of RootObj

  TaskBudget* = object
    maxSteps*: int
    stepsUsed*: int
    maxToolCalls*: int
    toolCallsUsed*: int
    maxInferences*: int
    inferencesUsed*: int
    maxTotalTokens*: int
    tokensUsed*: TokenUsage

  TaskArtifactRef* = object
    refId*: string
    kind*: string             ## "file" (relative to resumeBaseDir) or "storage_artifact"
    relativePath*: string
    artifactId*: string
    producerActionId*: string
    required*: bool

  StepAttemptRecord* = object
    stepName*: string
    actionId*: string
    toolCallId*: string
    toolName*: string
    arguments*: string
    decisionSource*: DecisionSource
    state*: ActionState
    rawOutput*: string
    artifactId*: string
    relativePath*: string
    verified*: bool
    timestampMs*: int64

  SuspensionInfo* = object
    code*: string
    reason*: string
    stepName*: string
    inputRef*: string
    artifactId*: string
    data*: JsonNode

  TaskErrorRecord* = object
    stepName*: string
    kind*: ErrorKind
    message*: string
    policyId*: string
    timestampMs*: int64

  TaskState* = ref object
    taskId*: string
    goal*: string
    procedureId*: string
    procedureVersion*: int
    policyId*: string
    activeSource*: DecisionSource
    status*: TaskOutcomeStatus
    businessStatus*: BusinessCheckStatus
    businessDetail*: string
    primaryArtifactRef*: string
    observations*: JsonNode
    verifiedSteps*: seq[string]
    stepAttempts*: seq[StepAttemptRecord]
    artifacts*: OrderedTable[string, TaskArtifactRef]
    budget*: TaskBudget
    suspension*: Option[SuspensionInfo]
    recordedErrors*: seq[TaskErrorRecord]

  TaskStateView* = object
    taskId*: string
    goal*: string
    procedureId*: string
    procedureVersion*: int
    policyId*: string
    activeSource*: DecisionSource
    businessStatus*: BusinessCheckStatus
    businessDetail*: string
    observations*: JsonNode
    verifiedSteps*: seq[string]
    stepAttempts*: seq[StepAttemptRecord]
    artifacts*: OrderedTable[string, TaskArtifactRef]
    budget*: TaskBudget

  StepCheckOutcome* = object
    passed*: bool
    detail*: string
    observations*: JsonNode
    fileRefs*: seq[string]
    artifactIds*: seq[string]
    businessPassed*: Option[bool]
    suspendCode*: string
    suspendReason*: string
    suspendInputRef*: string
    suspendData*: JsonNode

  ProposedToolAction* = object
    stepName*: string
    toolName*: string
    arguments*: JsonNode
    rationale*: string

  ProcedureStep* = object
    name*: string
    description*: string
    referencedTools*: seq[string]
    isApplicable*: proc(view: TaskStateView): bool {.closure.}
    proposeAction*: proc(view: TaskStateView): ProposedToolAction {.closure.}
    verify*: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome {.closure.}
    reconcile*: proc(view: TaskStateView, indeterminateAction: ActionRecord): Option[StepCheckOutcome] {.closure.}

  Procedure* = ref object
    id*: string
    version*: int
    goal*: string
    steps*: seq[ProcedureStep]
    globalVerify*: proc(view: TaskStateView): StepCheckOutcome {.closure.}

  ProcedureRegistry* = ref object
    procedures*: OrderedTable[string, Procedure]

  ClassifierRecommendation* = object
    stepName*: string
    confidence*: float
    observations*: JsonNode
    rationale*: string

  ClassifierHook* = proc(
    view: TaskStateView,
    admissibleSteps: seq[string]
  ): Option[ClassifierRecommendation] {.closure.}

  PolicyDecision* = object
    kind*: PolicyDecisionKind
    source*: DecisionSource
    policyId*: string
    stepName*: string
    toolAction*: ProposedToolAction
    observations*: JsonNode
    inferencePrompt*: string
    summary*: string
    primaryArtifactRef*: string
    suspension*: SuspensionInfo
    failErrorKind*: ErrorKind
    failReason*: string

  TaskPolicy* = ref object of RootObj
    id*: string
    source*: DecisionSource

  DeterministicPolicy* = ref object of TaskPolicy
    classifier*: ClassifierHook

  LLMProcedurePolicy* = ref object of TaskPolicy
    capabilityReq*: CapabilityRequirement

  HybridFallbackPolicy* = ref object of TaskPolicy
    primary*: TaskPolicy
    fallback*: TaskPolicy
    switchedToFallback*: bool
    fallbackReason*: string

  StaticProviderResolver* = ref object of ProviderResolver
    entries*: seq[ResolvedProvider]

var globalTaskCounter {.threadvar.}: int

proc generateTaskId(): string =
  inc globalTaskCounter
  "task_" & $nowUnixMs() & "_" & $globalTaskCounter

# ── ProviderResolver Base & Static Implementation (Section 7 Extension Point) ──

method selectProvider*(
  resolver: ProviderResolver,
  req: CapabilityRequirement
): Option[ResolvedProvider] {.base.} =
  return none(ResolvedProvider)

proc newStaticProviderResolver*(entries: openArray[ResolvedProvider] = []): StaticProviderResolver =
  StaticProviderResolver(entries: @entries)

method selectProvider*(
  resolver: StaticProviderResolver,
  req: CapabilityRequirement
): Option[ResolvedProvider] =
  if resolver == nil or resolver.entries.len == 0:
    return none(ResolvedProvider)
  # First pass: match preferred backend kind and capabilities
  for item in resolver.entries:
    if item.provider == nil:
      continue
    if req.needsTools and not item.provider.supportsTools():
      continue
    if req.needsVision and not item.provider.supportsVision():
      continue
    if req.preferredBackend != mbkOffline and item.backendKind == req.preferredBackend:
      return some(item)
  # Second pass: any capable provider
  for item in resolver.entries:
    if item.provider == nil:
      continue
    if req.needsTools and not item.provider.supportsTools():
      continue
    if req.needsVision and not item.provider.supportsVision():
      continue
    return some(item)
  return none(ResolvedProvider)

# ── TaskBudget & TaskState Construction / Inspection ──

proc initTaskBudget*(
  maxSteps: int = 20,
  maxToolCalls: int = 0,
  maxInferences: int = 0,
  maxTotalTokens: int = 0
): TaskBudget =
  TaskBudget(
    maxSteps: max(1, maxSteps),
    stepsUsed: 0,
    maxToolCalls: max(0, maxToolCalls),
    toolCallsUsed: 0,
    maxInferences: max(0, maxInferences),
    inferencesUsed: 0,
    maxTotalTokens: max(0, maxTotalTokens),
    tokensUsed: TokenUsage()
  )

proc newTaskState*(
  procedure: Procedure,
  policyId: string = "deterministic",
  taskId: string = "",
  goalOverride: string = "",
  budget: TaskBudget = initTaskBudget(),
  initialObservations: JsonNode = nil
): TaskState =
  let obs =
    if initialObservations != nil and initialObservations.kind == JObject:
      initialObservations.copy()
    else:
      newJObject()
  TaskState(
    taskId: (if taskId.len > 0: taskId else: generateTaskId()),
    goal: (if goalOverride.len > 0: goalOverride elif procedure != nil: procedure.goal else: ""),
    procedureId: (if procedure != nil: procedure.id else: ""),
    procedureVersion: (if procedure != nil: procedure.version else: 1),
    policyId: policyId,
    activeSource: dsDeterministic,
    status: tosSuspended,
    businessStatus: bcsNotApplicable,
    businessDetail: "",
    primaryArtifactRef: "",
    observations: obs,
    verifiedSteps: @[],
    stepAttempts: @[],
    artifacts: initOrderedTable[string, TaskArtifactRef](),
    budget: budget,
    suspension: none(SuspensionInfo),
    recordedErrors: @[]
  )

proc toView*(state: TaskState): TaskStateView =
  TaskStateView(
    taskId: state.taskId,
    goal: state.goal,
    procedureId: state.procedureId,
    procedureVersion: state.procedureVersion,
    policyId: state.policyId,
    activeSource: state.activeSource,
    businessStatus: state.businessStatus,
    businessDetail: state.businessDetail,
    observations: (if state.observations != nil: state.observations.copy() else: newJObject()),
    verifiedSteps: state.verifiedSteps,
    stepAttempts: state.stepAttempts,
    artifacts: state.artifacts,
    budget: state.budget
  )

proc setObservation*(state: TaskState, key: string, val: JsonNode) =
  if state.observations == nil or state.observations.kind != JObject:
    state.observations = newJObject()
  state.observations[key] = val

proc mergeObservations*(state: TaskState, extra: JsonNode) =
  if extra == nil or extra.kind != JObject:
    return
  if state.observations == nil or state.observations.kind != JObject:
    state.observations = newJObject()
  for k, v in extra.pairs:
    state.observations[k] = v

proc registerFileArtifact*(
  state: TaskState,
  relativePath: string,
  producerActionId: string = "",
  required: bool = true
) =
  let clean = normalizePath(relativePath)
  if clean.len == 0:
    return
  state.artifacts["file:" & clean] = TaskArtifactRef(
    refId: "file:" & clean,
    kind: "file",
    relativePath: clean,
    artifactId: "",
    producerActionId: producerActionId,
    required: required
  )

proc registerStorageArtifact*(
  state: TaskState,
  artifactId: string,
  producerActionId: string = "",
  required: bool = true
) =
  if artifactId.len == 0:
    return
  state.artifacts["art:" & artifactId] = TaskArtifactRef(
    refId: "art:" & artifactId,
    kind: "storage_artifact",
    relativePath: "",
    artifactId: artifactId,
    producerActionId: producerActionId,
    required: required
  )

proc hasObservation*(view: TaskStateView, key: string): bool =
  view.observations != nil and view.observations.kind == JObject and view.observations.hasKey(key)

proc getObservation*(view: TaskStateView, key: string): JsonNode =
  if view.hasObservation(key):
    return view.observations[key]
  return newJNull()

proc getObservationStr*(view: TaskStateView, key: string, default: string = ""): string =
  if view.hasObservation(key) and view.observations[key].kind == JString:
    return view.observations[key].getStr()
  return default

proc getObservationBool*(view: TaskStateView, key: string, default: bool = false): bool =
  if view.hasObservation(key) and view.observations[key].kind == JBool:
    return view.observations[key].getBool()
  return default

proc getObservationInt*(view: TaskStateView, key: string, default: int = 0): int =
  if view.hasObservation(key) and view.observations[key].kind == JInt:
    return view.observations[key].getInt()
  return default

proc isStepVerified*(view: TaskStateView, stepName: string): bool =
  stepName in view.verifiedSteps

proc latestUnverifiedAttempt*(view: TaskStateView, stepName: string): Option[StepAttemptRecord] =
  for i in countdown(view.stepAttempts.high, 0):
    let a = view.stepAttempts[i]
    if a.stepName == stepName:
      if not a.verified and a.state in {asCompleted, asReconciled}:
        return some(a)
      return none(StepAttemptRecord)
  return none(StepAttemptRecord)

proc latestAttempt*(view: TaskStateView, stepName: string): Option[StepAttemptRecord] =
  for i in countdown(view.stepAttempts.high, 0):
    if view.stepAttempts[i].stepName == stepName:
      return some(view.stepAttempts[i])
  return none(StepAttemptRecord)

# ── Procedure & Step Constructors ──

proc passOutcome*(
  detail: string = "ok",
  observations: JsonNode = nil,
  fileRefs: seq[string] = @[],
  artifactIds: seq[string] = @[],
  businessPassed: Option[bool] = none(bool)
): StepCheckOutcome =
  StepCheckOutcome(
    passed: true,
    detail: detail,
    observations: observations,
    fileRefs: fileRefs,
    artifactIds: artifactIds,
    businessPassed: businessPassed
  )

proc failCheckOutcome*(
  detail: string,
  observations: JsonNode = nil
): StepCheckOutcome =
  StepCheckOutcome(
    passed: false,
    detail: detail,
    observations: observations,
    businessPassed: none(bool)
  )

proc suspendCheckOutcome*(
  code: string,
  reason: string,
  inputRef: string = "",
  observations: JsonNode = nil,
  data: JsonNode = nil
): StepCheckOutcome =
  StepCheckOutcome(
    passed: false,
    detail: reason,
    observations: observations,
    suspendCode: code,
    suspendReason: reason,
    suspendInputRef: inputRef,
    suspendData: data
  )

proc newProcedureStep*(
  name: string,
  description: string,
  isApplicable: proc(view: TaskStateView): bool {.closure.},
  proposeAction: proc(view: TaskStateView): ProposedToolAction {.closure.} = nil,
  verify: proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome {.closure.},
  reconcile: proc(view: TaskStateView, indeterminateAction: ActionRecord): Option[StepCheckOutcome] {.closure.} = nil,
  referencedTools: seq[string] = @[]
): ProcedureStep =
  ProcedureStep(
    name: name,
    description: description,
    referencedTools: referencedTools,
    isApplicable: isApplicable,
    proposeAction: proposeAction,
    verify: verify,
    reconcile: reconcile
  )

proc newProcedure*(
  id: string,
  goal: string,
  steps: seq[ProcedureStep],
  version: int = 1,
  globalVerify: proc(view: TaskStateView): StepCheckOutcome {.closure.} = nil
): Procedure =
  Procedure(
    id: id,
    version: max(1, version),
    goal: goal,
    steps: steps,
    globalVerify: globalVerify
  )

proc findStep*(procedure: Procedure, stepName: string): Option[ProcedureStep] =
  if procedure == nil:
    return none(ProcedureStep)
  for s in procedure.steps:
    if s.name == stepName:
      return some(s)
  return none(ProcedureStep)

proc newProcedureRegistry*(procs: openArray[Procedure] = []): ProcedureRegistry =
  result = ProcedureRegistry(procedures: initOrderedTable[string, Procedure]())
  for p in procs:
    if p != nil and p.id.len > 0:
      result.procedures[p.id] = p

proc register*(reg: ProcedureRegistry, p: Procedure) =
  if reg != nil and p != nil and p.id.len > 0:
    reg.procedures[p.id] = p

proc hasProcedure*(reg: ProcedureRegistry, id: string): bool =
  reg != nil and reg.procedures.hasKey(id)

proc getProcedure*(reg: ProcedureRegistry, id: string): Procedure =
  reg.procedures[id]

# ── Policy Decision Constructors ──

proc decideExecuteTool*(
  action: ProposedToolAction,
  policyId: string = "deterministic",
  source: DecisionSource = dsDeterministic
): PolicyDecision =
  PolicyDecision(
    kind: pdkExecuteTool,
    source: source,
    policyId: policyId,
    stepName: action.stepName,
    toolAction: action
  )

proc decideVerifyResult*(
  stepName: string,
  policyId: string = "deterministic",
  source: DecisionSource = dsDeterministic
): PolicyDecision =
  PolicyDecision(
    kind: pdkVerifyResult,
    source: source,
    policyId: policyId,
    stepName: stepName
  )

proc decideRequestInference*(
  stepName: string,
  prompt: string,
  policyId: string = "llm_policy"
): PolicyDecision =
  PolicyDecision(
    kind: pdkRequestInference,
    source: dsLLM,
    policyId: policyId,
    stepName: stepName,
    inferencePrompt: prompt
  )

proc decideProposeComplete*(
  summary: string,
  primaryArtifactRef: string = "",
  policyId: string = "deterministic",
  source: DecisionSource = dsDeterministic
): PolicyDecision =
  PolicyDecision(
    kind: pdkProposeComplete,
    source: source,
    policyId: policyId,
    summary: summary,
    primaryArtifactRef: primaryArtifactRef
  )

proc decideSuspend*(
  code, reason: string,
  stepName: string = "",
  inputRef: string = "",
  artifactId: string = "",
  data: JsonNode = nil,
  policyId: string = "deterministic",
  source: DecisionSource = dsDeterministic
): PolicyDecision =
  PolicyDecision(
    kind: pdkSuspend,
    source: source,
    policyId: policyId,
    stepName: stepName,
    suspension: SuspensionInfo(
      code: code,
      reason: reason,
      stepName: stepName,
      inputRef: inputRef,
      artifactId: artifactId,
      data: (if data != nil: data else: newJObject())
    )
  )

proc decideFail*(
  errorKind: ErrorKind,
  reason: string,
  stepName: string = "",
  policyId: string = "deterministic",
  source: DecisionSource = dsDeterministic
): PolicyDecision =
  PolicyDecision(
    kind: pdkFail,
    source: source,
    policyId: policyId,
    stepName: stepName,
    failErrorKind: errorKind,
    failReason: reason
  )

# ── Concrete Policies (`DeterministicPolicy`, `LLMProcedurePolicy`, `HybridFallbackPolicy`) ──

method decide*(
  policy: TaskPolicy,
  procedure: Procedure,
  view: TaskStateView
): PolicyDecision {.base.} =
  decideFail(ekConfig, "decide() not implemented for base TaskPolicy", policyId = policy.id)

proc newDeterministicPolicy*(
  id: string = "deterministic",
  classifier: ClassifierHook = nil
): DeterministicPolicy =
  DeterministicPolicy(
    id: id,
    source: dsDeterministic,
    classifier: classifier
  )

method decide*(
  policy: DeterministicPolicy,
  procedure: Procedure,
  view: TaskStateView
): PolicyDecision =
  if procedure == nil:
    return decideFail(ekConfig, "Procedure is nil", policyId = policy.id, source = dsDeterministic)

  # 1. Any step with a completed unverified execution MUST run its verification check next
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and view.latestUnverifiedAttempt(step.name).isSome:
      return decideVerifyResult(step.name, policyId = policy.id, source = dsDeterministic)

  # 2. Collect all unverified steps whose preconditions currently hold
  var admissible: seq[ProcedureStep] = @[]
  var admissibleNames: seq[string] = @[]
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and step.isApplicable != nil and step.isApplicable(view):
      admissible.add(step)
      admissibleNames.add(step.name)

  if admissible.len > 0:
    var chosen = admissible[0]
    var src = dsDeterministic

    # Optional future local classifier hook (restricted to already-admissible steps!)
    var classifierObs: JsonNode = nil
    if policy.classifier != nil:
      let recOpt = policy.classifier(view, admissibleNames)
      if recOpt.isSome:
        let rec = recOpt.get()
        classifierObs = rec.observations
        for s in admissible:
          if s.name == rec.stepName:
            chosen = s
            src = dsClassifier
            break

    if chosen.proposeAction != nil:
      var act = chosen.proposeAction(view)
      if act.stepName.len == 0:
        act.stepName = chosen.name
      var dec = decideExecuteTool(act, policyId = policy.id, source = src)
      dec.observations = classifierObs
      return dec
    else:
      var dec = decideVerifyResult(chosen.name, policyId = policy.id, source = src)
      dec.observations = classifierObs
      return dec

  # 3. No unverified step is applicable: check whether all steps are verified (or globalVerify passes)
  var allStepsDone = true
  var pendingNames: seq[string] = @[]
  for step in procedure.steps:
    if not view.isStepVerified(step.name):
      allStepsDone = false
      pendingNames.add(step.name)

  if allStepsDone:
    return decideProposeComplete(
      summary = "All procedure steps verified for '" & procedure.id & "'.",
      primaryArtifactRef = view.getObservationStr("report_ref", ""),
      policyId = policy.id,
      source = dsDeterministic
    )

  if procedure.globalVerify != nil:
    let gv = procedure.globalVerify(view)
    if gv.passed:
      return decideProposeComplete(
        summary = gv.detail,
        primaryArtifactRef = view.getObservationStr("report_ref", ""),
        policyId = policy.id,
        source = dsDeterministic
      )

  # 4. Remaining steps cannot proceed deterministically -> suspend with actionable context!
  return decideSuspend(
    code = "no_applicable_deterministic_step",
    reason = "Deterministic policy cannot advance remaining steps (" & pendingNames.join(", ") &
             ") from current observations; external or human interpretation required.",
    stepName = (if pendingNames.len > 0: pendingNames[0] else: ""),
    inputRef = view.getObservationStr("config_ref", ""),
    data = view.observations,
    policyId = policy.id,
    source = dsDeterministic
  )

proc newLLMProcedurePolicy*(
  id: string = "llm_policy",
  capabilityReq: CapabilityRequirement = CapabilityRequirement(needsTools: true)
): LLMProcedurePolicy =
  LLMProcedurePolicy(
    id: id,
    source: dsLLM,
    capabilityReq: capabilityReq
  )

method decide*(
  policy: LLMProcedurePolicy,
  procedure: Procedure,
  view: TaskStateView
): PolicyDecision =
  if procedure == nil:
    return decideFail(ekConfig, "Procedure is nil", policyId = policy.id, source = dsLLM)

  # 1. Always run objective step verification immediately after a tool execution completes
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and view.latestUnverifiedAttempt(step.name).isSome:
      return decideVerifyResult(step.name, policyId = policy.id, source = dsLLM)

  # 2. If all steps are already verified, propose completion
  var pendingSteps: seq[string] = @[]
  var applicableSteps: seq[string] = @[]
  for step in procedure.steps:
    if not view.isStepVerified(step.name):
      pendingSteps.add(step.name & " (" & step.description & ")")
      if step.isApplicable != nil and step.isApplicable(view):
        applicableSteps.add(step.name)

  if pendingSteps.len == 0:
    return decideProposeComplete(
      summary = "Procedure '" & procedure.id & "' completed.",
      primaryArtifactRef = view.getObservationStr("report_ref", ""),
      policyId = policy.id,
      source = dsLLM
    )

  let nextStepName =
    if applicableSteps.len > 0: applicableSteps[0]
    else: pendingSteps[0].split(' ')[0]

  let prompt =
    "Task goal: " & view.goal & "\n" &
    "Procedure: " & procedure.id & " (v" & $procedure.version & ")\n" &
    "Verified steps: " & (if view.verifiedSteps.len > 0: view.verifiedSteps.join(", ") else: "none") & "\n" &
    "Applicable steps now: " & (if applicableSteps.len > 0: applicableSteps.join(", ") else: "none") & "\n" &
    "Observations JSON: " & $view.observations & "\n" &
    "Select the next tool call or respond with JSON {\"decision\": \"verify\"|\"complete\"|\"suspend\", \"step\": \"...\", \"reason\": \"...\"}."

  return decideRequestInference(nextStepName, prompt, policyId = policy.id)

proc newHybridFallbackPolicy*(
  primary: TaskPolicy,
  fallback: TaskPolicy,
  id: string = "hybrid_llm_to_deterministic"
): HybridFallbackPolicy =
  HybridFallbackPolicy(
    id: id,
    source: (if primary != nil: primary.source else: dsDeterministic),
    primary: primary,
    fallback: fallback,
    switchedToFallback: false,
    fallbackReason: ""
  )

method decide*(
  policy: HybridFallbackPolicy,
  procedure: Procedure,
  view: TaskStateView
): PolicyDecision =
  if policy.switchedToFallback or policy.primary == nil:
    if policy.fallback != nil:
      return policy.fallback.decide(procedure, view)
    return decideSuspend(
      code = "fallback_policy_missing",
      reason = "Primary policy unavailable and no fallback policy configured.",
      policyId = policy.id
    )
  return policy.primary.decide(procedure, view)

# ── Cross-Process Checkpoint Export & Strict Import Validation (Section 5) ──

proc resolveSafeRelativePath*(baseDir: string, relPath: string): string =
  ## Resolves `relPath` strictly inside `baseDir`, rejecting empty paths,
  ## absolute paths, or `..` traversals with `CheckpointCompatibilityError`.
  let trimmed = relPath.strip()
  if trimmed.len == 0:
    raiseCheckpointError(ckInvalidArtifactPath, "Checkpoint artifact relativePath must not be empty.")
  if isAbsolute(trimmed):
    raiseCheckpointError(
      ckInvalidArtifactPath,
      "Checkpoint artifact path must be relative to resume directory, got absolute path: '" & trimmed & "'."
    )
  let normRel = normalizePath(trimmed)
  if normRel == ".." or normRel.startsWith("../") or normRel.startsWith("..\\") or "/../" in normRel:
    raiseCheckpointError(
      ckInvalidArtifactPath,
      "Checkpoint artifact path escapes resume directory: '" & trimmed & "'."
    )
  let absBase = absolutePath(if baseDir.strip().len > 0: baseDir else: getCurrentDir())
  let candidate = normalizePath(absBase / normRel)
  let basePrefix =
    if absBase.endsWith($DirSep): absBase
    else: absBase & $DirSep
  if candidate != absBase and not candidate.startsWith(basePrefix):
    raiseCheckpointError(
      ckInvalidArtifactPath,
      "Resolved artifact path '" & candidate & "' escapes base directory '" & absBase & "'."
    )
  return candidate

proc taskStateToCheckpointJson*(
  state: TaskState,
  journal: ExecutionJournal = nil
): JsonNode =
  ## Serializes `state` + correlated `journal` action states using an EXPLICIT
  ## allowlist of fields so provider credentials, headers, or secrets can NEVER leak.
  var actionsArr = newJArray()
  var seenActionIds: Table[string, bool] = initTable[string, bool]()

  if journal != nil:
    for actId, act in journal.actions.pairs:
      seenActionIds[actId] = true
      actionsArr.add(%*{
        "actionId": act.actionId,
        "parentActionId": act.parentActionId,
        "runId": act.runId,
        "toolCallId": act.toolCallId,
        "toolName": act.toolName,
        "arguments": act.arguments,
        "state": $act.state,
        "artifactId": act.artifactId,
        "startedAtMs": act.startedAtMs,
        "endedAtMs": act.endedAtMs,
        "durationMs": act.durationMs,
        "detail": act.detail
      })

  var attemptsArr = newJArray()
  for att in state.stepAttempts:
    attemptsArr.add(%*{
      "stepName": att.stepName,
      "actionId": att.actionId,
      "toolCallId": att.toolCallId,
      "toolName": att.toolName,
      "arguments": att.arguments,
      "decisionSource": $att.decisionSource,
      "state": $att.state,
      "rawOutput": att.rawOutput,
      "artifactId": att.artifactId,
      "relativePath": att.relativePath,
      "verified": att.verified,
      "timestampMs": att.timestampMs
    })
    if att.actionId.len > 0 and not seenActionIds.hasKey(att.actionId):
      seenActionIds[att.actionId] = true
      actionsArr.add(%*{
        "actionId": att.actionId,
        "parentActionId": "",
        "runId": "",
        "toolCallId": att.toolCallId,
        "toolName": att.toolName,
        "arguments": att.arguments,
        "state": $att.state,
        "artifactId": att.artifactId,
        "startedAtMs": att.timestampMs,
        "endedAtMs": att.timestampMs,
        "durationMs": 0,
        "detail": ""
      })

  var artifactsArr = newJArray()
  for _, art in state.artifacts.pairs:
    artifactsArr.add(%*{
      "refId": art.refId,
      "kind": art.kind,
      "relativePath": art.relativePath,
      "artifactId": art.artifactId,
      "producerActionId": art.producerActionId,
      "required": art.required
    })

  var errsArr = newJArray()
  for er in state.recordedErrors:
    errsArr.add(%*{
      "stepName": er.stepName,
      "kind": $er.kind,
      "message": er.message,
      "policyId": er.policyId,
      "timestampMs": er.timestampMs
    })

  var suspNode = newJNull()
  if state.suspension.isSome:
    let s = state.suspension.get()
    suspNode = %*{
      "code": s.code,
      "reason": s.reason,
      "stepName": s.stepName,
      "inputRef": s.inputRef,
      "artifactId": s.artifactId,
      "data": (if s.data != nil: s.data else: newJObject())
    }

  # EXPLICIT FIELD ALLOWLIST — zero provider, API key, header, or environment fields!
  result = %*{
    "checkpointFormatVersion": CurrentTaskCheckpointVersion,
    "taskId": state.taskId,
    "goal": state.goal,
    "procedureId": state.procedureId,
    "procedureVersion": state.procedureVersion,
    "policyId": state.policyId,
    "activeSource": $state.activeSource,
    "status": $state.status,
    "businessStatus": $state.businessStatus,
    "businessDetail": state.businessDetail,
    "primaryArtifactRef": state.primaryArtifactRef,
    "verifiedSteps": state.verifiedSteps,
    "observations": (if state.observations != nil: state.observations else: newJObject()),
    "budget": {
      "maxSteps": state.budget.maxSteps,
      "stepsUsed": state.budget.stepsUsed,
      "maxToolCalls": state.budget.maxToolCalls,
      "toolCallsUsed": state.budget.toolCallsUsed,
      "maxInferences": state.budget.maxInferences,
      "inferencesUsed": state.budget.inferencesUsed,
      "maxTotalTokens": state.budget.maxTotalTokens,
      "tokensUsed": {
        "promptTokens": state.budget.tokensUsed.promptTokens,
        "completionTokens": state.budget.tokensUsed.completionTokens,
        "totalTokens": state.budget.tokensUsed.totalTokens
      }
    },
    "actions": actionsArr,
    "stepAttempts": attemptsArr,
    "artifacts": artifactsArr,
    "suspension": suspNode,
    "recordedErrors": errsArr,
    "exportedAtMs": nowUnixMs()
  }

proc exportTaskCheckpointFile*(
  state: TaskState,
  journal: ExecutionJournal,
  filepath: string
) =
  let payload = taskStateToCheckpointJson(state, journal)
  let parent = parentDir(filepath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  let tmpPath = filepath & ".tmp." & $nowUnixMs()
  writeFile(tmpPath, payload.pretty() & "\n")
  moveFile(tmpPath, filepath)

proc parseActionStateStr(s: string): ActionState =
  for st in ActionState:
    if $st == s:
      return st
  return asRequested

proc parseDecisionSourceStr(s: string): DecisionSource =
  for ds in DecisionSource:
    if $ds == s:
      return ds
  return dsDeterministic

proc parseOutcomeStatusStr(s: string): TaskOutcomeStatus =
  for st in TaskOutcomeStatus:
    if $st == s:
      return st
  return tosSuspended

proc parseBusinessStatusStr(s: string): BusinessCheckStatus =
  for bs in BusinessCheckStatus:
    if $bs == s:
      return bs
  return bcsNotApplicable

proc parseErrorKindStr(s: string): ErrorKind =
  for ek in ErrorKind:
    if $ek == s:
      return ek
  return ekUnknown

proc validateAndLoadCheckpoint*(
  node: JsonNode,
  procedures: ProcedureRegistry,
  tools: ToolRegistry,
  resumeBaseDir: string,
  storage: StorageBackend = nil
): tuple[procedure: Procedure, state: TaskState, importedActions: seq[ActionRecord]] =
  ## Validates checkpoint version, structure, procedure identity/version, required
  ## tool registrations, and artifact accessibility BEFORE any tool is executed.
  if node == nil or node.kind != JObject:
    raiseCheckpointError(ckMalformedPackage, "Checkpoint root must be a JSON object.")

  if not node.hasKey("checkpointFormatVersion") or node["checkpointFormatVersion"].kind != JInt:
    raiseCheckpointError(ckMalformedPackage, "Checkpoint missing integer 'checkpointFormatVersion'.")

  let fmtVer = node["checkpointFormatVersion"].getInt()
  if fmtVer != CurrentTaskCheckpointVersion:
    raiseCheckpointError(
      ckUnsupportedVersion,
      "Unsupported checkpointFormatVersion " & $fmtVer &
      " (expected " & $CurrentTaskCheckpointVersion & ")."
    )

  let procId = node{"procedureId"}.getStr("").strip()
  if procId.len == 0:
    raiseCheckpointError(ckMalformedPackage, "Checkpoint missing non-empty 'procedureId'.")

  if procedures == nil or not procedures.hasProcedure(procId):
    raiseCheckpointError(
      ckUnknownProcedure,
      "Procedure '" & procId & "' is not registered in the resuming process."
    )

  let procDef = procedures.getProcedure(procId)
  let procVer = node{"procedureVersion"}.getInt(1)
  if procVer != procDef.version:
    raiseCheckpointError(
      ckIncompatibleProcedureVersion,
      "Procedure '" & procId & "' version mismatch: checkpoint has v" & $procVer &
      ", runtime has v" & $procDef.version & "."
    )

  # Verify all tools declared by the procedure's steps are registered in the resuming process
  for step in procDef.steps:
    for reqTool in step.referencedTools:
      if tools == nil or not tools.hasTool(reqTool):
        raiseCheckpointError(
          ckMissingTool,
          "Required tool '" & reqTool & "' for step '" & step.name &
          "' is not registered in the resuming agent's ToolRegistry."
        )

  # Validate and resolve all artifacts BEFORE restoring execution!
  var loadedArtifacts = initOrderedTable[string, TaskArtifactRef]()
  if node.hasKey("artifacts") and node["artifacts"].kind == JArray:
    for item in node["artifacts"]:
      let art = TaskArtifactRef(
        refId: item{"refId"}.getStr(""),
        kind: item{"kind"}.getStr("file"),
        relativePath: item{"relativePath"}.getStr(""),
        artifactId: item{"artifactId"}.getStr(""),
        producerActionId: item{"producerActionId"}.getStr(""),
        required: item{"required"}.getBool(true)
      )
      if art.kind == "file":
        let resolvedPath = resolveSafeRelativePath(resumeBaseDir, art.relativePath)
        if art.required and not fileExists(resolvedPath):
          raiseCheckpointError(
            ckMissingArtifact,
            "Required file artifact '" & art.relativePath &
            "' is missing or inaccessible at '" & resolvedPath & "'."
          )
      elif art.kind == "storage_artifact":
        if art.required and (storage == nil or not storage.hasArtifact(art.artifactId)):
          raiseCheckpointError(
            ckMissingArtifact,
            "Required storage artifact '" & art.artifactId & "' is not accessible in storage backend."
          )
      if art.refId.len > 0:
        loadedArtifacts[art.refId] = art

  var verified: seq[string] = @[]
  if node.hasKey("verifiedSteps") and node["verifiedSteps"].kind == JArray:
    for v in node["verifiedSteps"]:
      let stepName = v.getStr("")
      if procDef.findStep(stepName).isNone:
        raiseCheckpointError(
          ckMalformedPackage,
          "Checkpoint references unknown verified step '" & stepName &
          "' for procedure '" & procId & "'."
        )
      verified.add(stepName)

  let bNode = if node.hasKey("budget") and node["budget"].kind == JObject: node["budget"] else: newJObject()
  let tNode = if bNode.hasKey("tokensUsed") and bNode["tokensUsed"].kind == JObject: bNode["tokensUsed"] else: newJObject()
  let restoredBudget = TaskBudget(
    maxSteps: max(1, bNode{"maxSteps"}.getInt(20)),
    stepsUsed: max(0, bNode{"stepsUsed"}.getInt(0)),
    maxToolCalls: max(0, bNode{"maxToolCalls"}.getInt(0)),
    toolCallsUsed: max(0, bNode{"toolCallsUsed"}.getInt(0)),
    maxInferences: max(0, bNode{"maxInferences"}.getInt(0)),
    inferencesUsed: max(0, bNode{"inferencesUsed"}.getInt(0)),
    maxTotalTokens: max(0, bNode{"maxTotalTokens"}.getInt(0)),
    tokensUsed: TokenUsage(
      promptTokens: tNode{"promptTokens"}.getInt(0),
      completionTokens: tNode{"completionTokens"}.getInt(0),
      totalTokens: tNode{"totalTokens"}.getInt(0)
    )
  )

  var attempts: seq[StepAttemptRecord] = @[]
  if node.hasKey("stepAttempts") and node["stepAttempts"].kind == JArray:
    for item in node["stepAttempts"]:
      attempts.add(StepAttemptRecord(
        stepName: item{"stepName"}.getStr(""),
        actionId: item{"actionId"}.getStr(""),
        toolCallId: item{"toolCallId"}.getStr(""),
        toolName: item{"toolName"}.getStr(""),
        arguments: item{"arguments"}.getStr(""),
        decisionSource: parseDecisionSourceStr(item{"decisionSource"}.getStr("")),
        state: parseActionStateStr(item{"state"}.getStr("")),
        rawOutput: item{"rawOutput"}.getStr(""),
        artifactId: item{"artifactId"}.getStr(""),
        relativePath: item{"relativePath"}.getStr(""),
        verified: item{"verified"}.getBool(false),
        timestampMs: (if item.hasKey("timestampMs"): item["timestampMs"].getBiggestInt() else: 0'i64)
      ))

  var importedActions: seq[ActionRecord] = @[]
  if node.hasKey("actions") and node["actions"].kind == JArray:
    for item in node["actions"]:
      importedActions.add(ActionRecord(
        actionId: item{"actionId"}.getStr(""),
        parentActionId: item{"parentActionId"}.getStr(""),
        sessionId: "",
        runId: item{"runId"}.getStr(""),
        toolCallId: item{"toolCallId"}.getStr(""),
        toolName: item{"toolName"}.getStr(""),
        arguments: item{"arguments"}.getStr(""),
        state: parseActionStateStr(item{"state"}.getStr("")),
        artifactId: item{"artifactId"}.getStr(""),
        startedAtMs: (if item.hasKey("startedAtMs"): item["startedAtMs"].getBiggestInt() else: 0'i64),
        endedAtMs: (if item.hasKey("endedAtMs"): item["endedAtMs"].getBiggestInt() else: 0'i64),
        durationMs: (if item.hasKey("durationMs"): item["durationMs"].getBiggestInt() else: 0'i64),
        detail: item{"detail"}.getStr("")
      ))

  var recordedErrors: seq[TaskErrorRecord] = @[]
  if node.hasKey("recordedErrors") and node["recordedErrors"].kind == JArray:
    for item in node["recordedErrors"]:
      recordedErrors.add(TaskErrorRecord(
        stepName: item{"stepName"}.getStr(""),
        kind: parseErrorKindStr(item{"kind"}.getStr("")),
        message: item{"message"}.getStr(""),
        policyId: item{"policyId"}.getStr(""),
        timestampMs: (if item.hasKey("timestampMs"): item["timestampMs"].getBiggestInt() else: 0'i64)
      ))

  var suspOpt = none(SuspensionInfo)
  if node.hasKey("suspension") and node["suspension"].kind == JObject:
    let s = node["suspension"]
    suspOpt = some(SuspensionInfo(
      code: s{"code"}.getStr(""),
      reason: s{"reason"}.getStr(""),
      stepName: s{"stepName"}.getStr(""),
      inputRef: s{"inputRef"}.getStr(""),
      artifactId: s{"artifactId"}.getStr(""),
      data: (if s.hasKey("data"): s["data"] else: newJObject())
    ))

  let obsNode =
    if node.hasKey("observations") and node["observations"].kind == JObject:
      node["observations"].copy()
    else:
      newJObject()

  let restoredState = TaskState(
    taskId: node{"taskId"}.getStr(generateTaskId()),
    goal: node{"goal"}.getStr(procDef.goal),
    procedureId: procDef.id,
    procedureVersion: procDef.version,
    policyId: node{"policyId"}.getStr("deterministic"),
    activeSource: parseDecisionSourceStr(node{"activeSource"}.getStr("dsDeterministic")),
    status: parseOutcomeStatusStr(node{"status"}.getStr("tosSuspended")),
    businessStatus: parseBusinessStatusStr(node{"businessStatus"}.getStr("bcsNotApplicable")),
    businessDetail: node{"businessDetail"}.getStr(""),
    primaryArtifactRef: node{"primaryArtifactRef"}.getStr(""),
    observations: obsNode,
    verifiedSteps: verified,
    stepAttempts: attempts,
    artifacts: loadedArtifacts,
    budget: restoredBudget,
    suspension: suspOpt,
    recordedErrors: recordedErrors
  )

  return (procDef, restoredState, importedActions)
