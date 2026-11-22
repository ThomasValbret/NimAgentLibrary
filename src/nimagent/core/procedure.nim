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

import std/[json, tables, options, strutils, os, pathnorm, sets]
import ../messages
import ../providers/base
import ../tools/registry
import ../storage/backend
import ../runtime/errors
import ../runtime/journal
import ../context/task_assembler
import ./security

const
  CurrentTaskCheckpointVersion* = 1
  NoActiveProviderErrorMsg* = "No active LLM provider available for inference."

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
    maxInferences*: int       ## Ceiling on `generate` invocations (`inferenceAttempts`); 0 = unlimited
    inferenceAttempts*: int   ## Reserved/invoked `generate` calls (including failed calls)
    inferencesUsed*: int      ## Successful `generate` responses received
    maxTotalTokens*: int
    tokensUsed*: TokenUsage   ## Tokens reported by successful `generate` responses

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
    denial*: Option[ToolDenialInfo]
    rawOutput*: string
    artifactId*: string
    relativePath*: string
    verified*: bool
    superseded*: bool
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
    goalCheckpointId*: string ## Host routing only, never trusted from checkpoint JSON.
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
    criterion*: string
    proofRef*: string
    proofVersion*: string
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
    targetCriterion*: string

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
    validateState*: proc(view: TaskStateView, baseDir: string): Option[string] {.closure.}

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
    targetCriterion*: string
    invalidatedSteps*: seq[string]
    toolAction*: ProposedToolAction
    observations*: JsonNode
    inferencePrompt*: string
    relevantToolNames*: seq[string]
    decisionContext*: Option[DecisionContextRequest]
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

const Sha256K: array[64, uint32] = [
  0x428a2f98'u32, 0x71374491'u32, 0xb5c0fbcf'u32, 0xe9b5dba5'u32,
  0x3956c25b'u32, 0x59f111f1'u32, 0x923f82a4'u32, 0xab1c5ed5'u32,
  0xd807aa98'u32, 0x12835b01'u32, 0x243185be'u32, 0x550c7dc3'u32,
  0x72be5d74'u32, 0x80deb1fe'u32, 0x9bdc06a7'u32, 0xc19bf174'u32,
  0xe49b69c1'u32, 0xefbe4786'u32, 0x0fc19dc6'u32, 0x240ca1cc'u32,
  0x2de92c6f'u32, 0x4a7484aa'u32, 0x5cb0a9dc'u32, 0x76f988da'u32,
  0x983e5152'u32, 0xa831c66d'u32, 0xb00327c8'u32, 0xbf597fc7'u32,
  0xc6e00bf3'u32, 0xd5a79147'u32, 0x06ca6351'u32, 0x14292967'u32,
  0x27b70a85'u32, 0x2e1b2138'u32, 0x4d2c6dfc'u32, 0x53380d13'u32,
  0x650a7354'u32, 0x766a0abb'u32, 0x81c2c92e'u32, 0x92722c85'u32,
  0xa2bfe8a1'u32, 0xa81a664b'u32, 0xc24b8b70'u32, 0xc76c51a3'u32,
  0xd192e819'u32, 0xd6990624'u32, 0xf40e3585'u32, 0x106aa070'u32,
  0x19a4c116'u32, 0x1e376c08'u32, 0x2748774c'u32, 0x34b0bcb5'u32,
  0x391c0cb3'u32, 0x4ed8aa4a'u32, 0x5b9cca4f'u32, 0x682e6ff3'u32,
  0x748f82ee'u32, 0x78a5636f'u32, 0x84c87814'u32, 0x8cc70208'u32,
  0x90befffa'u32, 0xa4506ceb'u32, 0xbef9a3f7'u32, 0xc67178f2'u32
]

