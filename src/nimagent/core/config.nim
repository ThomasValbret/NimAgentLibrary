## nimagent - Core Configuration & Compile-Time Feature Gates
## ==========================================================
## Centralizes compile-time conditional flags (`NimAgentWith*`), `AgentConfig`,
## `ContextBudgetConfig`, `RetentionPolicy`, `ConfigFeature`, `ExecutionMode`,
## `RuntimeConfig`, environment helpers, and API key / local host resolution.

import ../providers/base
import ../utils/async_compat
import ./features
export features
import std/[os, strutils, json, options]
import ./security
import ../storage/backend
import ../storage/artifacts
import ../context/compaction

export backend, artifacts, compaction

type
  ContentTransmission* = enum
    ctComplete     ## Deliver the full model turn before tool/result handling
    ctProgressive  ## Optionally emit provisional text fragments during the turn

  ResultForm* = enum
    rfText         ## Free-form / tool-calling textual result
    rfStructured   ## Schema-validated JSON / typed Nim result

  ExecutionMode* = enum
    emReAct          ## Work organization: iterative Reason + Act (default)
    emDirect         ## Work organization: single-pass inference without tool loop
    emPlanAndExecute ## Work organization: plan phase, then ReAct execution
    emStructured     ## Compatibility alias: ReAct + structured result form
    emStream         ## Compatibility alias: ReAct + progressive transmission

  ConfigFeature* = enum
    cfgSecurity,  ## Allows updating global security switch & per-tool levels at runtime
    cfgModel,     ## Allows updating target model name at runtime
    cfgVision,    ## Allows enabling/disabling vision modality at runtime
    cfgProvider,  ## Allows changing provider choice / connection settings; cfgModel separately controls model
    cfgHeartbeat, ## Allows updating heartbeatMs at runtime
    cfgWorkspace, ## Allows updating workspace directory at runtime
    cfgExecution  ## Allows updating execution mode at runtime

  ControlMode* = enum
    cmEmbedded, cmArguments, cmInteractive, cmRemote, cmGraphical ## Explicit local GUI is separate from the terminal.

  ControlBinding* = ref object of RootObj
    ## The implementation remains in the optional module that supplies the control.

  ControlDeclaration* = object
    id*, description*, parameter*: string
    interactiveName*, promptForValue*, defaultArgument*: string
    startupSetting*, secureInput*: bool
    choices*, dependencies*: seq[string]
    channels*: set[ControlMode]
    binding*: ControlBinding

  ControlModuleKind* = enum
    ## SDK-defined installation categories; external factories remain opaque.
    cmkCustom, cmkWorkspace, cmkWork, cmkCognition, cmkDocumentary, cmkRole,
    cmkShell, cmkSession, cmkGit, cmkSecret, cmkSearch, cmkResearch,
    cmkProceduralLearning, cmkProceduralEvents, cmkPractice, cmkDeliberation,
    cmkStateMachine

  ControlModule* = object
    kind*: ControlModuleKind
    commands*: seq[ControlDeclaration]
    binding*: ControlBinding

  RoleControls* = object
    inspect*: bool
    selectable*: seq[string] ## Host role identifiers allowed as control targets.
    editableFields*: seq[string]
    allowCustom*: bool ## Permits one user-defined role, named "custom".
    persist*: bool
    maxUserBytes*: int = 4096

  NamedProvider* = tuple[name: string, provider: LLMProvider]
    ## A name for an existing configured adapter, not another provider constructor.

  InferenceResolver* = object
    ## Empty profiles admit the console's configured catalogue. Only aliases are public.
    profiles*: seq[string]
    resolve*: proc(profile: string): Future[LLMProvider] {.closure.}

  ControlPolicy* = object
    modules*: seq[ControlModule]
    commands*: seq[ControlDeclaration]
    roles*: RoleControls
    ## Host-owned authority. Selections are fully configured adapters, including
    ## credentials, endpoint and request options. Reattach this policy on reopen.
    modes*: set[ControlMode]
    features*: set[ConfigFeature]
    selections*: seq[LLMProvider]
    selectionNames*: seq[string] ## Optional parallel aliases for host selections.
    allowCompiledProviderSelection*: bool ## Local ordinary profile only; never overrides an explicit selection list.
    fixedSelectionModes*: set[ControlMode] ## Interfaces explicitly built without settings.
    inference*: InferenceResolver
    localConfirmation*: bool ## Permit the explicitly invoked local terminal to supply its approval callback.
    terminalInterrupt*: bool ## Opt in to cooperative foreground SIGINT handling.
    allowGoals*: bool
    ## Optional further restriction for ordinary configuration values. Receives
    ## a validated field and its JSON value, for example an allowed workspace.
    acceptsValue*: proc(field: string, value: JsonNode): bool {.closure.}

  NormalizationLevel* = enum
    nlValidate ## Validate JSON without changing its representation.
    nlWhitespace ## Also trim outer JSON whitespace.
    nlEnvelope ## Also unwrap exact JSON fences and permit guarded patch terminators.

  NormalizationSettings* = object
    enabled*: bool
    level*: NormalizationLevel
    maxBytes*: int

  EffortComponent* = enum
    ecBudgetHints       ## Describe remaining step, tool, inference and POST allowances.
    ecReadHints         ## Track settled read progress and suggest a changed strategy.
    ecReserveReport     ## Preserve a last answer-only budget report; withhold oversized direct batches.
    ecAuthorityStop     ## Suspend on an observed authority refusal, without bypassing the dispatcher.
    ecStagnationReport  ## Force a suspended report on sustained read stagnation.

  AgentConfig* = object
    workspaceTools*: bool ## Assemble default workspace tools when no explicit tool registry is supplied.
    control*: Option[ControlPolicy]
    providerName*: string ## Initial named selection; empty means infer a sole named selection.
    normalize*: bool = true ## Deterministic representation normalization, never semantic repair.
    normalizationLevel*: NormalizationLevel = nlEnvelope
    normalizationMaxBytes*: int = 64 * 1024
    structuredResponseRetries*: int ## Opt-in: 0..2 answer-only retries after final validation refusal.
    truncatedResponseRetries*: int ## Opt-in: 0..2 fresh complete ReAct turns after output truncation.
    responseSchema*: JsonNode ## Optional ordinary-run result contract. Otherwise use request/provider schema.
    maxSteps*: int = 10
    maxRepeatedReadTurns*: int ## Opt-in: identical read-only observation sets in consecutive turns; 0 disables.
    budgetAwareEffort*: bool ## Compatibility shorthand for all five effort components.
    effortComponents*: set[EffortComponent] ## Explicit opt-in granular ReAct policy; empty by default.
    maxContextTokens*: int          ## 0 = auto-query provider
    useDeclaredContextWindow*: bool ## Host-attested joint window for a locked endpoint/model.
    modelCapacityEvidence*: string  ## Public source/reference supporting the declared window.
    maxProviderSends*: int          ## Session-wide inference ceiling, including compaction; 0 = unlimited
    maxProviderPosts*: int          ## Shared durable HTTP POST ceiling (`ProviderSendRegistry`); 0 = unlimited
    enableTracing*: bool = true
    compactEvery*: int = 10 ## Legacy hint; compaction is now budget-driven before inference
    systemPrompt*: string = "You are a helpful AI assistant."
    model*: string
    heartbeatMs*: int               ## Background check interval in ms (0 = disables automatic background checking; not a silent busy loop)
    autoSaveMemory*: bool
    autoSavePath*: string = "agent_memory.json"
    parallelToolCalls*: bool        ## Execute multiple toolCalls in a single turn concurrently
    requireVerifiedEffects*: bool   ## Deny opaque effects; independently probed and read-only tools remain eligible.
    requireDurableEffects*: bool    ## Require matching strict fsync storage for every effectful invocation.
    ragTopK*: int = 3 ## Number of vector memory chunks retrieved per run
    workspaceRoot*: string          ## Optional custom workspace path ("" = default ./workspace)
    diagnosticJsonlPath*: string    ## Optional path for live JSONL diagnostic trace export
    contextBudget*: ContextBudgetConfig = defaultContextBudgetConfig()
    retention*: RetentionPolicy = defaultRetentionPolicy()

  RuntimeConfig* = object
    security*: Option[bool]
    securityLevel*: Option[SecurityLevel]
    model*: string
    baseUrl*: string
    apiKey*: string
    enableVision*: Option[bool]
    workspace*: string

