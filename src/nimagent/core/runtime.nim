## nimagent - Core Runtime Types, Lifecycle & State Management
## ===========================================================
## Defines the `Agent` heap structure, `RuntimeMode` (`rtOneShot`, `rtInteractive`, `rtDaemon`),
## `AgentModality`, `RuntimeHooks`, `ConfirmationCallback`, `Session` + `StorageBackend` +
## `ExecutionJournal` + `DiagnosticTracer` wiring, dynamic runtime configuration,
## non-destructive context compaction, and background daemon heartbeat execution.

import ../utils/async_compat
import ../utils/json_compat
import ../adaptation/correction
import ../messages
import ../providers/base
import ../storage/backend
import ../memory/session
import ../memory/basic_memory
import ../context/compaction
import ../context/builder
import ../context/task_assembler
import ../tools/registry
import ../runtime/journal
import ../runtime/trace
import ./config
import ./security
import ./run_result
import ../runtime/errors
import std/[strutils, options]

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
    beforeInference*: proc(agent: Agent, messages: seq[Message]): Future[bool] {.closure.}
    afterInference*: proc(agent: Agent, response: Message): Future[void] {.closure.}
    beforeToolCall*: proc(agent: Agent, toolName: string, args: JsonNode): Future[bool] {.closure.}
    afterToolCall*: proc(agent: Agent, toolName: string, result: string): Future[void] {.closure.}
    onError*: proc(agent: Agent, error: ref Exception): Future[void] {.closure.}
    onCycleEnd*: proc(agent: Agent, step: int, response: string): Future[void] {.closure.}

  CallAdjustment* = object
    arguments*, refusal*: string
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
    actionId*, output*, diagnosticCode*: string
    state*: ActionState
    error*: ErrorKind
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

  Agent* = ref object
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
    when NimAgentWithRag:
      vectorMemory*: VectorMemory
    tools*: ToolRegistry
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
    confirmationHandler*: ConfirmationCallback
    mandateCheck*: MandateCheckCallback
    allowedRuntimeConfigs*: set[ConfigFeature]
    budgetHistoryUnknown: bool
    selectionRestored: bool
    providerLocked: bool
    modelLocked: bool
    forceJson*: bool
    totalUsage*: TokenUsage
    runCancellation*: RunCancellation ## Optional host-owned stop gate; no implicit cancellation
    toolCallBudget*: ProviderSendRegistry ## Optional dispatch ceiling, shared through storage

proc requireModuleIdle*(agent: Agent) =
  if agent == nil or agent.session == nil or agent.journal == nil or agent.session.advancingGoal or
      agent.session.isSessionRunBusy or agent.journal.indeterminateActions.len > 0:
    raise newException(ValueError, "Module changes require an idle reconciled session")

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

const ProviderBudgetFact = "_nimagent.providerBudgets"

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

proc reserveInference*(agent: Agent) =
  agent.runCancellation.raiseIfCancelled()
  agent.ensureProviderSendRegistry()
  agent.persistSelection(agent.provider)
  try:
    agent.session.providerSends.raiseIfNotReservable(newProviderSendId("inference"))
  except ProviderSendExhaustedError as error:
    error.msg = "Session maxProviderSends exhausted (used " & $agent.session.providerSends.reservedCount &
      ", limit " & $agent.config.maxProviderSends & "); earlier runs and auxiliary inference share this ceiling."
    raise

proc sessionRequestOptions*(agent: Agent, requestOptions: GenerationOptions): GenerationOptions =
  ## Explicit generation options cannot replace the session-owned POST ceiling.
  result = snapshotGenerationOptions(requestOptions)
  agent.ensureProviderSendRegistry()
  result.sendRegistry = agent.session.providerPosts

proc sessionRequestOptions*(agent: Agent): GenerationOptions =
  agent.sessionRequestOptions(if agent.provider == nil: defaultGenerationOptions() else: agent.provider.options)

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
  when NimAgentWithOpenAI: result.add("openai")
  when NimAgentWithOllama: result.add("ollama")
  when NimAgentWithAnthropic: result.add("anthropic")
  when NimAgentWithGemini: result.add("gemini")
  when NimAgentWithLMStudio: result.add("lmstudio")
  when NimAgentWithLlamaCpp: result.add("llamacpp")

