## nimagent - Unified ReAct Agent Engine
## =====================================
## Native compiled ReAct agent engine supporting:
## - Synchronous-style `run` / `chat` and real-time SSE `runStream`
## - Typed Structured Outputs via `runStructured[T]`
## - Active Security Layer (`secNone`, `secStandard`, `secCognitif`, `secAlways`) + HITL callbacks
## - Runtime hooks (`beforeInference`, `afterInference`, `beforeToolCall`, `afterToolCall`, `onError`, `onCycleEnd`)
## - Automatic context compaction & sliding-window memory persistence
## - Local Vector Memory (RAG) + Skills injection + Multimodal images
## - Optional parallel tool execution & cumulative `TokenUsage` accounting

import ./utils/async_compat
import ./utils/json_compat
import ./messages
import ./providers/base
import ./memory/basic_memory
import ./memory/vector_memory
import ./tools/registry
import ./tools/permissions
import ./runtime/trace
import ./skills/skill_manager
import ./core/security
import ./validation/json_schema
import std/[tables, strutils]

export messages, base, basic_memory, vector_memory, registry, security

type
  AgentModality* = enum
    modText           ## Text-to-Text (default)
    modVision         ## Multimodal Image + Text
    modSound          ## Audio + Text
    modSoundToSound   ## Pure audio
    modVisionToVision ## Pure video

  AgentConfig* = object
    maxSteps*: int
    maxContextTokens*: int  ## 0 = auto-query provider
    enableTracing*: bool
    compactEvery*: int      ## Compact context every N steps (0 = disabled)
    systemPrompt*: string
    model*: string
    heartbeatMs*: int       ## Background check interval in ms (0 = disabled)
    autoSaveMemory*: bool
    autoSavePath*: string
    parallelToolCalls*: bool ## Execute multiple toolCalls in a single turn concurrently
    ragTopK*: int            ## Number of vector memory chunks retrieved per run

  ConfigFeature* = enum
    cfgSecurity,  ## Allows updating SecurityLevel at runtime
    cfgModel,     ## Allows updating target model name at runtime
    cfgVision,    ## Allows enabling/disabling vision modality at runtime
    cfgProvider,  ## Allows updating provider baseUrl / apiKey / model at runtime
    cfgHeartbeat  ## Allows updating heartbeatMs at runtime

  ConfirmationCallback* = proc(
    agent: Agent,
    toolName: string,
    args: JsonNode,
    reason: string
  ): Future[bool] {.closure.}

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
    provider*: LLMProvider
    memory*: MemoryHistory
    vectorMemory*: VectorMemory
    tools*: ToolRegistry
    hooks*: RuntimeHooks
    skills*: SkillManager
    modalities*: set[AgentModality]
    security*: bool  ## Active security switch (true by default); per-tool levels come from ToolRegistry
    validator*: GenericValidator
    confirmationHandler*: ConfirmationCallback
    allowedRuntimeConfigs*: set[ConfigFeature]
    forceJson*: bool
    totalUsage*: TokenUsage

proc defaultConfig*(): AgentConfig =
  AgentConfig(
    maxSteps: 10,
    maxContextTokens: 0,
    enableTracing: true,
    compactEvery: 10,
    systemPrompt: "You are a helpful AI assistant.",
    model: "gpt-4o-mini",
    heartbeatMs: 0,
    autoSaveMemory: false,
    autoSavePath: "agent_memory.json",
    parallelToolCalls: false,
    ragTopK: 3
  )

proc defaultHooks*(): RuntimeHooks =
  RuntimeHooks(
    beforeInference: nil,
    afterInference: nil,
    beforeToolCall: nil,
    afterToolCall: nil,
    onError: nil,
    onCycleEnd: nil
  )

proc normalizeConfigDefaults(cfg: AgentConfig): AgentConfig =
  ## Fills essential string/numeric defaults when a caller constructs `AgentConfig(...)`
  ## via partial object literal instead of starting from `defaultConfig()`.
  result = cfg
  if result.systemPrompt.len == 0:
    result.systemPrompt = "You are a helpful AI assistant."
  if result.model.len == 0:
    result.model = "gpt-4o-mini"
  if result.autoSavePath.len == 0:
    result.autoSavePath = "agent_memory.json"
  if result.ragTopK <= 0:
    result.ragTopK = 3

