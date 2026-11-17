import std/[unittest, json, options, strutils, os, osproc, times]
import nimagent
import nimagent/delegation

type FixtureProvider = ref object of LLMProvider
  label: string
  tool: string
  delayMs: int
  fail: bool
  calls: int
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
  if p.tool.len > 0 and p.calls == 1:
    return assistantMsg("", @[ToolCall(id: p.label & "-read", name: p.tool, arguments: "{}")],
      usage = TokenUsage(totalTokens: 3, isReported: true))
  return assistantMsg(p.label & " verified", usage = TokenUsage(totalTokens: 3, isReported: true))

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
      check result.children[0].control == dcStoppedConfirmed
      # Child reservations also close the parent's ordinary tool path.
      p.provider = provider("parent", "readA")
      let remaining = p.runSync("Read A")
      check remaining.status == rsSuspended
      check aCount[] == 1
      check p.toolCallBudget.reservedCount == 2
      check p.session.providerSends.reservedCount <= 6
      check p.session.providerPosts.reservedCount <= 6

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
