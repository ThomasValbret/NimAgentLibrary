import std/[unittest, json, options, strutils, os, osproc, times]
import nimagent
import nimagent/delegation

type FixtureProvider = ref object of LLMProvider
  label: string
  tool: string
  toolArgs: string
  delayMs: int
  fail: bool
  truncated: bool
  calls: int
  batchSize: int = 1
  retryBatchSize: int
  captures: seq[string]
  starts: ref seq[string]

method generate(p: FixtureProvider, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  if p.starts != nil: p.starts[].add(p.label)
  requestOptions.sendRegistry.raiseIfNotReservable(newProviderSendId("fixture"))
  var captured = ""
  for message in messages: captured.add(message.content & "\n")
  p.captures.add(captured)
  if p.delayMs > 0: await sleepAsync(p.delayMs)
  if p.fail: raise newException(IOError, "fixture provider failed")
  if p.tool.len > 0 and (p.calls == 1 or (p.calls == 2 and p.retryBatchSize > 0)):
    var calls: seq[ToolCall]
    let count = if p.calls == 1: p.batchSize else: p.retryBatchSize
    for i in 0..<count:
      calls.add(ToolCall(id: p.label & "-read-" & $p.calls & "-" & $i, name: p.tool,
        arguments: (if p.toolArgs.len > 0: p.toolArgs else: "{}")))
    return assistantMsg("", calls, usage = TokenUsage(totalTokens: 3, isReported: true))
  result = assistantMsg(p.label & " verified", usage = TokenUsage(totalTokens: 3, isReported: true))
  if p.truncated: result.finishReason = "length"

proc provider(label: string, tool = "", delayMs = 0, fail = false): FixtureProvider =
  var opts = defaultGenerationOptions()
  opts.maxTokens = some(128)
  FixtureProvider(label: label, tool: tool, delayMs: delayMs, fail: fail, options: opts)

proc readTool(name: string, counter: ref int): Tool =
  Tool(name: name, description: "Read the authorized fixture", schema: %*{"type": "object", "properties": {}},
    securityLevel: secStandard, permissions: {tpSafe, tpReadOnly, tpNoNetwork},
    action: proc(args: JsonNode): Future[string] {.async.} =
      inc counter[]
      return "observed " & name)

proc parent(tools: seq[Tool] = @[], sends = 8, posts = 8, storage: StorageBackend = nil): Agent =
  newAgent(name = "parent", provider = provider("parent"), tools = tools,
    storage = storage, config = AgentConfig(enableTracing: false, maxProviderSends: sends,
      maxProviderPosts: posts, maxContextTokens: 3072))

proc request(label: string): DecisionContextRequest =
  let store = newAutonomousContextStore()
  discard store.putContextSource(label & ".md", "EVIDENCE_" & label & ": 42", scope = label)
  store.contextRequest("EVIDENCE_" & label, 2048, 128, allowedScopes = @[label])

proc spec(id: string, fixture: FixtureProvider, tools: seq[string] = @[],
    inferences = 1, timeoutMs = 1000): DelegationChildSpec =
  DelegationChildSpec(id: id, prompt: "Verify EVIDENCE_" & id,
    context: request(id), provider: fixture, toolNames: tools,
    maxInferences: inferences, maxPosts: inferences,
    maxToolCalls: tools.len, maxSteps: inferences, timeoutMs: timeoutMs)

proc completedChild(dir: string) =
  let backend = newFileStorageBackend(dir, "completed-parent")
  let p = parent(storage = backend)
  let d = newDelegator(p, 2)
  let h = d.startDelegation("done", [spec("saved", provider("saved"))])
  let result = waitFor h.awaitStopped()
  doAssert result.status == rsCompleted
  backend.close()

proc receivedChild(dir: string) =
  let backend = newFileStorageBackend(dir, "received-parent")
  let p = parent(storage = backend)
  let d = newDelegator(p, 2)
  p.journal.addListener(proc(ev: JournalEvent) =
    if ev.attributes{"event"}.getStr() == "bounded_delegation_v1":
      let state = ev.attributes["state"]
      if state["children"][0]["outcome"]["status"].getStr() == "rsCompleted" and
          state["children"][0]["control"].getStr() == "dcRunning":
        quit(0)) # response durable, actual runtime Future has not finished yet
  discard waitFor d.startDelegation("received", [spec("received", provider("received"))]).awaitStopped()
  quit(9)

proc interruptedChild(dir: string) =
  let store = newFileStorageBackend(dir, "durable-parent")
  var count: ref int
  new(count)
  var tool = readTool("readAndInterrupt", count)
  tool.action = proc(args: JsonNode): Future[string] {.async.} =
    writeFile(dir / "observed.txt", "effect confirmed once\n")
    quit(0) # Actual process interruption, after ToolStarted, before its result.
    return "unreachable"
  let p = parent(@[tool], storage = store)
  let d = newDelegator(p, 3)
  let child = spec("crash", provider("crash", "readAndInterrupt"), @["readAndInterrupt"], 2)
  discard waitFor d.startDelegation("restart", [child]).awaitStopped()
  quit(9)

if paramCount() == 2 and paramStr(1) == "--interrupt":
  interruptedChild(paramStr(2))
elif paramCount() == 2 and paramStr(1) == "--complete":
  completedChild(paramStr(2))
elif paramCount() == 2 and paramStr(1) == "--received":
  receivedChild(paramStr(2))
else:
  suite "Bounded optional delegation":
    test "two children progress concurrently with isolated contexts and shared finite ceilings":
      var aCount, bCount: ref int
      new(aCount); new(bCount)
      let p = parent(@[readTool("readA", aCount), readTool("readB", bCount)], sends = 6, posts = 6)
      p.session.setFact("parent-secret", "PARENT_HISTORY_MUST_NOT_LEAK")
      let d = newDelegator(p, 2)
      var starts: ref seq[string]
      new(starts)
      let a = provider("alpha", "readA", 15)
      let b = provider("beta", "readB", 15)
      a.starts = starts; b.starts = starts
      let h = d.startDelegation("parallel", [spec("alpha", a, @["readA"], 2), spec("beta", b, @["readB"], 2)])
      check starts[].len == 2 # Both entered generate before either delay completed.
      check p.session.providerSends.reservedCount == 4
      check p.session.providerPosts.reservedCount == 4
      check p.toolCallBudget.reservedCount == 2
      let result = waitFor h.awaitStopped()
      check result.status == rsCompleted
      check aCount[] == 1 and bCount[] == 1
      check result.children[0].sessionId != result.children[1].sessionId
      check result.children[0].sessionId != p.session.sessionId
      check result.children[0].outcome.text == "alpha verified"
      check result.children[1].outcome.text == "beta verified"
      check "EVIDENCE_alpha: 42" in a.captures[0]
      check "EVIDENCE_beta: 42" notin a.captures[0]
      check "EVIDENCE_beta: 42" in b.captures[0]
      check "EVIDENCE_alpha: 42" notin b.captures[0]
      check "PARENT_HISTORY_MUST_NOT_LEAK" notin a.captures[0]
      check result.children[0].context.get().includedFragments.len == 1
      check result.children[1].context.get().includedFragments.len == 1
      check result.children[0].context.get().sessionId == result.children[0].sessionId
      check result.children[1].context.get().sessionId == result.children[1].sessionId
      check result.children[0].control == dcStoppedConfirmed
      # Child reservations also close the parent's ordinary tool path.
      p.provider = provider("parent", "readA")
      let remaining = p.runSync("Read A")
      check remaining.status == rsSuspended
      check aCount[] == 1
      check p.toolCallBudget.reservedCount == 2
      check p.session.providerSends.reservedCount <= 6
      check p.session.providerPosts.reservedCount <= 6

    test "guided subagent preserves a stopped evidence report without overspending":
      for batchSize in [1, 2]:
        var effects: ref int
        new(effects)
        let p = parent(@[readTool("read", effects)], sends = 4, posts = 4)
        let fixture = provider("guided", "read")
        fixture.batchSize = batchSize
        var policy = spec("consult", fixture, @["read"], 2)
        policy.effortComponents = {ecBudgetHints, ecReserveReport}
        let worker = newDelegator(p, 2).newSubagent(policy)
        let reply = waitFor worker.ask("one", "Inspect the authorized fixture")
        check fixture.calls == 2
        check effects[] == (if batchSize == 1: 1 else: 0)
        check reply.status == rsSuspended
        check reply.control == dcStoppedConfirmed
        check reply.budgetReport and reply.text == "guided verified"
        check "At most 1 shared tool calls remain" in fixture.captures[0]
        check p.session.providerSends.reservedCount == 2
        check p.toolCallBudget.reservedCount == 1
        check worker.resume("one").snapshot().children[0].outcome.budgetReport

    test "guided subagent may resize one refused batch and retain its answer slot":
      for retrySize in [1, 3]:
        var effects: ref int
        new(effects)
        let p = parent(@[readTool("read", effects)], sends = 8, posts = 8)
        let fixture = provider("resize", "read")
        fixture.batchSize = 3
        fixture.retryBatchSize = retrySize
        var policy = spec("consult", fixture, @["read"], 4)
        policy.maxToolCalls = 2
        policy.effortComponents = {ecBudgetHints, ecReserveReport}
        let worker = newDelegator(p, 3).newSubagent(policy)
        let reply = waitFor worker.ask("resize", "Inspect the authorized fixture")
        check fixture.calls == 3
        check effects[] == (if retrySize == 1: 1 else: 0)
        check "No calls in the previous batch were executed" in fixture.captures[1]
        check reply.control == dcStoppedConfirmed
        check reply.text == "resize verified"
        if retrySize == 1:
          check reply.status == rsCompleted
          check not reply.budgetReport
        else:
          check reply.status == rsSuspended
          check reply.budgetReport
        check p.session.providerSends.reservedCount == 4
        check p.session.providerPosts.reservedCount == 4
        check p.toolCallBudget.reservedCount == 2

    test "ordinary suspension cannot masquerade as an explicit evidence report":
      var effects: ref int
      new(effects)
      let p = parent(@[readTool("read", effects)], sends = 4, posts = 4)
      let fixture = provider("legacy", "read")
      fixture.batchSize = 2
      let worker = newDelegator(p, 2).newSubagent(spec("consult", fixture, @["read"], 2))
      let reply = waitFor worker.ask("one", "Inspect the authorized fixture")
      check reply.status == rsSuspended
      check not reply.budgetReport
      check reply.text.len == 0
      check effects[] == 1
      check fixture.calls == 1

    test "one failed child stays failed and is correlated with its own parent":
      let p = parent(sends = 2, posts = 2)
      let d = newDelegator(p, 1)
      let h = d.startDelegation("failure", [spec("good", provider("good")), spec("bad", provider("bad", fail = true))])
      let result = waitFor h.awaitStopped()
      check result.status == rsFailed
      check result.children[0].outcome.status == rsCompleted
      check result.children[1].outcome.status == rsFailed
      check result.parentSessionId == p.session.sessionId
      check result.children[1].id == "bad"
      check p.session.providerSends.reservedCount == 2
      expect ValueError: discard newDelegator(parent(), 1).resumeDelegation("failure")
      let partial = provider("partial")
      partial.truncated = true
      let p2 = parent()
      let h2 = newDelegator(p2, 2).startDelegation("partial", [spec("partial", partial)])
      let partialResult = waitFor h2.awaitStopped()
      check partialResult.status == rsPartial
      check partialResult.children[0].outcome.status == rsPartial

    test "write tools, missing tools and a third child cannot widen permission":
      var effects: ref int
      new(effects)
      var write = readTool("write", effects)
      write.permissions = {tpSafe, tpWriteOnly, tpNoNetwork}
      let p = parent(@[write])
      let d = newDelegator(p, 4)
      expect ValueError:
        discard d.startDelegation("write", [spec("x", provider("x"), @["write"], 2)])
      expect ValueError:
        discard d.startDelegation("missing", [spec("x", provider("x"), @["absent"], 2)])
      expect ValueError:
        discard d.startDelegation("three", [spec("a", provider("a")), spec("b", provider("b")), spec("c", provider("c"))])
      let rogue = provider("rogue", "write")
      let h = d.startDelegation("rogue", [spec("rogue", rogue, inferences = 2)])
      discard waitFor h.awaitStopped()
      check effects[] == 0
      check rogue.calls == 2
      check "does not exist" in rogue.captures[1]
      let guarded = parent(@[readTool("readGuarded", effects)])
      guarded.mandateRequired = true
      guarded.mandateCheck = proc(active: Agent, name: string, args: JsonNode): MandateCheckResult =
        denyMandate(msTool, "parent_scope_denied", name, "Parent refused this source scope")
      let guardedProvider = provider("guarded", "readGuarded")
      let guardedHandle = newDelegator(guarded, 2).startDelegation("parent-guard",
        [spec("guarded", guardedProvider, @["readGuarded"], 2)])
      discard waitFor guardedHandle.awaitStopped()
      check effects[] == 0
      check "parent_scope_denied" in guardedProvider.captures[1]
      when NimAgentWithSecurity:
        let technical = parent(@[readTool("readTechnical", effects)])
        technical.validator.forbiddenPaths.add("/delegation-denied")
        let technicalProvider = provider("technical", "readTechnical")
        technicalProvider.toolArgs = "{\"path\":\"/delegation-denied/file\"}"
        let technicalHandle = newDelegator(technical, 2).startDelegation("technical-guard",
          [spec("technical", technicalProvider, @["readTechnical"], 2)])
        discard waitFor technicalHandle.awaitStopped()
        check effects[] == 0
        check "Forbidden system path" in technicalProvider.captures[1]
      var confirmations = 0
      var approval = readTool("readApproval", effects)
      approval.securityLevel = secAlways
      let confirmParent = parent(@[approval])
      confirmParent.confirmationHandler = proc(active: Agent, name: string, args: JsonNode,
          reason: string): Future[bool] {.async.} =
        inc confirmations
        return false
      let confirmProvider = provider("confirmation", "readApproval")
      let confirmHandle = newDelegator(confirmParent, 2).startDelegation("confirmation-guard",
        [spec("confirmation", confirmProvider, @["readApproval"], 2)])
      discard waitFor confirmHandle.awaitStopped()
      check effects[] == 0
      check confirmations == 1
      var cognitive = readTool("readCognitive", effects)
      cognitive.securityLevel = secCognitif
      let cognitiveParent = parent(@[cognitive])
      expect ValueError:
        discard newDelegator(cognitiveParent, 2).startDelegation("cognitive",
          [spec("cognitive", provider("cognitive"), @["readCognitive"], 2)])

    test "deadline requests cancellation before any late tool and confirms only after drain":
      var effects: ref int
      new(effects)
      let p = parent(@[readTool("readLate", effects)])
      let d = newDelegator(p, 2)
      let slow = provider("slow", "readLate", 100)
      let h = d.startDelegation("deadline", [spec("slow", slow, @["readLate"], 2, timeoutMs = 10)])
      let initial = waitFor h.awaitDelegation()
      check initial.status == rsSuspended
      check initial.children[0].control == dcCancellationRequested
      check slow.calls == 1
      check effects[] == 0
      let ended = waitFor h.awaitStopped()
      check ended.children[0].control == dcStoppedConfirmed
      check ended.children[0].outcome.status == rsSuspended
      check effects[] == 0
      check slow.calls == 1
      check p.session.providerSends.reservedCount == 2 # No refund for unused/unknown work.
      var readStarted, readFinished: ref int
      new(readStarted); new(readFinished)
      var activeRead = readTool("inflightRead", readStarted)
      activeRead.action = proc(args: JsonNode): Future[string] {.async.} =
        inc readStarted[]
        await sleepAsync(80)
        inc readFinished[]
        return "read finished"
      let p2 = parent(@[activeRead])
      let h2 = newDelegator(p2, 2).startDelegation("active-read",
        [spec("active", provider("active", "inflightRead"), @["inflightRead"], 2, timeoutMs = 10)])
      let requested = waitFor h2.awaitDelegation()
      check requested.children[0].control == dcCancellationRequested
      check readStarted[] == 1 and readFinished[] == 0
      let confirmed = waitFor h2.awaitStopped()
      check confirmed.children[0].control == dcStoppedConfirmed
      check readFinished[] == 1
      check confirmed.children[0].outcome.status == rsSuspended

    test "concurrent launches cannot spend the same parent reservation":
      let p = parent(sends = 3, posts = 3)
      let d = newDelegator(p, 2)
      let first = provider("first", delayMs = 30)
      let second = provider("second")
      let h = d.startDelegation("one", [spec("first", first, inferences = 2)])
      expect ProviderSendExhaustedError:
        discard d.startDelegation("two", [spec("second", second, inferences = 2)])
      check second.calls == 0
      check p.session.providerSends.reservedCount == 2
      discard waitFor h.awaitStopped()
      check d.resumeDelegation("two").snapshot().children[0].outcome.status == rsBlocked

    test "real interruption and reopen preserves reservations and never reruns the child":
      let directory = getTempDir() / ("bounded-delegation-" & $getCurrentProcessId() & "-" & $epochTime())
      createDir(directory)
      let process = startProcess(getAppFilename(), args = @["--interrupt", directory], options = {poUsePath, poStdErrToStdOut})
      let exitCode = process.waitForExit(10_000)
      process.close()
      check exitCode == 0
      check readFile(directory / "observed.txt") == "effect confirmed once\n"
      let backend = newFileStorageBackend(directory, "durable-parent")
      let p = parent(storage = backend)
      let d = newDelegator(p, 3)
      let before = p.session.providerSends.reservedCount
      let saved = d.resumeDelegation("restart").snapshot()
      check saved.status == rsSuspended
      check saved.children[0].control == dcIndeterminate
      check saved.children[0].outcome.code == "delegation_reconciliation_required"
      expect ValueError:
        discard d.startDelegation("restart", [spec("crash", provider("crash"))])
      check readFile(directory / "observed.txt") == "effect confirmed once\n"
      check p.session.providerSends.reservedCount == before
      check before == 2
      backend.close()
      let completion = startProcess(getAppFilename(), args = @["--complete", directory], options = {poUsePath, poStdErrToStdOut})
      check completion.waitForExit(10_000) == 0
      completion.close()
      let completeBackend = newFileStorageBackend(directory, "completed-parent")
      let completeParent = parent(storage = completeBackend)
      let recovered = newDelegator(completeParent, 2).resumeDelegation("done").snapshot()
      check recovered.status == rsCompleted
      check recovered.children[0].outcome.text == "saved verified"
      check recovered.children[0].outcome.usage.isReported
      check recovered.children[0].context.get().includedFragments[0].sourceUri == "saved.md"
      check recovered.children[0].context.get().sessionId == recovered.children[0].sessionId
      check completeParent.session.providerSends.reservedCount == 1
      let childBackend = newFileStorageBackend(directory, recovered.children[0].sessionId)
      let childReopened = parent(storage = childBackend)
      expect ValueError: discard newDelegator(childReopened, 1)
      childBackend.close()
      completeBackend.close()
      let received = startProcess(getAppFilename(), args = @["--received", directory], options = {poUsePath, poStdErrToStdOut})
      check received.waitForExit(10_000) == 0
      received.close()
      let receivedBackend = newFileStorageBackend(directory, "received-parent")
      let receivedParent = parent(storage = receivedBackend)
      let pendingStop = newDelegator(receivedParent, 2).resumeDelegation("received").snapshot()
      check pendingStop.status == rsSuspended
      check pendingStop.children[0].control == dcIndeterminate
      check pendingStop.children[0].outcome.text == "received verified"
      check pendingStop.children[0].outcome.usage.isReported
      check pendingStop.children[0].context.get().includedFragments[0].sourceUri == "received.md"
      check receivedParent.session.providerSends.reservedCount == 1
      receivedBackend.close()
