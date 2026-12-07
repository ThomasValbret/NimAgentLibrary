## nimagent - Modular Agent Assembler
## ==================================
## Conditionally imports and assembles core subsystems (`config`, `runtime`, `execution`,
## `security`, `workspace`), `Session` + `StorageBackend` + `ContextBuilder` +
## `ExecutionJournal` (with modular `JournalSink`s), optional capabilities (`vector_memory`,
## `skill_manager`), and optional CLI (`cli/agentcli` when `-d:withCli` / `-d:nimagentCli`
## is set), while keeping agent creation a concise 1-liner.

import std/[options, strutils]
import ./messages
import ./providers/base
import ./core/features
when NimAgentWithOllama:
  import ./providers/ollama
import ./storage/backend
import ./storage/artifacts
import ./memory/session
import ./memory/basic_memory
import ./context/compaction
import ./context/evidence
import ./context/store_contract
import ./context/builder
import ./context/task_assembler
import ./tools/registry
import ./runtime/journal
import ./runtime/trace
import ./core/config
import ./core/runtime
import ./core/execution
import ./core/security
import ./core/procedure
import ./core/task_runtime
import ./core/goal

export messages, base, backend, artifacts, session, basic_memory
export compaction, evidence, store_contract, builder, task_assembler, registry, journal, trace
export config, runtime, execution, security, procedure, task_runtime, goal

when NimAgentWithWorkspace:
  import ./core/workspace
  export workspace
  when NimAgentWithBuiltinTools:
    import ./tools/builtin/workspace_tools

when NimAgentWithRag:
  import ./memory/vector_memory
  export vector_memory

when NimAgentWithSkills:
  import ./skills/skill_manager
  export skill_manager

when NimAgentWithCli:
  import ./cli/agentcli
  export agentcli

