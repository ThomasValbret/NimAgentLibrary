## Optional local diagnostics. Values come from the agent's single journal and ledger.
import std/[json, options, strutils]
import ../core/[execution, run_result]
import ./declarations
import ../storage/backend
import ../core/runtime
import ../utils/async_compat
import ../providers/base
import ../messages
import ../runtime/session_history
import ../utils/provider_send_registry
import ../runtime/intent_priority

proc sessionControls*(channels: set[ControlMode]): seq[ControlDeclaration] =
  result.add(declareQuery("session-info", "Session, provider, model and POST reservations", channels, proc(
      a: Agent): string =
    let reg = a.session.providerPosts
    var info = %*{"session": a.session.sessionId, "provider": (if a.provider ==
        nil: "offline" else: a.provider.providerKind()),
      "model": a.config.model, "workspace": a.config.workspaceRoot, "remainingPosts": newJNull()}
    if reg != nil:
      info["reservedPosts"] = %reg.reservedCount()
      if reg.maxPosts > 0: info["remainingPosts"] = %(reg.maxPosts-reg.reservedCount())
    return $info))
  result.add(declareControl[string]("intent-priority",
    "Classify operator intent priority (heritage intent_priority; no model call)",
    channels,
    proc(a: Agent, prompt: string, ch: ControlMode): Future[string] {.async.} =
      discard a
      discard ch
      let priority = classifyIntentPriority(prompt)
      return $(%*{
        "priority": $priority,
        "eagerInterrupt": intentInterruptsEagerly(priority)
      }),
    defaultArgument = ""))
  result.add(declareQuery("context", "Latest decision and measured inference usage", channels, proc(a: Agent): string =
    var info = %*{"limit": a.config.maxContextTokens, "estimatedPromptTokens": newJNull(), "inputTokens": newJNull(),
        "cachedTokens": newJNull()}
    var latest = a.lastContextManifest
    if latest.isNone:
      let records = a.storage.listRecords({srkContextManifest})
      if records.len > 0: latest = some(manifestFromJson(records[^1].payload))
    if latest.isSome:
      let m = latest.get
      info["preparations"] = if m.preparations == nil: newJNull() else: m.preparations
      info["toolSchemaSha256"] = %m.toolSchemaSha256
      info["manifest"] = %m.manifestId
      info["estimatedPromptTokens"] = %m.estimatedPromptTokens
      info["role"] = %m.roleId
      info["roleRevision"] = %m.roleRevision
      info["stablePrefixBytes"] = %m.stablePrefixBytes
      info["stablePrefixSha256"] = %m.stablePrefixSha256
    for i in countdown(a.journal.events.high, 0):
      let e = a.journal.events[i]
      if e.kind == jekInferenceCompleted:
        info["measuredRun"] = %e.runId
        if e.usage.hasCounter(ucInput): info["inputTokens"] = %e.usage.promptTokens
        if e.usage.hasCounter(ucCache): info["cachedTokens"] = %e.usage.cacheTokens
        break
    return $info))
  result.add(declareQuery("session-history", "Inspect the current local journal", channels, proc(a: Agent): string =
    for row in sessionHistory(a.session, a.journal): result.add($row & "\n")))

proc compactControl*(channels: set[ControlMode]): ControlDeclaration =
  declareCommand("compact", "Request context compaction within the agent budget", channels,
    proc(a: Agent, ch: ControlMode): Future[string] {.async.} =
    let start = a.journal.events.len
    await a.compactContext(force = true)
    for i in start..<a.journal.events.len:
      let e = a.journal.events[i]
      if e.kind in {jekCompactionCompleted, jekCompactionFallback}:
        return "Compaction finished: " & $e.kind & " " & e.message
    return "Compaction finished: no new summary")

