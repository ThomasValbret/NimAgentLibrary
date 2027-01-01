## nimagent - Core Runtime Types, Lifecycle & State Management
## ===========================================================
## Defines the `Agent` heap structure, `RuntimeMode` (`rtOneShot`, `rtInteractive`, `rtDaemon`),
## `AgentModality`, `RuntimeHooks`, `ConfirmationCallback`, `Session` + `StorageBackend` +
## `ExecutionJournal` + `DiagnosticTracer` wiring, dynamic runtime configuration,
## non-destructive context compaction, and background daemon heartbeat execution.

import ../utils/async_compat
import ../runtime/command_output
export command_output
import ../utils/json_compat
import ../adaptation/correction
import ../cognition/metacognition
import ../messages
import ../providers/base
import ../storage/backend
import ../memory/session
import ../memory/basic_memory
import ../context/compaction
import ../context/builder
import ../context/task_assembler
import ../context/evidence
import ../tools/[registry, composition_contract]
import ../runtime/journal
import ../runtime/trace
import ./config
import ./security
import ./run_result
import ../runtime/errors
import std/[strutils, options, tables]

# Adapter selection is compile-time; runtime locks never imply exclusion.
when NimAgentWithOpenAI: import ../providers/openai_compatible
when NimAgentWithOllama: import ../providers/ollama
when NimAgentWithAnthropic: import ../providers/anthropic
when NimAgentWithGemini: import ../providers/gemini
when NimAgentWithLMStudio: import ../providers/lmstudio
when NimAgentWithLlamaCpp: import ../providers/llamacpp

when NimAgentWithRag:
  import ../memory/vector_memory

when NimAgentWithSkills:
  import ../skills/skill_manager

when NimAgentWithWorkspace:
  import ./workspace

export session, builder, journal

const BehaviorFact* = "_nimagent.behaviorContract"

type
  RuntimeMode* = enum
    rtOneShot      ## Single task execution then exit (default)
    rtInteractive  ## Multi-turn interactive session
    rtDaemon       ## Persistent background runtime driven by heartbeat ticks

  AgentModality* = enum
    modText           ## Text-to-Text (default)
    modVision         ## Multimodal Image + Text
    modSound          ## Audio + Text
    modSoundToSound   ## Pure audio
    modVisionToVision ## Pure video

  ApprovalRequest* = object
    sessionId*, runId*, actionId*, toolCallId*, toolName*, reason*: string
    arguments*: JsonNode  ## Private copy for the trusted controller.

  ApprovalDecision* = object
    sessionId*, runId*, actionId*, decisionId*: string
    approved*: bool

  ApprovalHandler* = proc(request: ApprovalRequest): Future[ApprovalDecision] {.closure.}

  ConfirmationCallback* = proc(
    agent: Agent,
    toolName: string,
    args: JsonNode,
    reason: string
  ): Future[bool] {.closure.}

  MandateCheckCallback* = proc(
    agent: Agent,
    toolName: string,
    args: JsonNode
  ): MandateCheckResult {.closure.}

  HeartbeatCallback* = proc(agent: Agent, tick: int): Future[bool] {.closure.}

  RuntimeHooks* = ref object
    onCommandOutput*: ProcessOutputObserver
    sessionCalls*: seq[HookCall]
    calls*: seq[HookCall] ## Ordered optional tool calls and local host utilities.
    beforeInference*: proc(agent: Agent, messages: seq[Message]): Future[bool] {.closure.}
    afterInference*: proc(agent: Agent, response: Message): Future[void] {.closure.}
    beforeToolCall*: proc(agent: Agent, toolName: string, args: JsonNode): Future[bool] {.closure.}
    afterToolCall*: proc(agent: Agent, toolName: string, result: string): Future[void] {.closure.}
    onError*: proc(agent: Agent, error: ref Exception): Future[void] {.closure.}
    onCycleEnd*: proc(agent: Agent, step: int, response: string): Future[void] {.closure.}

  CallAdjustment* = object
    arguments*, refusal*, repairHint*: string
    contractCategories*: seq[string]
    sessionMessageId*: string
    callIndex*: int
    guardedPatch*: bool
    receipts*: seq[JsonNode]

  CallNormalizer* = proc(call: ToolCall, schema: JsonNode, patch: bool): CallAdjustment {.closure.}

  PresentationCallbacks* = object
    allows*: proc(owner, name: string): bool {.closure.}
    fragment*: proc(owner, id, content: string): string {.closure.}
    manifest*: proc(names, skills: seq[string]): JsonNode {.closure.}
    instructions*: proc(): string {.closure.}
    selectedInstructions*: proc(names, skills: seq[string]): string {.closure.}
    skillSelected*: proc(name: string): bool {.closure.}

  PresentationBinding* = ref object of RootObj
    callbacks: PresentationCallbacks
    contractDigest: string

  TurnObservation* = object
    diagnosis*: Diagnosis
    call*: ToolCall
    actionId*, output*, diagnosticCode*, denialStage*: string
    state*: ActionState
    error*: ErrorKind
    followupFailed*: bool ## A settled native action can still have a failed follow-up.
  TurnAdvice* = object
    suspension*, reminder*, resumeCondition*: string
  BehaviorBinding* = ref object
    assessResult*: proc(agent: Agent, runId: string, item: TurnObservation): Diagnosis {.closure.}
    editorContract*: string ## Strategy captured by a specialized editing policy.
    editorOverride*: bool ## Host override captured by that binding.
    compactContext*: bool ## No decision envelope required for this binding.
    presentedTools*: seq[string]
    context*: proc(agent: Agent, request: var DecisionContextRequest) {.closure.}
    presenting*: proc(agent: Agent, runId: string, schema: JsonNode) {.closure.}
    verifierResult*: proc(agent: Agent, runId, status: string, refs: seq[string]) {.closure.}
    afterTurn*: proc(agent: Agent, runId: string, actions: seq[TurnObservation]): TurnAdvice {.closure.}

  ContextContributor* = object
    id*: string
    collect*: proc(agent: Agent): FragmentContribution {.closure.}
    collectRole*: proc(): RoleInstructions {.closure.} ## Host-authorized role contribution.
    refreshEvidence*: proc(agent: Agent, ledger: EvidenceLedger) {.closure.} ## Before any source projection.
    permanent*: bool ## Effect-bound sources cannot be removed independently of their guards.
    maxContextTokens*, reservedOutputTokens*: int ## Optional tighter request envelope.

  GoalSettlementVerdict* = enum
    gsvVerifiedSuccess, gsvVerifiedFailure
  GoalSettlementEvent* = object
    sessionId*, goalId*, runId*: string
    verdict*: GoalSettlementVerdict
  GoalSettlementObserver* = object
    id*: string
    notify*: proc(agent:Agent,event:GoalSettlementEvent) {.closure.}

  ModuleInstallFact* = object
    ## Observed net changes during successful installation, not claimed ownership.
    kind*: ControlModuleKind
    controls*, toolDelta*, contributorDelta*: int

  Agent* = ref object
    installedModuleFacts: seq[ModuleInstallFact]
    goalSettlementObservers: seq[GoalSettlementObserver]
    localPreferences:JsonNode
    operatorAttached: bool
    turnSampling*: proc(options: var GenerationOptions) {.closure.}
      ## Optional host adjustment of a per-turn snapshot, never the shared provider.
    contributors: seq[ContextContributor]
    roleHandler: proc(verb, key, value: string): string {.closure.}
    callNormalizer: CallNormalizer
    activePresentation: PresentationBinding
    behavior*: BehaviorBinding ## Optional policy on the existing ReAct and context paths.
    name*: string
    config*: AgentConfig
    runtimeMode*: RuntimeMode
    executionMode*: ExecutionMode
    running*: bool
    offline*: bool                         ## True when explicitly constructed without any LLM provider
    provider*: LLMProvider
    storage*: StorageBackend               ## Shared backing storage (`MemoryStorageBackend` or `FileStorageBackend`)
    session*: Session                      ## Single source of truth for retained history, working memory & summaries
    memory*: MemoryHistory                 ## Compatible delegating facade over `session`
    journal*: ExecutionJournal             ## Single operational event, action-state, checkpoint & sink hub
    lastContextManifest*: Option[ContextManifest]
    contextRequestFactory*: proc(agent: Agent): DecisionContextRequest {.closure.}
    cognitivePolicy: Option[CognitivePolicy]
    cognitiveClassifier: CognitiveClassifier
    when NimAgentWithRag:
      vectorMemory*: VectorMemory
    tools*: ToolRegistry
    sessionOpening*: string ## Current lifecycle epoch, empty outside a managed session.
    sessionHookFailed*: bool
    metaBindings*: seq[MetaBinding]
    hooks*: RuntimeHooks
    when NimAgentWithSkills:
      skills*: SkillManager
    when NimAgentWithWorkspace:
      workspace*: Workspace
    modalities*: set[AgentModality]
    security*: bool  ## Active security switch (true by default); per-tool levels come from ToolRegistry
    mandateRequired*: bool ## Fail-closed profile: requires `security == true` and `mandateCheck != nil` before any tool runs
    when NimAgentWithSecurity:
      validator*: GenericValidator
    priceSnapshot*: proc(family, model, served: string, usage: TokenUsage, attrs: JsonNode) {.closure.}
    recordProviderAttempts*: bool ## Opt in to body-free, per-request transport events in this journal.
    approvalHandler*: ApprovalHandler ## Optional routed confirmation; takes precedence over the legacy callback.
    confirmationHandler*: ConfirmationCallback
    mandateCheck*: MandateCheckCallback
    control: Option[ControlPolicy]
    moduleControls: seq[ControlDeclaration]
    controlInitialized, modulesInstalled: bool
    allowedRuntimeConfigs*: set[ConfigFeature]
    budgetHistoryUnknown: bool
    selectionRestored: bool
    providerLocked: bool
    directProvider: LLMProvider # Original configured adapter while inference is delegated.
    inferenceProfile: string
    modelLocked: bool
    forceJson*: bool
    totalUsage*: TokenUsage
    runCancellation*: RunCancellation ## Optional host-owned stop gate; no implicit cancellation
    toolCallBudget*: ProviderSendRegistry ## Optional dispatch ceiling, shared through storage