proc newAgent*(
  name: string,
  provider: LLMProvider,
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
  security: bool = true
): Agent =
  var finalConfig = normalizeConfigDefaults(config)
  if systemPrompt.len > 0:
    finalConfig.systemPrompt = systemPrompt
  if autoSave:
    finalConfig.autoSaveMemory = true
    if finalConfig.autoSavePath == "agent_memory.json":
      finalConfig.autoSavePath = name & "_memory.json"

  let mem =
    if memory != nil:
      memory
    elif finalConfig.autoSaveMemory:
      let loaded = loadHistoryFromDisk(finalConfig.autoSavePath)
      loaded.systemPrompt = finalConfig.systemPrompt
      loaded
    else:
      newMemoryHistory(finalConfig.systemPrompt)

  let sk = if skills != nil: skills else: newSkillManager()
  sk.loadSkills()

  var initModalities = {modText}
  if provider != nil and provider.supportsVision():
    initModalities.incl(modVision)

  let reg = if tools != nil: tools else: newToolRegistry()

  Agent(
    name: name,
    provider: provider,
    memory: mem,
    vectorMemory: vectorMemory,
    tools: reg,
    config: finalConfig,
    hooks: if hooks != nil: hooks else: defaultHooks(),
    skills: sk,
    modalities: initModalities,
    security: security,
    validator: initGenericValidator(),
    confirmationHandler: confirmationHandler,
    allowedRuntimeConfigs: {},
    forceJson: forceJson,
    totalUsage: TokenUsage()
  )

# ── Tracing Helpers Respecting `agent.config.enableTracing` ──

proc agentTraceInfo(agent: Agent, sender, msg: string) =
  if agent.config.enableTracing:
    traceInfo(sender, msg)

proc agentTraceAction(agent: Agent, msg: string) =
  if agent.config.enableTracing:
    traceAction(agent.name, msg)

proc agentTraceStep(agent: Agent, title, content: string) =
  if agent.config.enableTracing:
    traceAgent(agent.name, title, content)

proc agentTraceError(agent: Agent, msg: string) =
  if agent.config.enableTracing:
    traceError(agent.name, msg)

# ── Dynamic Post-Compile Runtime Configuration ──

proc applyRuntimeConfig*(agent: Agent, config: JsonNode) =
  ## Dynamically applies runtime configuration ONLY for features enabled in `agent.allowedRuntimeConfigs`.
  if config == nil or config.kind != JObject:
    return

  if (config.hasKey("security") or config.hasKey("toolSecurity")) and cfgSecurity in agent.allowedRuntimeConfigs:
    if config.hasKey("security") and config["security"].kind == JBool:
      agent.security = config["security"].getBool()
      agentTraceInfo(agent, "CONFIG", "Global security switch updated: " & $agent.security)
    if config.hasKey("toolSecurity") and config["toolSecurity"].kind == JObject and agent.tools != nil:
      for tName, lvlNode in config["toolSecurity"].pairs:
        if lvlNode.kind == JString:
          let parsedLvl = case lvlNode.getStr()
            of "secNone": secNone
            of "secStandard": secStandard
            of "secCognitif": secCognitif
            of "secAlways": secAlways
            else: agent.tools.getToolSecurity(tName)
          agent.tools.setToolSecurity(tName, parsedLvl)
      agentTraceInfo(agent, "CONFIG", "Per-tool security levels updated in ToolRegistry")
  elif config.hasKey("security") or config.hasKey("toolSecurity"):
    agentTraceInfo(agent, "CONFIG", "Security change ignored (cfgSecurity locked)")

  if config.hasKey("enableVision") and cfgVision in agent.allowedRuntimeConfigs:
    let vision = config["enableVision"].getBool()
    if vision: agent.modalities.incl(modVision)
    else: agent.modalities.excl(modVision)
    agentTraceInfo(agent, "CONFIG", "Vision modality updated: " & $vision)
  elif config.hasKey("enableVision"):
    agentTraceInfo(agent, "CONFIG", "Vision change ignored (cfgVision locked)")

  if config.hasKey("model") and cfgModel in agent.allowedRuntimeConfigs:
    let newModel = config["model"].getStr()
    agent.config.model = newModel
    if not agent.provider.isNil:
      agent.provider.setModel(newModel)
    agentTraceInfo(agent, "CONFIG", "LLM model updated: " & agent.config.model)
  elif config.hasKey("model"):
    agentTraceInfo(agent, "CONFIG", "Model change ignored (cfgModel locked)")

  if config.hasKey("heartbeatMs") and cfgHeartbeat in agent.allowedRuntimeConfigs:
    agent.config.heartbeatMs = config["heartbeatMs"].getInt()
    agentTraceInfo(agent, "CONFIG", "Heartbeat updated: " & $agent.config.heartbeatMs & "ms")
  elif config.hasKey("heartbeatMs"):
    agentTraceInfo(agent, "CONFIG", "Heartbeat change ignored (cfgHeartbeat locked)")

  if config.hasKey("provider") and cfgProvider in agent.allowedRuntimeConfigs:
    let providerConfig = config["provider"]
    if providerConfig.kind == JObject and not agent.provider.isNil:
      if providerConfig.hasKey("baseUrl"):
        let url = providerConfig["baseUrl"].getStr()
        agent.provider.setBaseUrl(url)
      if providerConfig.hasKey("apiKey"):
        let key = providerConfig["apiKey"].getStr()
        agent.provider.setApiKey(key)
      if providerConfig.hasKey("model"):
        let model = providerConfig["model"].getStr()
        agent.provider.setModel(model)
        agent.config.model = model
      agentTraceInfo(agent, "CONFIG", "Provider runtime parameters updated")
  elif config.hasKey("provider"):
    agentTraceInfo(agent, "CONFIG", "Provider change ignored (cfgProvider locked)")

