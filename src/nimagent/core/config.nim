## nimagent - Core Configuration & Compile-Time Feature Gates
## ==========================================================
## Centralizes compile-time conditional flags (`NimAgentWith*`), `AgentConfig`,
## `ContextBudgetConfig`, `RetentionPolicy`, `ConfigFeature`, `ExecutionMode`,
## `RuntimeConfig`, environment helpers, and API key / local host resolution.

import std/[os, strutils, json, options]
import ./security
import ../storage/backend
import ../storage/artifacts
import ../context/compaction

export backend, artifacts, compaction

const
  NimAgentWithCli* = defined(withCli) or defined(nimagentCli)
  NimAgentWithRag* = not defined(noRag) and not defined(nimagentMinimal)
  NimAgentWithSkills* = not defined(noSkills) and not defined(nimagentMinimal)
  NimAgentWithSecurity* = not defined(noSecurity)
  NimAgentWithWorkspace* = not defined(noWorkspace)
  NimAgentWithBuiltinTools* = not defined(noBuiltinTools) and not defined(nimagentMinimal)

type
  ExecutionMode* = enum
    emReAct          ## Iterative Reason + Act tool-calling loop (default)
    emDirect         ## Single-pass direct LLM inference without tool loop
    emPlanAndExecute ## Two-phase: generate step-by-step plan, then execute via ReAct
    emStructured     ## Schema-validated typed JSON output
    emStream         ## Streaming SSE token-by-token ReAct execution

  AgentConfig* = object
    maxSteps*: int
    maxContextTokens*: int          ## 0 = auto-query provider
    maxProviderSends*: int          ## Per-run `generate`/`generateStream` call ceiling; 0 = unlimited
    maxProviderPosts*: int          ## Shared durable HTTP POST ceiling (`ProviderSendRegistry`); 0 = unlimited
    enableTracing*: bool
    compactEvery*: int              ## Legacy hint; compaction is now budget-driven before inference
    systemPrompt*: string
    model*: string
    heartbeatMs*: int               ## Background check interval in ms (0 = disabled)
    autoSaveMemory*: bool
    autoSavePath*: string
    parallelToolCalls*: bool        ## Execute multiple toolCalls in a single turn concurrently
    ragTopK*: int                   ## Number of vector memory chunks retrieved per run
    workspaceRoot*: string          ## Optional custom workspace path ("" = default ./workspace)
    diagnosticJsonlPath*: string    ## Optional path for live JSONL diagnostic trace export
    contextBudget*: ContextBudgetConfig
    retention*: RetentionPolicy

  ConfigFeature* = enum
    cfgSecurity,  ## Allows updating global security switch & per-tool levels at runtime
    cfgModel,     ## Allows updating target model name at runtime
    cfgVision,    ## Allows enabling/disabling vision modality at runtime
    cfgProvider,  ## Allows updating provider baseUrl / apiKey / model at runtime
    cfgHeartbeat, ## Allows updating heartbeatMs at runtime
    cfgWorkspace, ## Allows updating workspace directory at runtime
    cfgExecution  ## Allows updating execution mode at runtime

  RuntimeConfig* = object
    security*: Option[bool]
    securityLevel*: Option[SecurityLevel]
    model*: string
    baseUrl*: string
    apiKey*: string
    enableVision*: Option[bool]
    workspace*: string

proc defaultConfig*(): AgentConfig =
  AgentConfig(
    maxSteps: 10,
    maxContextTokens: 0,
    maxProviderSends: 0,
    maxProviderPosts: 0,
    enableTracing: true,
    compactEvery: 10,
    systemPrompt: "You are a helpful AI assistant.",
    model: "gpt-4o-mini",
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

proc normalizeConfigDefaults*(cfg: AgentConfig): AgentConfig =
  ## Fills essential defaults when a caller constructs `AgentConfig(...)` via partial
  ## object literal instead of starting from `defaultConfig()`, while preserving
  ## explicit user overrides (including `autoArtifactRead = false`).
  result = cfg
  if result.systemPrompt.len == 0:
    result.systemPrompt = "You are a helpful AI assistant."
  if result.model.len == 0:
    result.model = "gpt-4o-mini"
  if result.autoSavePath.len == 0:
    result.autoSavePath = "agent_memory.json"
  if result.ragTopK <= 0:
    result.ragTopK = 3

  let budgetWasZeroInit =
    result.contextBudget.preferredRecentTurns == 0 and
    result.contextBudget.reservedOutputTokens == 0 and
    result.contextBudget.compactionTriggerRatio == 0.0 and
    result.contextBudget.toolProjection.artifactThresholdBytes == 0 and
    result.contextBudget.toolProjection.previewMaxLines == 0

  if budgetWasZeroInit:
    result.contextBudget = defaultContextBudgetConfig()
  else:
    if result.contextBudget.preferredRecentTurns <= 0:
      result.contextBudget.preferredRecentTurns = 8
    if result.contextBudget.reservedOutputTokens <= 0:
      result.contextBudget.reservedOutputTokens = 2048
    if result.contextBudget.compactionTriggerRatio <= 0.0:
      result.contextBudget.compactionTriggerRatio = 0.80
    if result.contextBudget.compactionTargetRatio <= 0.0:
      result.contextBudget.compactionTargetRatio = 0.60
    if result.contextBudget.maxCompactionInputTokens <= 0:
      result.contextBudget.maxCompactionInputTokens = 4096
    if result.contextBudget.imageTokenEstimate <= 0:
      result.contextBudget.imageTokenEstimate = 765
    if result.contextBudget.toolProjection.artifactThresholdBytes < 0:
      result.contextBudget.toolProjection.artifactThresholdBytes = 4096
    elif result.contextBudget.toolProjection.artifactThresholdBytes == 0 and
         result.contextBudget.toolProjection.previewMaxLines == 0:
      result.contextBudget.toolProjection = defaultToolProjectionConfig()
    else:
      if result.contextBudget.toolProjection.previewMaxLines <= 0:
        result.contextBudget.toolProjection.previewMaxLines = 80
      if result.contextBudget.toolProjection.maxArtifactReadBytes <= 0:
        result.contextBudget.toolProjection.maxArtifactReadBytes = 4096
      if result.contextBudget.toolProjection.maxArtifactReadLines <= 0:
        result.contextBudget.toolProjection.maxArtifactReadLines = 80

proc loadRuntimeConfig*(configPath: string = "", useEnv: bool = true): JsonNode =
  ## Creates a dynamic runtime configuration object in RAM (no file required by default).
  result = newJObject()

  if configPath != "" and fileExists(configPath):
    try:
      result = parseFile(configPath)
    except CatchableError:
      discard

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
        discard

    if existsEnv("NIMAGENT_MODEL"):
      result["model"] = %getEnv("NIMAGENT_MODEL")

    if existsEnv("NIMAGENT_VISION"):
      result["enableVision"] = %(getEnv("NIMAGENT_VISION").toLowerAscii() in ["true", "1", "on", "yes"])

    if existsEnv("NIMAGENT_WORKSPACE"):
      result["workspace"] = %getEnv("NIMAGENT_WORKSPACE")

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
