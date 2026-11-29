## Public consumer. The child is killed after an observable effect inside its closing hook.
import std/[json, options, os, osproc, sequtils, tempfiles]
when defined(posix): from std/posix import SIGKILL
import nimagent
import nimagent/runtime/hooks

proc lifecycleAgent(store: StorageBackend): Agent =
  newAgent(offline = true, storage = store, config = AgentConfig(enableTracing: false))

proc child(dir: string) =
  let store = newFileStorageBackend(dir, "persistent")
  let agent = lifecycleAgent(store)
  proc unfinished(args: JsonNode): Future[string] {.async.} =
    # Hide neither failures nor a duplicated write. Parent kills only after the exact marker.
    let file = open(dir / "effects", fmAppend)
    file.writeLine("effect")
    file.close()
    writeFile(dir / "ready", "effect-visible")
    await sleepAsync(60000)
    return "done"
  agent.tools.register(Tool(name:"journalEffect",permissions:{tpWriteOnly},action:unfinished))
  agent.attachTool(sessionEnd, "journalEffect", newJObject())
  doAssert waitFor agent.beginSession()
  discard waitFor agent.endSession()

proc crashAndReopen() =
  let dir = createTempDir("session-hooks-crash-", "")
  defer: removeDir(dir)
  let writer = startProcess(getAppFilename(), args = ["child", dir], options = {poStdErrToStdOut})
  defer:
    if writer.running:
      writer.kill()
      discard writer.waitForExit(10000)
    writer.close()
  for _ in 0..<1000:
    if fileExists(dir / "ready") or not writer.running: break
    sleep(10)
  doAssert fileExists(dir / "ready"), "Child failed to reach the closing hook"
  writer.kill()
  when defined(posix): doAssert writer.waitForExit(10000) == 128 + int(SIGKILL)
  let store = newFileStorageBackend(dir, "persistent")
  let agent = newAgent(offline = true, session = recoverSession(store), config = AgentConfig(enableTracing: false))
  doAssert store.lastRecovery.recoveredStaleLock
  var observed: seq[HookPhase]
  var previousId: string
  proc record(input: HookInput) =
    observed.add(input.phase)
    if input.phase == sessionRecover:
      doAssert input.indeterminateActions == 1
      previousId = input.previousOpeningId
      doAssert input.sessionId == "persistent" and previousId.len > 0 and input.openingId != previousId
  for phase in SessionPhase.low..SessionPhase.high: agent.attachUtility(phase, record)
  doAssert agent.journal.events.countIt(it.kind == jekSessionClosing) == 1
  doAssert agent.journal.events.countIt(it.kind == jekSessionClosed) == 0
  doAssert waitFor agent.beginSession()
  doAssert not waitFor(agent.beginSession())
  doAssert observed == @[sessionRecover]
  doAssert agent.journal.indeterminateActions.len == 1
  doAssert waitFor agent.endSession()
  doAssert not waitFor(agent.endSession())
  doAssert readFile(dir / "effects") == "effect\n" and observed == @[sessionRecover, sessionEnd]
  store.close()

  let next = newFileStorageBackend(dir, "persistent")
  defer: next.close()
  let resumed = lifecycleAgent(next)
  for phase in SessionPhase.low..SessionPhase.high: resumed.attachUtility(phase, record)
  doAssert waitFor resumed.beginSession()
  doAssert observed[^1] == sessionResume
  doAssert waitFor resumed.endSession()
  doAssert readFile(dir / "effects") == "effect\n"