proc setSystemPrompt*(agent: Agent, prompt: string) =
  agent.memory.systemPrompt = prompt
  agent.config.systemPrompt = prompt

# ── Automatic Context Compaction ──

proc compactContext*(agent: Agent): Future[void] {.async.} =
  ## Summarizes older messages when context approaches 80% of `maxContextTokens`,
  ## keeping recent turns and Assistant -> Tool chains intact.
  var totalTokens = 0
  for m in agent.memory.messages:
    totalTokens += agent.provider.countTokens(m.content)
    for tc in m.toolCalls:
      totalTokens += agent.provider.countTokens(tc.name)
      totalTokens += agent.provider.countTokens(tc.arguments)

  var limit = agent.config.maxContextTokens
  if limit <= 0:
    limit = await agent.provider.getMaxContextTokens()
    agent.config.maxContextTokens = limit

  let threshold = int(float(limit) * 0.8)
  if totalTokens < threshold:
    return

  agentTraceInfo(agent, agent.name, "Context near limit (" & $totalTokens & "/" & $limit & " tokens). Starting compaction...")

  var actualKeepCount = 12
  if agent.memory.messages.len <= actualKeepCount + 1:
    return

  while actualKeepCount < agent.memory.messages.len:
    let oldestKept = agent.memory.messages[^actualKeepCount]
    if oldestKept.role == Role.Tool:
      actualKeepCount += 1
    else:
      break

  if agent.memory.messages.len <= actualKeepCount + 1:
    return

  let toSummarize = agent.memory.messages[0 .. ^(actualKeepCount + 1)]
  let summaryContext = @[
    Message(
      role: Role.System,
      content: "Summarize concisely the key facts, decisions, and tool outcomes of this conversation for future memory."
    )
  ] & toSummarize

  try:
    let summary = await agent.provider.generate(summaryContext)
    agent.totalUsage += summary.usage
    var newMessages: seq[Message] = @[]
    newMessages.add(Message(role: Role.System, content: "[SUMMARY] " & summary.content))
    newMessages &= agent.memory.messages[^actualKeepCount .. ^1]
    agent.memory.messages = newMessages
    agentTraceAction(agent, "Compaction completed")
  except CatchableError as e:
    agentTraceError(agent, "Compaction failed: " & e.msg)

# ── Validated Single Tool Execution Pipeline ──

proc setToolSecurity*(agent: Agent, toolName: string, level: SecurityLevel) =
  ## Dynamically updates the security level of a tool inside the agent's ToolRegistry.
  if agent.tools != nil:
    agent.tools.setToolSecurity(toolName, level)