proc normalizationSettings*(cfg: AgentConfig): NormalizationSettings =
  ## Disabling normalization disables transformations, never structured validation.
  if cfg.structuredResponseRetries notin 0..2:
    raise newException(ValueError, "structuredResponseRetries must be 0..2")
  if cfg.truncatedResponseRetries notin 0..2:
    raise newException(ValueError, "truncatedResponseRetries must be 0..2")
  if cfg.normalizationMaxBytes notin 1..1048576:
    raise newException(ValueError, "Invalid normalization byte limit")
  NormalizationSettings(enabled: cfg.normalize, level: (if cfg.normalize: cfg.normalizationLevel else: nlValidate),
    maxBytes: cfg.normalizationMaxBytes)

proc effectiveEffortComponents*(config: AgentConfig): set[EffortComponent] =
  ## The shorthand enables the complete original policy. Granular selection
  ## uses budgetAwareEffort=false; no default policy or new authority.
  if config.budgetAwareEffort: {low(EffortComponent)..high(EffortComponent)}
  else: config.effortComponents

proc baseConfig*(): AgentConfig =
  ## Start with tracing enabled, no automatic workspace tools or control policy.
  AgentConfig(
    normalize: true,
    normalizationLevel: nlEnvelope,
    normalizationMaxBytes: 64 * 1024,
    maxSteps: 10,
    maxContextTokens: 0,
    maxProviderSends: 0,
    maxProviderPosts: 0,
    enableTracing: true,
    compactEvery: 10,
    systemPrompt: "You are a helpful AI assistant.",
    model: "",
    heartbeatMs: 0,
    autoSaveMemory: false,
    autoSavePath: "agent_memory.json",
    parallelToolCalls: false,
    ragTopK: 3,
    workspaceRoot: "",
    diagnosticJsonlPath: "",
    contextBudget: defaultContextBudgetConfig(),
    retention: defaultRetentionPolicy()
  )