proc requireModuleIdle*(agent: Agent) =
  if agent == nil or agent.session == nil or agent.journal == nil or agent.session.advancingGoal or
      agent.session.isSessionRunBusy or agent.journal.indeterminateActions.len > 0:
    raise newException(ValueError, "Module changes require an idle reconciled session")

proc claimOperator*(agent: Agent): proc() {.closure.} =
  ## Local and remote interactive hosts share one dispatcher and one owner.
  ## The release callback belongs to this claim and is safe to call twice.
  agent.requireModuleIdle()
  if agent.operatorAttached: raise newException(ValueError, "Agent already has an operator")
  agent.operatorAttached = true
  var released = false
  result = proc() =
    if not released:
      agent.operatorAttached = false
      released = true

proc attachGoalSettlementObserver*(agent:Agent,observer:GoalSettlementObserver) =
  ## Trusted optional synchronous observer, after the goal board has been saved
  ## and its run lock released. No dependency on a learning or state module.
  agent.requireModuleIdle()
  if observer.id.len notin 1..128 or observer.notify==nil or
      not observer.id.allCharsInSet(IdentChars + {'-','.'}):
    raise newException(ValueError,"Invalid goal settlement observer")
  if agent.goalSettlementObservers.len>=16:
    raise newException(ValueError,"Goal settlement observer ceiling")
  for item in agent.goalSettlementObservers:
    if item.id==observer.id: raise newException(ValueError,"Duplicate goal settlement observer")
  agent.goalSettlementObservers.add(observer)

proc hasGoalSettlementObservers*(agent:Agent):bool =
  agent!=nil and agent.goalSettlementObservers.len>0

proc notifyGoalSettlement*(agent:Agent,event:GoalSettlementEvent) =
  ## Observers do not determine the returned goal verdict. Ordinary
  ## exceptions from optional observers are isolated, including diagnostic
  ## persistence failure. Defects/process crashes cannot be isolated here.
  if not agent.hasGoalSettlementObservers(): return
  let observers= @(agent.goalSettlementObservers)
  for observer in observers:
    try:
      observer.notify(agent,event)
    except CatchableError:
      try:
        discard agent.journal.emitEvent(jekPolicyDecision,runId=event.runId,
          attributes= %*{"purpose":"goal_settlement_observer",
            "observer":observer.id,"outcome":"observer_failed"})
      except CatchableError: discard

proc attachCognition*(agent: Agent, policy = defaultCognitivePolicy(),
    classifier: CognitiveClassifier = nil) =
  agent.requireModuleIdle()
  validateCognitivePolicy(policy)
  if agent.cognitivePolicy.isSome:
    agent.tools.removeOwnedTool(CognitiveComputeToolName,CognitiveComputeOwner)
  agent.cognitivePolicy = some(policy)
  agent.cognitiveClassifier = classifier

proc detachCognition*(agent: Agent) =
  agent.requireModuleIdle()
  agent.tools.removeOwnedTool(CognitiveComputeToolName,CognitiveComputeOwner)
  agent.cognitivePolicy = none(CognitivePolicy)
  agent.cognitiveClassifier = nil

proc hasCognition*(agent: Agent): bool =
  agent.cognitivePolicy.isSome

proc cognitiveMethodAllowed*(agent: Agent, methodKind: CognitiveMethod): bool =
  agent != nil and agent.cognitivePolicy.isSome and
    methodKind in agent.cognitivePolicy.get().allowed

proc cognitiveExecutionAllowed*(agent: Agent, methodName: string): bool =
  if not agent.hasCognition or not agent.cognitivePolicy.get().executableProcedures: return false
  for kind in CognitiveMethod:
    if $kind == methodName and kind notin {cgmDirect,cgmResearch}:
      return agent.cognitiveMethodAllowed(kind)

proc cognitivePolicySnapshot*(agent: Agent): Option[CognitivePolicy] =
  ## Read-only value for host preflight and diagnostics; no provider call.
  agent.cognitivePolicy

proc hasMetacognition*(agent: Agent): bool =
  agent.hasCognition and agent.cognitivePolicy.get().metacognition

proc applyCognition*(agent: Agent, request: var DecisionContextRequest,
    fallbackTask = "", inspectDialogue = true, afterObservation = false,
    meta = MetaDecision()) =
  if not agent.hasCognition: return
  var input = CognitiveInput(task:request.continuity.goal,
    afterObservation:afterObservation,blocked:request.continuity.blockingErrors.len>0,
    multipleAxes:request.queryFacets.len>1)
  if request.ledger != nil:
    # Only relevant contradictions trigger abduction; unrelated historical data
    # should not turn simple questions into investigations.
    for contradiction in request.ledger.activeContradictions():
      if contradictionRelevance(contradiction.topic & " " & contradiction.summary,request.searchQuery)>0:
        input.contradictory = true
        break
  if input.task.len == 0: input.task = fallbackTask
  if inspectDialogue and agent.session != nil:
    for i in countdown(agent.session.entries.high,0):
      let entry = agent.session.entries[i]
      if entry.message.role == Role.Tool: input.afterObservation = true
      if entry.message.role == Role.User:
        if input.task.len == 0: input.task = agent.session.getFullEntryContent(i)
        break
  request.cognition = chooseCognition(agent.cognitivePolicy.get(),input,agent.cognitiveClassifier)
  if agent.hasMetacognition:
    applyMetaDecision(request.cognition,meta,agent.cognitivePolicy.get().allowed)

proc attachContributor*(agent: Agent, contributor: ContextContributor) =
  agent.requireModuleIdle()
  if contributor.id.len == 0 or not contributor.id.allCharsInSet(IdentChars + {'-', '.'}) or
      (contributor.collect == nil) == (contributor.collectRole == nil) or min(contributor.maxContextTokens, contributor.reservedOutputTokens) < 0:
    raise newException(ValueError, "Invalid context contributor")
  for existing in agent.contributors:
    if existing.collectRole != nil and contributor.collectRole != nil:
      raise newException(ValueError, "An active role is already attached")
    if existing.id == contributor.id: raise newException(ValueError, "Duplicate contributor: " & contributor.id)
  agent.contributors.add(contributor)

proc removeContributor*(agent: Agent, id: string) =
  agent.requireModuleIdle()
  for i, source in agent.contributors:
    if source.id == id:
      if source.permanent: raise newException(ValueError, "Contributor is bound to a host policy")
      agent.contributors.delete(i)
      return
  raise newException(ValueError, "Unknown contributor: " & id)

proc contributorIds*(agent: Agent): seq[string] =
  for source in agent.contributors: result.add(source.id)

proc hasContributors*(agent: Agent): bool = agent.contributors.len > 0

proc activeRoleId*(agent:Agent):string =
  for source in agent.contributors:
    if source.collectRole != nil: return source.collectRole().id

proc collectContributions*(agent: Agent, request: var DecisionContextRequest) =
  for source in agent.contributors:
    if source.refreshEvidence != nil: source.refreshEvidence(agent, request.ledger)
  for source in agent.contributors:
    if source.collectRole != nil:
      request.role = source.collectRole()
      continue
    let batch = source.collect(agent)
    if batch.maxTokens < 0: raise newException(ValueError, "Negative contributor ceiling")
    request.contributions.add((source.id, batch))
    if source.maxContextTokens > 0:
      request.maxContextTokens = if request.maxContextTokens > 0: min(request.maxContextTokens, source.maxContextTokens)
                                 else: source.maxContextTokens
    request.reservedOutputTokens = max(request.reservedOutputTokens, source.reservedOutputTokens)

proc normalizeArguments*(agent: Agent): CallNormalizer = agent.callNormalizer
proc presentation*(agent: Agent): PresentationBinding = agent.activePresentation

proc attachNormalizer*(agent: Agent, normalizer: CallNormalizer, digest: string) =
  agent.requireModuleIdle()
  agent.session.setFact("_nimagent.normalization",digest)
  agent.callNormalizer = normalizer

proc digest*(binding: PresentationBinding): string = binding.contractDigest
proc allows*(binding: PresentationBinding, owner,name:string):bool = binding.callbacks.allows(owner,name)
proc fragment*(binding: PresentationBinding, owner,id,content:string):string =
  binding.callbacks.fragment(owner,id,content)
proc instructions*(binding: PresentationBinding):string = binding.callbacks.instructions()
proc instructions*(binding: PresentationBinding, names, skills: seq[string]): string =
  if binding.callbacks.selectedInstructions != nil: binding.callbacks.selectedInstructions(names, skills)
  else: binding.instructions()
proc skillSelected*(binding: PresentationBinding, name:string):bool = binding.callbacks.skillSelected(name)
proc manifest*(binding: PresentationBinding, names,skills:seq[string]):JsonNode =
  binding.callbacks.manifest(names,skills)

proc attachPresentation*(agent: Agent, binding: PresentationBinding, callbacks = PresentationCallbacks(),
                         digest = "") =
  agent.requireModuleIdle()
  if binding != nil:
    if binding.contractDigest.len > 0 or digest.len == 0 or callbacks.allows == nil or
        callbacks.fragment == nil or callbacks.instructions == nil or callbacks.skillSelected == nil or callbacks.manifest == nil:
      raise newException(ValueError,"A fresh and complete presentation binding is required")
    binding.callbacks = callbacks
    binding.contractDigest = digest
  agent.session.setFact("_nimagent.presentation",(if binding == nil: "" else: digest))
  agent.activePresentation = binding