proc getToolSecurity*(agent: Agent, toolName: string): SecurityLevel =
  ## Queries the effective security level for `toolName` (respecting `agent.security` and `agent.tools.security`).
  if not agent.security or agent.tools == nil:
    return secNone
  return agent.tools.getToolSecurity(toolName)

proc effectiveSecurityLevel(agent: Agent, toolName: string): SecurityLevel =
  return agent.getToolSecurity(toolName)

proc requiresHumanConfirmation(agent: Agent, effLevel: SecurityLevel, toolName: string, perms: ToolPermissions): bool =
  case effLevel
  of secNone:
    return false
  of secStandard, secCognitif:
    return isDangerousAction(toolName) or requiresConfirmation(perms)
  of secAlways:
    return true

proc executeSingleToolCall(
  agent: Agent,
  tc: ToolCall,
  userPrompt: string
): Future[Message] {.async.} =
  ## Runs JSON parsing, SecurityLevel validation, Cognitive Supervisor (`secCognitif`),
  ## HITL confirmation, `beforeToolCall` hook, JSON Schema validation + tool action,
  ## and `afterToolCall` hook. Always returns a valid `Role.Tool` message so LLM
  ## conversation history never contains orphaned `tool_calls`.
  var argsNode = newJObject()
  if tc.arguments.strip().len > 0:
    try:
      argsNode = parseJson(tc.arguments)
    except CatchableError as e:
      agentTraceError(agent, "Invalid tool JSON from LLM for '" & tc.name & "': " & e.msg)
      return toolMsg("Error: Invalid JSON arguments: " & e.msg, tc.id, tc.name)

  let toolExists = agent.tools != nil and agent.tools.hasTool(tc.name)
  let toolPerms =
    if toolExists: agent.tools.getTool(tc.name).permissions
    else: defaultSafePermissions()

  let effLevel = agent.effectiveSecurityLevel(tc.name)

  # 1. Technical security validation (`secStandard` & `secCognitif`)
  if effLevel in {secStandard, secCognitif}:
    let techRes = agent.validator.validateToolCall(tc.name, toolPerms, argsNode)
    if not techRes.isValid:
      agentTraceError(agent, "Security blocked '" & tc.name & "': " & techRes.reason)
      return toolMsg("[Security blocked] " & techRes.reason, tc.id, tc.name)

  # 2. Cognitive supervisor LLM reflection (`secCognitif`)
  if effLevel == secCognitif:
    let cogRes = await evaluateCognitiveSecurity(agent.provider, userPrompt, tc.name, tc.arguments)
    agent.totalUsage += cogRes.usage
    if not cogRes.isValid:
      agentTraceError(agent, "Cognitive supervisor blocked '" & tc.name & "': " & cogRes.reason)
      return toolMsg("[Cognitive security supervisor blocked] " & cogRes.reason, tc.id, tc.name)

  # 3. Human-in-the-loop confirmation (`secStandard` dangerous, `secCognitif` dangerous, `secAlways` all)
  if agent.requiresHumanConfirmation(effLevel, tc.name, toolPerms):
    if agent.confirmationHandler == nil:
      agentTraceInfo(agent, agent.name, "Tool call blocked (confirmation required, no confirmationHandler set): " & tc.name)
      return toolMsg(
        "[Confirmation required] Tool '" & tc.name & "' requires human approval under " & $effLevel & ".",
        tc.id,
        tc.name
      )
    let reason = "Confirmation required for tool '" & tc.name & "' (" & $effLevel & ")"
    let approved = await agent.confirmationHandler(agent, tc.name, argsNode, reason)
    if not approved:
      agentTraceInfo(agent, agent.name, "Tool call denied by human confirmation: " & tc.name)
      return toolMsg("[Denied by user confirmation] Tool '" & tc.name & "' was not approved.", tc.id, tc.name)

  # 4. Runtime hook: `beforeToolCall`
  if agent.hooks.beforeToolCall != nil:
    let shouldCall = await agent.hooks.beforeToolCall(agent, tc.name, argsNode)
    if not shouldCall:
      agentTraceInfo(agent, agent.name, "Tool call blocked by hook: " & tc.name)
      return toolMsg("[Blocked by beforeToolCall hook] Tool '" & tc.name & "' execution skipped.", tc.id, tc.name)

  # 5. Execute tool via ToolRegistry (which enforces JSON Schema validation)
  agentTraceAction(agent, "Tool call: " & tc.name)
  let resultStr = await agent.tools.callTool(tc.name, tc.arguments)

  # 6. Runtime hook: `afterToolCall`
  if agent.hooks.afterToolCall != nil:
    await agent.hooks.afterToolCall(agent, tc.name, resultStr)

  return toolMsg(resultStr, tc.id, tc.name)

