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
  NimAgentWithUsageCosts* = not defined(noUsageCosts)
  NimAgentWithUsageCostsHttp* =
    not defined(nimagentNoNetwork) and not defined(nimagentMinimal) and not defined(noUsageCosts)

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