const GeneralistAgentPrompt* = "You are a general-purpose assistant and coding agent. Use only declared tools and authorized workspace paths. Inspect before changing files, preserve existing work, verify results against the user's request, and distinguish completed execution from independently verified success. Report missing capabilities and uncertainty; do not invent evidence."

const ApplicationWorkspaceTools = NimAgentWithWorkspace and NimAgentWithBuiltinTools

proc applicationConfig*(interfaceEnabled = true, interactive = false,
    workspaceTools = ApplicationWorkspaceTools,
    modules: openArray[ControlModule] = [],
    providers: openArray[NamedProvider] = [], providerName = "",
    argumentsEnabled = true, allowProviderChange = true, allowModelChange = true,
    normalize = true, normalizationLevel = nlEnvelope,
    structuredResponseRetries = 0, truncatedResponseRetries = 0): AgentConfig =
  ## Ordinary application profile. A profile is configuration, never a new Agent type.
  ## Interface authority is fixed at assembly; this does not launch a UI.
  result = baseConfig()
  result.normalize = normalize
  result.normalizationLevel = normalizationLevel
  result.structuredResponseRetries = structuredResponseRetries
  result.truncatedResponseRetries = truncatedResponseRetries
  result.workspaceTools = workspaceTools
  result.systemPrompt = GeneralistAgentPrompt
  result.enableTracing = false # The execution journal still records lifecycle and receipts.
  var policy = ControlPolicy(modes: {cmEmbedded}, modules: @modules)
  for entry in providers:
    policy.selections.add(entry.provider)
    policy.selectionNames.add(entry.name)
  result.providerName = providerName
  if interfaceEnabled and (argumentsEnabled or interactive):
    if argumentsEnabled: policy.modes.incl(cmArguments)
    if interactive: policy.modes.incl(cmInteractive)
    policy.features = {cfgExecution}
    if allowModelChange: policy.features.incl(cfgModel)
    if allowProviderChange and allowModelChange: policy.features.incl(cfgProvider)
    policy.allowCompiledProviderSelection = providers.len == 0
    policy.allowGoals = true
    policy.localConfirmation = true
    policy.terminalInterrupt = interactive
  result.control = some(policy)

proc defaultConfig*(): AgentConfig =
  ## Compatibility spelling of baseConfig.
  baseConfig()

proc buildConfig*(interfaceEnabled = true, interactive = false,
    workspaceTools = ApplicationWorkspaceTools,
    modules: openArray[ControlModule] = [],
    providers: openArray[NamedProvider] = [], providerName = "",
    argumentsEnabled = true, allowProviderChange = true, allowModelChange = true,
    normalize = true, normalizationLevel = nlEnvelope,
    structuredResponseRetries = 0, truncatedResponseRetries = 0): AgentConfig =
  ## Compatibility spelling of applicationConfig, including profile defaults.
  applicationConfig(interfaceEnabled, interactive, workspaceTools, modules, providers,
    providerName, argumentsEnabled, allowProviderChange, allowModelChange, normalize,
    normalizationLevel, structuredResponseRetries, truncatedResponseRetries)

