## nimagent - Modular Agent Assembler
## ==================================
## Conditionally imports and assembles core subsystems (`config`, `runtime`, `execution`,
## `security`, `workspace`), `Session` + `StorageBackend` + `ContextBuilder` +
## `ExecutionJournal` + `DiagnosticTracer`, optional capabilities (`vector_memory`,
## `skill_manager`), and optional CLI (`cli/agentcli` when `-d:withCli` / `-d:nimagentCli`
## is set), while keeping agent creation a concise 1-liner.

import std/options
import ./messages
import ./providers/base
import ./providers/ollama
import ./storage/backend
import ./storage/artifacts
import ./memory/session
import ./memory/basic_memory
import ./context/compaction
import ./context/builder
import ./tools/registry
import ./runtime/journal
import ./runtime/trace
import ./core/config
import ./core/runtime
import ./core/execution
import ./core/security
import ./core/procedure
import ./core/task_runtime

export messages, base, backend, artifacts, session, basic_memory
export compaction, builder, registry, journal, trace
export config, runtime, execution, security, procedure, task_runtime

when NimAgentWithWorkspace:
  import ./core/workspace
  export workspace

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
  let activeProvider =
    if offline: nil
    elif provider != nil: provider
    else: newOllamaProvider()
  var finalConfig = normalizeConfigDefaults(config)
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

  let activeJournal =
    if storageArg != nil and storageArg.listRecords({srkJournalEvent, srkCheckpoint}).len > 0:
      recoverJournal(activeSession.sessionId, activeStorage)
    else:
      newExecutionJournal(activeSession.sessionId, activeStorage)

  let activeTracer = newDiagnosticTracer(
    agentName = name,
    consoleEnabled = finalConfig.enableTracing,
    jsonlPath = finalConfig.diagnosticJsonlPath
  )
  attachTracer(activeJournal, activeTracer)

  var initModalities = {modText}
  if activeProvider != nil and activeProvider.supportsVision():
    initModalities.incl(modVision)

  let reg = if tools != nil: tools else: newToolRegistry()

  result = Agent(
    name: name,
    config: finalConfig,
    runtimeMode: runtimeMode,
    executionMode: executionMode,
    running: false,
    offline: offline,
    provider: activeProvider,
    storage: activeStorage,
    session: activeSession,
    memory: activeMemory,
    journal: activeJournal,
    tracer: activeTracer,
    lastContextManifest: none(ContextManifest),
    tools: reg,
    hooks: if hooks != nil: hooks else: defaultHooks(),
    modalities: initModalities,
    security: security,
    confirmationHandler: confirmationHandler,
    allowedRuntimeConfigs: {},
    forceJson: forceJson,
    totalUsage: TokenUsage()
  )

  when NimAgentWithSecurity:
    result.validator = initGenericValidator()

  when NimAgentWithWorkspace:
    result.workspace = newWorkspace(finalConfig.workspaceRoot)

when NimAgentWithRag and NimAgentWithSkills:
  proc newAgent*(
    name: string,
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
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
    offline: bool = false
  ): Agent =
    result = buildAgentInternal(
      name, provider, memory, session, storage, tools, config, hooks,
      confirmationHandler, forceJson, autoSave, systemPrompt,
      security, executionMode, runtimeMode, offline
    )
    let sk = if skills != nil: skills else: newSkillManager()
    sk.loadSkills()
    result.skills = sk
    result.vectorMemory = vectorMemory

  proc newAgent*(
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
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
    storage: StorageBackend = nil
  ): Agent =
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
    storage: StorageBackend = nil
  ): Agent =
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
      storage = storage
    )
else:
  proc newAgent*(
    name: string,
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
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
    offline: bool = false
  ): Agent =
    result = buildAgentInternal(
      name, provider, memory, session, storage, tools, config, hooks,
      confirmationHandler, forceJson, autoSave, systemPrompt,
      security, executionMode, runtimeMode, offline
    )
    when NimAgentWithSkills:
      let sk = newSkillManager()
      sk.loadSkills()
      result.skills = sk

  proc newAgent*(
    provider: LLMProvider = nil,
    memory: MemoryHistory = nil,
    tools: ToolRegistry = nil,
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
    storage: StorageBackend = nil
  ): Agent =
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
    storage: StorageBackend = nil
  ): Agent =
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
      storage = storage
    )