proc defaultHooks*(): RuntimeHooks =
  RuntimeHooks(
    beforeInference: nil,
    afterInference: nil,
    beforeToolCall: nil,
    afterToolCall: nil,
    onError: nil,
    onCycleEnd: nil
  )

proc parseExecutionMode*(raw: string): ExecutionMode =
  case raw.strip().toLowerAscii()
  of "react", "emreact":
    emReAct
  of "direct", "emdirect", "oneshot", "single":
    emDirect
  of "plan", "plan_and_execute", "planandexecute", "emplanandexecute":
    emPlanAndExecute
  of "structured", "emstructured", "json":
    emStructured
  of "stream", "emstream":
    emStream
  else:
    raise newException(ValueError, "executionMode expects react, direct, plan, structured or stream; received: " & raw)

const ProviderBudgetFact* = "_nimagent.providerBudgets"

proc ensureProviderSendRegistry*(agent: Agent) =
  ## The existing working-memory snapshot durably retains the reservation ledger.
  ## This reserved fact is omitted from model context; persisted formats are unchanged.
  if agent == nil or agent.session == nil: return
  let s = agent.session
  var state = newJObject()
  let raw = s.getFact(ProviderBudgetFact)
  if raw.len > 0:
    try: state = parseJson(raw)
    except CatchableError:
      raise newException(ValueError, "Session provider budget is malformed; restore intact session storage. Do not reset an unknown allowance.")
    if state.kind != JObject:
      raise newException(ValueError, "Session provider budget must be an object; restore intact session storage.")
    if not state.hasKey("posts") or not state.hasKey("inferences"):
      raise newException(ValueError, "Incomplete session provider budget; restore the complete reservation ledger. Unknown allowance cannot be reset.")
    if state.hasKey("historyUnknown") and state["historyUnknown"].kind != JBool:
      raise newException(ValueError, "Malformed historyUnknown in session budget; restore intact storage.")
    if state.hasKey("selection"):
      let policy = state["selection"]
      if policy.kind != JObject:
        raise newException(ValueError, "Malformed session selection policy; restore intact storage.")
      for field in ["lockProvider", "lockModel", "allowProvider", "allowModel"]:
        if policy{field}.kind != JBool:
          raise newException(ValueError, "Malformed session selection policy field " & field & "; restore intact storage.")
      for field in ["provider", "model"]:
        if policy{field}.kind != JString:
          raise newException(ValueError, "Malformed session selection policy field " & field & "; restore intact storage.")
  elif not agent.selectionRestored:
    agent.budgetHistoryUnknown = s.hasSessionState()
    if agent.journal != nil:
      for ev in agent.journal.events:
        if ev.kind == jekInferenceStarted: agent.budgetHistoryUnknown = true
  agent.budgetHistoryUnknown = agent.budgetHistoryUnknown or state{"historyUnknown"}.getBool()
  if agent.budgetHistoryUnknown and (agent.config.maxProviderPosts > 0 or agent.config.maxProviderSends > 0):
    raise newException(ValueError, "Legacy session has inference history without a durable provider budget; remaining allowance is unknown. Start a new session or restore a proven reservation ledger.")
  if state.hasKey("selection") and not agent.selectionRestored:
    let policy = state["selection"]
    agent.providerLocked = agent.providerLocked or policy{"lockProvider"}.getBool()
    agent.modelLocked = agent.modelLocked or policy{"lockModel"}.getBool()
    if not policy{"allowProvider"}.getBool(true): agent.allowedRuntimeConfigs.excl(cfgProvider)
    if not policy{"allowModel"}.getBool(true): agent.allowedRuntimeConfigs.excl(cfgModel)
    if agent.provider != nil:
      if (agent.providerLocked or cfgProvider notin agent.allowedRuntimeConfigs) and
          policy{"provider"}.getStr() != agent.provider.providerKind():
        raise newException(ValueError, "Persisted session provider choice is locked; reopen with provider " & policy{"provider"}.getStr() & ".")
      # Historical adapters may not expose a selectable model at all. cfgModel
      # still refuses selection operations; it must not invent a model identity
      # requirement when reopening that unchanged opaque adapter contract.
      let opaqueLegacyModel = not agent.modelLocked and
        policy{"model"}.getStr() == agent.provider.resolvedModel() and
        policy{"modelIdentity"}.getStr().len == 0 and agent.provider.modelSelectionId().len == 0
      if (agent.modelLocked or cfgModel notin agent.allowedRuntimeConfigs) and not opaqueLegacyModel and
          (policy{"model"}.getStr() != agent.provider.resolvedModel() or
           policy{"modelIdentity"}.getStr().len == 0 or
           policy{"modelIdentity"}.getStr() != agent.provider.modelSelectionId()):
        raise newException(ValueError, "Persisted session model choice is locked; reopen with the original model and endpoint; model id: " & policy{"model"}.getStr() & ".")
  agent.selectionRestored = true
  proc bindBudget(key: string, ceiling: int, reg: var ProviderSendRegistry) =
    if state.hasKey(key):
      let node = state[key]
      if node.kind != JObject or node{"maxPosts"}.kind != JInt or node{"reservedIds"}.kind != JArray:
        raise newException(ValueError, "Malformed session " & key & " ledger; restore intact storage, do not reset an unknown allowance.")
      for id in node["reservedIds"]:
        if id.kind != JString or id.getStr().len == 0:
          raise newException(ValueError, "Malformed reservation id in session budget; restore intact storage.")
    if reg == nil:
      reg = if state.hasKey(key): loadProviderSendRegistry(state[key]) else: newProviderSendRegistry(ceiling)
    # Session ceilings can be tightened, never implicitly removed or increased on reopen.
    if ceiling > 0 and (reg.maxPosts == 0 or ceiling < reg.maxPosts):
      reg.maxPosts = ceiling
    reg.persist = proc(snapshot: JsonNode) =
      var latest = newJObject()
      let saved = s.getFact(ProviderBudgetFact)
      if saved.len > 0: latest = parseJson(saved)
      elif key == "posts" and s.providerSends != nil: latest["inferences"] = s.providerSends.toJson()
      elif key == "inferences" and s.providerPosts != nil: latest["posts"] = s.providerPosts.toJson()
      elif key == "tools":
        if s.providerPosts != nil: latest["posts"] = s.providerPosts.toJson()
        if s.providerSends != nil: latest["inferences"] = s.providerSends.toJson()
      latest[key] = snapshot
      s.setFact(ProviderBudgetFact, $latest)
    if raw.len > 0 and state.hasKey(key) and state[key]{"maxPosts"}.getInt() != reg.maxPosts:
      reg.persist(reg.toJson())
  # Controllers sharing a backend cannot reopen independent snapshots of its
  # allowance. Reuse the same existing registry and its reservation lock.
  if s.storage != nil:
    if s.storage.providerPosts != nil: s.providerPosts = s.storage.providerPosts
    if s.storage.providerSends != nil: s.providerSends = s.storage.providerSends
  bindBudget("posts", agent.config.maxProviderPosts, s.providerPosts)
  bindBudget("inferences", agent.config.maxProviderSends, s.providerSends)
  if s.storage != nil and s.storage.toolCallBudget != nil:
    agent.toolCallBudget = s.storage.toolCallBudget
  if agent.toolCallBudget != nil or state.hasKey("tools"):
    bindBudget("tools", (if agent.toolCallBudget != nil: agent.toolCallBudget.maxPosts else: 0), agent.toolCallBudget)
    if s.storage != nil: s.storage.toolCallBudget = agent.toolCallBudget
  if s.storage != nil:
    s.storage.providerPosts = s.providerPosts
    s.storage.providerSends = s.providerSends
  agent.config.maxProviderPosts = s.providerPosts.maxPosts
  agent.config.maxProviderSends = s.providerSends.maxPosts
  if agent.provider != nil:
    s.providerPosts.parent = (if agent.provider.sendRegistry == s.providerPosts: nil else: agent.provider.sendRegistry)

proc persistSelection(agent: Agent, provider: LLMProvider, providerLocked: bool = false, modelLocked: bool = false) =
  let raw = agent.session.getFact(ProviderBudgetFact)
  var state = if raw.len > 0: parseJson(raw) else: newJObject()
  state["historyUnknown"] = %agent.budgetHistoryUnknown
  state["posts"] = agent.session.providerPosts.toJson()
  state["inferences"] = agent.session.providerSends.toJson()
  if agent.toolCallBudget != nil: state["tools"] = agent.toolCallBudget.toJson()
  if provider != nil:
    state["selection"] = %*{
      "provider": provider.providerKind(), "model": provider.resolvedModel(),
      "modelIdentity": provider.modelSelectionId(),
      "lockProvider": agent.providerLocked or provider.lockProvider or providerLocked,
      "lockModel": agent.modelLocked or provider.lockModel or modelLocked,
      "allowProvider": cfgProvider in agent.allowedRuntimeConfigs,
      "allowModel": cfgModel in agent.allowedRuntimeConfigs}
  try:
    agent.session.setFact(ProviderBudgetFact, $state)
  except CatchableError:
    # In-memory rollback; an uncertain storage write remains a storage failure,
    # never permission to send a request or assume a committed transition.
    if raw.len > 0: agent.session.workingMemory.structuredFacts[ProviderBudgetFact] = raw
    else: agent.session.workingMemory.structuredFacts.del(ProviderBudgetFact)
    raise