proc validateProviderNames*(cfg: AgentConfig) =
  ## Aliases refer to the existing host selection list. No global registry.
  if cfg.control.isNone or cfg.control.get.selectionNames.len == 0:
    if cfg.providerName.len > 0:
      raise newException(ValueError,"Initial provider name requires declared providers")
    return
  let policy = cfg.control.get
  if policy.selectionNames.len != policy.selections.len:
    raise newException(ValueError,"Provider aliases must match declared selections")
  var seen: seq[string]
  for i, name in policy.selectionNames:
    if name.len notin 1..64 or name in seen:
      raise newException(ValueError,"Empty, duplicate or oversized provider alias")
    for ch in name:
      if ch notin {'a'..'z','A'..'Z','0'..'9','_','-','.'}:
        raise newException(ValueError,"Invalid provider alias")
    if policy.selections[i] == nil:
      raise newException(ValueError,"Named provider has no adapter")
    seen.add(name)
  if cfg.providerName.len > 0 and cfg.providerName notin seen:
    raise newException(ValueError,"Unknown initial provider alias")

proc namedProvider*(cfg: AgentConfig, name: string): LLMProvider =
  ## Trusted host lookup for any optional capability; never constructs a provider.
  validateProviderNames(cfg)
  if name.len > 0 and cfg.control.isSome:
    let policy = cfg.control.get
    for i, alias in policy.selectionNames:
      if alias == name: return policy.selections[i]
  raise newException(ValueError,"Unknown named provider")

proc initialProvider*(cfg: AgentConfig, supplied: LLMProvider,
    offline: bool): LLMProvider =
  validateProviderNames(cfg)
  let named = cfg.control.isSome and cfg.control.get.selectionNames.len > 0
  if offline:
    if cfg.providerName.len > 0 or (named and supplied != nil):
      raise newException(ValueError,"Offline main agent cannot select an initial provider")
    return nil
  if not named: return supplied
  let policy = cfg.control.get
  if supplied != nil:
    if supplied notin policy.selections or
        (cfg.providerName.len > 0 and supplied != cfg.namedProvider(cfg.providerName)):
      raise newException(ValueError,"Explicit provider conflicts with declared selections")
    return supplied
  if cfg.providerName.len > 0: return cfg.namedProvider(cfg.providerName)
  if policy.selections.len == 1: return policy.selections[0]
  raise newException(ValueError,"Multiple providers declared; select providerName")

proc normalizeConfigDefaults*(cfg: AgentConfig): AgentConfig =
  ## Object field defaults distinguish omission from an explicit zero/false.
  ## Zero ceilings explicitly mean unlimited; negative ceilings are invalid.
  result = cfg
  validateProviderNames(cfg)
  if cfg.structuredResponseRetries notin 0..2:
    raise newException(ValueError, "structuredResponseRetries must be 0..2")
  if cfg.truncatedResponseRetries notin 0..2:
    raise newException(ValueError, "truncatedResponseRetries must be 0..2")
  for (name, value) in [("maxSteps", cfg.maxSteps),
      ("maxContextTokens", cfg.maxContextTokens), ("maxProviderSends", cfg.maxProviderSends),
      ("maxProviderPosts", cfg.maxProviderPosts), ("heartbeatMs", cfg.heartbeatMs),
      ("ragTopK", cfg.ragTopK)]:
    if value < 0:
      raise newException(ValueError, "AgentConfig." & name & " must be >= 0; use 0 for " &
        (if name == "maxContextTokens": "automatic context sizing" else: "no limit/disabled") & ".")
  if cfg.maxRepeatedReadTurns != 0 and cfg.maxRepeatedReadTurns notin 2..32:
    raise newException(ValueError,"maxRepeatedReadTurns must be 0 or 2..32")
  let b = cfg.contextBudget
  if b.maxCatalogueTokens notin 0..32768:
    raise newException(ValueError, "contextBudget.maxCatalogueTokens must be 0..32768.")
  if cfg.useDeclaredContextWindow and (cfg.maxContextTokens <= 0 or
      not b.fullOutputReservation or cfg.modelCapacityEvidence.strip().len == 0):
    raise newException(ValueError, "Declared context window requires an explicit capacity, full output reserve and evidence")
  if b.fullOutputReservation and (b.reservedOutputTokens <= 0 or
      (cfg.maxContextTokens > 0 and b.reservedOutputTokens >= cfg.maxContextTokens)):
    raise newException(ValueError, "Full output reserve must be positive and smaller than the configured context window")
  if b.compactionTargetRatio <= 0 or b.compactionTargetRatio > 1 or
      b.compactionTriggerRatio <= 0 or b.compactionTriggerRatio > 1:
    raise newException(ValueError, "contextBudget requires both compactionTargetRatio and compactionTriggerRatio in (0, 1]; use 0.60 and 0.80.")
  if b.reservedOutputTokens < 0 or b.preferredRecentTurns < 0 or
      b.maxCompactionInputTokens <= 0 or b.imageTokenEstimate < 0:
    raise newException(ValueError, "contextBudget token/turn counts must be non-negative; maxCompactionInputTokens must be > 0.")