# ── Core ReAct Loop (Shared by `run` & `runStream`) ──

proc runReActLoop(
  agent: Agent,
  prompt: string,
  images: seq[string],
  streaming: bool,
  onChunk: StreamCallback
): Future[string] {.async.} =
  agentTraceInfo(agent, "User", prompt)
  agentTraceStep(agent, "New task", prompt)

  let skillPrompt = if agent.skills != nil: agent.skills.getSkillPrompt() else: ""
  var ragPrompt = ""
  if agent.vectorMemory != nil and agent.vectorMemory.documents.len > 0:
    ragPrompt = await agent.vectorMemory.buildRagContext(
      agent.provider,
      prompt,
      topK = max(1, agent.config.ragTopK)
    )

  agent.memory.addMessage(userMsg(prompt, images))

  var isDone = false
  var steps = 0
  var finalResponse = ""

  while not isDone and (agent.config.maxSteps <= 0 or steps < agent.config.maxSteps):
    steps += 1

    if agent.config.compactEvery > 0 and steps mod agent.config.compactEvery == 0:
      await agent.compactContext()

    let context = agent.memory.buildContext(ragContext = ragPrompt, skillsContext = skillPrompt)
    let toolsSchema =
      if agent.tools != nil and agent.tools.tools.len > 0:
        agent.tools.getToolsSchema()
      else:
        nil

    if agent.hooks.beforeInference != nil:
      let shouldContinue = await agent.hooks.beforeInference(agent, context)
      if not shouldContinue:
        agentTraceInfo(agent, agent.name, "Inference blocked by hook")
        break

    var response: Message
    try:
      if streaming:
        response = await agent.provider.generateStream(
          context,
          onChunk = onChunk,
          toolsSchema = toolsSchema,
          forceJson = agent.forceJson
        )
      else:
        response = await agent.provider.generate(
          context,
          toolsSchema = toolsSchema,
          forceJson = agent.forceJson
        )
      agent.totalUsage += response.usage
    except CatchableError as e:
      agentTraceError(agent, "LLM Error: " & e.msg)
      if agent.hooks.onError != nil:
        await agent.hooks.onError(agent, e)
      return "Error: " & e.msg

    if agent.hooks.afterInference != nil:
      await agent.hooks.afterInference(agent, response)

    var traceContent = response.content
    for tc in response.toolCalls:
      traceContent &= "\n\nTool: " & tc.name & " Args: " & tc.arguments
    agentTraceStep(agent, "LLM Response (step " & $steps & ")", traceContent)

    if response.toolCalls.len > 0:
      agent.memory.addMessage(response)

      if agent.config.parallelToolCalls and response.toolCalls.len > 1:
        var pendingFutures: seq[Future[Message]] = @[]
        for tc in response.toolCalls:
          pendingFutures.add(executeSingleToolCall(agent, tc, prompt))
        for fut in pendingFutures:
          let toolResultMsg = await fut
          agent.memory.addMessage(toolResultMsg)
      else:
        for tc in response.toolCalls:
          let toolResultMsg = await executeSingleToolCall(agent, tc, prompt)
          agent.memory.addMessage(toolResultMsg)
    else:
      agent.memory.addMessage(response)
      finalResponse = response.content
      isDone = true

    if agent.hooks.onCycleEnd != nil:
      await agent.hooks.onCycleEnd(agent, steps, finalResponse)

  if not isDone and agent.config.maxSteps > 0 and steps >= agent.config.maxSteps:
    finalResponse = "[Limit reached after " & $steps & " steps] " & finalResponse

  if agent.config.autoSaveMemory:
    agent.memory.saveToDisk(agent.config.autoSavePath)

  agentTraceInfo(agent, agent.name, finalResponse)
  return finalResponse