proc reserveInference*(agent: Agent, runId, actionId: string, purpose = "inference",
                       provider: LLMProvider = nil) =
  agent.runCancellation.raiseIfCancelled()
  agent.ensureProviderSendRegistry()
  agent.persistSelection(agent.provider)
  try:
    agent.session.providerSends.raiseIfNotReservable(newProviderSendId("inference"))
  except ProviderSendExhaustedError as error:
    if agent.recordProviderAttempts:
      let adapter = if provider != nil: provider else: agent.provider
      discard agent.journal.emitEvent(jekProviderAttempt, runId = runId, actionId = actionId,
        attributes = %*{"attemptId": newProviderSendId("receipt"), "reservationId": error.sendId,
          "retry": nil, "phase": $apNotSent, "httpCode": 0, "source": "inference_reservation",
          "provider": (if adapter == nil: "" else: adapter.providerKind()), "purpose": purpose})
    error.msg = "Session maxProviderSends exhausted (used " & $agent.session.providerSends.reservedCount &
      ", limit " & $agent.config.maxProviderSends & "); earlier runs and auxiliary inference share this ceiling."
    raise

proc reserveInference*(agent: Agent) =
  agent.reserveInference("", "")

proc sessionRequestOptions*(agent: Agent, requestOptions: GenerationOptions): GenerationOptions =
  ## Explicit generation options cannot replace the session-owned POST ceiling.
  result = snapshotGenerationOptions(requestOptions)
  if agent.config.contextBudget.fullOutputReservation and
      (result.maxTokens.isNone or result.maxTokens.get() > agent.config.contextBudget.reservedOutputTokens):
    raise newException(ValueError, "Request output cap exceeds the full context reservation")
  agent.ensureProviderSendRegistry()
  result.sendRegistry = agent.session.providerPosts
  result.hostSessionId = agent.session.sessionId
  if agent.runCancellation != nil: result.cancellation = agent.runCancellation

proc sessionRequestOptions*(agent: Agent): GenerationOptions =
  agent.sessionRequestOptions(if agent.provider == nil: defaultGenerationOptions() else: agent.provider.options)

proc receiptActionId*(agent: Agent, prefix: string): string =
  if agent.recordProviderAttempts: agent.journal.newActionId(prefix) else: ""

proc observedOptions*(agent: Agent, opts: GenerationOptions, runId, actionId, purpose: string,
                      provider: LLMProvider): GenerationOptions =
  result = opts
  if agent.session != nil: result.hostSessionId = agent.session.sessionId
  if not agent.recordProviderAttempts or provider == nil: return
  let journal = agent.journal
  let family = provider.providerKind()
  let previous = opts.attemptObserver
  result.attemptObserver = proc(id, reservation: string, retry: int, phase: AttemptPhase, code: int) =
    discard journal.emitEvent(jekProviderAttempt, runId = runId, actionId = actionId,
      attributes = %*{"attemptId": id, "reservationId": reservation, "retry": retry, "phase": $phase,
        "httpCode": code, "provider": family, "purpose": purpose})
    if previous != nil: previous(id, reservation, retry, phase, code)

proc syncTracerConfig*(agent: Agent) =
  ## Synchronizes built-in console and JSONL sinks attached to `agent.journal`
  ## with `agent.config` without ever disabling `agent.journal` or `agent.session`.
  ensureProviderSendRegistry(agent)
  if agent != nil and agent.session != nil and
      (agent.session.getFact(ProviderBudgetFact).len > 0 or
       agent.config.maxProviderPosts > 0 or agent.config.maxProviderSends > 0 or
       (agent.provider != nil and (agent.provider.lockProvider or agent.provider.lockModel))):
    agent.persistSelection(agent.provider)
  if agent == nil or agent.journal == nil:
    return
  let wantedJsonl = agent.config.diagnosticJsonlPath.strip()
  var foundJsonl = false
  for sink in agent.journal.sinks:
    if sink of ConsoleJournalSink:
      let cs = ConsoleJournalSink(sink)
      cs.enabled = agent.config.enableTracing
      cs.agentName = agent.name
    elif sink of JsonlJournalSink:
      let js = JsonlJournalSink(sink)
      js.filepath = wantedJsonl
      js.enabled = wantedJsonl.len > 0
      foundJsonl = true
  if wantedJsonl.len > 0 and not foundJsonl:
    agent.journal.addSink(newJsonlSink(wantedJsonl))

proc emitConfigEvent(agent: Agent, msg: string) =
  if agent != nil and agent.journal != nil:
    agent.syncTracerConfig()
    discard agent.journal.emitEvent(kind = jekConfigUpdated, message = msg)

proc availableProviders*(): seq[string] =
  ## Available adapters in this compilation; no network discovery call.
  when NimAgentWithOpenAI:
    result.add("openai")
    result.add("allmodels")
  when NimAgentWithOllama: result.add("ollama")
  when NimAgentWithAnthropic: result.add("anthropic")
  when NimAgentWithGemini: result.add("gemini")
  when NimAgentWithLMStudio: result.add("lmstudio")
  when NimAgentWithLlamaCpp: result.add("llamacpp")

proc selectionKind(label: string): string =
  let kind = label.toLowerAscii()
  if kind == "openaicompatible": "openai" else: kind

method install*(binding: ControlBinding, agent: Agent): seq[ControlDeclaration] {.base.} =
  raise newException(ValueError, "Invalid control module")

proc moduleDeclarations(module: ControlModule, live: seq[ControlDeclaration]): seq[ControlDeclaration] =
  if live.len != module.commands.len: raise newException(ValueError, "Module control count changed")
  for i, item in live:
    var descriptor = item
    descriptor.binding = module.commands[i].binding
    if item.binding == nil or descriptor != module.commands[i]:
      raise newException(ValueError, "Module control declaration changed: " & item.id)
  live

proc installControlModules*(agent: Agent) =
  if agent.modulesInstalled: raise newException(ValueError, "Control modules already installed")
  agent.modulesInstalled = true
  if agent.control.isSome:
    var installed: seq[ControlDeclaration]
    for module in agent.control.get.modules:
      let toolsBefore = if agent.tools == nil: 0 else: agent.tools.tools.len
      let sourcesBefore = agent.contributors.len
      let live = module.moduleDeclarations(module.binding.install(agent))
      installed.add(live)
      agent.installedModuleFacts.add(ModuleInstallFact(kind: module.kind,
        controls: live.len,
        toolDelta: (if agent.tools == nil: 0 else: agent.tools.tools.len) - toolsBefore,
        contributorDelta: agent.contributors.len - sourcesBefore))
    agent.moduleControls = installed

proc harnessAttachmentFacts*(agent: Agent): tuple[
    installations: seq[ModuleInstallFact], contributors, roleSources, refreshers,
    goalObservers, controls: int, roleControl, classifier, controlBound: bool] =
  ## Read-only facts for optional diagnostics. No user identifiers, callbacks,
  ## schemas or configuration secrets are returned; no contributor is invoked.
  for item in agent.installedModuleFacts: result.installations.add(item)
  result.contributors = agent.contributors.len
  for source in agent.contributors:
    if source.collectRole != nil: inc result.roleSources
    if source.refreshEvidence != nil: inc result.refreshers
  result.goalObservers = agent.goalSettlementObservers.len
  result.roleControl = agent.roleHandler != nil
  result.classifier = agent.cognitiveClassifier != nil
  result.controlBound = agent.controlInitialized and agent.control.isSome
  result.controls = agent.moduleControls.len
  if agent.control.isSome: result.controls += agent.control.get.commands.len

proc initAgentControl*(agent: Agent) =
  ## Constructor hook. Capture authority separately from ordinary mutable settings.
  if agent.controlInitialized: raise newException(ValueError, "Control policy is already bound")
  let policy = agent.config.control
  if policy.isSome:
    var commands = policy.get.commands
    for module in policy.get.modules:
      if module.binding == nil: raise newException(ValueError, "Unbound module")
      commands.add(module.commands)
      agent.moduleControls.add(module.commands)
    var ids: seq[string]
    const reserved = ["help","h","interactive","i","stream","plan","auto","no-security","nosecurity",
      "workspace","w","provider","model","models","m","role","base-url","baseurl","prompt","p",
      "security","s","mode","execution","config","c","goal","session","resume","load","history","quit","exit","more","queue",
      "clear","commands","interrupt","discard-intervention"]
    var paths:seq[string]
    for item in commands:
      if item.binding == nil or item.id.len == 0 or item.id[0] notin {'a'..'z'} or
          not item.id.allCharsInSet({'a'..'z','0'..'9','-'}) or item.id in ids or
          item.id in reserved or item.description.strip.len == 0 or item.channels == {}:
        raise newException(ValueError, "Invalid or conflicting control: " & item.id)
      if item.secureInput and (item.channels != {cmInteractive} or item.startupSetting or
          item.promptForValue.len > 0 or item.defaultArgument.len > 0 or item.parameter.len == 0):
        raise newException(ValueError, "Invalid secure input declaration")
      let path = if item.interactiveName.len == 0: item.id else: item.interactiveName
      let words = path.split(' ')
      if item.id.startsWith("role-") or words[0] in reserved or path in paths or
          (item.promptForValue.len > 0 and item.parameter.len == 0):
        raise newException(ValueError,"Conflicting interactive control: " & path)
      for word in words:
        if word.len == 0 or not word.allCharsInSet(IdentChars + {'-'}): raise newException(ValueError,"Invalid control path")
      for prior in paths:
        if prior.startsWith(path & " ") or path.startsWith(prior & " "):
          raise newException(ValueError,"Ambiguous interactive control: " & path)
      paths.add(path)
      ids.add(item.id)
    for item in commands:
      for dependency in item.dependencies:
        if dependency notin ids or dependency == item.id:
          raise newException(ValueError, "Missing or invalid control dependency: " & dependency)
    var keys: seq[(string, string)]
    for candidate in policy.get.selections:
      if candidate == nil: raise newException(ValueError, "Host selection has no provider")
      candidate.validateConfiguration()
      let key = (selectionKind(candidate.providerKind()), candidate.resolvedModel())
      validateModelId(key[1])
      if key in keys: raise newException(ValueError, "Duplicate provider/model in host selections")
      keys.add(key)
    agent.allowedRuntimeConfigs = policy.get.features
  agent.control = policy
  agent.controlInitialized = true

