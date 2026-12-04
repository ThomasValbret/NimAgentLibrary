## Lot 1 Tests: Operational `ExecutionJournal`, Indeterminate Action Recovery & OpenTelemetry Diagnostics

import std/[unittest, asyncdispatch, json, os, strutils, osproc, tempfiles]
import ../src/nimagent
import ../src/nimagent/runtime/errors
import ../src/nimagent/utils/platform
import ../src/nimagent/tools/builtin/workspace_tools

type
  JournalMockProvider = ref object of LLMProvider
    replies*: seq[Message]
    idx*: int

method generate*(
  p: JournalMockProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  if p.idx < p.replies.len:
    result = p.replies[p.idx]
    inc p.idx
  else:
    result = Message(
      role: Role.Assistant,
      content: "Operational run complete.",
      usage: TokenUsage(promptTokens: 25, completionTokens: 10, totalTokens: 35)
    )


when NimAgentPlatformPosix:
  proc crashEffectFixture(root, phase: string) =
    proc cExit(code: cint) {.importc: "_exit", header: "<unistd.h>", noreturn.}
    let store = newFileStorageBackend(root / "store", "crash-effects")
    let tool = Tool(name: "commitEffect", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone,
      schema: %*{"type":"object","properties":{}},
      effectContractId: "crash-destination-v1",
      contextualAction: proc(args: JsonNode, ctx: ToolInvocationContext): Future[string] {.async.} =
        let count = if fileExists(root / "count"): parseInt(readFile(root / "count")) else: 0
        writeFile(root / "count", $(count + 1))
        writeFile(root / "destination", ctx.idempotencyKey)
        if phase == "native": cExit(41)
        return "returned",
      effectProbe: proc(ctx: ToolInvocationContext, args: JsonNode): EffectProbeResult =
        if fileExists(root / "destination") and readFile(root / "destination") == ctx.idempotencyKey:
          EffectProbeResult(state: epsPresent, evidence: "destination contains original key")
        elif not fileExists(root / "destination"):
          EffectProbeResult(state: epsAbsent, evidence: "destination absent")
        else: EffectProbeResult(state: epsUnknown))
    let a = newAgent(offline = true, storage = store, tools = [tool])
    a.journal.addListener(proc(ev: JournalEvent) =
      if (phase == "intent" and ev.kind == jekToolStarted) or
         (phase == "receipt" and ev.kind == jekToolEffectRecorded) or
         (phase == "confirm" and ev.kind == jekToolEffectConfirmed) or
         (phase == "complete" and ev.kind == jekToolCompleted):
        cExit(41))
    discard waitFor a.dispatchToolCall(ToolCall(id: "original", name: tool.name,
      arguments: "{}"), "", a.journal.newRunId())
    store.close()
    quit(42)

  if paramCount() == 3 and paramStr(1) == "--effect-crash":
    crashEffectFixture(paramStr(2), paramStr(3))
    quit(42)

suite "ExecutionJournal, Indeterminate External-Action Recovery & Diagnostic Export":

  test "enableTracing=false silences console output while ExecutionJournal records correlated events, parentActionId, and checkpoints":
    let reg = newToolRegistry()
    reg.register(Tool(
      name: "safePing",
      description: "Safe tool",
      schema: %*{"type": "object", "properties": {}, "required": []},
      securityLevel: secNone,
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        return "pong_ok"
    ))
    reg.register(Tool(
      name: "deleteCluster",
      description: "Dangerous tool requiring confirmation",
      schema: %*{"type": "object", "properties": {}, "required": []},
      securityLevel: secAlways,
      permissions: defaultSafePermissions(),
      action: proc(args: JsonNode): Future[string] {.async.} =
        return "deleted"
    ))

    let prov = JournalMockProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "",
        toolCalls: @[
          ToolCall(id: "tc_ok", name: "safePing", arguments: "{}"),
          ToolCall(id: "tc_deny", name: "deleteCluster", arguments: "{}")
        ],
        usage: TokenUsage(promptTokens: 30, completionTokens: 12, totalTokens: 42)
      ),
      Message(
        role: Role.Assistant,
        content: "Handled ping and respected denial.",
        usage: TokenUsage(promptTokens: 40, completionTokens: 8, totalTokens: 48)
      )
    ])

    let tmpJsonl = getTempDir() / ("nimagent_diag_" & $getCurrentProcessId() & ".jsonl")
    if fileExists(tmpJsonl): removeFile(tmpJsonl)
    defer:
      if fileExists(tmpJsonl): removeFile(tmpJsonl)

    var cfg = defaultConfig()
    cfg.enableTracing = false # Console disabled!
    cfg.diagnosticJsonlPath = tmpJsonl

    # No confirmationHandler provided -> `secAlways` tool `deleteCluster` will be explicitly denied!
    let ag = newAgent("SilentTracedAgent", prov, tools = reg, config = cfg, security = true)
    let reply = waitFor ag.run("Ping and try cluster delete")
    check reply == "Handled ping and respected denial."

    # 1. Operational journal recorded full lifecycle despite `enableTracing = false`
    check ag.journal.events.len >= 8
    check ag.journal.checkpoints.len == 2

    var sawParentLink = false
    for _, act in ag.journal.actions.pairs:
      if act.toolName == "safePing":
        check act.state == asCompleted
        check act.parentActionId.startsWith("inf_")
        sawParentLink = true
      elif act.toolName == "deleteCluster":
        check act.state == asDenied
    check sawParentLink == true

    # 2. Aggregated diagnostics (`computeDiagnostics`)
    let diag = ag.journal.computeDiagnostics()
    check diag.totalRuns == 1
    check diag.completedRuns == 1
    check diag.inferenceCount == 2
    check diag.toolCallCount == 1
    check diag.deniedToolCount == 1
    check diag.totalUsage.totalTokens == 90

    # 3. OpenTelemetry-aligned JSONL exported cleanly
    check fileExists(tmpJsonl)
    let lines = readFile(tmpJsonl).strip().splitLines()
    check lines.len == ag.journal.events.len
    let firstSpan = parseJson(lines[0])
    check firstSpan.hasKey("traceId")
    check firstSpan.hasKey("spanId")
    check firstSpan.hasKey("parentSpanId")
    check firstSpan["sessionId"].getStr() == ag.session.sessionId

  test "Crash during external tool execution recovers as asStartedIndeterminate (never assumed unexecuted!)":
    let tmpBase = getTempDir() / ("nimagent_indet_" & $getCurrentProcessId())
    if dirExists(tmpBase): removeDir(tmpBase)
    defer:
      if dirExists(tmpBase): removeDir(tmpBase)

    # Simulate an execution interrupted right after `jekToolStarted` on an external payment API
    block:
      let store = newFileStorageBackend(tmpBase, "sess_payment_crash", syncPolicy = sspFsync)
      let j = newExecutionJournal("sess_payment_crash", store)
      let runId = j.newRunId()

      j.emitEvent(jekRunStarted, runId = runId, message = "Process invoice #881")

      # Action 1: denied before starting -> guaranteed NOT executed
      j.emitEvent(
        jekToolRequested,
        runId = runId,
        actionId = "act_denied",
        attributes = %*{"toolCallId": "tc_0", "toolName": "dropLedger", "arguments": "{}"}
      )
      j.emitEvent(
        jekToolDenied,
        runId = runId,
        actionId = "act_denied",
        message = "Denied by policy",
        attributes = %*{"toolCallId": "tc_0", "toolName": "dropLedger", "arguments": "{}"}
      )

      # Action 2: started external side-effect (`chargeCard`), then process crashed before completion!
      j.emitEvent(
        jekToolRequested,
        runId = runId,
        actionId = "act_charge",
        attributes = %*{"toolCallId": "tc_1", "toolName": "chargeCard", "arguments": """{"amount":4900}"""}
      )
      j.emitEvent(
        jekToolStarted,
        runId = runId,
        actionId = "act_charge",
        message = "Executing tool: chargeCard",
        attributes = %*{"toolCallId": "tc_1", "toolName": "chargeCard", "arguments": """{"amount":4900}"""}
      )
      store.close()

    # Recover session + journal on restart
    block:
      let reopened = newFileStorageBackend(tmpBase, "sess_payment_crash", syncPolicy = sspFsync)
      defer: reopened.close()

      var cfg = defaultConfig()
      cfg.enableTracing = false
      let recoveredAgent = newAgent(
        "RecoveredPaymentAgent",
        JournalMockProvider(),
        config = cfg,
        storage = reopened
      )

      let indet = recoveredAgent.journal.indeterminateActions()
      check indet.len == 1
      check indet[0].actionId == "act_charge"
      check indet[0].toolName == "chargeCard"
      check indet[0].state == asStartedIndeterminate

      # Denied action is terminal (`asDenied`), NOT indeterminate
      check recoveredAgent.journal.actions["act_denied"].state == asDenied

      let diag = recoveredAgent.journal.computeDiagnostics()
      check diag.indeterminateActionCount == 1