proc checkProviderChange(agent: Agent, candidate: LLMProvider) =
  if agent.journal != nil:
    for _, action in agent.journal.actions:
      if action.state in {asRequested, asStartedIndeterminate}:
        raise newException(ValueError, "Session has an unresolved tool action; resolve/reconcile it before changing provider or model. No tool was replayed.")
  if candidate == nil:
    raise newException(ValueError, "provider must be a configured LLMProvider; use offline = true when constructing a local agent.")
  candidate.validateConfiguration()
  validateModelId(candidate.resolvedModel())
  if candidate.options.timeoutMs < 0 or candidate.options.maxRetries < 0:
    raise newException(ValueError, "provider.options timeoutMs/maxRetries must be >= 0; timeoutMs = 0 explicitly disables the timeout.")
  if agent.tools != nil and agent.tools.tools.len > 0 and not candidate.supportsTools():
    raise newException(ValueError, "provider lacks tool calling; select a tool-capable adapter or construct an agent without tools.")
  for entry in agent.session.entries:
    if entry.message.images.len > 0 and not candidate.supportsVision():
      raise newException(ValueError, "provider lacks vision required by retained history; choose a vision-capable provider. History was preserved.")
  if agent.session.entries.len > 0:
    let limit = if agent.config.maxContextTokens > 0: agent.config.maxContextTokens else: candidate.knownContextTokens()
    if limit <= 0:
      raise newException(ValueError, "provider context capacity is unknown locally; set config.maxContextTokens to a server-confirmed capacity before switching. No probe was sent.")
    let schema = if agent.tools == nil: nil else: agent.tools.getToolsSchema()
    let (overhead, _) = estimateFixedContextOverhead(agent.session, candidate, schema)
    let required = if agent.lastContextManifest.isSome:
      max(overhead, agent.lastContextManifest.get().indispensableTokens) else: overhead
    if required > computeUsableInputBudget(candidate, limit, agent.config.contextBudget):
      raise newException(ValueError, "provider context capacity cannot hold indispensable history/tools; choose a larger context window. History was preserved.")

proc updateProvider(agent: Agent, candidate: LLMProvider, modelOnly: bool = false) =
  ## Atomic at an idle session boundary. Does not probe the network or replay tools.
  let owner = newProviderSendId("config")
  if not agent.session.tryAcquireSessionRun(owner):
    raise newException(ValueError, "Session is busy; change provider/model after the current request and tools have finished.")
  defer: agent.session.releaseSessionRun(owner)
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
  if agent.journal != nil:
    discard agent.journal.emitEvent(kind = jekConfigUpdated,
      message = "Provider/model transition prepared",
      attributes = %*{"fromProvider": (if previous == nil: "offline" else: previous.providerKind()),
        "toProvider": candidate.providerKind(), "model": candidate.resolvedModel(), "phase": "prepared"})
  agent.persistSelection(candidate, providerLocked, modelLocked)
  agent.providerLocked = providerLocked
  agent.modelLocked = modelLocked
  agent.provider = candidate
  agent.offline = false
  agent.config.model = candidate.resolvedModel()
  agent.session.providerPosts.parent = (if candidate.sendRegistry == agent.session.providerPosts: nil else: candidate.sendRegistry)

proc setProvider*(agent: Agent, candidate: LLMProvider) =
  agent.updateProvider(candidate)

proc setModel*(agent: Agent, model: string) =
  validateModelId(model)
  if agent.session.isSessionRunBusy():
    raise newException(ValueError, "Session is busy; change model after the current request and tools have finished.")
  if agent.provider == nil:
    raise newException(ValueError, "No provider is active; call setProvider first.")
  if model == agent.provider.resolvedModel():
    agent.config.model = model
    return
  if cfgModel notin agent.allowedRuntimeConfigs or agent.modelLocked or agent.provider.lockModel:
    raise newException(ValueError, "model choice is locked (cfgModel/lockModel); retain the active model or change host configuration.")
  let candidate = agent.provider.copyWithModel(model)
  agent.updateProvider(candidate, modelOnly = true)

proc setProvider*(agent: Agent, providerId, model: string, baseUrl: string = "", apiKey: string = "") =
  ## Built-in adapter selection for CLI/config; the object overload supports custom providers.
  validateModelId(model)
  if providerId.toLowerAscii() notin availableProviders():
    raise newException(ValueError, "provider '" & providerId & "' is unknown or its adapter is absent in this compilation; available: " & availableProviders().join(", "))
  var candidate: LLMProvider
  case providerId.toLowerAscii()
  of "openai":
    when NimAgentWithOpenAI: candidate = newOpenAIProvider(model = model)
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
    agent.setModel(model)
    return
  if baseUrl.len > 0: candidate.setBaseUrl(baseUrl)
  if apiKey.len > 0: candidate.setApiKey(apiKey)
  # Preserve request controls (timeouts, retries, output caps, structured requirements).
  if agent.provider != nil: candidate.options = snapshotGenerationOptions(agent.provider.options)
  agent.setProvider(candidate)