proc buildAgentInternal(
  name: string,
  provider: LLMProvider,
  memory: MemoryHistory,
  sessionArg: Session,
  storageArg: StorageBackend,
  journalArg: ExecutionJournal,
  sinks: openArray[JournalSink],
  tools: ToolRegistry,
  config: AgentConfig,
  hooks: RuntimeHooks,
  confirmationHandler: ConfirmationCallback,
  forceJson: bool,
  autoSave: bool,
  systemPrompt: string,
  security: bool,
  executionMode: ExecutionMode,
  runtimeMode: RuntimeMode,
  offline: bool = false
): Agent =
  var activeProvider =
    if offline: nil
    elif provider != nil: provider
    else:
      when NimAgentWithOllama:
        newOllamaProvider()
      elif NimAgentNoNetwork:
        nil
      else:
        raise newException(ValueError, "No default Ollama adapter in this profile; pass provider = new…Provider(...) explicitly, or use offline = true.")
  var finalConfig = normalizeConfigDefaults(config)
  if activeProvider != nil:
    activeProvider.validateConfiguration()
    if activeProvider.lockModel and activeProvider.modelSelectionId().len == 0:
      raise newException(ValueError, "lockModel requires an identifiable model/endpoint; implement modelSelectionId in this custom adapter, or leave lockModel false.")
    if finalConfig.model.len > 0 and finalConfig.model != activeProvider.resolvedModel():
      activeProvider = activeProvider.copyWithModel(finalConfig.model)
    if activeProvider.resolvedModel().len > 0:
      finalConfig.model = activeProvider.resolvedModel()
  if finalConfig.useDeclaredContextWindow:
    if activeProvider == nil or not activeProvider.lockModel or not activeProvider.lockProvider:
      raise newException(ValueError, "Declared model capacity requires a locked identifiable provider")
  if finalConfig.contextBudget.fullOutputReservation and activeProvider != nil:
    if activeProvider.options.maxTokens.isNone or
        activeProvider.options.maxTokens.get() > finalConfig.contextBudget.reservedOutputTokens:
      raise newException(ValueError, "Full output reservation requires an explicit provider output cap within the reserve")
  if systemPrompt.len > 0:
    finalConfig.systemPrompt = systemPrompt
  if autoSave:
    finalConfig.autoSaveMemory = true
    if finalConfig.autoSavePath == "agent_memory.json":
      finalConfig.autoSavePath = name & "_memory.json"

  var activeStorage: StorageBackend = storageArg
  var activeSession: Session = sessionArg
  var activeMemory: MemoryHistory = memory

  if activeSession != nil:
    if activeStorage != nil:
      activeSession.storage = activeStorage
    elif activeSession.storage != nil:
      activeStorage = activeSession.storage
    else:
      activeStorage = newMemoryStorageBackend(finalConfig.retention)
      activeSession.storage = activeStorage
    if systemPrompt.len > 0:
      activeSession.systemPrompt = systemPrompt
    if activeMemory == nil:
      activeMemory = newMemoryHistory(activeSession.systemPrompt, backingSession = activeSession)
    else:
      activeMemory.session = activeSession
  elif activeMemory != nil:
    if activeMemory.session == nil:
      activeMemory.session = newSession(finalConfig.systemPrompt)
    activeSession = activeMemory.session
    if activeStorage != nil:
      activeSession.storage = activeStorage
    else:
      activeStorage = activeSession.storage
    if systemPrompt.len > 0:
      activeSession.systemPrompt = systemPrompt
  elif activeStorage != nil:
    # Automatically recover persisted session entries, summaries, workingMemory & artifactIds!
    activeSession = recoverSession(activeStorage, defaultSystemPrompt = finalConfig.systemPrompt)
    if systemPrompt.len > 0:
      activeSession.systemPrompt = systemPrompt
    activeMemory = newMemoryHistory(activeSession.systemPrompt, backingSession = activeSession)
  elif finalConfig.autoSaveMemory:
    activeMemory = loadHistoryFromDisk(finalConfig.autoSavePath)
    activeMemory.setSystemPrompt(finalConfig.systemPrompt)
    activeSession = activeMemory.session
    activeStorage = activeSession.storage
  else:
    activeStorage = newMemoryStorageBackend(finalConfig.retention)
    activeSession = newSession(finalConfig.systemPrompt, storage = activeStorage)
    activeMemory = newMemoryHistory(finalConfig.systemPrompt, backingSession = activeSession)

  let recovering = storageArg != nil or activeSession.recoveredStoredState
  var activeJournal: ExecutionJournal
  if journalArg != nil:
    activeJournal = journalArg
    if activeJournal.sessionId.len == 0 or activeJournal.sessionId == "default" or
       sessionArg != nil or storageArg != nil or memory != nil:
      activeJournal.sessionId = activeSession.sessionId
    else:
      activeSession.sessionId = activeJournal.sessionId
    if activeJournal.storage == nil:
      activeJournal.storage = activeStorage
    if recovering and activeJournal.storage == activeStorage and activeJournal.events.len == 0 and
        activeStorage.listRecords({srkJournalEvent, srkCheckpoint}).len > 0:
      let recovered = recoverJournal(activeSession.sessionId, activeStorage)
      activeJournal.replayHistoricalRecords(recovered.events, recovered.checkpoints)
  elif recovering and activeStorage.listRecords({srkJournalEvent, srkCheckpoint}).len > 0:
    activeJournal = recoverJournal(activeSession.sessionId, activeStorage)
  else:
    activeJournal = newExecutionJournal(activeSession.sessionId, activeStorage)
    if activeSession != nil and not activeSession.hasPinnedSessionId():
      activeJournal.initialAutoSessionId = activeSession.sessionId

  var hasConsoleSink = false
  for existing in activeJournal.sinks:
    if existing of ConsoleJournalSink:
      hasConsoleSink = true
      break
  if not hasConsoleSink:
    activeJournal.addSink(newConsoleSink(agentName = name, enabled = finalConfig.enableTracing))

  if finalConfig.diagnosticJsonlPath.strip().len > 0:
    var hasJsonlSink = false
    for existing in activeJournal.sinks:
      if existing of JsonlJournalSink:
        hasJsonlSink = true
        break
    if not hasJsonlSink:
      activeJournal.addSink(newJsonlSink(finalConfig.diagnosticJsonlPath))

  for s in sinks:
    activeJournal.addSink(s)

  var initModalities = {modText}
  if activeProvider != nil and activeProvider.supportsVision():
    initModalities.incl(modVision)

  let reg = if tools != nil: tools else: newToolRegistry()
  if activeProvider != nil and reg.tools.len > 0 and not activeProvider.supportsTools():
    raise newException(ValueError, "provider lacks tool calling; choose a tool-capable adapter or omit tools.")
  if activeProvider != nil and not activeProvider.supportsVision():
    for entry in activeSession.entries:
      if entry.message.images.len > 0:
        raise newException(ValueError, "provider lacks vision required by retained history; choose a vision-capable provider. History was preserved.")

  result = Agent(
    name: name,
    config: finalConfig,
    runtimeMode: runtimeMode,
    executionMode: executionMode,
    running: false,
    offline: offline or activeProvider == nil,
    provider: activeProvider,
    storage: activeStorage,
    session: activeSession,
    memory: activeMemory,
    journal: activeJournal,
    lastContextManifest: none(ContextManifest),
    tools: reg,
    hooks: if hooks != nil: hooks else: defaultHooks(),
    modalities: initModalities,
    security: security,
    mandateRequired: false,
    confirmationHandler: confirmationHandler,
    allowedRuntimeConfigs: {cfgProvider, cfgModel},
    forceJson: forceJson,
    totalUsage: activeJournal.computeDiagnostics().totalUsage
  )

  result.initAgentControl()
  when NimAgentWithCli:
    if result.confirmationHandler == nil and not result.hasControlPolicy():
      result.confirmationHandler = defaultCliConfirmation

  when NimAgentWithSecurity:
    result.validator = initGenericValidator()

  when NimAgentWithWorkspace:
    result.workspace = newWorkspace(finalConfig.workspaceRoot)
  if finalConfig.workspaceTools and tools == nil:
    when NimAgentWithWorkspace and NimAgentWithBuiltinTools:
      result.workspace.config.rejectSymlinks = true
      for tool in newWorkspaceTools(result.workspace):
        reg.register(tool)
    else:
      raise newException(ValueError, "Workspace tools unavailable in this compiled profile; set workspaceTools = false")

  result.syncTracerConfig()
  result.installControlModules()
  if activeProvider != nil and reg.tools.len > 0 and not activeProvider.supportsTools():
    raise newException(ValueError, "Provider lacks tool calling required by the installed modules")

