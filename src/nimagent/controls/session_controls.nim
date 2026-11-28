## Optional local diagnostics. Values come from the agent's single journal and ledger.
import std/[json, options]
import ./declarations
import ../storage/backend
import ../core/runtime
import ../utils/async_compat
import ../providers/base
import ../messages
import ../runtime/session_history
import ../utils/provider_send_registry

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
    let owner = a.journal.newRunId()
    if not a.session.tryAcquireSessionRun(owner): raise newException(ValueError, "Session is busy")
    defer: a.session.releaseSessionRun(owner)
    await a.compactContext(force = true)
    return "Compaction finished")