proc boundaries() =
  let store = newMemoryStorageBackend()
  let a = lifecycleAgent(store)
  doAssert not waitFor(a.beginSession())
  doAssert not waitFor(a.endSession())
  var calls: seq[string]
  proc tool(args: JsonNode): Future[string] {.async.} =
    calls.add(args["label"].getStr)
    return "ok"
  a.tools.register(Tool(name:"mark",permissions:{tpReadOnly},action:tool))
  let p = newProcedure("once","Run one step", @[
    newProcedureStep("step","mark",referencedTools = @["mark"],
      isApplicable=proc(v: TaskStateView): bool = not v.isStepVerified("step"),
      proposeAction=proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName:"mark",arguments: %*{"label":"work"}),
      verify=proc(v: TaskStateView, att: Option[StepAttemptRecord]): StepCheckOutcome =
        if att.isSome and att.get.rawOutput == "ok": passOutcome("ok") else: failCheckOutcome("missing"))])
  a.attachTool(sessionStart,"mark", %*{"label":"start"})
  a.attachUtility(sessionEnd, proc(input: HookInput) = calls.add("end"))
  let first = waitFor a.runTask(p)
  doAssert first.status == tosCompleted and first.state.budget.toolCallsUsed == 2
  let second = waitFor a.runTask(p)
  doAssert second.status == tosCompleted and second.state.budget.toolCallsUsed == 1
  doAssert calls == @["start","work","work"]
  doAssert a.journal.events.anyIt(it.kind == jekToolCompleted and
    it.attributes{"decisionSource"}.getStr == "sessionHook" and it.parentActionId.len > 0)
  let other = lifecycleAgent(store)
  other.attachUtility(sessionRecover,proc(input: HookInput) = calls.add("false recovery"))
  var rejected = false
  try: discard waitFor other.beginSession()
  except ValueError: rejected = true
  doAssert rejected
  let gate = newFuture[void]("finish governed tool")
  proc active(args: JsonNode): Future[string] {.async.} =
    await gate
    return "done"
  a.tools.register(Tool(name:"active",permissions:{tpReadOnly},action:active))
  let inFlight = a.dispatchToolCall(ToolCall(id:"busy",name:"active",arguments:"{}"),"","test")
  try:
    discard waitFor a.endSession()
    doAssert false, "Closing while a governed tool is active must fail"
  except ValueError: discard
  gate.complete()
  doAssert (waitFor inFlight).state == asCompleted
  doAssert waitFor a.endSession()
  doAssert calls == @["start","work","work","end"]

  # A refusal stops the boundary before business work and keeps the failed close observable.
  a.attachTool(sessionEnd, "mark", %*{"label":"refused"})
  a.security = true
  a.mandateCheck = proc(active: Agent, name: string, args: JsonNode): MandateCheckResult =
    denyMandate(msTool,"revoked",name,"Hook tool revoked")
  doAssert waitFor a.beginSession()
  var refused = false
  try: discard waitFor a.endSession()
  except SessionHookError: refused = true
  doAssert refused and "refused" notin calls
  doAssert a.journal.events.countIt(it.kind == jekSessionClosed) == 1
  let blocked = waitFor a.runTask(p)
  doAssert blocked.status == tosSuspended and blocked.state.suspension.get.code == "session_hook_failed"
  a.attachUtility(sessionRecover, proc(input: HookInput) = calls.add("recover"))
  doAssert waitFor a.beginSession()
  doAssert calls[^1] == "recover"

proc legacy() =
  let store = newMemoryStorageBackend()
  let old = newSession(sessionId = "legacy", storage = store)
  discard old.appendMessage(userMsg("old conversation"))
  let a = lifecycleAgent(store)
  var phases: seq[HookPhase]
  for phase in SessionPhase.low..SessionPhase.high:
    a.attachUtility(phase, proc(input: HookInput) = phases.add(input.phase))
  doAssert waitFor a.beginSession()
  doAssert waitFor a.endSession()
  doAssert phases == @[sessionResume, sessionEnd]

when NimAgentWithCli:
  type Echo = ref object of LLMProvider
  method generate(p: Echo, messages: seq[Message], toolsSchema: JsonNode = nil,
                  forceJson: bool = false): Future[Message] {.async.} =
    return assistantMsg("echo reply")
  proc terminal(interactive: bool) =
    let a = newAgent(Echo(options: defaultGenerationOptions()), config = AgentConfig(enableTracing: false))
    var events: seq[HookPhase]
    for phase in SessionPhase.low..SessionPhase.high:
      a.attachUtility(phase, proc(input: HookInput) = events.add(input.phase))
    if interactive:
      doAssert (waitFor a.runCliMain(@["--interactive"])) == 0
    else:
      doAssert (waitFor a.runCliMain(@["--help"])) == 0 and events.len == 0
      doAssert (waitFor a.runCliMain(@["--prompt", "hello"])) == 0
    doAssert events == @[sessionStart, sessionEnd]
    echo "PASS clean terminal session"

if paramCount() > 0 and paramStr(1) == "child":
  child(paramStr(2))
elif paramCount() > 0 and paramStr(1) == "terminal":
  when NimAgentWithCli: terminal(true)
else:
  when NimAgentWithCli: terminal(false)
  boundaries()
  legacy()
  when defined(posix): crashAndReopen()
  echo "PASS session boundaries, durable recovery and unreplayed closing effect"