type AgentOptions* = object
  ## Explicit construction, with no default provider or filesystem skill discovery.
  provider*: LLMProvider
  offline*: bool
  config*: AgentConfig = defaultConfig()
  tools*: seq[Tool]
  requireExplicitPermissions*: bool = true ## Set false only for legacy tool metadata.
  hooks*: RuntimeHooks
  confirmationHandler*: ConfirmationCallback
  security*: bool = true
  executionMode*: ExecutionMode = emReAct
  runtimeMode*: RuntimeMode = rtOneShot
  storage*: StorageBackend
  session*: Session
  memory*: MemoryHistory
  sinks*: seq[JournalSink]
  contributors*: seq[ContextContributor]
  when NimAgentWithSkills:
    skills*: SkillManager
  when NimAgentWithRag:
    vectorMemory*: VectorMemory

proc buildAgent*(name: string, options: AgentOptions): Agent =
  if options.offline == (options.provider != nil):
    raise newException(ValueError, "Choose exactly one of provider or offline = true")
  if options.session != nil and options.storage != nil and options.session.storage != options.storage:
    raise newException(ValueError, "The supplied session belongs to different storage")
  if options.memory != nil and options.memory.session != nil and
      ((options.session != nil and options.memory.session != options.session) or
       (options.storage != nil and options.memory.session.storage != options.storage)):
    raise newException(ValueError, "The supplied memory belongs to a different session or storage")
  var config = options.config
  if config.control.isNone:
    config.control = some(ControlPolicy(modes: {cmEmbedded}))
  let registry = newToolRegistry(requireExplicitPermissions = options.requireExplicitPermissions)
  for tool in options.tools:
    if registry.hasTool(tool.name):
      raise newException(ValueError, "Duplicate tool: " & tool.name)
    registry.register(tool)
  let storage = if options.storage != nil: options.storage
                elif options.session != nil: options.session.storage
                elif options.memory != nil and options.memory.session != nil: options.memory.session.storage
                else: nil
  result = buildAgentInternal(name, options.provider, options.memory, options.session,
    storage, nil, options.sinks, registry, config, options.hooks,
    options.confirmationHandler, false, false, "", options.security, options.executionMode,
    options.runtimeMode, options.offline)
  when NimAgentWithSkills: result.skills = options.skills
  when NimAgentWithRag: result.vectorMemory = options.vectorMemory
  for contributor in options.contributors:
    result.attachContributor(contributor)