suite "Transactional effect contract":
  test "durable intent identity survives ambiguous exception and probe never replays":
    let dir = getTempDir() / ("nimagent_effect_" & $getCurrentProcessId())
    if dirExists(dir): removeDir(dir)
    defer: removeDir(dir)
    var observedKey = ""
    var calls = 0
    var prove = false
    let tool = Tool(name: "commitEffect", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone,
      schema: %*{"type":"object","properties":{}},
      effectContractId: "test-destination-v1",
      contextualAction: proc(args: JsonNode, ctx: ToolInvocationContext): Future[string] {.async.} =
        inc calls
        observedKey = ctx.idempotencyKey
        writeFile(dir / "destination", ctx.idempotencyKey)
        raise newException(IOError, "simulated lost response"),
      effectProbe: proc(ctx: ToolInvocationContext, args: JsonNode): EffectProbeResult =
        if prove and fileExists(dir / "destination") and readFile(dir / "destination") == ctx.idempotencyKey:
          EffectProbeResult(state: epsPresent, evidence: "destination contains original key")
        else: EffectProbeResult(state: epsUnknown))
    let store = newFileStorageBackend(dir, "effects")
    let a = newAgent(offline = true, storage = store, tools = [tool])
    let call = ToolCall(id: "one", name: tool.name, arguments: "{}")
    expect ToolOutcomeUnknownError:
      discard waitFor a.dispatchToolCall(call, "", a.journal.newRunId())
    let pending = a.journal.indeterminateActions()
    check pending.len == 1
    let id = pending[0].actionId
    check pending[0].idempotencyKey == observedKey
    check observedKey.len == 64
    check not pending[0].effectRecorded
    store.close()
    let reopened = newFileStorageBackend(dir, "effects")
    defer: reopened.close()
    let b = newAgent(offline = true, storage = reopened, tools = [tool])
    check b.journal.actions[id].idempotencyKey == observedKey
    check b.probePendingEffect(id).state == epsUnknown
    check b.journal.indeterminateActions.len == 1
    expect ValueError: b.journal.markActionReconciled(id, "unsupported")
    let blocked = waitFor b.dispatchToolCall(call, "", b.journal.newRunId())
    check blocked.state == asDenied
    check calls == 1
    prove = true
    check b.probePendingEffect(id).state == epsPresent
    check b.journal.actions[id].effectRecorded and b.journal.actions[id].effectConfirmed
    check b.journal.indeterminateActions.len == 1
    b.journal.markActionReconciled(id, "host correlated verified progress")
    check b.journal.indeterminateActions.len == 0
    check calls == 1

  test "effect receipt precedes confirmation and normal completion":
    let dir = getTempDir() / ("nimagent_effect_ok_" & $getCurrentProcessId())
    if dirExists(dir): removeDir(dir)
    defer: removeDir(dir)
    let store = newFileStorageBackend(dir, "effects-ok")
    defer: store.close()
    var effectCalls = 0
    var probeCalls = 0
    let tool = Tool(name: "writeOnce", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone,
      schema: %*{"type":"object","properties":{}},
      effectContractId: "test-write-v1",
      contextualAction: proc(args: JsonNode, ctx: ToolInvocationContext): Future[string] {.async.} =
        inc effectCalls
        writeFile(dir / "destination", ctx.idempotencyKey)
        return "returned",
      effectProbe: proc(ctx: ToolInvocationContext, args: JsonNode): EffectProbeResult =
        inc probeCalls
        if readFile(dir / "destination") == ctx.idempotencyKey:
          EffectProbeResult(state: epsPresent, evidence: "matched destination")
        else: EffectProbeResult(state: epsUnknown))
    let a = newAgent(offline = true, storage = store, tools = [tool])
    let reply = waitFor a.dispatchToolCall(ToolCall(id: "one", name: tool.name,
      arguments: "{}"), "", a.journal.newRunId())
    check reply.state == asCompleted
    let rec = a.journal.actions[reply.actionId]
    check rec.intentSeq > 0 and rec.effectRecorded and rec.effectConfirmed
    check store.getArtifactRaw(rec.effectReceiptId) == "returned"
    var phases: seq[JournalEventKind]
    for ev in a.journal.events:
      if ev.actionId == rec.actionId and ev.kind in
          {jekToolStarted, jekToolEffectRecorded, jekToolEffectConfirmed, jekToolCompleted}:
        phases.add(ev.kind)
    check phases == @[jekToolStarted, jekToolEffectRecorded, jekToolEffectConfirmed, jekToolCompleted]
    check effectCalls == 1 and probeCalls == 1

  test "verified-effects policy refuses opaque effects before invocation":
    var calls = 0
    let tool = Tool(name: "legacyWrite", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone, action: proc(args: JsonNode): Future[string] {.async.} =
        inc calls
        return "unexpected")
    var cfg = defaultConfig()
    cfg.requireVerifiedEffects = true
    let a = newAgent(offline = true, tools = [tool], config = cfg)
    let reply = waitFor a.dispatchToolCall(ToolCall(id: "one", name: tool.name,
      arguments: "{}"), "", a.journal.newRunId())
    check reply.state == asDenied and calls == 0