proc rotr32(x: uint32, n: uint32): uint32 {.inline.} =
  (x shr n) or (x shl (32'u32 - n))

proc sha256Hex*(data: string): string =
  ## Pure-Nim FIPS 180-4 SHA-256 hex digest for portable artifact/input fingerprinting.
  var h0 = 0x6a09e667'u32
  var h1 = 0xbb67ae85'u32
  var h2 = 0x3c6ef372'u32
  var h3 = 0xa54ff53a'u32
  var h4 = 0x510e527f'u32
  var h5 = 0x9b05688c'u32
  var h6 = 0x1f83d9ab'u32
  var h7 = 0x5be0cd19'u32

  let bitLen = uint64(data.len) * 8'u64
  var msg = newSeq[byte](data.len + 1)
  for i in 0 ..< data.len:
    msg[i] = byte(ord(data[i]))
  msg[data.len] = 0x80'u8
  while (msg.len mod 64) != 56:
    msg.add(0'u8)
  for shift in countdown(56, 0, 8):
    msg.add(byte((bitLen shr uint64(shift)) and 0xff'u64))

  var w: array[64, uint32]
  var chunkIdx = 0
  while chunkIdx < msg.len:
    for i in 0 ..< 16:
      let base = chunkIdx + i * 4
      w[i] = (uint32(msg[base]) shl 24) or
             (uint32(msg[base + 1]) shl 16) or
             (uint32(msg[base + 2]) shl 8) or
             uint32(msg[base + 3])
    for i in 16 ..< 64:
      let s0 = rotr32(w[i - 15], 7) xor rotr32(w[i - 15], 18) xor (w[i - 15] shr 3)
      let s1 = rotr32(w[i - 2], 17) xor rotr32(w[i - 2], 19) xor (w[i - 2] shr 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1

    var a = h0; var b = h1; var c = h2; var d = h3
    var e = h4; var f = h5; var g = h6; var h = h7
    for i in 0 ..< 64:
      let s1 = rotr32(e, 6) xor rotr32(e, 11) xor rotr32(e, 25)
      let ch = (e and f) xor ((not e) and g)
      let temp1 = h + s1 + ch + Sha256K[i] + w[i]
      let s0 = rotr32(a, 2) xor rotr32(a, 13) xor rotr32(a, 22)
      let maj = (a and b) xor (a and c) xor (b and c)
      let temp2 = s0 + maj
      h = g; g = f; f = e; e = d + temp1
      d = c; c = b; b = a; a = temp1 + temp2

    h0 += a; h1 += b; h2 += c; h3 += d
    h4 += e; h5 += f; h6 += g; h7 += h
    chunkIdx += 64

  result = newStringOfCap(64)
  for word in [h0, h1, h2, h3, h4, h5, h6, h7]:
    result.add(toHex(BiggestInt(word), 8).toLowerAscii())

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
    inferenceAttempts: 0,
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
      if not a.verified and not a.superseded and a.state in {asCompleted, asReconciled}:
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
  businessPassed: Option[bool] = none(bool),
  criterion: string = "",
  proofRef: string = "",
  proofVersion: string = ""
): StepCheckOutcome =
  StepCheckOutcome(
    passed: true,
    detail: detail,
    criterion: criterion,
    proofRef: proofRef,
    proofVersion: proofVersion,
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
  globalVerify: proc(view: TaskStateView): StepCheckOutcome {.closure.} = nil,
  validateState: proc(view: TaskStateView, baseDir: string): Option[string] {.closure.} = nil
): Procedure =
  Procedure(
    id: id,
    version: max(1, version),
    goal: goal,
    steps: steps,
    globalVerify: globalVerify,
    validateState: validateState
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
    targetCriterion: action.targetCriterion,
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
  policyId: string = "llm_policy",
  relevantToolNames: seq[string] = @[]
): PolicyDecision =
  PolicyDecision(
    kind: pdkRequestInference,
    source: dsLLM,
    policyId: policyId,
    stepName: stepName,
    inferencePrompt: prompt,
    relevantToolNames: relevantToolNames,
    decisionContext: none(DecisionContextRequest)
  )

proc decideRequestDecisionContext*(
  stepName: string,
  contextReq: DecisionContextRequest,
  policyId: string = "llm_policy",
  fallbackPrompt: string = ""
): PolicyDecision =
  PolicyDecision(
    kind: pdkRequestInference,
    source: dsLLM,
    policyId: policyId,
    stepName: stepName,
    inferencePrompt: fallbackPrompt,
    decisionContext: some(contextReq)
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
  if view.getObservationStr("format_status") == "unknown":
    let cfgRef = view.getObservationStr("config_ref", "")
    let rawCfg = view.getObservationStr("config_raw", "")
    let issue = view.getObservationStr("format_issue", "unknown")
    let reason = view.getObservationStr(
      "format_reason",
      "Observed input format in '" & cfgRef & "' is outside deterministic competence; external interpretation required."
    )
    return decideSuspend(
      code = view.getObservationStr("format_suspend_code", "unknown_service_format"),
      reason = reason,
      stepName = (if pendingNames.len > 0: pendingNames[0] else: ""),
      inputRef = cfgRef,
      artifactId = view.getObservationStr("config_artifact_id", ""),
      data = %*{
        "inputRef": cfgRef,
        "rawContent": rawCfg,
        "issue": issue
      },
      policyId = policy.id,
      source = dsDeterministic
    )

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

proc taskRunIds*(state: TaskState, journal: ExecutionJournal): HashSet[string] =
  ## All runs of this task, including those interrupted before the goal board was saved.
  for event in journal.events:
    if event.kind == jekRunStarted and event.attributes{"taskId"}.getStr == state.taskId:
      result.incl(event.runId)

proc taskStateToCheckpointJson*(
  state: TaskState,
  journal: ExecutionJournal = nil
): JsonNode =
  ## Serializes `state` + correlated `journal` action states using an EXPLICIT
  ## allowlist of fields so provider credentials, headers, or secrets can NEVER leak.
  var actionsArr = newJArray()
  var seenActionIds: Table[string, bool] = initTable[string, bool]()

  if journal != nil:
    let scoped = state.goalCheckpointId.len > 0
    let runs = if scoped: state.taskRunIds(journal) else: initHashSet[string]()
    for actId, act in journal.actions.pairs:
      if scoped and act.runId notin runs: continue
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
    var attObj = %*{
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
    }
    if att.denial.isSome and att.denial.get().denied:
      attObj["denial"] = denialInfoToJson(att.denial.get())
    if att.superseded:
      attObj["superseded"] = %true
    attemptsArr.add(attObj)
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
      "inferenceAttempts": state.budget.inferenceAttempts,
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
  if journal != nil and journal.sessionId.strip().len > 0:
    result["sessionId"] = %journal.sessionId.strip()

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

proc parseActionStateStrict(s: string): ActionState =
  for st in ActionState:
    if $st == s:
      return st
  raiseCheckpointError(ckInconsistentState, "Invalid ActionState '" & s & "' in checkpoint.")

proc parseDecisionSourceStrict(s: string): DecisionSource =
  for ds in DecisionSource:
    if $ds == s:
      return ds
  raiseCheckpointError(ckInconsistentState, "Invalid DecisionSource '" & s & "' in checkpoint.")

proc parseOutcomeStatusStrict(s: string): TaskOutcomeStatus =
  for st in TaskOutcomeStatus:
    if $st == s:
      return st
  raiseCheckpointError(ckInconsistentState, "Invalid TaskOutcomeStatus '" & s & "' in checkpoint.")

proc parseBusinessStatusStrict(s: string): BusinessCheckStatus =
  for bs in BusinessCheckStatus:
    if $bs == s:
      return bs
  raiseCheckpointError(ckInconsistentState, "Invalid BusinessCheckStatus '" & s & "' in checkpoint.")

proc parseErrorKindStr(s: string): ErrorKind =
  for ek in ErrorKind:
    if $ek == s:
      return ek
  return ekUnknown

proc requireBudgetInt(node: JsonNode, fieldName: string): int =
  if node == nil or node.kind != JObject or not node.hasKey(fieldName) or node[fieldName].kind != JInt:
    raiseCheckpointError(
      ckInconsistentState,
      "Checkpoint budget field '" & fieldName & "' must be an explicit integer."
    )
  return node[fieldName].getInt()

proc validateAndLoadCheckpoint*(
  node: JsonNode,
  procedures: ProcedureRegistry,
  tools: ToolRegistry,
  resumeBaseDir: string,
  storage: StorageBackend = nil
): tuple[procedure: Procedure, state: TaskState, importedActions: seq[ActionRecord]] =
  ## Validates checkpoint version, structure, procedure identity/version, required
  ## tool registrations, budget invariants, verified-step evidence, and artifact
  ## accessibility/correlation BEFORE any tool is executed.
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
  if not node.hasKey("procedureVersion") or node["procedureVersion"].kind != JInt:
    raiseCheckpointError(ckMalformedPackage, "Checkpoint missing integer 'procedureVersion'.")
  let procVer = node["procedureVersion"].getInt()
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

  var cpSessionId = ""
  if node.hasKey("sessionId") and node["sessionId"].kind != JNull:
    if node["sessionId"].kind != JString or node["sessionId"].getStr().strip().len == 0:
      raiseCheckpointError(
        ckMalformedPackage,
        "Checkpoint 'sessionId' must be a non-empty string when present."
      )
    cpSessionId = node["sessionId"].getStr().strip()

  # 1. Parse and validate imported journal actions first so artifacts & stepAttempts can cross-check them
  var importedActions: seq[ActionRecord] = @[]
  var actionsById = initTable[string, ActionRecord]()
  var inferredSessionId = ""
  if node.hasKey("actions"):
    if node["actions"].kind != JArray:
      raiseCheckpointError(ckMalformedPackage, "Checkpoint 'actions' must be a JSON array.")
    for item in node["actions"]:
      if item.kind != JObject:
        raiseCheckpointError(ckMalformedPackage, "Checkpoint action entry must be a JSON object.")
      let actId = item{"actionId"}.getStr("").strip()
      if actId.len == 0:
        raiseCheckpointError(ckInconsistentState, "Checkpoint action entry has empty 'actionId'.")
      if actionsById.hasKey(actId):
        raiseCheckpointError(ckInconsistentState, "Duplicate actionId '" & actId & "' in checkpoint 'actions'.")
      var itemSid = ""
      if item.hasKey("sessionId") and item["sessionId"].kind != JNull:
        if item["sessionId"].kind != JString:
          raiseCheckpointError(ckMalformedPackage, "Checkpoint action 'sessionId' must be a string.")
        itemSid = item["sessionId"].getStr().strip()
        if itemSid.len > 0:
          if cpSessionId.len > 0 and itemSid != cpSessionId:
            raiseCheckpointError(
              ckSessionMismatch,
              "Checkpoint action '" & actId & "' sessionId '" & itemSid &
              "' mismatches checkpoint sessionId '" & cpSessionId & "'."
            )
          if inferredSessionId.len > 0 and inferredSessionId != itemSid:
            raiseCheckpointError(
              ckSessionMismatch,
              "Conflicting action sessionIds '" & inferredSessionId & "' and '" & itemSid & "' in checkpoint."
            )
          inferredSessionId = itemSid
      let actRec = ActionRecord(
        actionId: actId,
        parentActionId: item{"parentActionId"}.getStr(""),
        sessionId: (if itemSid.len > 0: itemSid else: cpSessionId),
        runId: item{"runId"}.getStr(""),
        toolCallId: item{"toolCallId"}.getStr(""),
        toolName: item{"toolName"}.getStr(""),
        arguments: item{"arguments"}.getStr(""),
        state: parseActionStateStrict(item{"state"}.getStr("")),
        artifactId: item{"artifactId"}.getStr(""),
        startedAtMs: (if item.hasKey("startedAtMs"): item["startedAtMs"].getBiggestInt() else: 0'i64),
        endedAtMs: (if item.hasKey("endedAtMs"): item["endedAtMs"].getBiggestInt() else: 0'i64),
        durationMs: (if item.hasKey("durationMs"): item["durationMs"].getBiggestInt() else: 0'i64),
        detail: item{"detail"}.getStr("")
      )
      actionsById[actId] = actRec
      importedActions.add(actRec)

  # 2. Validate and resolve all artifacts BEFORE restoring execution!
  var loadedArtifacts = initOrderedTable[string, TaskArtifactRef]()
  if node.hasKey("artifacts"):
    if node["artifacts"].kind != JArray:
      raiseCheckpointError(ckMalformedPackage, "Checkpoint 'artifacts' must be a JSON array.")
    for item in node["artifacts"]:
      if item.kind != JObject:
        raiseCheckpointError(ckMalformedPackage, "Checkpoint artifact entry must be a JSON object.")
      let art = TaskArtifactRef(
        refId: item{"refId"}.getStr(""),
        kind: item{"kind"}.getStr(""),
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
        let expectedRefId = "file:" & normalizePath(art.relativePath)
        if art.refId != expectedRefId:
          raiseCheckpointError(
            ckInconsistentState,
            "Artifact refId '" & art.refId & "' does not match relativePath '" & art.relativePath & "' (expected '" & expectedRefId & "')."
          )
      elif art.kind == "storage_artifact":
        if art.artifactId.strip().len == 0:
          raiseCheckpointError(ckInconsistentState, "Storage artifact entry has empty 'artifactId'.")
        if art.required and (storage == nil or not storage.hasArtifact(art.artifactId)):
          raiseCheckpointError(
            ckMissingArtifact,
            "Required storage artifact '" & art.artifactId & "' is not accessible in storage backend."
          )
        if storage != nil and storage.hasArtifact(art.artifactId):
          let metaOpt = storage.getArtifactMeta(art.artifactId)
          if metaOpt.isSome:
            let artSid = metaOpt.get().sessionId.strip()
            if artSid.len > 0:
              if cpSessionId.len > 0 and artSid != cpSessionId:
                raiseCheckpointError(
                  ckSessionMismatch,
                  "Storage artifact '" & art.artifactId & "' belongs to session '" & artSid &
                  "', incompatible with checkpoint sessionId '" & cpSessionId & "'."
                )
              if inferredSessionId.len > 0 and inferredSessionId != artSid:
                raiseCheckpointError(
                  ckSessionMismatch,
                  "Storage artifact '" & art.artifactId & "' sessionId '" & artSid &
                  "' conflicts with '" & inferredSessionId & "'."
                )
              inferredSessionId = artSid
        let expectedRefId = "art:" & art.artifactId
        if art.refId != expectedRefId:
          raiseCheckpointError(
            ckInconsistentState,
            "Storage artifact refId '" & art.refId & "' does not match artifactId '" & art.artifactId & "'."
          )
      else:
        raiseCheckpointError(
          ckInconsistentState,
          "Unsupported checkpoint artifact kind '" & art.kind & "'."
        )

      if art.producerActionId.len > 0:
        if not actionsById.hasKey(art.producerActionId):
          raiseCheckpointError(
            ckInconsistentState,
            "Artifact '" & art.refId & "' references unknown producerActionId '" & art.producerActionId & "'."
          )
        if actionsById[art.producerActionId].state notin {asCompleted, asReconciled}:
          raiseCheckpointError(
            ckInconsistentState,
            "Artifact '" & art.refId & "' references non-completed producerActionId '" & art.producerActionId & "'."
          )

      if loadedArtifacts.hasKey(art.refId):
        raiseCheckpointError(ckInconsistentState, "Duplicate artifact refId '" & art.refId & "' in checkpoint.")
      loadedArtifacts[art.refId] = art

  # 3. Validate verifiedSteps (existence in procedure + uniqueness)
  var verified: seq[string] = @[]
  if node.hasKey("verifiedSteps"):
    if node["verifiedSteps"].kind != JArray:
      raiseCheckpointError(ckMalformedPackage, "Checkpoint 'verifiedSteps' must be a JSON array.")
    for v in node["verifiedSteps"]:
      if v.kind != JString:
        raiseCheckpointError(ckMalformedPackage, "Checkpoint 'verifiedSteps' entries must be strings.")
      let stepName = v.getStr("")
      if procDef.findStep(stepName).isNone:
        raiseCheckpointError(
          ckInconsistentState,
          "Checkpoint references unknown verified step '" & stepName &
          "' for procedure '" & procId & "'."
        )
      if stepName in verified:
        raiseCheckpointError(
          ckInconsistentState,
          "Duplicate verified step '" & stepName & "' in checkpoint."
        )
      verified.add(stepName)

  # 4. Parse recordedErrors & suspension before budget validation so legacy checkpoints
  #    without `budget.inferenceAttempts` can reconstruct prior `generate` attempts without
  #    ever granting a fresh budget.
  var recordedErrors: seq[TaskErrorRecord] = @[]
  if node.hasKey("recordedErrors"):
    if node["recordedErrors"].kind != JArray:
      raiseCheckpointError(ckMalformedPackage, "Checkpoint 'recordedErrors' must be a JSON array.")
    for item in node["recordedErrors"]:
      if item.kind != JObject:
        raiseCheckpointError(ckMalformedPackage, "Checkpoint recordedError entry must be a JSON object.")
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

  # 5. Validate budget strictly (no silent clamping of negative or contradictory counters!)
  #    Legacy v1 checkpoints lacking `budget.inferenceAttempts`:
  #    - Reconstruct `inferenceAttempts = inferencesUsed + legacyFailedInferences`, where
  #      `legacyFailedInferences` counts `recordedErrors` with `kind in {ekProviderUnavailable, ekLLM}`
  #      excluding `NoActiveProviderErrorMsg` (where `generate` was never invoked), or `1` when
  #      `recordedErrors` is empty/absent yet `suspension.code == "provider_unavailable"` (excluding
  #      `NoActiveProviderErrorMsg`).
  #    - If error history was omitted externally and no suspension trace exists, `inferenceAttempts`
  #      defaults to `inferencesUsed` (the verifiable lower bound, so already-used responses are never
  #      reset to zero; unrecorded failed calls without error/suspension traces cannot be inferred).
  if not node.hasKey("budget") or node["budget"].kind != JObject:
    raiseCheckpointError(ckMalformedPackage, "Checkpoint missing 'budget' JSON object.")
  let bNode = node["budget"]
  if not bNode.hasKey("tokensUsed") or bNode["tokensUsed"].kind != JObject:
    raiseCheckpointError(ckMalformedPackage, "Checkpoint budget missing 'tokensUsed' JSON object.")
  let tNode = bNode["tokensUsed"]

  let maxSteps = requireBudgetInt(bNode, "maxSteps")
  let stepsUsed = requireBudgetInt(bNode, "stepsUsed")
  let maxToolCalls = requireBudgetInt(bNode, "maxToolCalls")
  let toolCallsUsed = requireBudgetInt(bNode, "toolCallsUsed")
  let maxInferences = requireBudgetInt(bNode, "maxInferences")
  let inferencesUsed = requireBudgetInt(bNode, "inferencesUsed")
  let maxTotalTokens = requireBudgetInt(bNode, "maxTotalTokens")
  let promptTokens = requireBudgetInt(tNode, "promptTokens")
  let completionTokens = requireBudgetInt(tNode, "completionTokens")
  let totalTokens = requireBudgetInt(tNode, "totalTokens")

  if maxSteps <= 0 or maxSteps > 10_000 or stepsUsed < 0 or stepsUsed > maxSteps:
    raiseCheckpointError(
      ckInconsistentState,
      "Inconsistent step budget in checkpoint (stepsUsed=" & $stepsUsed & ", maxSteps=" & $maxSteps & ")."
    )
  if maxToolCalls < 0 or toolCallsUsed < 0 or (maxToolCalls > 0 and toolCallsUsed > maxToolCalls):
    raiseCheckpointError(
      ckInconsistentState,
      "Inconsistent tool-call budget in checkpoint (toolCallsUsed=" & $toolCallsUsed & ", maxToolCalls=" & $maxToolCalls & ")."
    )
  if maxInferences < 0 or inferencesUsed < 0 or (maxInferences > 0 and inferencesUsed > maxInferences):
    raiseCheckpointError(
      ckInconsistentState,
      "Inconsistent inference budget in checkpoint (inferencesUsed=" & $inferencesUsed & ", maxInferences=" & $maxInferences & ")."
    )

  var recordedFailedInferences = 0
  for er in recordedErrors:
    if er.kind in {ekProviderUnavailable, ekLLM} and er.message != NoActiveProviderErrorMsg:
      inc recordedFailedInferences
  if recordedFailedInferences == 0 and suspOpt.isSome:
    let sp = suspOpt.get()
    if sp.code == "provider_unavailable" and NoActiveProviderErrorMsg notin sp.reason:
      recordedFailedInferences = 1
  let minHistoricalAttempts = inferencesUsed + recordedFailedInferences

  var inferenceAttempts = 0
  if bNode.hasKey("inferenceAttempts"):
    inferenceAttempts = requireBudgetInt(bNode, "inferenceAttempts")
    let maxAllowedAttempts =
      if maxInferences > 0: max(maxInferences, minHistoricalAttempts)
      else: 0
    if inferenceAttempts < 0 or inferenceAttempts < inferencesUsed or
       (maxInferences > 0 and inferenceAttempts > maxAllowedAttempts):
      raiseCheckpointError(
        ckInconsistentState,
        "Inconsistent inference attempt budget in checkpoint (inferenceAttempts=" & $inferenceAttempts &
        ", inferencesUsed=" & $inferencesUsed & ", maxInferences=" & $maxInferences & ")."
      )
  else:
    inferenceAttempts = minHistoricalAttempts

  if maxTotalTokens < 0 or promptTokens < 0 or completionTokens < 0 or totalTokens < 0:
    raiseCheckpointError(
      ckInconsistentState,
      "Negative token counters in checkpoint budget."
    )
  if promptTokens + completionTokens != totalTokens:
    raiseCheckpointError(
      ckInconsistentState,
      "Token budget mismatch: promptTokens (" & $promptTokens & ") + completionTokens (" &
      $completionTokens & ") != totalTokens (" & $totalTokens & ")."
    )
  # A *consistent* overrun (totalTokens > maxTotalTokens) remains importable so the
  # observed usage stays visible across process boundaries. Resume must not grant a
  # fresh provider call when already over ceiling (enforced by the task runtime).
  # Incoherent counters above still raise ckInconsistentState.
  if inferencesUsed == 0 and totalTokens > 0:
    raiseCheckpointError(
      ckInconsistentState,
      "Checkpoint reports totalTokens=" & $totalTokens & " with inferencesUsed=0."
    )

  let restoredBudget = TaskBudget(
    maxSteps: maxSteps,
    stepsUsed: stepsUsed,
    maxToolCalls: maxToolCalls,
    toolCallsUsed: toolCallsUsed,
    maxInferences: maxInferences,
    inferenceAttempts: inferenceAttempts,
    inferencesUsed: inferencesUsed,
    maxTotalTokens: maxTotalTokens,
    tokensUsed: TokenUsage(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      totalTokens: totalTokens
    )
  )

  # 5. Parse and cross-validate stepAttempts against procedure, actions, budget & artifacts
  var attempts: seq[StepAttemptRecord] = @[]
  var nonReconciledAttempts = 0
  if node.hasKey("stepAttempts"):
    if node["stepAttempts"].kind != JArray:
      raiseCheckpointError(ckMalformedPackage, "Checkpoint 'stepAttempts' must be a JSON array.")
    for item in node["stepAttempts"]:
      if item.kind != JObject:
        raiseCheckpointError(ckMalformedPackage, "Checkpoint stepAttempt entry must be a JSON object.")
      var parsedDenial = none(ToolDenialInfo)
      if item.hasKey("denial") and item["denial"].kind == JObject:
        let dInfo = denialInfoFromJson(item["denial"])
        if dInfo.denied:
          parsedDenial = some(dInfo)
      let att = StepAttemptRecord(
        stepName: item{"stepName"}.getStr(""),
        actionId: item{"actionId"}.getStr(""),
        toolCallId: item{"toolCallId"}.getStr(""),
        toolName: item{"toolName"}.getStr(""),
        arguments: item{"arguments"}.getStr(""),
        decisionSource: parseDecisionSourceStrict(item{"decisionSource"}.getStr("")),
        state: parseActionStateStrict(item{"state"}.getStr("")),
        denial: parsedDenial,
        rawOutput: item{"rawOutput"}.getStr(""),
        artifactId: item{"artifactId"}.getStr(""),
        relativePath: item{"relativePath"}.getStr(""),
        verified: item{"verified"}.getBool(false),
        superseded: item{"superseded"}.getBool(false),
        timestampMs: (if item.hasKey("timestampMs"): item["timestampMs"].getBiggestInt() else: 0'i64)
      )
      if att.stepName.len > 0 and procDef.findStep(att.stepName).isNone:
        raiseCheckpointError(
          ckInconsistentState,
          "StepAttempt references unknown procedure step '" & att.stepName & "'."
        )
      if att.actionId.len > 0:
        if not actionsById.hasKey(att.actionId):
          raiseCheckpointError(
            ckInconsistentState,
            "StepAttempt for '" & att.stepName & "' references missing actionId '" & att.actionId & "'."
          )
        let linkedAct = actionsById[att.actionId]
        if linkedAct.toolName != att.toolName or linkedAct.state != att.state:
          raiseCheckpointError(
            ckInconsistentState,
            "StepAttempt '" & att.actionId & "' mismatches its correlated journal ActionRecord."
          )
      if att.verified:
        if att.state notin {asCompleted, asReconciled}:
          raiseCheckpointError(
            ckInconsistentState,
            "Verified StepAttempt '" & att.actionId & "' cannot have state '" & $att.state & "'."
          )
        if att.stepName.len > 0 and att.stepName notin verified:
          raiseCheckpointError(
            ckInconsistentState,
            "Verified StepAttempt for '" & att.stepName & "' is missing from 'verifiedSteps'."
          )
        if att.relativePath.len > 0:
          let expFileRef = "file:" & normalizePath(att.relativePath)
          if not loadedArtifacts.hasKey(expFileRef):
            raiseCheckpointError(
              ckInconsistentState,
              "Verified StepAttempt '" & att.actionId & "' references file '" & att.relativePath &
              "' missing from checkpoint 'artifacts'."
            )
        if att.artifactId.len > 0:
          let expArtRef = "art:" & att.artifactId
          if not loadedArtifacts.hasKey(expArtRef):
            raiseCheckpointError(
              ckInconsistentState,
              "Verified StepAttempt '" & att.actionId & "' references storage artifact '" &
              att.artifactId & "' missing from checkpoint 'artifacts'."
            )
      if att.state != asReconciled:
        inc nonReconciledAttempts
      attempts.add(att)

  if restoredBudget.toolCallsUsed < nonReconciledAttempts:
    raiseCheckpointError(
      ckInconsistentState,
      "Budget toolCallsUsed (" & $restoredBudget.toolCallsUsed &
      ") is smaller than recorded tool attempts (" & $nonReconciledAttempts & ")."
    )

  # 6. Every verified tool-backed step MUST have a correlated verified StepAttemptRecord!
  var nonReconciledVerifiedSteps = 0
  for vName in verified:
    let step = procDef.findStep(vName).get()
    if step.proposeAction != nil or step.referencedTools.len > 0:
      var foundEvidence = false
      var wasReconciled = false
      for att in attempts:
        if att.stepName == vName and att.verified and att.state in {asCompleted, asReconciled}:
          if step.referencedTools.len == 0 or att.toolName in step.referencedTools:
            foundEvidence = true
            if att.state == asReconciled:
              wasReconciled = true
            break
      if not foundEvidence:
        raiseCheckpointError(
          ckInconsistentState,
          "Verified tool step '" & vName & "' has no correlated verified execution attempt in checkpoint."
        )
      if not wasReconciled:
        inc nonReconciledVerifiedSteps
    else:
      inc nonReconciledVerifiedSteps

  if restoredBudget.stepsUsed < nonReconciledVerifiedSteps:
    raiseCheckpointError(
      ckInconsistentState,
      "Budget stepsUsed (" & $restoredBudget.stepsUsed &
      ") is smaller than verified steps (" & $nonReconciledVerifiedSteps & ")."
    )

  let obsNode =
    if node.hasKey("observations") and node["observations"].kind == JObject:
      node["observations"].copy()
    else:
      newJObject()

  let taskIdStr = node{"taskId"}.getStr("").strip()
  if taskIdStr.len == 0:
    raiseCheckpointError(ckMalformedPackage, "Checkpoint missing non-empty 'taskId'.")

  let primaryRef = node{"primaryArtifactRef"}.getStr("")
  if primaryRef.len > 0:
    let expPrimaryRef = "file:" & normalizePath(primaryRef)
    if not loadedArtifacts.hasKey(expPrimaryRef) and not loadedArtifacts.hasKey("art:" & primaryRef):
      raiseCheckpointError(
        ckInconsistentState,
        "Checkpoint primaryArtifactRef '" & primaryRef & "' is missing from checkpoint 'artifacts'."
      )

  let restoredState = TaskState(
    taskId: taskIdStr,
    goal: node{"goal"}.getStr(procDef.goal),
    procedureId: procDef.id,
    procedureVersion: procDef.version,
    policyId: node{"policyId"}.getStr("deterministic"),
    activeSource: parseDecisionSourceStrict(node{"activeSource"}.getStr("dsDeterministic")),
    status: parseOutcomeStatusStrict(node{"status"}.getStr("tosSuspended")),
    businessStatus: parseBusinessStatusStrict(node{"businessStatus"}.getStr("bcsNotApplicable")),
    businessDetail: node{"businessDetail"}.getStr(""),
    primaryArtifactRef: primaryRef,
    observations: obsNode,
    verifiedSteps: verified,
    stepAttempts: attempts,
    artifacts: loadedArtifacts,
    budget: restoredBudget,
    suspension: suspOpt,
    recordedErrors: recordedErrors
  )

  # 7. Procedure-specific domain & cross-field invariant check (e.g. step ordering, observation/hash coherence)
  if procDef.validateState != nil:
    let stateErrOpt = procDef.validateState(restoredState.toView(), resumeBaseDir)
    if stateErrOpt.isSome:
      raiseCheckpointError(ckInconsistentState, stateErrOpt.get())

  return (procDef, restoredState, importedActions)