proc assistantConfig*(instructions = "You are a helpful AI assistant.",
    maxSteps = 12, maxInferences = 40, maxPosts = 80): AgentConfig =
  ## Bounded defaults for a new application; legacy defaultConfig is unchanged.
  if min(maxSteps, min(maxInferences, maxPosts)) <= 0:
    raise newException(ValueError, "Assistant budgets must be positive")
  result = defaultConfig()
  result.systemPrompt = instructions
  result.maxSteps = maxSteps
  result.maxProviderSends = maxInferences
  result.maxProviderPosts = maxPosts

proc newAssistant*(provider: LLMProvider, tools: openArray[Tool] = [],
    config = assistantConfig(), name = "assistant",
    storage: StorageBackend = nil, session: Session = nil,
    confirmationHandler: ConfirmationCallback = nil): Agent {.deprecated: "Use newAgent or buildAgent with an AgentConfig".} =
  ## Explicit provider, typed permissions and existing AgentOptions assembly.
  ## No default paid provider, ambient tools, skills or filesystem grants.
  buildAgent(name, AgentOptions(provider: provider, config: config,
    tools: @tools, storage: storage, session: session,
    confirmationHandler: confirmationHandler))

proc newOfflineAssistant*(tools: openArray[Tool] = [],
    config = assistantConfig(), name = "offline-assistant",
    storage: StorageBackend = nil, session: Session = nil): Agent {.deprecated: "Use buildAgent with AgentOptions(offline: true)".} =
  ## Deterministic procedures, no language-model provider instantiated.
  buildAgent(name, AgentOptions(offline: true, config: config,
    tools: @tools, storage: storage, session: session, executionMode: emDirect))

proc newFrontierAssistant*(provider: LLMProvider, contextTokens, outputTokens: int,
    capacityEvidence: string, reasoningEffort = "", completionTokens = false,
    tools: openArray[Tool] = [], config = assistantConfig(),
    name = "frontier-assistant", storage: StorageBackend = nil,
    confirmationHandler: ConfirmationCallback = nil): Agent {.deprecated: "Use buildAgent with explicit provider capacity and AgentConfig".} =
  ## Host-attested capacity for an exact endpoint/model. contextTokens is a
  ## conservative joint input/output window; outputTokens is the requested cap.
  ## No capability discovery call or mutation of the caller's provider.
  if provider == nil or provider.modelSelectionId().len == 0:
    raise newException(ValueError, "Frontier assistant requires an identifiable explicit provider")
  if contextTokens <= 0 or outputTokens <= 0 or outputTokens >= contextTokens or
      capacityEvidence.strip().len == 0:
    raise newException(ValueError, "Declare a valid joint window, output limit and capability evidence")
  if reasoningEffort.len > 0 and reasoningEffort notin provider.reasoningEfforts():
    raise newException(ValueError, "Requested reasoning effort is not exposed by this adapter")
  if completionTokens and provider.providerKind() != "OpenAICompatible":
    raise newException(ValueError, "max_completion_tokens is an OpenAI-compatible transport setting")
  if config.model.len > 0 and config.model != provider.resolvedModel():
    raise newException(ValueError, "Capacity declaration must match the selected model")
  if config.control.isSome and
      (config.control.get.features * {cfgModel, cfgProvider}) != {}:
    raise newException(ValueError, "A declared model capacity cannot follow a mutable model selection")
  let isolated = provider.copyWithModel(provider.resolvedModel())
  if isolated == nil or isolated == provider or not provider.sameModelSelection(isolated):
    raise newException(ValueError, "Adapter must provide an isolated copy of the exact model selection")
  isolated.options = snapshotGenerationOptions(provider.options)
  isolated.options.maxTokens = some(outputTokens)
  isolated.options.reasoningEffort = reasoningEffort
  isolated.options.useMaxCompletionTokens = completionTokens
  isolated.lockProvider = true
  isolated.lockModel = true
  var cfg = config
  cfg.maxContextTokens = contextTokens
  cfg.useDeclaredContextWindow = true
  cfg.modelCapacityEvidence = capacityEvidence
  cfg.contextBudget.fullOutputReservation = true
  cfg.contextBudget.reservedOutputTokens = outputTokens
  result = newAssistant(isolated, tools, cfg, name, storage = storage,
    confirmationHandler = confirmationHandler)