suite "Effect coverage":
  test "classification is conservative":
    check Tool(permissions: {tpReadOnly, tpNoNetwork}).effectClass == teReadOnly
    check Tool(permissions: {tpReadOnly}, permissionsInferred: true).effectClass == teOpaque
    check Tool(permissions: {tpReadOnly, tpShell}).effectClass == teOpaque
    check Tool(permissions: {tpWriteOnly}).effectClass == teOpaque

  test "opaque durable exception stays pending and cannot replay":
    let dir = createTempDir("nimagent-opaque-", "")
    defer: removeDir(dir)
    var calls = 0
    let tool = Tool(name: "opaque", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone,
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc calls
        raise newException(IOError, "lost acknowledgement"))
    let store = newFileStorageBackend(dir, "opaque")
    let a = newAgent(offline = true, storage = store, tools = [tool])
    let call = ToolCall(id: "one", name: tool.name, arguments: "{}")
    expect ToolOutcomeUnknownError:
      discard waitFor a.dispatchToolCall(call, "", a.journal.newRunId())
    let pending = a.journal.indeterminateActions()
    require pending.len == 1
    let id = pending[0].actionId
    check pending[0].effectClass == "teOpaque"
    store.close()
    let reopened = newFileStorageBackend(dir, "opaque")
    defer: reopened.close()
    let b = newAgent(offline = true, storage = reopened, tools = [tool])
    check b.probePendingEffect(id).state == epsUnknown
    check (waitFor b.dispatchToolCall(call, "", b.journal.newRunId())).state == asDenied
    check calls == 1

  test "opaque normal receipt is not independent confirmation":
    let dir = createTempDir("nimagent-receipt-", "")
    defer: removeDir(dir)
    let store = newFileStorageBackend(dir, "opaque-receipt")
    defer: store.close()
    let tool = Tool(name: "opaque", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone,
      action: proc(args: JsonNode): Future[string] {.async.} = return "returned")
    let a = newAgent(offline = true, storage = store, tools = [tool])
    let reply = waitFor a.dispatchToolCall(ToolCall(id: "one", name: tool.name,
      arguments: "{}"), "", a.journal.newRunId())
    check reply.state == asCompleted
    let rec = a.journal.actions[reply.actionId]
    check rec.effectClass == "teOpaque"
    check rec.effectRecorded and not rec.effectConfirmed
    check store.getArtifactRaw(rec.effectReceiptId) == "returned"

  test "volatile opaque return has a receipt without confirmation":
    let tool = Tool(name: "opaque", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone,
      action: proc(args: JsonNode): Future[string] {.async.} = return "returned")
    let store = newMemoryStorageBackend()
    let a = newAgent(offline = true, storage = store, tools = [tool])
    let reply = waitFor a.dispatchToolCall(ToolCall(id: "one", name: tool.name,
      arguments: "{}"), "", a.journal.newRunId())
    require reply.state == asCompleted
    let rec = a.journal.actions[reply.actionId]
    check rec.effectClass == "teOpaque"
    check rec.effectRecorded and not rec.effectConfirmed
    check store.getArtifactRaw(rec.effectReceiptId) == "returned"
    check a.journal.indeterminateActions.len == 0

  test "volatile opaque exception remains indeterminate and blocks replay":
    var calls = 0
    let tool = Tool(name: "opaque", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone,
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc calls
        raise newException(IOError, "lost acknowledgement"))
    let a = newAgent(offline = true, tools = [tool])
    let call = ToolCall(id: "one", name: tool.name, arguments: "{}")
    expect ToolOutcomeUnknownError:
      discard waitFor a.dispatchToolCall(call, "", a.journal.newRunId())
    let pending = a.journal.indeterminateActions()
    require pending.len == 1
    check pending[0].effectClass == "teOpaque"
    check not pending[0].effectRecorded and not pending[0].effectConfirmed
    check (waitFor a.dispatchToolCall(call, "", a.journal.newRunId())).state == asDenied
    check calls == 1

  test "verification and durability policies are independent":
    var calls = 0
    var probes = 0
    var observedKey = ""
    let verified = Tool(name: "verified", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone, effectContractId: "volatile-proof-v1",
      contextualAction: proc(args: JsonNode, ctx: ToolInvocationContext): Future[string] {.async.} =
        inc calls
        observedKey = ctx.idempotencyKey
        return "returned",
      effectProbe: proc(ctx: ToolInvocationContext, args: JsonNode): EffectProbeResult =
        inc probes
        if observedKey.len > 0 and observedKey == ctx.idempotencyKey:
          EffectProbeResult(state: epsPresent, evidence: "fixture destination key")
        else: EffectProbeResult(state: epsUnknown))
    let opaque = Tool(name: "opaque", permissions: {tpWriteOnly, tpNoNetwork},
      securityLevel: secNone,
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc calls
        return "opaque returned")
    let reader = Tool(name: "reader", permissions: {tpReadOnly, tpNoNetwork},
      securityLevel: secNone,
      action: proc(args: JsonNode): Future[string] {.async.} = return "read")
    var cfg = defaultConfig()
    cfg.requireVerifiedEffects = true
    let a = newAgent(offline = true, tools = [verified, opaque, reader], config = cfg)
    template invoke(toolName: string): untyped =
      waitFor a.dispatchToolCall(ToolCall(id: toolName, name: toolName, arguments: "{}"),
        "", a.journal.newRunId())
    check invoke("opaque").state == asDenied
    let v = invoke("verified")
    require v.state == asCompleted
    check a.journal.actions[v.actionId].effectConfirmed
    check calls == 1 and probes == 1
    a.config.requireVerifiedEffects = false
    a.config.requireDurableEffects = true
    check invoke("verified").state == asDenied
    check invoke("opaque").state == asDenied
    check invoke("reader").state == asCompleted
    check calls == 1 and probes == 1
    let dir = createTempDir("nimagent-policy-", "")
    defer: removeDir(dir)
    let store = newFileStorageBackend(dir, "policy")
    defer: store.close()
    let b = newAgent(offline = true, storage = store, tools = [opaque], config = a.config)
    let d = waitFor b.dispatchToolCall(ToolCall(id: "opaque", name: "opaque", arguments: "{}"),
      "", b.journal.newRunId())
    require d.state == asCompleted
    check b.journal.actions[d.actionId].effectRecorded
    check not b.journal.actions[d.actionId].effectConfirmed
    check calls == 2

