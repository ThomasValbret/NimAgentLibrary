import std/[unittest, json, options]
import nimagent
import nimagent/runtime/errors

type UsageBeforeUnknownProvider = ref object of LLMProvider
method generate(p: UsageBeforeUnknownProvider, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  return assistantMsg("", @[ToolCall(id: "known-usage", name: "remote", arguments: "{}")],
    TokenUsage(promptTokens: 6, completionTokens: 2, totalTokens: 8, isReported: true))

type ZeroAfterCompletedProvider = ref object of LLMProvider
  calls: int
method generate(p: ZeroAfterCompletedProvider, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  inc p.calls
  if p.calls == 1:
    return assistantMsg("baseline", usage = TokenUsage(totalTokens: 8, isReported: true))
  return assistantMsg("", @[ToolCall(id: "zero-usage", name: "remote", arguments: "{}")],
    TokenUsage(isReported: true))

suite "Wave2 shared runtime contracts":
  test "batch reserves once atomically and preserves uncertain persistence":
    let pool = newProviderSendRegistry(3)
    var saved: JsonNode
    pool.persist = proc(snapshot: JsonNode) = saved = snapshot.copy()
    check pool.tryReservePosts(["a", "b"]) == psrReservedNew
    check saved["reservedIds"].len == 2
    check pool.tryReservePosts(["c", "d"]) == psrExhausted
    check pool.reservedCount == 2
    check pool.tryReservePosts(["b", "c"]) == psrAlreadyReserved
    check not pool.hasReservation("c")
    expect ValueError: discard pool.tryReservePosts(["c", "c"])
    let restored = loadProviderSendRegistry(saved)
    check restored.tryReservePosts(["a", "b"]) == psrAlreadyReserved
    pool.persist = proc(snapshot: JsonNode) = raiseStorageError("uncertain durable write")
    expect StorageError: discard pool.tryReservePosts(["c"])
    check pool.hasReservation("c")
    check pool.tryReservePosts(["d"]) == psrExhausted

  test "cancellation during an awaited hook refuses the later tool effect":
    var effects = 0
    let tool = Tool(name: "observe", description: "read fixture", schema: %*{"type": "object"},
      securityLevel: secStandard, permissions: {tpSafe,tpReadOnly,tpNoNetwork},
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc effects
        return "observed")
    let agent = newAgent(offline = true, tools = [tool], config = AgentConfig(enableTracing: false))
    agent.runCancellation = newRunCancellation()
    agent.hooks.beforeToolCall = proc(a: Agent, name: string, args: JsonNode): Future[bool] {.async.} =
      await sleepAsync(1)
      a.runCancellation.requestCancellation()
      return true
    expect RunCancelledError:
      discard waitFor agent.dispatchToolCall(ToolCall(id: "stop",name: "observe",arguments: "{}"),"read","fixture")
    check effects == 0
    check agent.journal.indeterminateActions().len == 0

  test "shared dispatch quota includes reserved child allowances":
    var effects = 0
    let tool = Tool(name: "observe", description: "read fixture", schema: %*{"type": "object"},
      securityLevel: secStandard, permissions: {tpSafe,tpReadOnly,tpNoNetwork},
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc effects
        return "observed")
    let agent = newAgent(offline = true, tools = [tool], config = AgentConfig(enableTracing: false))
    agent.toolCallBudget = newProviderSendRegistry(2)
    agent.ensureProviderSendRegistry()
    check agent.toolCallBudget.tryReservePosts(["child-quota"]) == psrReservedNew
    discard waitFor agent.dispatchToolCall(ToolCall(id: "one",name: "observe",arguments: "{}"),"read","fixture")
    expect ToolCallBudgetExhaustedError:
      discard waitFor agent.dispatchToolCall(ToolCall(id: "two",name: "observe",arguments: "{}"),"read","fixture")
    check effects == 1
    check parseJson(agent.session.getFact("_nimagent.providerBudgets"))["tools"]["reservedIds"].len == 2

  test "unknown tool effect suspends a procedure and ordinary resume never repeats it":
    var attempts = 0
    let unknown = Tool(name: "remote", description: "remote fixture", schema: %*{"type": "object"},
      securityLevel: secStandard, permissions: {tpSafe},
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc attempts
        raise newException(ToolOutcomeUnknownError,"request sent, result unknown"))
    let agent = newAgent(offline=true,tools=[unknown],config=AgentConfig(enableTracing: false))
    let procedure = newProcedure("unknown-effect","retain uncertainty",@[
      newProcedureStep("remote","remote operation",referencedTools = @["remote"],
        isApplicable = proc(v: TaskStateView): bool = true,
        proposeAction = proc(v: TaskStateView): ProposedToolAction =
          ProposedToolAction(toolName: "remote",arguments: %*{}),
        verify = proc(v: TaskStateView,a: Option[StepAttemptRecord]): StepCheckOutcome =
          failCheckOutcome("no receipt"))])
    let first = waitFor agent.runProcedure(procedure)
    check first.status == tosNeedsReconciliation
    check first.pendingReconciliationActions.len == 1
    let resumed = waitFor agent.runTask(procedure,state=first.state)
    check resumed.status == tosNeedsReconciliation
    check attempts == 1
    check agent.journal.indeterminateActions().len == 1

    let generic = newAgent(provider = UsageBeforeUnknownProvider(), tools = [unknown],
      config = AgentConfig(enableTracing: false, maxContextTokens: 2048))
    let stoppedRun = generic.runSync("Use remote")
    check stoppedRun.status == rsSuspended
    check stoppedRun.code == "tool_outcome_unknown"
    check generic.totalUsage.totalTokens == 8
    check stoppedRun.usage.totalTokens == 8
    check stoppedRun.usage.isReported
    check stoppedRun.manifestId == generic.lastContextManifest.get().manifestId

    let zeroAgent = newAgent(provider = ZeroAfterCompletedProvider(), tools = [unknown],
      config = AgentConfig(enableTracing: false, maxContextTokens: 2048))
    check zeroAgent.runSync("No tool needed").status == rsCompleted
    let zeroReceipt = zeroAgent.runSync("Use remote")
    check zeroReceipt.status == rsSuspended
    check zeroReceipt.usage.totalTokens == 0
    check zeroReceipt.usage.isReported # Reported zero, even after earlier usage.