proc loadRuntimeConfig*(configPath: string = "", useEnv: bool = true): JsonNode =
  ## Creates a dynamic runtime configuration object in RAM (no file required by default).
  result = newJObject()

  if configPath.len > 0:
    if not fileExists(configPath):
      raise newException(ValueError, "Configuration file not found: " & configPath & "; supply an existing JSON file or omit configPath.")
    try:
      result = parseFile(configPath)
    except CatchableError:
      raise newException(ValueError, "Configuration file is malformed: " & configPath & "; supply a valid JSON object.")
    if result.kind != JObject:
      raise newException(ValueError, "Configuration file must contain a JSON object: " & configPath)

  if useEnv:
    if existsEnv("NIMAGENT_SECURITY"):
      let rawSec = getEnv("NIMAGENT_SECURITY").strip().toLowerAscii()
      case rawSec
      of "true", "on", "1", "yes":
        result["security"] = %true
      of "false", "off", "0", "no":
        result["security"] = %false
      of "none":
        result["security"] = %false
        result["securityLevel"] = %"secNone"
      of "standard":
        result["security"] = %true
        result["securityLevel"] = %"secStandard"
      of "cognitif":
        result["security"] = %true
        result["securityLevel"] = %"secCognitif"
      of "always":
        result["security"] = %true
        result["securityLevel"] = %"secAlways"
      else:
        raise newException(ValueError, "NIMAGENT_SECURITY expects true/false, none, standard, cognitif or always.")

    if existsEnv("NIMAGENT_MODEL"):
      result["model"] = %getEnv("NIMAGENT_MODEL")

    if existsEnv("NIMAGENT_VISION"):
      let rawVision = getEnv("NIMAGENT_VISION").strip().toLowerAscii()
      if rawVision notin ["true", "false", "1", "0", "on", "off", "yes", "no"]:
        raise newException(ValueError, "NIMAGENT_VISION expects true/false, on/off, 1/0 or yes/no.")
      result["enableVision"] = %(rawVision in ["true", "1", "on", "yes"])

    if existsEnv("NIMAGENT_WORKSPACE"):
      result["workspace"] = %getEnv("NIMAGENT_WORKSPACE")

    var costTelemetry = newJObject()
    let costsEndpoint =
      if existsEnv("NIMAGENT_COSTS_INGEST_URL") and getEnv("NIMAGENT_COSTS_INGEST_URL").strip().len > 0:
        getEnv("NIMAGENT_COSTS_INGEST_URL").strip()
      elif existsEnv("NIMAGENT_COSTS_ENDPOINT") and getEnv("NIMAGENT_COSTS_ENDPOINT").strip().len > 0:
        getEnv("NIMAGENT_COSTS_ENDPOINT").strip()
      else:
        ""
    if costsEndpoint.len > 0:
      costTelemetry["endpoint"] = %costsEndpoint
    if existsEnv("NIMAGENT_COSTS_QUEUE_DIR") and getEnv("NIMAGENT_COSTS_QUEUE_DIR").strip().len > 0:
      costTelemetry["queueDir"] = %getEnv("NIMAGENT_COSTS_QUEUE_DIR").strip()
    if existsEnv("NIMAGENT_COSTS_QUEUE_PATH") and getEnv("NIMAGENT_COSTS_QUEUE_PATH").strip().len > 0:
      costTelemetry["queuePath"] = %getEnv("NIMAGENT_COSTS_QUEUE_PATH").strip()
    if existsEnv("NIMAGENT_COSTS_PROJECT") and getEnv("NIMAGENT_COSTS_PROJECT").strip().len > 0:
      costTelemetry["project"] = %getEnv("NIMAGENT_COSTS_PROJECT").strip()
    if existsEnv("NIMAGENT_COSTS_RUNNER_ID") and getEnv("NIMAGENT_COSTS_RUNNER_ID").strip().len > 0:
      costTelemetry["runnerId"] = %getEnv("NIMAGENT_COSTS_RUNNER_ID").strip()
    if existsEnv("NIMAGENT_COSTS_SERVER_ID") and getEnv("NIMAGENT_COSTS_SERVER_ID").strip().len > 0:
      costTelemetry["serverId"] = %getEnv("NIMAGENT_COSTS_SERVER_ID").strip()
    if costTelemetry.len > 0:
      result["cost_telemetry"] = costTelemetry