proc hasConstructionControl*(agent: Agent, declaration: ControlPolicy): bool =
  ## Compare the original host declaration. Restored session locks may narrow it.
  agent.control.isSome and agent.control.get == declaration

proc hasControlPolicy*(agent: Agent): bool = agent.control.isSome

proc allowsControl*(agent: Agent, channel: ControlMode): bool =
  if channel in {cmRemote, cmGraphical}:
    return agent.hasControlPolicy and channel in agent.control.get.modes
  not agent.hasControlPolicy or channel in agent.control.get.modes

proc publicPriceFamily*(provider: LLMProvider): string =
  ## Exact standard endpoints only. Never infer a supplier from a model name.
  if provider == nil: return ""
  when NimAgentWithOpenAI:
    if provider of OpenAIProvider:
      let url = OpenAIProvider(provider).baseUrl
      if url == "https://api.openai.com/v1" and provider.providerKind() == "OpenAICompatible": return "openai"
      if url == "https://api.allmodels.io/oai" and provider.providerKind() == "AllModels": return "allmodels"
  when NimAgentWithAnthropic:
    if provider of AnthropicProvider and AnthropicProvider(provider).baseUrl == "https://api.anthropic.com":
      return "anthropic"
  when NimAgentWithGemini:
    if provider of GeminiProvider and GeminiProvider(provider).baseUrl == "https://generativelanguage.googleapis.com/v1beta":
      return "gemini"

  return provider.relayPriceFamily()

proc withPriceIdentity*(agent: Agent, provider: LLMProvider, reply: Message, attributes: JsonNode): JsonNode =
  ## Correlate each successful call with its own selection, including auxiliaries.
  ## Never copy the connection, profile secrets, request body or response text.
  result = if attributes == nil: newJObject() else: attributes
  if provider == nil: return
  result["provider"] = %provider.providerKind()
  result["model"] = %provider.resolvedModel()
  let family = provider.publicPriceFamily()
  if family.len > 0: result["priceFamily"] = %family
  let served = reply.servedProvider
  if served.len in 1..80 and served.allCharsInSet(IdentChars + {'-', '.', ' '}):
    result["servedProvider"] = %served
  elif result.hasKey("servedProvider"):
    result.delete("servedProvider")
  if agent.priceSnapshot != nil:
    agent.priceSnapshot(family, provider.resolvedModel(), result{"servedProvider"}.getStr, reply.usage, result)

proc traceInitialModel*(agent: Agent) =
  ## A reopened session keeps its original selection. A different host selection
  ## is a separate observation, never a rewrite of history.
  if agent.provider == nil or agent.journal == nil: return
  let family = agent.provider.providerKind()
  let model = agent.provider.resolvedModel()
  var attrs = %*{"event":"model.selection.v1", "phase":"initial", "model":model, "provider":family}
  for i in countdown(agent.journal.events.high, 0):
    let ev = agent.journal.events[i]
    if ev.kind != jekConfigUpdated or ev.attributes{"event"}.getStr != "model.selection.v1" or
        ev.attributes{"phase"}.getStr notin ["initial", "applied", "reopened"]: continue
    let previous = ev.attributes
    if previous{"model"}.getStr == model and previous{"provider"}.getStr == family: return
    attrs["phase"] = %"reopened"
    attrs["fromModel"] = previous["model"]
    attrs["fromProvider"] = previous["provider"]
    break
  discard agent.journal.emitEvent(jekConfigUpdated, message = "Model selection", attributes = attrs)

proc requireControl*(agent: Agent, channel: ControlMode) =
  if not agent.allowsControl(channel):
    raise newException(ValueError, "Control channel is disabled: " & $channel)

proc localPreference*(agent:Agent,key:string):string =
  agent.localPreferences{key}.getStr

proc setLocalPreference*(agent:Agent,key,value:string) =
  agent.requireModuleIdle()
  if agent.localPreferences == nil: agent.localPreferences = newJObject()
  agent.localPreferences[key] = %value

proc declaredControls*(agent: Agent, channel: ControlMode): seq[ControlDeclaration] =
  if agent.control.isSome and agent.allowsControl(channel):
    for item in agent.control.get.commands:
      if channel in item.channels: result.add(item)
    for item in agent.moduleControls:
      if channel in item.channels: result.add(item)

proc allowsLocalConfirmation*(agent:Agent):bool =
  ## Only a host-granted local terminal, never remote or embedded calls.
  agent.control.isSome and agent.control.get.localConfirmation and
    (agent.control.get.modes * {cmArguments,cmInteractive}) != {}

proc allowsTerminalInterrupt*(agent:Agent):bool =
  agent.control.isSome and agent.control.get.terminalInterrupt

proc roleControls*(agent: Agent): RoleControls =
  if agent.control.isSome: agent.control.get.roles else: RoleControls()

proc attachRoleControl*(agent: Agent, source: ContextContributor,
                        handler: proc(verb, key, value: string): string {.closure.}) =
  if handler == nil or source.collectRole == nil or not source.permanent:
    raise newException(ValueError, "Expected a host-owned role binding")
  agent.attachContributor(source)
  agent.roleHandler = handler

proc acquireControl(agent: Agent): string =
  result = newProviderSendId("config")
  if not agent.session.tryAcquireSessionRun(result):
    raise newException(ValueError, "Session is busy; change configuration after the current run.")
  if agent.session.advancingGoal or agent.journal.unresolvedActions.len > 0:
    agent.session.releaseSessionRun(result)
    raise newException(ValueError, "Session has an unresolved action or active goal advance; reconcile before changing configuration.")

proc prepareSetting*(agent: Agent, channel: ControlMode, id, previous, next: string,
    tool = "") =
  ## Synchronous write-ahead receipt for canonical public settings only. Do not
  ## send command text, credentials, paths or arbitrary custom values here.
  agent.requireControl(channel)
  agent.requireModuleIdle()
  let owner = agent.acquireControl()
  defer: agent.session.releaseSessionRun(owner)
  var attrs = %*{"event": "setting.v1", "phase": "prepared", "channel": $channel,
    "control": id, "from": previous, "to": next}
  if tool.len > 0: attrs["tool"] = %tool
  agent.journal.emitEvent(jekConfigUpdated, message = "Operator setting prepared", attributes = attrs)

proc controlRole*(agent: Agent, verb: string, key = "", value = "", channel = cmEmbedded): string =
  agent.requireControl(channel)
  let rules = agent.roleControls
  let permitted = case verb
    of "list", "show": rules.inspect
    of "select": key in rules.selectable or (key == "custom" and rules.allowCustom)
    of "edit": key in rules.editableFields
    of "create": rules.allowCustom
    else: false
  if not permitted or agent.roleHandler == nil:
    raise newException(ValueError, "Role control denied by host")
  if verb notin ["list", "show"]: agent.requireModuleIdle()
  if verb == "select":
    agent.prepareSetting(channel, "persona", agent.activeRoleId, key)
  agent.roleHandler(verb, key, value)

proc allowsGoalControl*(agent: Agent): bool =
  not agent.hasControlPolicy or agent.control.get.allowGoals

proc usesCompiledProviderSelection(agent: Agent): bool =
  agent.hasControlPolicy and agent.control.get.allowCompiledProviderSelection and
    agent.control.get.selections.len == 0

proc canConfigure*(agent: Agent, feature: ConfigFeature): bool =
  if feature notin agent.allowedRuntimeConfigs: return false
  if agent.hasControlPolicy and feature notin agent.control.get.features: return false
  case feature
  of cfgModel:
    if agent.provider == nil: return false
    if agent.modelLocked or (agent.provider != nil and agent.provider.lockModel): return false
  of cfgProvider:
    if not agent.hasControlPolicy and availableProviders().len == 0: return false
    if agent.providerLocked or agent.modelLocked or
        (agent.provider != nil and (agent.provider.lockProvider or agent.provider.lockModel)): return false
  of cfgWorkspace:
    when not NimAgentWithWorkspace: return false
  else: discard
  if feature in {cfgProvider, cfgModel} and agent.hasControlPolicy:
    if agent.usesCompiledProviderSelection():
      if agent.offline or agent.provider == nil: return false
      if feature == cfgModel: return true
      return availableProviders().len > 0 and agent.canConfigure(cfgModel)
    for candidate in agent.control.get.selections:
      let sameKind = agent.provider != nil and candidate.providerKind() == agent.provider.providerKind()
      if feature == cfgModel and sameKind and candidate.resolvedModel() != agent.provider.resolvedModel():
        return true
      if feature == cfgProvider and candidate != agent.provider and cfgModel in agent.allowedRuntimeConfigs and
          cfgModel in agent.control.get.features: return true
    return false
  true

proc canConfigure*(agent: Agent, feature: ConfigFeature, channel: ControlMode): bool =
  if feature in {cfgModel, cfgProvider} and agent.hasControlPolicy and
      (channel in agent.control.get.fixedSelectionModes or
       (channel == cmRemote and agent.usesCompiledProviderSelection())): return false
  agent.allowsControl(channel) and agent.canConfigure(feature)

proc canConfigureEndpoint*(agent: Agent): bool =
  not agent.hasControlPolicy and agent.provider != nil and cfgProvider in agent.allowedRuntimeConfigs and
    not agent.modelLocked and (agent.provider == nil or not agent.provider.lockModel)

