## Lot 1 Tests: Operational `ExecutionJournal`, Indeterminate Action Recovery & OpenTelemetry Diagnostics

import std/[unittest, asyncdispatch, json, os, strutils]
import ../src/nimagent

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