proc loadLocalSecretsFile*(path: string, overwriteExisting: bool = false): int =
  ## Loads `KEY=VALUE` lines from a local secrets file into the process environment.
  ## Returns the number of keys applied. Never logs values. Skips blank/comment lines.
  ## Existing environment values are preserved unless `overwriteExisting` is true.
  result = 0
  if path.len == 0 or not fileExists(path):
    return 0
  for rawLine in readFile(path).splitLines():
    let line = rawLine.strip()
    if line.len == 0 or line.startsWith("#"):
      continue
    let eq = line.find('=')
    if eq <= 0:
      continue
    let key = line[0 ..< eq].strip()
    var value = line[eq + 1 .. ^1].strip()
    if value.len >= 2 and (
      (value[0] == '"' and value[^1] == '"') or
      (value[0] == '\'' and value[^1] == '\'')
    ):
      value = value[1 .. ^2]
    if key.len == 0:
      continue
    if not overwriteExisting and existsEnv(key) and getEnv(key).len > 0:
      continue
    putEnv(key, value)
    inc result

proc loadDefaultLocalSecrets*(): int =
  ## Best-effort load of common local secret filenames from the current working directory
  ## and its parent (without overwriting keys already present in the environment).
  result = 0
  let candidates = [
    getCurrentDir() / ".envkey",
    getCurrentDir() / ".envskeys",
    getCurrentDir() / ".env",
    getCurrentDir().parentDir / ".envkey",
    getCurrentDir().parentDir / ".envskeys"
  ]
  var seen: seq[string] = @[]
  for c in candidates:
    let abs = normalizedPath(absolutePath(c))
    if abs in seen:
      continue
    seen.add(abs)
    result += loadLocalSecretsFile(abs, overwriteExisting = false)

proc getApiKey*(provider: string = "openai"): string =
  ## Retrieves the API key from environment variables, raising `ValueError` if missing.
  let envVar = case provider.toLowerAscii()
    of "openai": "OPENAI_API_KEY"
    of "anthropic": "ANTHROPIC_API_KEY"
    of "gemini": "GEMINI_API_KEY"
    else: provider.toUpperAscii() & "_API_KEY"

  result = getEnv(envVar)
  if result.len == 0:
    raise newException(ValueError,
      "API key not found. Set the environment variable " & envVar)

proc getApiKeyOrDefault*(provider: string, default: string = ""): string =
  ## Retrieves the API key from environment variables, returning `default` if absent.
  let envVar = case provider.toLowerAscii()
    of "openai": "OPENAI_API_KEY"
    of "anthropic": "ANTHROPIC_API_KEY"
    of "gemini": "GEMINI_API_KEY"
    else: provider.toUpperAscii() & "_API_KEY"
  result = getEnv(envVar, default)

proc getOllamaHost*(): string =
  ## Retrieves the Ollama host (default: http://localhost:11434)
  result = getEnv("OLLAMA_HOST", "http://localhost:11434")

proc getLlamaCppHost*(): string =
  ## Retrieves the llama.cpp host (default: http://localhost:8080)
  result = getEnv("LLAMACPP_HOST", "http://localhost:8080")

proc getLMStudioHost*(): string =
  ## Retrieves the LM Studio host (default: http://localhost:1234/v1)
  result = getEnv("LMSTUDIO_HOST", "http://localhost:1234/v1")