proc controlProviderKinds*(agent: Agent): seq[string] =
  ## These are compiled adapter families, not a claim of service availability.
  if agent.canConfigure(cfgProvider):
    if not agent.hasControlPolicy or agent.usesCompiledProviderSelection():
      return availableProviders()
    for candidate in agent.control.get.selections:
      let kind = selectionKind(candidate.providerKind())
      if kind notin result: result.add(kind)

proc controlModels*(agent: Agent): seq[string] =
  if agent.hasControlPolicy:
    for candidate in agent.control.get.selections:
      if candidate != nil and ((agent.provider != nil and agent.provider.providerKind() == candidate.providerKind() and
          agent.canConfigure(cfgModel)) or agent.canConfigure(cfgProvider)):
        result.add(selectionKind(candidate.providerKind()) & ":" & candidate.resolvedModel())

proc admittedSelection(agent: Agent, kind, model: string): LLMProvider =
  for candidate in agent.control.get.selections:
    if selectionKind(candidate.providerKind()) == selectionKind(kind) and
        candidate.resolvedModel() == model:
      return candidate
  raise newException(ValueError, "Provider/model choice is outside the host selection")

proc boundedContextWindow*(provider: LLMProvider, requested: int,
    useDeclared = false): int =
  ## Zero means unknown locally. Declared capacity is a host attestation,
  ## not a remotely validated capability. The frontier constructor locks selection.
  if useDeclared:
    if requested <= 0: raise newException(ValueError, "Declared context window must be positive")
    return requested
  if provider == nil: return requested
  let known = provider.knownContextTokens()
  if requested <= 0: return known
  if known <= 0: return requested
  min(known, requested)

proc toolPauseKey*(name: string): string = "_nimagent.pausedTool." & name

proc toolPaused*(agent: Agent, name: string): bool =
  ## Session facts are authoritative. A prepared journal event, including one
  ## refused by a strict sink, is never permission to reactivate an operation.
  agent.session != nil and agent.session.getFact(toolPauseKey(name)) notin ["", "false"]

proc registeredToolsSchema*(agent: Agent): JsonNode =
  ## The host registry stays shareable across agent configurations.
  if agent.tools == nil: return nil
  result = agent.tools.getToolsSchema()
  if result != nil:
    for binding in agent.metaBindings:
      for item in result:
        if item{"function","name"}.getStr == binding.owner:
          item["function"]["parameters"] = binding.schema.copy()
          item["function"]["description"] = %binding.description
          break

proc checkProviderChange(agent: Agent, candidate: LLMProvider) =
  if candidate == nil:
    raise newException(ValueError, "provider must be a configured LLMProvider; use offline = true when constructing a local agent.")
  candidate.validateConfiguration()
  if agent.config.useDeclaredContextWindow and
      (agent.provider == nil or not agent.provider.sameModelSelection(candidate)):
    raise newException(ValueError, "Declared context capacity belongs to the original model selection")
  if agent.config.contextBudget.fullOutputReservation and
      (candidate.options.maxTokens.isNone or
       candidate.options.maxTokens.get() > agent.config.contextBudget.reservedOutputTokens):
    raise newException(ValueError, "Candidate output cap exceeds the full reservation")
  validateModelId(candidate.resolvedModel())
  if candidate.options.timeoutMs < 0 or candidate.options.maxRetries < 0:
    raise newException(ValueError, "provider.options timeoutMs/maxRetries must be >= 0; timeoutMs = 0 explicitly disables the timeout.")
  if agent.tools != nil and agent.tools.tools.len > 0 and not candidate.supportsTools():
    raise newException(ValueError, "provider lacks tool calling; select a tool-capable adapter or construct an agent without tools.")
  for entry in agent.session.entries:
    if entry.message.images.len > 0 and not candidate.supportsVision():
      raise newException(ValueError, "provider lacks vision required by retained history; choose a vision-capable provider. History was preserved.")
  if agent.session.entries.len > 0:
    let limit = candidate.boundedContextWindow(agent.config.maxContextTokens, agent.config.useDeclaredContextWindow)
    if limit <= 0:
      raise newException(ValueError, "provider context capacity is unknown locally; set config.maxContextTokens to a server-confirmed capacity before switching. No probe was sent.")
    let schema = agent.registeredToolsSchema()
    let (overhead, _) = estimateFixedContextOverhead(agent.session, candidate, schema)
    let required = if agent.lastContextManifest.isSome:
      max(overhead, agent.lastContextManifest.get().indispensableTokens) else: overhead
    if required > computeUsableInputBudget(candidate, limit, agent.config.contextBudget):
      raise newException(ValueError, "provider context capacity cannot hold indispensable history/tools; choose a larger context window. History was preserved.")

proc updateProvider(agent: Agent, candidate: LLMProvider, modelOnly: bool = false,
    profile = "") =
  ## Atomic at an idle session boundary. Does not probe the network or replay tools.
  checkProviderChange(agent, candidate)
  let previous = agent.provider
  let different = not modelOnly and (previous == nil or previous.providerKind() != candidate.providerKind() or
    (previous != candidate and previous.providerKind() == "LLMProvider"))
  if (not modelOnly and cfgProvider notin agent.allowedRuntimeConfigs) or
      (different and (agent.providerLocked or (previous != nil and previous.lockProvider))):
    raise newException(ValueError, "provider choice is locked (cfgProvider/lockProvider); retain the active provider or change host configuration.")
  let modelDiffers = previous == nil or previous.resolvedModel().len == 0 or
    not previous.sameModelSelection(candidate)
  if (modelDiffers or different) and (cfgModel notin agent.allowedRuntimeConfigs or agent.modelLocked or
      (previous != nil and previous.lockModel)):
    raise newException(ValueError, "model choice is locked (cfgModel/lockModel); cross-provider model identity is not established; keep the active provider and exact model id.")
  # Persist/recover before committing the new reference; no mutation if this fails.
  agent.ensureProviderSendRegistry()
  let providerLocked = agent.providerLocked or candidate.lockProvider or
    (previous != nil and previous.lockProvider)
  let modelLocked = agent.modelLocked or candidate.lockModel or
    (previous != nil and previous.lockModel)
  var transition: JsonNode
  if agent.journal != nil:
    let attrs = %*{"event": "model.selection.v1", "provider":candidate.providerKind(),
      "fromModel": (if previous == nil: "" else: previous.resolvedModel()), "fromProvider": (if previous == nil: "offline" else: previous.providerKind()),
      "toProvider": candidate.providerKind(), "model": candidate.resolvedModel(), "phase": "prepared"}
    if agent.inferenceProfile.len > 0: attrs["fromProfile"] = %agent.inferenceProfile
    if profile.len > 0: attrs["toProfile"] = %profile
    transition = attrs.copy()
    discard agent.journal.emitEvent(kind = jekConfigUpdated,
      message = "Provider/model transition prepared", attributes = attrs)
  agent.persistSelection(candidate, providerLocked, modelLocked)
  agent.providerLocked = providerLocked
  agent.modelLocked = modelLocked
  if profile.len == 0: agent.directProvider = nil
  elif agent.directProvider == nil: agent.directProvider = previous
  agent.inferenceProfile = profile
  agent.provider = candidate
  agent.offline = false
  agent.config.model = candidate.resolvedModel()
  agent.session.providerPosts.parent = (if candidate.sendRegistry == agent.session.providerPosts: nil else: candidate.sendRegistry)

  if transition != nil:
    transition["phase"] = %"applied"
    discard agent.journal.emitEvent(jekConfigUpdated, message = "Provider/model transition applied",
      attributes = transition)

proc canSwitchInference*(agent: Agent): bool =
  if not agent.allowsControl(cmRemote) or agent.offline or agent.provider == nil: return false
  let policy = agent.control.get
  policy.inference.resolve != nil and cmRemote notin policy.fixedSelectionModes and
    {cfgProvider, cfgModel} <= (agent.allowedRuntimeConfigs * policy.features) and
    not (agent.modelLocked or agent.providerLocked or agent.provider.lockModel or agent.provider.lockProvider)

proc activeInference*(agent: Agent): string = agent.inferenceProfile

proc localInference*(agent: Agent): LLMProvider =
  if agent.directProvider != nil: agent.directProvider else: agent.provider

proc switchInference*(agent: Agent, profile: string): Future[void] {.async.} =
  ## Resolve an approved alias at an idle boundary. Never ship a local credential
  ## or replace the active adapter before validation, journal and storage succeed.
  agent.requireControl(cmRemote)
  agent.requireModuleIdle()
  let owner = agent.acquireControl()
  defer: agent.session.releaseSessionRun(owner)
  if not agent.canSwitchInference():
    raise newException(ValueError, "Inference selection is locked")
  if profile.len == 0:
    if agent.directProvider != nil: agent.updateProvider(agent.directProvider)
    return
  let source = agent.control.get.inference
  if profile.len > 48 or not profile.allCharsInSet(IdentChars + {'-'}) or
      (source.profiles.len > 0 and profile notin source.profiles):
    raise newException(ValueError, "Profile not permitted")
  let candidate = await source.resolve(profile)
  if not agent.canSwitchInference(): raise newException(ValueError, "Inference selection is locked")
  agent.updateProvider(candidate, profile = profile)

type ProviderSelection = tuple[provider: LLMProvider, modelOnly: bool]

proc modelChoice(agent: Agent, model: string): ProviderSelection =
  validateModelId(model)
  if agent.provider == nil:
    raise newException(ValueError, "No provider is active; call setProvider first.")
  if not agent.canConfigure(cfgModel):
    raise newException(ValueError, "model choice is locked (cfgModel/lockModel); retain the active model or change host configuration.")
  let selected = if agent.hasControlPolicy and not agent.usesCompiledProviderSelection():
                   agent.admittedSelection(agent.provider.providerKind(), model) else: nil
  let candidate = if model == agent.provider.resolvedModel(): agent.provider
                  else: agent.provider.copyWithModel(model)
  if selected != nil and candidate != selected and not candidate.sameModelSelection(selected):
    raise newException(ValueError, "Selected model belongs to a different or unidentified endpoint")
  return (candidate, true)

