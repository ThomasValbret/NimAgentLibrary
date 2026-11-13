## nimagent - Core Runtime Types, Lifecycle & State Management
## ===========================================================
## Defines the `Agent` heap structure, `RuntimeMode` (`rtOneShot`, `rtInteractive`, `rtDaemon`),
## `AgentModality`, `RuntimeHooks`, `ConfirmationCallback`, `Session` + `StorageBackend` +
## `ExecutionJournal` + `DiagnosticTracer` wiring, dynamic runtime configuration,
## non-destructive context compaction, and background daemon heartbeat execution.

import ../utils/async_compat
import ../utils/json_compat
import ../messages
import ../providers/base
import ../storage/backend
import ../memory/session
import ../memory/basic_memory
import ../context/compaction
import ../context/builder
import ../tools/registry
import ../runtime/journal
import ../runtime/trace
import ./config
import ./security
import std/[strutils, options]

when NimAgentWithRag:
  import ../memory/vector_memory

when NimAgentWithSkills:
  import ../skills/skill_manager

when NimAgentWithWorkspace:
  import ./workspace

export session, builder, journal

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

  Agent* = ref object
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
    forceJson*: bool
    totalUsage*: TokenUsage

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
    emReAct

proc ensureProviderSendRegistry*(agent: Agent) =
  ## Attaches a durable HTTP POST registry when `maxProviderPosts > 0`.
  ## Does not replace a registry already shared on the provider (tests / reopen).
  if agent == nil or agent.provider == nil:
    return
  if agent.config.maxProviderPosts > 0 and agent.provider.sendRegistry == nil:
    agent.provider.sendRegistry = newProviderSendRegistry(agent.config.maxProviderPosts)

proc syncTracerConfig*(agent: Agent) =
  ## Synchronizes built-in console and JSONL sinks attached to `agent.journal`
  ## with `agent.config` without ever disabling `agent.journal` or `agent.session`.
  ensureProviderSendRegistry(agent)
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
    return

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

  if config.hasKey("model") and cfgModel in agent.allowedRuntimeConfigs:
    let newModel = config["model"].getStr()
    agent.config.model = newModel
    if not agent.provider.isNil:
      agent.provider.setModel(newModel)
    emitConfigEvent(agent, "LLM model updated: " & agent.config.model)
  elif config.hasKey("model"):
    emitConfigEvent(agent, "Model change ignored (cfgModel locked)")

  if config.hasKey("heartbeatMs") and cfgHeartbeat in agent.allowedRuntimeConfigs:
    agent.config.heartbeatMs = config["heartbeatMs"].getInt()
    emitConfigEvent(agent, "Heartbeat updated: " & $agent.config.heartbeatMs & "ms")
  elif config.hasKey("heartbeatMs"):
    emitConfigEvent(agent, "Heartbeat change ignored (cfgHeartbeat locked)")

  if config.hasKey("provider") and cfgProvider in agent.allowedRuntimeConfigs:
    let providerConfig = config["provider"]
    if providerConfig.kind == JObject and not agent.provider.isNil:
      if providerConfig.hasKey("baseUrl"):
        agent.provider.setBaseUrl(providerConfig["baseUrl"].getStr())
      if providerConfig.hasKey("apiKey"):
        agent.provider.setApiKey(providerConfig["apiKey"].getStr())
      if providerConfig.hasKey("model"):
        let model = providerConfig["model"].getStr()
        agent.provider.setModel(model)
        agent.config.model = model
      emitConfigEvent(agent, "Provider runtime parameters updated")
  elif config.hasKey("provider"):
    emitConfigEvent(agent, "Provider change ignored (cfgProvider locked)")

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
  agent.syncTracerConfig()
  var limit = agent.config.maxContextTokens
  if limit <= 0 and agent.provider != nil:
    limit = await agent.provider.getMaxContextTokens()
    agent.config.maxContextTokens = limit

  let (fixedOverhead, _) = estimateFixedContextOverhead(agent.session, agent.provider)
  let outcome = await maybeCompactSession(
    session = agent.session,
    provider = agent.provider,
    maxContextTokens = limit,
    fixedOverheadTokens = fixedOverhead,
    cfg = agent.config.contextBudget,
    force = force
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