proc runControls*(channels = operatorChannels): seq[ControlDeclaration] =
  result.add(declareControl[string]("ask", "Answer one question in Direct mode, without dispatching tools", channels,
    proc(a: Agent, question: string, ch: ControlMode): Future[string] {.async.} =
      let answer = await a.executeResult(question, emDirect)
      if answer.status != rsCompleted: raise newException(IOError, $answer.status & " " & answer.code & " " & answer.message)
      return answer.text))
  result.add(declareControl[string]("verbose", "Show inference events, usage and live command output", channels,
    proc(a: Agent, value: string, ch: ControlMode): Future[string] {.async.} =
      a.setLocalPreference("terminal-verbose", value)
      return "Verbose " & value,
    accepts = proc(v: string): bool = v in ["on","off"], defaultArgument = "on", startupSetting = true))
  result[^1].choices = @["on", "off"]
  result.add(declareControl[string]("effort", "Select the provider's reasoning effort for subsequent requests", channels,
    proc(a: Agent, value: string, ch: ControlMode): Future[string] {.async.} =
      let choices = if a.provider == nil: newSeq[string]() else: a.provider.reasoningEfforts()
      if value == "status":
        let current = a.localPreference("reasoning-effort")
        return "Effort " & (if current in choices: current else: "default") & "; choices: " & (@["default"] & choices).join(", ")
      if value != "default" and value notin choices: raise newException(ValueError, "Unsupported provider effort")
      a.setLocalPreference("reasoning-effort", if value == "default": "" else: value)
      return "Effort " & value, defaultArgument = "status", startupSetting = true,
    suggestions = proc(a:Agent):seq[string] =
      result = @["status","default"]
      if a.provider!=nil:
        for effort in a.provider.reasoningEfforts():
          if effort notin result: result.add(effort)))
  result[^1].choices = @["status","default"]
  result.add(declareQuery("actions", "Recent tool calls, newest first; expand an action by ID", channels,
    proc(a: Agent): string =
      var count = 0
      for i in countdown(a.journal.events.high, 0):
        let e = a.journal.events[i]
        if e.kind in {jekToolCompleted,jekToolDenied,jekToolFailed}:
          result.add(e.actionId & " " & e.attributes{"toolName"}.getStr & " " & $e.kind & "\n")
          inc count
          if count == 32: break
      if count == 0: result = "No tool calls"))
  result.add(declareControl[string]("expand", "Inspect the recorded arguments and projected result of one action", channels,
    proc(a: Agent, id: string, ch: ControlMode): Future[string] {.async.} =
      for i in countdown(a.journal.events.high, 0):
        let e = a.journal.events[i]
        if e.actionId != id or e.kind notin {jekToolCompleted,jekToolDenied,jekToolFailed}: continue
        var detail = %*{"action": id, "tool": e.attributes{"toolName"}, "status": $e.kind,
          "arguments": e.attributes{"arguments"}.getStr.substr(0,4095), "message": e.message.substr(0,4095)}
        for j in countdown(a.session.entries.high, 0):
          let entry = a.session.entries[j]
          if entry.actionId == id and entry.runId == e.runId and entry.message.role == Role.Tool:
            detail["result"] = %entry.message.content.substr(0,4095)
            detail["truncated"] = %(entry.message.content.len > 4096)
            detail["artifactId"] = %entry.artifactId
            break
        return $detail
      raise newException(ValueError,"Unknown tool action: " & id)))

proc sessionModule*(channels = operatorChannels, durable = false): ControlModule =
  operatorModule(cmkSession, proc(): ModuleInstance =
    result.commands = sessionControls(channels) & runControls(channels) & @[compactControl(channels)]
    if durable:
      result.commands.add(declareCommand("save", "Record a durable session bookmark and show its ID", channels,
        proc(a: Agent, ch: ControlMode): Future[string] {.async.} =
          if not a.storage.isDurable(): raise newException(ValueError, "Session has no durable store")
          let latest = if a.session.entries.len == 0: "" else: a.session.entries[^1].messageId
          a.session.setFact("_nimagent.session.bookmark", latest)
          return "Saved session " & a.session.sessionId)))