proc toolActions*(agent: Agent, reply: RunResult): seq[ActionRecord] =
  ## Final text/status and individual tool outcomes answer different questions.
  if agent.journal != nil:
    for _, action in agent.journal.actions:
      if action.runId == reply.runId: result.add(action)

# ── Workspace & Prompt Runtime Helpers ──

when NimAgentWithWorkspace:
  proc setWorkspace*(agent: Agent, root: string) =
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

proc setToolSecurity*(agent: Agent, toolName: string, level: SecurityLevel) =
  ## Dynamically updates the security level of a tool inside the agent's ToolRegistry.
  if agent != nil and agent.mandateRequired and level == secNone:
    emitConfigRefusalEvent(
      agent,
      "Refused to downgrade tool '" & toolName & "' to secNone in mandateRequired profile",
      %*{"refused": true, "code": "mandate_security_locked", "tool": toolName, "requested": "secNone"}
    )
    return
  if agent.tools != nil:
    agent.tools.setToolSecurity(toolName, level)

proc getToolSecurity*(agent: Agent, toolName: string): SecurityLevel =
  ## Queries the effective security level for `toolName` (respecting `agent.security` and `agent.tools.security`).
  if not agent.security or agent.tools == nil:
    return secNone
  return agent.tools.getToolSecurity(toolName)

# ── Dynamic Post-Compile Runtime Configuration (RAM) ──