proc providerChoice(agent: Agent, providerId, model, baseUrl, apiKey: string): ProviderSelection =
  validateModelId(model)
  if agent.hasControlPolicy:
    if baseUrl.len > 0 or apiKey.len > 0:
      raise newException(ValueError, "Provider credentials and endpoint are host attachments")
    if not agent.canConfigure(cfgProvider): raise newException(ValueError, "provider choice is locked")
    if not agent.usesCompiledProviderSelection():
      return (agent.admittedSelection(providerId, model), false)
  if agent.directProvider != nil and selectionKind(agent.directProvider.providerKind()) == selectionKind(providerId):
    if model == agent.directProvider.resolvedModel(): return (agent.directProvider, false)
    return (agent.directProvider.copyWithModel(model), false)
  if providerId.toLowerAscii() notin availableProviders():
    raise newException(ValueError, "provider '" & providerId & "' is unknown or its adapter is absent in this compilation; available: " & availableProviders().join(", "))
  var candidate: LLMProvider
  case providerId.toLowerAscii()
  of "openai":
    when NimAgentWithOpenAI: candidate = newOpenAIProvider(model = model)
  of "allmodels":
    when NimAgentWithOpenAI: candidate = newAllModelsProvider(model = model)
  of "ollama":
    when NimAgentWithOllama: candidate = newOllamaProvider(model = model)
  of "anthropic":
    when NimAgentWithAnthropic: candidate = newAnthropicProvider(model = model)
  of "gemini":
    when NimAgentWithGemini: candidate = newGeminiProvider(model = model)
  of "lmstudio":
    when NimAgentWithLMStudio: candidate = newLMStudioProvider(model = model)
  of "llamacpp":
    when NimAgentWithLlamaCpp: candidate = newLlamaCppProvider(model = model)
  else: discard
  if agent.provider != nil and candidate.providerKind() == agent.provider.providerKind() and
      baseUrl.len == 0 and apiKey.len == 0:
    return agent.modelChoice(model)
  if baseUrl.len > 0: candidate.setBaseUrl(baseUrl)
  if apiKey.len > 0: candidate.setApiKey(apiKey)
  if agent.provider != nil: candidate.options = snapshotGenerationOptions(agent.provider.options)
  return (candidate, false)

proc applyChoice(agent: Agent, choice: ProviderSelection) =
  if choice.provider != agent.provider:
    agent.updateProvider(choice.provider, modelOnly = choice.modelOnly)

proc setModel*(agent: Agent, model: string) =
  agent.requireControl(cmEmbedded)
  let owner = agent.acquireControl()
  defer: agent.session.releaseSessionRun(owner)
  agent.applyChoice(agent.modelChoice(model))

proc setProvider*(agent: Agent, candidate: LLMProvider) =
  agent.requireControl(cmEmbedded)
  let owner = agent.acquireControl()
  defer: agent.session.releaseSessionRun(owner)
  if agent.hasControlPolicy:
    if candidate == nil or (not agent.usesCompiledProviderSelection() and
        candidate != agent.admittedSelection(candidate.providerKind(), candidate.resolvedModel())):
      raise newException(ValueError, "Only the configured host adapter may be selected")
    if not agent.canConfigure(cfgProvider): raise newException(ValueError, "provider choice is locked")
  agent.updateProvider(candidate)

proc setProvider*(agent: Agent, providerId, model: string, baseUrl: string = "", apiKey: string = "") =
  agent.requireControl(cmEmbedded)
  let owner = agent.acquireControl()
  defer: agent.session.releaseSessionRun(owner)
  agent.applyChoice(agent.providerChoice(providerId, model, baseUrl, apiKey))

proc toolActions*(agent: Agent, reply: RunResult): seq[ActionRecord] =
  ## Final text/status and individual tool outcomes answer different questions.
  if agent.journal != nil:
    for _, action in agent.journal.actions:
      if action.runId == reply.runId: result.add(action)

# ── Workspace & Prompt Runtime Helpers ──

when NimAgentWithWorkspace:
  proc applyWorkspace(agent: Agent, root: string) =
    ## Updates the agent's workspace root in RAM (and initializes `agent.workspace` if needed).
    let cleaned = root.strip()
    agent.config.workspaceRoot = cleaned
    if agent.workspace == nil:
      agent.workspace = newWorkspace(cleaned)
    else:
      agent.workspace.setRoot(cleaned)

  proc getWorkspaceRoot*(agent: Agent): string =
    if agent.workspace != nil:
      return agent.workspace.config.root
    if agent.config.workspaceRoot.len > 0:
      return agent.config.workspaceRoot
    return getDefaultWorkspaceRoot()

proc setSystemPrompt*(agent: Agent, prompt: string) =
  ## Host attachment, outside the serializable control interface.
  let owner = agent.acquireControl()
  defer: agent.session.releaseSessionRun(owner)
  if agent.session != nil:
    agent.session.systemPrompt = prompt
  if agent.memory != nil:
    agent.memory.setSystemPrompt(prompt)
  agent.config.systemPrompt = prompt

proc emitConfigRefusalEvent(agent: Agent, msg: string, attrs: JsonNode) =
  if agent != nil and agent.journal != nil:
    agent.syncTracerConfig()
    discard agent.journal.emitEvent(
      kind = jekConfigUpdated,
      message = msg,
      attributes = attrs
    )

proc applyRuntimeConfig*(agent: Agent, config: JsonNode, channel = cmEmbedded)

when NimAgentWithWorkspace:
  proc setWorkspace*(agent: Agent, root: string) =
    if agent.hasControlPolicy:
      agent.applyRuntimeConfig(%*{"workspace": root})
    else:
      agent.requireModuleIdle()
      agent.applyWorkspace(root)

proc setToolSecurity*(agent: Agent, toolName: string, level: SecurityLevel) =
  ## Dynamically updates the security level of a tool inside the agent's ToolRegistry.
  if agent.hasControlPolicy:
    var levels = newJObject()
    levels[toolName] = %($level)
    agent.applyRuntimeConfig(%*{"toolSecurity": levels})
    return
  let owner = agent.acquireControl()
  defer: agent.session.releaseSessionRun(owner)
  if agent.mandateRequired and level == secNone:
    emitConfigRefusalEvent(
      agent,
      "Refused to downgrade tool '" & toolName & "' to secNone in mandateRequired profile",
      %*{"refused": true, "code": "mandate_security_locked", "tool": toolName, "requested": "secNone"}
    )
    raise newException(ValueError, "mandate_security_locked")
  if agent.tools != nil:
    agent.tools.setToolSecurity(toolName, level)

proc getToolSecurity*(agent: Agent, toolName: string): SecurityLevel =
  ## Queries the effective security level for `toolName` (respecting `agent.security` and `agent.tools.security`).
  if not agent.security or agent.tools == nil:
    return secNone
  return agent.tools.getToolSecurity(toolName)

# ── Dynamic Post-Compile Runtime Configuration (RAM) ──