when NimAgentPlatformPosix:
  suite "Real process crash recovery":
    test "five persisted boundaries never replay":
      for phase in ["intent", "native", "receipt", "confirm", "complete"]:
        let root = createTempDir("nimagent-crash-" & phase & "-", "")
        let child = execCmdEx(quoteShell(getAppFilename()) & " --effect-crash " &
          quoteShell(root) & " " & quoteShell(phase))
        checkpoint(child.output)
        require child.exitCode == 41
        let store = newFileStorageBackend(root / "store", "crash-effects")
        var replayed = 0
        let tool = Tool(name: "commitEffect", permissions: {tpWriteOnly, tpNoNetwork},
          securityLevel: secNone, schema: %*{"type":"object","properties":{}},
          effectContractId: "crash-destination-v1",
          contextualAction: proc(args: JsonNode, ctx: ToolInvocationContext): Future[string] {.async.} =
            inc replayed
            return "unexpected",
          effectProbe: proc(ctx: ToolInvocationContext, args: JsonNode): EffectProbeResult =
            if fileExists(root / "destination") and readFile(root / "destination") == ctx.idempotencyKey:
              EffectProbeResult(state: epsPresent, evidence: "destination contains original key")
            elif not fileExists(root / "destination"):
              EffectProbeResult(state: epsAbsent, evidence: "destination absent")
            else: EffectProbeResult(state: epsUnknown))
        let a = newAgent(offline = true, storage = store, tools = [tool])
        let pending = a.journal.indeterminateActions()
        if phase == "complete":
          check pending.len == 0
        else:
          require pending.len == 1
          let rec = pending[0]
          check rec.idempotencyKey.len == 64
          check rec.effectRecorded == (phase in ["receipt", "confirm"])
          check rec.effectConfirmed == (phase == "confirm")
          let observed = a.probePendingEffect(rec.actionId)
          if phase == "intent":
            check observed.state == epsAbsent
            check not a.journal.actions[rec.actionId].effectConfirmed
          else:
            check observed.state == epsPresent
            check a.journal.actions[rec.actionId].effectConfirmed
            check readFile(root / "destination") == rec.idempotencyKey
          let retry = waitFor a.dispatchToolCall(ToolCall(id: "retry", name: tool.name,
            arguments: "{}"), "", a.journal.newRunId())
          check retry.state == asDenied
        check replayed == 0
        check (if fileExists(root / "count"): readFile(root / "count") else: "0") ==
          (if phase == "intent": "0" else: "1")
        echo "crash-boundary: ", phase, " exit=", child.exitCode, " replay=", replayed
        store.close()
        removeDir(root)