when NimAgentWithRag and NimAgentWithSkills:
  proc newAgent*(
    name: string,
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
    config: AgentConfig = buildConfig(workspaceTools = NimAgentWithWorkspace and NimAgentWithBuiltinTools),
    hooks: RuntimeHooks = nil,
    skills: SkillManager = nil,
    vectorMemory: VectorMemory = nil,
    confirmationHandler: ConfirmationCallback = nil,
    forceJson: bool = false,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    executionMode: ExecutionMode = emReAct,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = [],
    offline: bool = false
  ): Agent =
    result = buildAgentInternal(
      name, provider, memory, session, storage, journal, sinks, tools, config, hooks,
      confirmationHandler, forceJson, autoSave, systemPrompt,
      security, executionMode, runtimeMode, offline
    )
    result.skills = if skills != nil: skills else: newSkillManager()
    if skills != nil and skills.skills.len == 0: skills.loadSkills()
    result.vectorMemory = vectorMemory

  proc newAgent*(
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
    config: AgentConfig = buildConfig(workspaceTools = NimAgentWithWorkspace and NimAgentWithBuiltinTools),
    hooks: RuntimeHooks = nil,
    skills: SkillManager = nil,
    vectorMemory: VectorMemory = nil,
    confirmationHandler: ConfirmationCallback = nil,
    forceJson: bool = false,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    executionMode: ExecutionMode = emReAct,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = [],
    offline: bool = false
  ): Agent =
    ## Zero-name convenience constructor: `newAgent()`, `newAgent(newOpenAIProvider())`, etc.
    newAgent(
      name = "NimAgent",
      provider = provider,
      memory = memory,
      tools = tools,
      config = config,
      hooks = hooks,
      skills = skills,
      vectorMemory = vectorMemory,
      confirmationHandler = confirmationHandler,
      forceJson = forceJson,
      autoSave = autoSave,
      systemPrompt = systemPrompt,
      security = security,
      executionMode = executionMode,
      runtimeMode = runtimeMode,
      session = session,
      storage = storage,
      journal = journal,
      sinks = sinks,
      offline = offline
    )

  proc newOfflineAgent*(
    name: string,
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
    config: AgentConfig = defaultConfig(),
    hooks: RuntimeHooks = nil,
    skills: SkillManager = nil,
    vectorMemory: VectorMemory = nil,
    confirmationHandler: ConfirmationCallback = nil,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = []
  ): Agent {.deprecated: "Use newAgent(offline = true) or buildAgent".} =
    ## Dedicated offline entrypoint: constructs an `Agent` without instantiating any `LLMProvider`.
    newAgent(
      name = name,
      provider = nil,
      memory = memory,
      tools = tools,
      config = config,
      hooks = hooks,
      skills = skills,
      vectorMemory = vectorMemory,
      confirmationHandler = confirmationHandler,
      forceJson = false,
      autoSave = autoSave,
      systemPrompt = systemPrompt,
      security = security,
      executionMode = emDirect,
      runtimeMode = runtimeMode,
      session = session,
      storage = storage,
      journal = journal,
      sinks = sinks,
      offline = true
    )

  proc newOfflineAgent*(
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
    config: AgentConfig = defaultConfig(),
    hooks: RuntimeHooks = nil,
    skills: SkillManager = nil,
    vectorMemory: VectorMemory = nil,
    confirmationHandler: ConfirmationCallback = nil,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = []
  ): Agent {.deprecated: "Use newAgent(offline = true) or buildAgent".} =
    ## Zero-name dedicated offline entrypoint: `newOfflineAgent(tools = reg)`.
    newOfflineAgent(
      name = "NimAgentOffline",
      memory = memory,
      tools = tools,
      config = config,
      hooks = hooks,
      skills = skills,
      vectorMemory = vectorMemory,
      confirmationHandler = confirmationHandler,
      autoSave = autoSave,
      systemPrompt = systemPrompt,
      security = security,
      runtimeMode = runtimeMode,
      session = session,
      storage = storage,
      journal = journal,
      sinks = sinks
    )