proc applyRuntimeConfig*(agent: Agent, config: JsonNode, channel = cmEmbedded) =
  ## Dynamically applies runtime configuration in RAM ONLY for features enabled in `agent.allowedRuntimeConfigs`.
  agent.requireControl(channel)
  let owner = agent.acquireControl()
  defer: agent.session.releaseSessionRun(owner)
  if config == nil or config.kind != JObject:
    raise newException(ValueError, "runtime configuration expects a JSON object.")

  if agent.hasControlPolicy and (config.hasKey("model") or config.hasKey("provider")):
    if channel in agent.control.get.fixedSelectionModes:
      raise newException(ValueError, "Provider/model selection is disabled for this interface")
    if channel == cmRemote and agent.usesCompiledProviderSelection():
      raise newException(ValueError, "Remote provider/model choice requires an explicit host selection list")

  if config.hasKey("securityLevel"):
    raise newException(ValueError, "configuration.securityLevel is not a global Agent setting; use toolSecurity with explicit per-tool levels and cfgSecurity.")
  if config.hasKey("cost_telemetry"):
    raise newException(ValueError, "configuration.cost_telemetry is not applied by Agent; configure the opt-in usage-cost emitter explicitly and remove this field from Agent runtime configuration.")
  # Reject misspellings, wrong JSON types and unavailable compile-time capabilities
  # before applying any field. Diagnostics never echo credentials.
  for key, value in config:
    let expected = case key
      of "security", "enableVision": JBool
      of "model", "workspace", "executionMode", "securityLevel": JString
      of "heartbeatMs": JInt
      of "provider", "toolSecurity", "cost_telemetry": JObject
      else:
        raise newException(ValueError, "Unknown configuration parameter '" & key & "'; use model, provider, security, toolSecurity, enableVision, heartbeatMs, workspace or executionMode.")
    if value.kind != expected:
      raise newException(ValueError, "configuration." & key & " expects " & $expected & "; correct the JSON value type.")
  if config.hasKey("provider"):
    for key, value in config["provider"]:
      if key notin ["kind", "model", "baseUrl", "apiKey"] or value.kind != JString:
        raise newException(ValueError, "configuration.provider expects string fields kind, model, baseUrl and apiKey.")
    if config.hasKey("model") and config["provider"].hasKey("model") and
        config["model"].getStr() != config["provider"]["model"].getStr():
      raise newException(ValueError, "Conflicting model selections; specify one model at the top level or inside provider.")
  if config.hasKey("toolSecurity"):
    for name, level in config["toolSecurity"]:
      if level.kind != JString or level.getStr() notin ["secNone", "secStandard", "secCognitif", "secAlways", "secSudo"]:
        raise newException(ValueError, "configuration.toolSecurity." & name &
          " expects secNone, secStandard, secCognitif, secAlways or secSudo as a string; correct the tool security level.")
      if agent.tools == nil or not agent.tools.hasTool(name):
        raise newException(ValueError, "configuration.toolSecurity." & name &
          " names an unregistered tool; register it in newAgent(tools = [...]) or correct the name.")
  if config.hasKey("heartbeatMs") and config["heartbeatMs"].getInt() < 0:
    raise newException(ValueError, "heartbeatMs must be >= 0; use 0 to disable automatic background checking.")
  when not NimAgentWithWorkspace:
    if config.hasKey("workspace"):
      raise newException(ValueError, "workspace is unavailable in this compilation; rebuild without noWorkspace.")

  # Validate the complete request before changing even one setting.
  for field, value in config:
    let feature = case field
      of "workspace": cfgWorkspace
      of "executionMode": cfgExecution
      of "enableVision": cfgVision
      of "heartbeatMs": cfgHeartbeat
      of "security", "toolSecurity": cfgSecurity
      of "model": cfgModel
      else: cfgProvider
    if field == "provider":
      if value.len == 0: raise newException(ValueError, "Empty provider configuration")
      if (value.hasKey("apiKey") or value.hasKey("baseUrl")) and not agent.canConfigureEndpoint():
        raise newException(ValueError, "Provider endpoint and credentials are locked")
    elif not (field == "model" and config.hasKey("provider")) and not agent.canConfigure(feature):
      raise newException(ValueError, field & " is locked by the host")
    if field == "executionMode": discard parseExecutionMode(value.getStr())
    if agent.hasControlPolicy and field notin ["model", "provider"]:
      let accept = agent.control.get.acceptsValue
      if accept != nil and not accept(field, value):
        raise newException(ValueError, field & " value is outside the host policy")
    if agent.mandateRequired:
      var refused = field == "security" and not value.getBool()
      if field == "toolSecurity":
        for _, level in value:
          if level.getStr() == "secNone": refused = true
      if refused:
        emitConfigRefusalEvent(agent, "Mandate security is locked",
          %*{"refused": true, "code": "mandate_security_locked", "field": field})
        raise newException(ValueError, "mandate_security_locked")
  var choice: ProviderSelection = (agent.provider, false)
  if config.hasKey("model") and not config.hasKey("provider"):
    choice = agent.modelChoice(config["model"].getStr())
  if config.hasKey("provider"):
    var pc = copy(config["provider"])
    if config.hasKey("model"): pc["model"] = config["model"]
    if pc.kind != JObject:
      raise newException(ValueError, "configuration.provider expects an object with kind/model or baseUrl/apiKey.")
    if pc.hasKey("kind"):
      choice = agent.providerChoice(pc{"kind"}.getStr(), pc{"model"}.getStr(agent.config.model),
        pc{"baseUrl"}.getStr(), pc{"apiKey"}.getStr())
    else:
      if pc.hasKey("model") and pc.len == 1:
        choice = agent.modelChoice(pc["model"].getStr())
      else:
        if not agent.canConfigureEndpoint():
          raise newException(ValueError, "provider connection settings are locked by cfgProvider.")
        if agent.provider == nil:
          raise newException(ValueError, "No provider is active; specify provider.kind and provider.model first.")
        if pc.hasKey("baseUrl"): validateBaseUrl(pc["baseUrl"].getStr())
        let model = pc{"model"}.getStr(agent.provider.resolvedModel())
        if model != agent.provider.resolvedModel() and
            (cfgModel notin agent.allowedRuntimeConfigs or agent.modelLocked or agent.provider.lockModel):
          raise newException(ValueError, "model choice is locked (cfgModel/lockModel); keep the active model.")
        let candidate = agent.provider.copyWithModel(model)
        if pc.hasKey("baseUrl"): candidate.setBaseUrl(pc["baseUrl"].getStr())
        if pc.hasKey("apiKey"): candidate.setApiKey(pc["apiKey"].getStr())
        choice = (candidate, false)
  if config{"enableVision"}.getBool() and (choice.provider == nil or not choice.provider.supportsVision()):
    raise newException(ValueError, "enableVision requires a vision-capable provider/model")
  agent.applyChoice(choice)

  if config.hasKey("security"):
    agent.security = config["security"].getBool()
    emitConfigEvent(agent, "Global security switch updated: " & $agent.security)
  if config.hasKey("toolSecurity"):
    for name, level in config["toolSecurity"]:
      agent.tools.setToolSecurity(name, parseEnum[SecurityLevel](level.getStr()))
    emitConfigEvent(agent, "Per-tool security levels updated")
  if config.hasKey("enableVision"):
    if config["enableVision"].getBool(): agent.modalities.incl(modVision)
    else: agent.modalities.excl(modVision)
    emitConfigEvent(agent, "Vision modality updated")
  if config.hasKey("heartbeatMs"):
    agent.config.heartbeatMs = config["heartbeatMs"].getInt()
    emitConfigEvent(agent, "Heartbeat updated")
  when NimAgentWithWorkspace:
    if config.hasKey("workspace"):
      agent.applyWorkspace(config["workspace"].getStr())
      emitConfigEvent(agent, "Workspace root updated: " & agent.getWorkspaceRoot())
  if config.hasKey("executionMode"):
    agent.executionMode = parseExecutionMode(config["executionMode"].getStr())
    emitConfigEvent(agent, "Execution mode updated: " & $agent.executionMode)

# ── Non-Destructive Context Compaction Entrypoint ──

proc compactContext*(agent: Agent, force: bool = false): Future[void] {.async.} =
  ## Runs budget-driven non-destructive compaction on `agent.session`:
  ## stores a versioned `SummaryRecord` with `coveredMessageIds` while keeping
  ## 100% of `agent.session.entries` intact, accounting for summarizer `TokenUsage`
  ## and logging operational events to `agent.journal`.
  let owner = newProviderSendId("compact")
  if not agent.session.tryAcquireSessionRun(owner):
    raise newException(ValueError, "Session is busy; compact after the current run.")
  defer: agent.session.releaseSessionRun(owner)
  agent.syncTracerConfig()
  var limit = agent.provider.boundedContextWindow(agent.config.maxContextTokens, agent.config.useDeclaredContextWindow)
  if limit <= 0 and agent.provider != nil:
    limit = await agent.provider.getMaxContextTokens()

  let (fixedOverhead, _) = estimateFixedContextOverhead(agent.session, agent.provider)
  let receiptAction = agent.receiptActionId("compact")
  let outcome = await maybeCompactSession(
    session = agent.session,
    provider = agent.provider,
    maxContextTokens = limit,
    fixedOverheadTokens = fixedOverhead,
    cfg = agent.config.contextBudget,
    force = force,
    requestOptions = agent.observedOptions(agent.sessionRequestOptions(), owner, receiptAction, "compaction", agent.provider),
    beforeSend = proc() = agent.reserveInference(owner, receiptAction, "compaction")
  )

  agent.totalUsage += outcome.usage
  if outcome.triggered:
    if outcome.succeeded and outcome.summary.isSome:
      let s = outcome.summary.get()
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekCompactionCompleted,
          runId = (if receiptAction.len > 0: owner else: ""), actionId = receiptAction,
          usage = outcome.usage,
          message = "Summary v" & $s.version & " covering " & $s.coveredMessageIds.len & " messages",
          attributes = agent.withPriceIdentity(agent.provider, Message(usage: outcome.usage,
            servedProvider: outcome.servedProvider), %*{
            "summaryId": s.summaryId,
            "version": s.version,
            "coveredMessages": s.coveredMessageIds.len,
            "coveredTurns": s.coveredTurnIds
          })
        )
    elif outcome.fallbackUsed:
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekCompactionFallback,
          runId = (if receiptAction.len > 0: owner else: ""), actionId = receiptAction,
          usage = outcome.usage,
          attributes = agent.withPriceIdentity(agent.provider, Message(usage: outcome.usage,
            servedProvider: outcome.servedProvider), nil),
          message = "Compaction fallback activated: " & outcome.error
        )

# ── Daemon / Heartbeat Runtime Lifecycle ──

proc stopRuntime*(agent: Agent) =
  ## Signals a running daemon/heartbeat loop to stop cleanly.
  agent.running = false

proc runHeartbeat*(
  agent: Agent,
  onTick: HeartbeatCallback,
  maxTicks: int = 0
): Future[int] {.async.} =
  ## Runs the agent in `rtDaemon` mode, invoking `onTick(agent, tick)` every `heartbeatMs` milliseconds.
  ## `heartbeatMs == 0` disables automatic background checking: an explicit call still requires
  ## `maxTicks > 0` (bounded wait-free passes). Unbounded zero-delay entry raises `ValueError`.
  let delayMs = max(0, agent.config.heartbeatMs)
  if delayMs == 0 and maxTicks <= 0:
    raise newException(ValueError,
      "runHeartbeat with heartbeatMs=0 requires an explicit maxTicks > 0; " &
      "zero delay without a pass bound is refused (no silent wait-free loop).")
  agent.runtimeMode = rtDaemon
  agent.running = true
  var ticks = 0

  while agent.running and (maxTicks <= 0 or ticks < maxTicks):
    inc ticks
    let keepGoing = await onTick(agent, ticks)
    if not keepGoing or not agent.running:
      break
    if maxTicks > 0 and ticks >= maxTicks:
      break
    if delayMs > 0:
      when defined(useChronos):
        await sleepAsync(milliseconds(delayMs))
      else:
        await sleepAsync(delayMs)

  agent.running = false
  return ticks