# ── Public Execution Entry Points ──

proc run*(agent: Agent, prompt: string, images: seq[string] = @[]): Future[string] {.async.} =
  ## Executes a complete ReAct cycle and returns the final assistant response string.
  return await runReActLoop(agent, prompt, images, streaming = false, onChunk = nil)

proc runStream*(
  agent: Agent,
  prompt: string,
  onChunk: StreamCallback,
  images: seq[string] = @[]
): Future[string] {.async.} =
  ## Executes a complete ReAct cycle while streaming incremental text tokens to `onChunk`.
  return await runReActLoop(agent, prompt, images, streaming = true, onChunk = onChunk)

proc chat*(agent: Agent, prompt: string, images: seq[string] = @[]): Future[string] {.async.} =
  ## Conversational alias for `run`.
  return await agent.run(prompt, images)

proc parseStructuredReply*[T](rawReply: string, targetSchema: JsonNode): T =
  if rawReply.startsWith("Error:"):
    raise newException(ValueError, rawReply)

  let cleaned = stripJsonCodeFence(rawReply)
  let parsed = parseJson(cleaned)
  let schemaErrors = validateNode(parsed, targetSchema)
  if schemaErrors.len > 0:
    raise newException(ValueError, "Structured output failed schema validation: " & schemaErrors.join("; "))

  return parsed.to(T)

proc runStructuredRaw*(
  agent: Agent,
  prompt: string,
  targetSchema: JsonNode,
  images: seq[string] = @[]
): Future[string] {.async.} =
  let prevSchema = agent.provider.options.responseSchema
  let prevForceJson = agent.forceJson

  agent.provider.options.responseSchema = targetSchema
  agent.forceJson = true
  try:
    result = await agent.run(
      prompt & "\n\nRespond strictly with valid JSON matching this schema:\n" & $targetSchema,
      images = images
    )
  finally:
    agent.provider.options.responseSchema = prevSchema
    agent.forceJson = prevForceJson

proc runStructured*[T](
  agent: Agent,
  prompt: string,
  images: seq[string] = @[]
): Future[T] =
  ## Executes the agent with a strict JSON Schema generated at compile time from `T`,
  ## validates the resulting JSON against the schema, and deserializes it into `T`.
  ## Call via `await runStructured[MyType](agent, prompt)` or UFCS `await agent.runStructured(MyType, prompt)`.
  let targetSchema = schemaForType[T]()
  proc stepImpl(): Future[T] {.async.} =
    let rawReply = await runStructuredRaw(agent, prompt, targetSchema, images)
    return parseStructuredReply[T](rawReply, targetSchema)
  return stepImpl()

proc runStructured*[T](
  agent: Agent,
  targetType: typedesc[T],
  prompt: string,
  images: seq[string] = @[]
): Future[T] =
  ## UFCS-friendly overload (`await agent.runStructured(MyType, prompt)`), mirroring `std/json.to(T)`.
  return runStructured[T](agent, prompt, images)

proc defaultCliConfirmation*(
  agent: Agent,
  toolName: string,
  args: JsonNode,
  reason: string
): Future[bool] {.async.} =
  stdout.write("\n[SECURITY] " & reason & "\nTool: " & toolName & " | Args: " & $args & "\nAllow? [y/N]: ")
  stdout.flushFile()
  let answer = stdin.readLine().strip().toLowerAscii()
  return answer in ["y", "yes", "o", "oui"]

proc chatLoop*(agent: Agent) {.async.} =
  ## Starts an interactive CLI loop with default terminal HITL confirmation if none is set.
  if agent.confirmationHandler == nil:
    agent.confirmationHandler = defaultCliConfirmation

  echo "--- " & agent.name & " online. Type 'quit' or 'exit' to disconnect. ---"
  while true:
    stdout.write("\nUser: ")
    stdout.flushFile()
    var userInput = ""
    try:
      userInput = stdin.readLine()
    except EOFError:
      break
    if userInput.strip().toLowerAscii() in ["quit", "exit"]:
      echo "Disconnected."
      break

    let response = await agent.chat(userInput)
    echo "\n" & agent.name & ": ", response