else:
  proc newAgent*(
    name: string,
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
    config: AgentConfig = buildConfig(workspaceTools = NimAgentWithWorkspace and NimAgentWithBuiltinTools),
    hooks: RuntimeHooks = nil,
    confirmationHandler: ConfirmationCallback = nil,
    forceJson: bool = false,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    executionMode: ExecutionMode = emReAct,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = [],
    offline: bool = false
  ): Agent =
    result = buildAgentInternal(
      name, provider, memory, session, storage, journal, sinks, tools, config, hooks,
      confirmationHandler, forceJson, autoSave, systemPrompt,
      security, executionMode, runtimeMode, offline
    )
    when NimAgentWithSkills: result.skills = newSkillManager()

  proc newAgent*(
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
    config: AgentConfig = buildConfig(workspaceTools = NimAgentWithWorkspace and NimAgentWithBuiltinTools),
    hooks: RuntimeHooks = nil,
    confirmationHandler: ConfirmationCallback = nil,
    forceJson: bool = false,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    executionMode: ExecutionMode = emReAct,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = [],
    offline: bool = false
  ): Agent =
    newAgent(
      name = "NimAgent",
      provider = provider,
      memory = memory,
      tools = tools,
      config = config,
      hooks = hooks,
      confirmationHandler = confirmationHandler,
      forceJson = forceJson,
      autoSave = autoSave,
      systemPrompt = systemPrompt,
      security = security,
      executionMode = executionMode,
      runtimeMode = runtimeMode,
      session = session,
      storage = storage,
      journal = journal,
      sinks = sinks,
      offline = offline
    )

  proc newOfflineAgent*(
    name: string,
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
    config: AgentConfig = defaultConfig(),
    hooks: RuntimeHooks = nil,
    confirmationHandler: ConfirmationCallback = nil,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = []
  ): Agent {.deprecated: "Use newAgent(offline = true) or buildAgent".} =
    newAgent(
      name = name,
      provider = nil,
      memory = memory,
      tools = tools,
      config = config,
      hooks = hooks,
      confirmationHandler = confirmationHandler,
      forceJson = false,
      autoSave = autoSave,
      systemPrompt = systemPrompt,
      security = security,
      executionMode = emDirect,
      runtimeMode = runtimeMode,
      session = session,
      storage = storage,
      journal = journal,
      sinks = sinks,
      offline = true
    )

  proc newOfflineAgent*(
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
    config: AgentConfig = defaultConfig(),
    hooks: RuntimeHooks = nil,
    confirmationHandler: ConfirmationCallback = nil,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = []
  ): Agent {.deprecated: "Use newAgent(offline = true) or buildAgent".} =
    newOfflineAgent(
      name = "NimAgentOffline",
      memory = memory,
      tools = tools,
      config = config,
      hooks = hooks,
      confirmationHandler = confirmationHandler,
      autoSave = autoSave,
      systemPrompt = systemPrompt,
      security = security,
      runtimeMode = runtimeMode,
      session = session,
      storage = storage,
      journal = journal,
      sinks = sinks
    )