proc applyRuntimeConfig*(agent: Agent, config: JsonNode) =
  ## Dynamically applies runtime configuration in RAM ONLY for features enabled in `agent.allowedRuntimeConfigs`.
  if config == nil or config.kind != JObject:
    raise newException(ValueError, "runtime configuration expects a JSON object.")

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
      if level.kind != JString or level.getStr() notin ["secNone", "secStandard", "secCognitif", "secAlways"]:
        raise newException(ValueError, "configuration.toolSecurity." & name &
          " expects secNone, secStandard, secCognitif or secAlways as a string; correct the tool security level.")
      if agent.tools == nil or not agent.tools.hasTool(name):
        raise newException(ValueError, "configuration.toolSecurity." & name &
          " names an unregistered tool; register it in newAgent(tools = [...]) or correct the name.")
  if config.hasKey("heartbeatMs") and config["heartbeatMs"].getInt() < 0:
    raise newException(ValueError, "heartbeatMs must be >= 0; use 0 to disable heartbeat.")
  if config.hasKey("enableVision") and config["enableVision"].getBool() and
      (agent.provider == nil or not agent.provider.supportsVision()):
    raise newException(ValueError, "enableVision requires a vision-capable provider/model; select one before enabling vision.")
  when not NimAgentWithWorkspace:
    if config.hasKey("workspace"):
      raise newException(ValueError, "workspace is unavailable in this compilation; rebuild without noWorkspace.")

  if config.hasKey("security") or config.hasKey("toolSecurity"):
    var secAllowed = cfgSecurity in agent.allowedRuntimeConfigs
    if config.hasKey("security") and config["security"].kind == JBool:
      let wantedSec = config["security"].getBool()
      if agent.mandateRequired and not wantedSec:
        emitConfigRefusalEvent(
          agent,
          "Refused to disable global security in mandateRequired profile",
          %*{"refused": true, "code": "mandate_security_locked", "field": "security", "requested": false}
        )
      elif secAllowed:
        agent.security = wantedSec
        emitConfigEvent(agent, "Global security switch updated: " & $agent.security)
      else:
        emitConfigEvent(agent, "Security change ignored (cfgSecurity locked)")
    if config.hasKey("toolSecurity") and config["toolSecurity"].kind == JObject:
      if not secAllowed:
        if not config.hasKey("security"):
          emitConfigEvent(agent, "Security change ignored (cfgSecurity locked)")
      elif agent.tools != nil:
        var updatedAny = false
        for tName, lvlNode in config["toolSecurity"].pairs:
          if lvlNode.kind == JString:
            let rawLvl = lvlNode.getStr()
            if agent.mandateRequired and rawLvl == "secNone":
              emitConfigRefusalEvent(
                agent,
                "Refused to downgrade tool '" & tName & "' to secNone in mandateRequired profile",
                %*{"refused": true, "code": "mandate_security_locked", "tool": tName, "requested": "secNone"}
              )
              continue
            let parsedLvl = case rawLvl
              of "secNone": secNone
              of "secStandard": secStandard
              of "secCognitif": secCognitif
              of "secAlways": secAlways
              else: agent.tools.getToolSecurity(tName)
            agent.tools.setToolSecurity(tName, parsedLvl)
            updatedAny = true
        if updatedAny:
          emitConfigEvent(agent, "Per-tool security levels updated in ToolRegistry")

  if config.hasKey("enableVision") and cfgVision in agent.allowedRuntimeConfigs:
    let vision = config["enableVision"].getBool()
    if vision: agent.modalities.incl(modVision)
    else: agent.modalities.excl(modVision)
    emitConfigEvent(agent, "Vision modality updated: " & $vision)
  elif config.hasKey("enableVision"):
    emitConfigEvent(agent, "Vision change ignored (cfgVision locked)")

  if config.hasKey("model") and not config.hasKey("provider"):
    if config["model"].kind != JString:
      raise newException(ValueError, "configuration.model expects a string model id.")
    agent.setModel(config["model"].getStr())

  if config.hasKey("heartbeatMs") and cfgHeartbeat in agent.allowedRuntimeConfigs:
    agent.config.heartbeatMs = config["heartbeatMs"].getInt()
    emitConfigEvent(agent, "Heartbeat updated: " & $agent.config.heartbeatMs & "ms")
  elif config.hasKey("heartbeatMs"):
    emitConfigEvent(agent, "Heartbeat change ignored (cfgHeartbeat locked)")

  if config.hasKey("provider"):
    var pc = copy(config["provider"])
    if config.hasKey("model"): pc["model"] = config["model"]
    if pc.kind != JObject:
      raise newException(ValueError, "configuration.provider expects an object with kind/model or baseUrl/apiKey.")
    if pc.hasKey("kind"):
      agent.setProvider(pc{"kind"}.getStr(), pc{"model"}.getStr(agent.config.model),
        pc{"baseUrl"}.getStr(), pc{"apiKey"}.getStr())
    else:
      if pc.hasKey("model") and pc.len == 1:
        agent.setModel(pc["model"].getStr())
      else:
        if cfgProvider notin agent.allowedRuntimeConfigs:
          raise newException(ValueError, "provider connection settings are locked by cfgProvider.")
        if agent.session.isSessionRunBusy():
          raise newException(ValueError, "Session is busy; update provider connection settings after the run.")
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
        agent.updateProvider(candidate)

  when NimAgentWithWorkspace:
    if config.hasKey("workspace") and cfgWorkspace in agent.allowedRuntimeConfigs:
      let newWs = config["workspace"].getStr()
      setDefaultWorkspaceRoot(newWs)
      agent.setWorkspace(newWs)
      emitConfigEvent(agent, "Workspace root updated: " & agent.getWorkspaceRoot())
    elif config.hasKey("workspace"):
      emitConfigEvent(agent, "Workspace change ignored (cfgWorkspace locked)")

  if config.hasKey("executionMode") and cfgExecution in agent.allowedRuntimeConfigs:
    agent.executionMode = parseExecutionMode(config["executionMode"].getStr())
    emitConfigEvent(agent, "Execution mode updated: " & $agent.executionMode)
  elif config.hasKey("executionMode"):
    emitConfigEvent(agent, "Execution mode change ignored (cfgExecution locked)")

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
  var limit = agent.config.maxContextTokens
  if limit <= 0 and agent.provider != nil:
    limit = await agent.provider.getMaxContextTokens()

  let (fixedOverhead, _) = estimateFixedContextOverhead(agent.session, agent.provider)
  let outcome = await maybeCompactSession(
    session = agent.session,
    provider = agent.provider,
    maxContextTokens = limit,
    fixedOverheadTokens = fixedOverhead,
    cfg = agent.config.contextBudget,
    force = force,
    requestOptions = agent.sessionRequestOptions(),
    beforeSend = proc() = agent.reserveInference()
  )

  agent.totalUsage += outcome.usage
  if outcome.triggered:
    if outcome.succeeded and outcome.summary.isSome:
      let s = outcome.summary.get()
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekCompactionCompleted,
          usage = outcome.usage,
          message = "Summary v" & $s.version & " covering " & $s.coveredMessageIds.len & " messages",
          attributes = %*{
            "summaryId": s.summaryId,
            "version": s.version,
            "coveredMessages": s.coveredMessageIds.len,
            "coveredTurns": s.coveredTurnIds
          }
        )
    elif outcome.fallbackUsed:
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekCompactionFallback,
          usage = outcome.usage,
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
  agent.runtimeMode = rtDaemon
  agent.running = true
  var ticks = 0
  let delayMs = max(0, agent.config.heartbeatMs)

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
