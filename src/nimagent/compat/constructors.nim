## Transitional source compatibility only. Not exported by nimagent or agent.
## New applications use newAgent or buildAgent with AgentConfig.
import std/[options, strutils]
import ../agent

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