# Lists are required on these overloads: omitted tools / nil keep resolving to
# the historical ToolRegistry constructors, including newAgent().
when NimAgentWithRag and NimAgentWithSkills:
  proc newAgent*(
    name: string,
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: openArray[Tool],
    config: AgentConfig = defaultConfig(),
    hooks: RuntimeHooks = nil,
    skills: SkillManager = nil,
    vectorMemory: VectorMemory = nil,
    confirmationHandler: ConfirmationCallback = nil,
    forceJson: bool = false,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    executionMode: ExecutionMode = emReAct,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = [],
    offline: bool = false
  ): Agent =
    ## Convenience constructor; registers the supplied tools internally.
    newAgent(
      name = name,
      provider = provider,
      memory = memory,
      tools = newToolRegistry(tools),
      config = config,
      hooks = hooks,
      skills = skills,
      vectorMemory = vectorMemory,
      confirmationHandler = confirmationHandler,
      forceJson = forceJson,
      autoSave = autoSave,
      systemPrompt = systemPrompt,
      security = security,
      executionMode = executionMode,
      runtimeMode = runtimeMode,
      session = session,
      storage = storage,
      journal = journal,
      sinks = sinks,
      offline = offline
    )

  proc newAgent*(
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: openArray[Tool],
    config: AgentConfig = defaultConfig(),
    hooks: RuntimeHooks = nil,
    skills: SkillManager = nil,
    vectorMemory: VectorMemory = nil,
    confirmationHandler: ConfirmationCallback = nil,
    forceJson: bool = false,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    executionMode: ExecutionMode = emReAct,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = [],
    offline: bool = false
  ): Agent =
    ## Convenience constructor; registers the supplied tools internally.
    newAgent(
      provider = provider,
      memory = memory,
      tools = newToolRegistry(tools),
      config = config,
      hooks = hooks,
      skills = skills,
      vectorMemory = vectorMemory,
      confirmationHandler = confirmationHandler,
      forceJson = forceJson,
      autoSave = autoSave,
      systemPrompt = systemPrompt,
      security = security,
      executionMode = executionMode,
      runtimeMode = runtimeMode,
      session = session,
      storage = storage,
      journal = journal,
      sinks = sinks,
      offline = offline
    )

else:
  proc newAgent*(
    name: string,
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: openArray[Tool],
    config: AgentConfig = defaultConfig(),
    hooks: RuntimeHooks = nil,
    confirmationHandler: ConfirmationCallback = nil,
    forceJson: bool = false,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    executionMode: ExecutionMode = emReAct,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = [],
    offline: bool = false
  ): Agent =
    ## Convenience constructor; registers the supplied tools internally.
    newAgent(
      name = name,
      provider = provider,
      memory = memory,
      tools = newToolRegistry(tools),
      config = config,
      hooks = hooks,
      confirmationHandler = confirmationHandler,
      forceJson = forceJson,
      autoSave = autoSave,
      systemPrompt = systemPrompt,
      security = security,
      executionMode = executionMode,
      runtimeMode = runtimeMode,
      session = session,
      storage = storage,
      journal = journal,
      sinks = sinks,
      offline = offline
    )

  proc newAgent*(
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: openArray[Tool],
    config: AgentConfig = defaultConfig(),
    hooks: RuntimeHooks = nil,
    confirmationHandler: ConfirmationCallback = nil,
    forceJson: bool = false,
    autoSave: bool = false,
    systemPrompt: string = "",
    security: bool = true,
    executionMode: ExecutionMode = emReAct,
    runtimeMode: RuntimeMode = rtOneShot,
    session: Session = nil,
    storage: StorageBackend = nil,
    journal: ExecutionJournal = nil,
    sinks: openArray[JournalSink] = [],
    offline: bool = false
  ): Agent =
    ## Convenience constructor; registers the supplied tools internally.
    newAgent(
      provider = provider,
      memory = memory,
      tools = newToolRegistry(tools),
      config = config,
      hooks = hooks,
      confirmationHandler = confirmationHandler,
      forceJson = forceJson,
      autoSave = autoSave,
      systemPrompt = systemPrompt,
      security = security,
      executionMode = executionMode,
      runtimeMode = runtimeMode,
      session = session,
      storage = storage,
      journal = journal,
      sinks = sinks,
      offline = offline
    )