when NimAgentPlatformLinux:
  suite "Governed workspace writes":
    test "strict durable workspace writes bind the preflight and prove the actual file":
      let root = createTempDir("nimagent-workspace-effect-", "")
      defer: removeDir(root)
      createDir(root / "files")
      let store = newFileStorageBackend(root / "storage", "builtin-write")
      defer: store.close()
      let tool = workspaceWriteTool(defaultWorkspaceConfig(root / "files"))
      var cfg = defaultConfig()
      cfg.requireVerifiedEffects = true
      cfg.requireDurableEffects = true
      let a = newAgent(offline=true, storage=store, config=cfg, tools=[tool])
      a.approvalHandler = proc(req: ApprovalRequest): Future[ApprovalDecision] {.async.} =
        return ApprovalDecision(sessionId:req.sessionId, runId:req.runId,
          actionId:req.actionId, approved:true, decisionId:"host-" & req.actionId)
      proc invoke(args: JsonNode): ActionRecord =
        let reply = waitFor a.dispatchToolCall(ToolCall(id:"workspace", name:tool.name, arguments: $args), "", a.journal.newRunId())
        check reply.state == asCompleted
        a.journal.actions[reply.actionId]
      let one = invoke(%*{"path":"nested/a.txt","content":"first"})
      check one.effectConfirmed and one.effectOutcome == "epsPresent"
      check readFile(root / "files/nested/a.txt") == "first"
      let denied = invoke(%*{"path":"nested/a.txt","content":"other"})
      check denied.effectSkipped and denied.effectOutcome == "epsAbsent"
      check readFile(root / "files/nested/a.txt") == "first"
      let two = invoke(%*{"path":"nested/a.txt","content":"second","allowOverwrite":true})
      check two.effectConfirmed and two.effectOutcome == "epsPresent"
      check readFile(root / "files/nested/a.txt") == "second"
      check a.journal.indeterminateActions.len == 0
