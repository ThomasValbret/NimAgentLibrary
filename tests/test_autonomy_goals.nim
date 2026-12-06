## Lot A1: autonomy-by-goals regressions (simulated providers, inert local tools).
## Deterministic fixtures do not demonstrate real LLM quality.
import std/[os, json, options, strutils, unittest, tables, osproc, tempfiles]
import nimagent

llmTool "Adds two integers":
  proc add(a, b: int): int = a + b

type
  ScriptedProvider = ref object of LLMProvider
    calls*: int
    scripts*: seq[Message]
    received*: seq[seq[Message]]

method generate(p: ScriptedProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  p.received.add(messages)
  inc p.calls
  if p.scripts.len == 0:
    return assistantMsg("empty-script")
  let idx = min(p.calls - 1, p.scripts.len - 1)
  return p.scripts[idx]

method generateStream(p: ScriptedProvider, messages: seq[Message],
    onChunk: StreamCallback, toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  let m = await p.generate(messages, toolsSchema, forceJson)
  if onChunk != nil: await onChunk(m.content)
  return m

proc cfg(): AgentConfig =
  result = defaultConfig()
  result.enableTracing = false
  result.maxSteps = 6

proc inertTool(name, output: string, perms: set[ToolPermission] = {tpSafe, tpReadOnly}): Tool =
  Tool(name: name, description: "inert fixture", schema: %*{"type": "object", "properties": {}},
    securityLevel: secStandard, permissions: perms,
    action: proc(args: JsonNode): Future[string] {.async.} = return output)

proc forbiddenTool(name: string, effectPath: string): Tool =
  Tool(name: name, description: "must not execute", schema: %*{"type": "object", "properties": {}},
    securityLevel: secAlways, permissions: {tpWriteOnly, tpDangerous},
    action: proc(args: JsonNode): Future[string] {.async.} =
      writeFile(effectPath, "EFFECT")
      return "written")

proc tempRoot(tag: string): string =
  result = getTempDir() / ("nimagent_a1_" & tag & "_" & $getCurrentProcessId())
  createDir(result)

proc multiStepProcedure(): Procedure =
  newProcedure("multi-obs", "Collect two observations then finish", @[
    newProcedureStep("step_a", "First observation", referencedTools = @["observeA"],
      isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("step_a"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "observeA", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "A": passOutcome("got A") else: failCheckOutcome("need A")),
    newProcedureStep("step_b", "Second observation", referencedTools = @["observeB"],
      isApplicable = proc(v: TaskStateView): bool =
        v.isStepVerified("step_a") and not v.isStepVerified("step_b"),
      proposeAction = proc(v: TaskStateView): ProposedToolAction =
        ProposedToolAction(toolName: "observeB", arguments: %*{}),
      verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
        if a.isSome and a.get.rawOutput == "B": passOutcome("got B") else: failCheckOutcome("need B"))
  ], globalVerify = proc(v: TaskStateView): StepCheckOutcome =
    if v.isStepVerified("step_a") and v.isStepVerified("step_b"):
      passOutcome("both observations", criterion = "two_obs", businessPassed = some(true))
    else: failCheckOutcome("incomplete"))

when defined(posix):
  proc testCrashWindow(root, mode: string) =
    let backend = newFileStorageBackend(root / "store", "test", syncPolicy = sspFsync)
    let counter = root / "count"
    var tool = inertTool("observeB", "B", {tpSafe, tpWriteOnly})
    tool.action = proc(args: JsonNode): Future[string] {.async.} =
      let before = if fileExists(counter): parseInt(readFile(counter)) else: 0
      writeFile(counter, $(before + 1))
      return "B"
    let agent = newAgent(offline = true, tools = [inertTool("observeA", "A"), tool],
      storage = backend, config = cfg())
    if mode == "crash":
      agent.hooks.afterToolCall = proc(agent: Agent, name, output: string): Future[void] {.async.} =
        if name == "observeB":
          proc immediateExit(status: cint) {.importc: "_exit", header: "<unistd.h>", noreturn.}
          immediateExit(43)
    let g = if mode == "crash": agent.startGoal("one write") else: agent.listGoals[0]
    let progress = agent.advanceGoalSync(g.id, GoalAdvanceOptions(procedure: multiStepProcedure()))
    doAssert progress.attainment == gaSuspended
    doAssert readFile(counter) == "1"

  if paramCount() == 3 and paramStr(1) == "--crash-window":
    testCrashWindow(paramStr(2), paramStr(3))
    quit(0)

suite "Lot A1 autonomy goals":
  test "simple agent API unchanged: runSync still works without goal config":
    let provider = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[
      assistantMsg("", @[ToolCall(id: "1", name: "add", arguments: "{\"a\":20,\"b\":22}")]),
      assistantMsg("42")
    ])
    let agent = newAgent(provider, tools = [addTool()], config = cfg())
    let result = agent.runSync("Calcule 20 + 22 avec add")
    check result.status == rsCompleted
    check result.text == "42"
    check provider.calls == 2

  test "multi-step goal uses several observations and tools":
    let agent = newAgent(offline = true, tools = [
      inertTool("observeA", "A"), inertTool("observeB", "B")], config = cfg())
    var opts = defaultGoalStartOptions()
    opts.procedure = multiStepProcedure()
    opts.successCriteria = "two observations"
    let progress = agent.runTowardGoalSync("Collect A then B", opts)
    check progress.attainment == gaVerifiedSuccess
    check progress.hasTask
    check progress.goal.phase == gpVerified
    check progress.task.state.verifiedSteps == @["step_a", "step_b"]
    check progress.task.state.budget.toolCallsUsed == 2
    check progress.goal.requested == "Collect A then B"

  test "contradicted hypothesis revises strategy and next action":
    let agent = newAgent(offline = true, config = cfg())
    let g = agent.startGoal("Find root cause")
    discard reviseStrategy(g, "Assume cache", "check_cache", newHypothesis = "cache is stale")
    var board = loadGoalBoard(agent.session)
    board.goals[g.id] = g
    saveGoalBoard(agent.session, board)
    let before = agent.getGoal(g.id).get.strategy.nextAction
    check before == "check_cache"
    let progress = agent.recordContradiction(g.id, "cache is stale",
      "Observation: backend mismatch", nextAction = "check_backend")
    check progress.attainment == gaProgressObserved
    check progress.goal.strategy.nextAction == "check_backend"
    check progress.goal.strategy.revision == 2
    check progress.goal.requested == "Find root cause"
    var anyInvalid = false
    for h in progress.goal.strategy.hypotheses:
      if h.text == "cache is stale" and not h.valid: anyInvalid = true
    check anyInvalid

  test "refused tool produces no effect and remains visible":
    let root = tempRoot("deny")
    defer: removeDir(root)
    let effect = root / "effect.txt"
    let provider = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[
      assistantMsg("", @[ToolCall(id: "x", name: "dangerWrite", arguments: "{}")]),
      assistantMsg("I could not write")
    ])
    var agent = newAgent(provider, tools = [forbiddenTool("dangerWrite", effect)], config = cfg())
    agent.security = true
    # Mandate missing + dangerous tool → denial path via dispatch
    agent.mandateRequired = true
    agent.mandateCheck = proc(a: Agent, toolName: string, args: JsonNode): MandateCheckResult =
      denyMandate(msTool, "mandate_refused", toolName, "fixture mandate refusal")
    let g = agent.startGoal("Write a file if allowed")
    let progress = waitFor agent.advanceGoal(g.id)
    check not fileExists(effect)
    check progress.hasRun
    check progress.goal.observations.len >= 1
    # Strategy remains revisable after denial
    let revised = agent.recordContradiction(g.id, "write would succeed",
      "Tool refused by mandate", nextAction = "ask_host")
    check revised.goal.strategy.nextAction == "ask_host"
    check revised.goal.requested == "Write a file if allowed"

  test "stale proof is not reused as current evidence":
    let agent = newAgent(offline = true, config = cfg())
    let g = agent.startGoal("Keep proof fresh")
    var board = loadGoalBoard(agent.session)
    var goal = board.goals[g.id]
    discard appendObservation(goal, "verification", "old conclusion", proofRefs = @["src://doc"])
    transitionGoal(goal, gpVerified, "earlier verify")
    board.goals[g.id] = goal
    saveGoalBoard(agent.session, board)
    let ledger = newEvidenceLedger()
    discard observeSourceRevision(ledger, EvidenceFragmentMeta(
      fragmentId: "src://doc", sourceUri: "src://doc", revision: "r1", scope: "t"), agent.session)
    # Seed a conclusion that depends on r1
    ledger.conclusions["c1"] = EvidenceConclusion(
      conclusionId: "c1", criterion: "freshness", statement: "old", status: csSupported,
      dependencies: @[EvidenceDependency(fragmentId: "src://doc", sourceUri: "src://doc",
        requiredRevision: "r1")])
    let progress = agent.markStaleProof(g.id, "src://doc", ledger)
    check progress.goal.phase == gpActive
    check progress.goal.transitionReason == "proof_stale_requires_reverification"
    let inv = observeSourceRevision(ledger, EvidenceFragmentMeta(
      fragmentId: "src://doc", sourceUri: "src://doc", revision: "r2", scope: "t"), agent.session)
    check inv.changed
    check "c1" in inv.invalidatedConclusionIds or
      ledger.conclusions["c1"].status == csNeedsReverification

  test "unverified model answer is not verified success":
    let provider = ScriptedProvider(options: defaultGenerationOptions(),
      scripts: @[assistantMsg("Done.")])
    let agent = newAgent(provider, config = cfg())
    let progress = agent.runTowardGoalSync("Ship the feature")
    check progress.attainment == gaFinalAnswerReceived
    check progress.goal.phase == gpCompletedUnverified
    check progress.attainment != gaVerifiedSuccess

  test "optional verifier can attest verified success with proof refs":
    let provider = ScriptedProvider(options: defaultGenerationOptions(),
      scripts: @[assistantMsg("sum=42")])
    let agent = newAgent(provider, config = cfg())
    var start = defaultGoalStartOptions()
    start.successCriteria = "sum equals 42"
    start.verifier = proc(goal: GoalRecord, a: Agent): GoalCheckOutcome =
      GoalCheckOutcome(passed: true, detail: "sum observed", proofRefs: @["tool:add"])
    let progress = agent.runTowardGoalSync("Compute sum", start)
    check progress.attainment == gaVerifiedSuccess
    check progress.goal.phase == gpVerified
    var sawProof = false
    for o in progress.goal.observations:
      if o.kind == "verification" and "tool:add" in o.proofRefs: sawProof = true
    check sawProof

  test "campaign verdict requires independent proof, not successful response or created files":
    let dir = createTempDir("nimagent-goal-oracle-", "")
    defer: removeDir(dir)
    writeFile(dir / "program.nim", "echo 42")
    let p = ScriptedProvider(options:defaultGenerationOptions(),scripts: @[assistantMsg("Built and tested.")])
    let a = newAgent(p,config=cfg())
    var opts = defaultGoalStartOptions()
    opts.successCriteria = "Executable independently tested"
    opts.verifier = proc(g:GoalRecord,host:Agent):GoalCheckOutcome =
      # Presence of source is not proof of compilation or runtime.
      let receipt = dir / "independent-test-receipt"
      if not fileExists(receipt) or readFile(receipt) != g.requested & "\n" & readFile(dir / "program.nim"):
        return GoalCheckOutcome(unverifiable:true,detail:"No matching independent execution receipt")
      GoalCheckOutcome(passed:true,detail:"Independent test passed",
        proofRefs: @[dir / "independent-test-receipt"])
    let noProof = a.runTowardGoalSync("Deliver runnable program",opts)
    check noProof.run.status == rsCompleted
    check noProof.attainment == gaUnverifiable
    check noProof.goal.phase == gpCompletedUnverified
    # Synthetic host witness binds the checked candidate and requested goal;
    # this test is not a real compilation receipt.
    writeFile(dir / "independent-test-receipt","Deliver another checked program\necho 42")
    let proof = a.runTowardGoalSync("Deliver another checked program",opts)
    check proof.attainment == gaVerifiedSuccess
    check proof.goal.phase == gpVerified

  test "verifier success without proof reference remains unverified":
    let p = ScriptedProvider(options:defaultGenerationOptions(),scripts: @[assistantMsg("done")])
    let a = newAgent(p,config=cfg())
    var opts = defaultGoalStartOptions()
    opts.verifier = proc(g:GoalRecord,host:Agent):GoalCheckOutcome =
      GoalCheckOutcome(passed:true,detail:"unsupported assertion")
    let result = a.runTowardGoalSync("Deliver result",opts)
    check result.attainment == gaUnverifiable
    check result.goal.phase == gpCompletedUnverified

  test "read stagnation remains a suspended goal and cannot invoke the success verifier":
    var c = cfg()
    c.maxRepeatedReadTurns = 2
    let p = ScriptedProvider(options:defaultGenerationOptions(),scripts: @[
      assistantMsg("",@[ToolCall(id:"one",name:"observeA",arguments:"{}")]),
      assistantMsg("",@[ToolCall(id:"two",name:"observeA",arguments:"{}")]),
      assistantMsg("not reached")])
    let a = newAgent(p,tools=[inertTool("observeA","unchanged")],config=c)
    var checks = 0
    var opts = defaultGoalStartOptions()
    opts.verifier = proc(g:GoalRecord,host:Agent):GoalCheckOutcome =
      inc checks
      GoalCheckOutcome(passed:true,proofRefs: @["not applicable"])
    let stopped = a.runTowardGoalSync("Find new evidence",opts)
    check stopped.attainment == gaSuspended
    check stopped.run.code == RunCodeReadStagnation
    check stopped.goal.phase == gpSuspended
    check p.calls == 2 and checks == 0

  test "revision limit suspends with state preserved":
    let agent = newAgent(offline = true, config = cfg())
    var start = defaultGoalStartOptions()
    start.maxStrategyRevisions = 1
    let g = agent.startGoal("Bound planning", start)
    check reviseStrategy(g, "plan1", "a", newHypothesis = "h1")
    var board = loadGoalBoard(agent.session)
    board.goals[g.id] = g
    saveGoalBoard(agent.session, board)
    let progress = agent.recordContradiction(g.id, "h1", "contradicted", nextAction = "b")
    check progress.attainment == gaSuspended
    check progress.goal.phase == gpSuspended
    check progress.goal.requested == "Bound planning"
    check progress.goal.resumeCondition.len > 0

  test "durable restart resumes goal without duplicating confirmed procedural effect":
    let root = tempRoot("resume")
    defer: removeDir(root)
    var effectCount = 0
    let procEd = newProcedure("once-effect", "Commit once", @[
      newProcedureStep("effect", "Commit", referencedTools = @["commit"],
        isApplicable = proc(v: TaskStateView): bool = not v.isStepVerified("effect"),
        proposeAction = proc(v: TaskStateView): ProposedToolAction =
          ProposedToolAction(toolName: "commit", arguments: %*{}),
        verify = proc(v: TaskStateView, a: Option[StepAttemptRecord]): StepCheckOutcome =
          if a.isSome and a.get.rawOutput == "ok": passOutcome("committed")
          else: failCheckOutcome("missing"))
    ], globalVerify = proc(v: TaskStateView): StepCheckOutcome =
      if v.isStepVerified("effect"):
        passOutcome("done", businessPassed = some(true))
      else: failCheckOutcome("no"))
    let tool = Tool(name: "commit", description: "once", schema: %*{"type": "object", "properties": {}},
      securityLevel: secStandard, permissions: {tpSafe},
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc effectCount
        return "ok")
    let store1 = newFileStorageBackend(root / "store", "a1-resume", syncPolicy = sspFsync)
    let agent1 = newAgent(offline = true, tools = [tool], storage = store1, config = cfg())
    var start = defaultGoalStartOptions()
    start.procedure = procEd
    let g = agent1.startGoal("Commit once", start)
    var adv = GoalAdvanceOptions(procedure: procEd, stopAfterStep: "effect")
    let first = waitFor agent1.advanceGoal(g.id, adv)
    check first.attainment == gaSuspended or first.goal.phase == gpSuspended or
      first.hasTask
    check effectCount == 1
    let goalId = g.id
    store1.close()
    let store2 = newFileStorageBackend(root / "store", "a1-resume", syncPolicy = sspFsync)
    defer: store2.close()
    let agent2 = newAgent(offline = true, tools = [tool], storage = store2, config = cfg())
    let resumedGoal = agent2.getGoal(goalId)
    check resumedGoal.isSome
    check resumedGoal.get.requested == "Commit once"
    let second = waitFor agent2.advanceGoal(goalId, GoalAdvanceOptions(procedure: procEd))
    check effectCount == 1
    check second.attainment in {gaVerifiedSuccess, gaFinalAnswerReceived, gaSuspended, gaProgressObserved}
    check second.goal.requested == "Commit once"

  test "two goals isolate state and budgets":
    let agent = newAgent(offline = true, tools = [
      inertTool("observeA", "A"), inertTool("observeB", "B")], config = cfg())
    var o1 = defaultGoalStartOptions()
    o1.procedure = multiStepProcedure()
    o1.makeActive = true
    let g1 = agent.startGoal("Goal One", o1)
    var o2 = defaultGoalStartOptions()
    o2.makeActive = false
    o2.maxStrategyRevisions = 2
    let g2 = agent.startGoal("Goal Two", o2)
    check g1.id != g2.id
    let p1 = waitFor agent.advanceGoal(g1.id, GoalAdvanceOptions(procedure: multiStepProcedure()))
    check p1.goal.requested == "Goal One"
    discard reviseStrategy(agent.getGoal(g2.id).get, "solo plan", "wait")
    var board = loadGoalBoard(agent.session)
    board.goals[g2.id].strategy = agent.getGoal(g2.id).get.strategy
    # reload after revise on detached copy — re-apply via board
    var g2live = board.goals[g2.id]
    discard reviseStrategy(g2live, "solo plan", "wait")
    board.goals[g2.id] = g2live
    saveGoalBoard(agent.session, board)
    check agent.getGoal(g1.id).get.strategy.nextAction != "wait" or
      agent.getGoal(g1.id).get.requested == "Goal One"
    check agent.getGoal(g2.id).get.requested == "Goal Two"
    check agent.getGoal(g2.id).get.maxStrategyRevisions == 2
    check agent.session.workingMemory.goal == "Goal One"

  test "cancellation blocks further actions":
    let provider = ScriptedProvider(options: defaultGenerationOptions(),
      scripts: @[assistantMsg("should not run")])
    let agent = newAgent(provider, config = cfg())
    let g = agent.startGoal("Stop soon")
    discard agent.cancelGoal(g.id)
    let progress = waitFor agent.advanceGoal(g.id)
    check progress.attainment == gaCancelled
    check provider.calls == 0

  test "comparison: plain runSync vs goal advance call counts":
    let scripts = @[assistantMsg("answer")]
    let p1 = ScriptedProvider(options: defaultGenerationOptions(), scripts: scripts)
    let p2 = ScriptedProvider(options: defaultGenerationOptions(), scripts: scripts)
    let a1 = newAgent(p1, config = cfg())
    let a2 = newAgent(p2, config = cfg())
    let plain = a1.runSync("Atteins cet objectif")
    let viaGoal = a2.runTowardGoalSync("Atteins cet objectif")
    check plain.status == rsCompleted
    check viaGoal.hasRun
    check viaGoal.run.status == rsCompleted
    # Same objective/tools: goal layer adds one ReAct run, not extra inference beyond that run.
    check p1.calls == 1
    check p2.calls == 1
    check viaGoal.attainment == gaFinalAnswerReceived
    check viaGoal.goal.requested == "Atteins cet objectif"

  test "system-proposed goal does not replace permissions":
    let root = tempRoot("sysprop")
    defer: removeDir(root)
    let effect = root / "x"
    var start = defaultGoalStartOptions()
    start.origin = goSystemProposed
    let provider = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[
      assistantMsg("", @[ToolCall(id: "1", name: "dangerWrite", arguments: "{}")]),
      assistantMsg("blocked")
    ])
    var agent = newAgent(provider, tools = [forbiddenTool("dangerWrite", effect)], config = cfg())
    agent.security = true
    agent.mandateRequired = true
    agent.mandateCheck = proc(a: Agent, toolName: string, args: JsonNode): MandateCheckResult =
      denyMandate(msTool, "mandate_refused", toolName, "fixture mandate refusal")
    let progress = agent.runTowardGoalSync("System thinks writing helps", start)
    check progress.goal.origin == goSystemProposed
    check not fileExists(effect)

  test "compatibility: WorkingMemory.goal stays the requested text after strategy revise":
    let agent = newAgent(offline = true, config = cfg())
    let g = agent.startGoal("Original mandate")
    discard reviseStrategy(g, "New plan that looks like a goal", "act")
    var board = loadGoalBoard(agent.session)
    board.goals[g.id] = g
    saveGoalBoard(agent.session, board)
    bindRequestedGoalToSession(agent, g)
    check agent.session.workingMemory.goal == "Original mandate"
    check agent.getGoal(g.id).get.strategy.planSummary == "New plan that looks like a goal"

  test "same procedure has independent checkpoints and budgets per objective":
    let agent = newAgent(offline = true, tools = [
      inertTool("observeA", "A"), inertTool("observeB", "B")], config = cfg())
    let procedure = multiStepProcedure()
    let a = agent.startGoal("first")
    let b = agent.startGoal("second")
    let stop = GoalAdvanceOptions(procedure: procedure, stopAfterStep: "step_a")
    let first = agent.advanceGoalSync(a.id, stop)
    let second = agent.advanceGoalSync(b.id, stop)
    check first.task.taskId != second.task.taskId
    check second.task.state.verifiedSteps == @["step_a"]
    check second.task.state.budget.toolCallsUsed == 1
    let done = agent.advanceGoalSync(a.id, GoalAdvanceOptions(procedure: procedure))
    check done.attainment == gaVerifiedSuccess
    check done.task.taskId == first.task.taskId
    check done.task.state.budget.toolCallsUsed == 2

  test "advancing a final answer is a read without another provider send":
    let p = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[assistantMsg("42")])
    let agent = newAgent(p, config = cfg())
    let g = agent.startGoal("answer")
    discard agent.advanceGoalSync(g.id)
    check agent.advanceGoalSync(g.id).attainment == gaFinalAnswerReceived
    check p.calls == 1

  test "verification feedback drives the next actual tool selection":
    let p = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[
      assistantMsg("presumed cached"), assistantMsg("", @[
        ToolCall(id: "read", name: "observeB", arguments: "{}")]), assistantMsg("B")])
    let agent = newAgent(p, tools = [inertTool("observeB", "B")], config = cfg())
    var opts = defaultGoalStartOptions()
    opts.verifier = proc(g: GoalRecord, a: Agent): GoalCheckOutcome =
      for observation in g.observations:
        if observation.kind == $jekToolCompleted:
          return GoalCheckOutcome(passed: true, detail: "observed B", proofRefs: observation.proofRefs)
      GoalCheckOutcome(detail: "cache contradicted: inspect observeB")
    let progress = agent.runTowardGoalSync("Check B", opts)
    check progress.attainment == gaVerifiedSuccess
    check progress.goal.revisionsUsed == 1
    check p.calls == 3
    check "cache contradicted" in p.received[1][^1].content

  test "interrupted conversation requires reconciliation before any send":
    let p = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[assistantMsg("no")])
    let agent = newAgent(p, config = cfg())
    let g = agent.startGoal("recover")
    var board = loadGoalBoard(agent.session)
    board.goals[g.id].resumeCondition = "reconcile_interrupted_run"
    saveGoalBoard(agent.session, board)
    check agent.advanceGoalSync(g.id).attainment == gaSuspended
    check p.calls == 0

  test "failed verification after a write suspends before any automatic retry":
    let p = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[
      assistantMsg("", @[ToolCall(id: "w", name: "write", arguments: "{}")]), assistantMsg("done")])
    let agent = newAgent(p, tools = [inertTool("write", "written", {tpSafe, tpWriteOnly})], config = cfg())
    var opts = defaultGoalStartOptions()
    opts.verifier = proc(g: GoalRecord, a: Agent): GoalCheckOutcome =
      GoalCheckOutcome(detail: "receipt unavailable")
    let progress = agent.runTowardGoalSync("write once", opts)
    check progress.attainment == gaSuspended
    check agent.advanceGoalSync(progress.goalId).attainment == gaSuspended
    check p.calls == 2

  test "missing checkpoint suspends without repeating an effect":
    let agent = newAgent(offline = true, tools = [
      inertTool("observeA", "A"), inertTool("observeB", "B")], config = cfg())
    let g = agent.startGoal("observe")
    let procedure = multiStepProcedure()
    discard agent.advanceGoalSync(g.id, GoalAdvanceOptions(procedure: procedure, stopAfterStep: "step_a"))
    agent.session.setFact("_nimagent.goalTask." & g.id, "damaged")
    let eventsBefore = agent.journal.events.len
    let recovered = agent.advanceGoalSync(g.id, GoalAdvanceOptions(procedure: procedure))
    check recovered.attainment == gaSuspended
    check not recovered.hasTask
    check agent.journal.events.len == eventsBefore

  test "a verifier needs current references to attest success":
    let p = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[assistantMsg("done")])
    let agent = newAgent(p, config = cfg())
    let g = agent.startGoal("verify")
    discard agent.markStaleProof(g.id, "receipt-v1", nil)
    let options = GoalAdvanceOptions(verifier: proc(g: GoalRecord, a: Agent): GoalCheckOutcome =
      GoalCheckOutcome(passed: true, proofRefs: @["receipt-v1"]))
    check agent.advanceGoalSync(g.id, options).attainment == gaUnverifiable
    check agent.advanceGoalSync(g.id).attainment == gaUnverifiable
    check p.calls == 1

  test "missing information waits for a host observation without consuming sends":
    let p = ScriptedProvider(options: defaultGenerationOptions(), scripts: @[assistantMsg("unknown")])
    let agent = newAgent(p, config = cfg())
    let g = agent.startGoal("report the observed count")
    let wait = GoalAdvanceOptions(verifier: proc(g: GoalRecord, a: Agent): GoalCheckOutcome =
      GoalCheckOutcome(needsInformation: "count from inventory"))
    check agent.advanceGoalSync(g.id, wait).goal.phase == gpAwaitingInfo
    check agent.advanceGoalSync(g.id).attainment == gaSuspended
    check p.calls == 1
    discard agent.supplyGoalInformation(g.id, "observed count is zero")
    check agent.advanceGoalSync(g.id).attainment == gaFinalAnswerReceived
    check "observed count is zero" in p.received[^1][^1].content

  test "v1 timestamps migrate and unbound legacy effects require reconciliation":
    let agent = newAgent(offline = true, config = cfg())
    let g = agent.startGoal("existing goal")
    var data = boardToJson(loadGoalBoard(agent.session))
    data["schemaVersion"] = %1
    data["goals"][g.id]["createdAtMs"] = %cast[int64](1720000000000.0)
    agent.session.setFact(GoalsFact, $data)
    check agent.getGoal(g.id).get.createdAtMs == 1720000000000'i64
    check agent.advanceGoalSync(g.id).attainment == gaSuspended
    check loadGoalBoard(agent.session).schemaVersion == 2

  test "v1 procedural goal resumes only the matching legacy task":
    let agent = newAgent(offline = true, tools = [
      inertTool("observeA", "A"), inertTool("observeB", "B")], config = cfg())
    let procedure = multiStepProcedure()
    let first = waitFor agent.runTask(procedure, stopAfterStep = "step_a")
    let g = agent.startGoal("legacy A then B")
    var board = boardToJson(loadGoalBoard(agent.session))
    let node = board["goals"][g.id]
    board["schemaVersion"] = %1
    node["procedureId"] = %procedure.id
    node["taskId"] = %first.taskId
    node["phase"] = %($gpSuspended)
    agent.session.setFact(GoalsFact, $board)
    let done = agent.advanceGoalSync(g.id, GoalAdvanceOptions(procedure: procedure))
    check done.attainment == gaVerifiedSuccess
    check done.task.taskId == first.taskId
    check done.task.state.budget.toolCallsUsed == 2

  test "legacy goals with the same task id cannot claim the same checkpoint":
    let agent = newAgent(offline = true, tools = [inertTool("observeA","A"), inertTool("observeB","B")], config = cfg())
    let p = multiStepProcedure()
    let old = waitFor agent.runTask(p, stopAfterStep = "step_a")
    let a = agent.startGoal("alpha")
    let b = agent.startGoal("beta")
    var data = boardToJson(loadGoalBoard(agent.session))
    data["schemaVersion"] = %1
    for id in [a.id,b.id]:
      let node = data["goals"][id]
      node["procedureId"] = %p.id
      node["taskId"] = %old.taskId
      node["phase"] = %($gpSuspended)
    agent.session.setFact(GoalsFact, $data)
    for id in [a.id,b.id]:
      let x = agent.advanceGoalSync(id, GoalAdvanceOptions(procedure: p))
      doAssert x.attainment == gaSuspended, "ambiguous legacy checkpoint must suspend"

  test "another goal cannot borrow or reconcile a pending action":
    let agent = newAgent(offline = true, tools = [inertTool("observeA","A"), inertTool("observeB","B")], config = cfg())
    let p = multiStepProcedure()
    var called = 0
    p.steps[0].reconcile = proc(v: TaskStateView, a: ActionRecord): Option[StepCheckOutcome] =
      inc called
      some(passOutcome("A's receipt"))
    let a = agent.startGoal("alpha")
    let b = agent.startGoal("beta")
    discard agent.journal.emitEvent(jekRunStarted, runId="run-source", attributes = %*{"taskId":a.id,"procedureId":p.id})
    for k in [jekToolRequested, jekToolStarted]:
      discard agent.journal.emitEvent(k, runId="run-source",actionId="source-action",attributes = %*{"toolCallId":"source-call","toolName":"observeA","arguments":"{}"})
    let progress = agent.advanceGoalSync(b.id, GoalAdvanceOptions(procedure:p))
    doAssert called == 0, "B reconciled A's unattributed effect"
    check progress.attainment == gaSuspended
    check agent.journal.indeterminateActions.len == 1
    check "source-action" notin agent.session.getFact("_nimagent.goalTask." & b.id)

  when defined(posix):
    test "a journaled effect ahead of the checkpoint survives process death without replay":
      let root = createTempDir("goal-checkpoint-", "")
      defer: removeDir(root)
      for mode in ["crash", "resume", "resume"]:
        let child = startProcess(getAppFilename(), args = @["--crash-window", root, mode],
          options = {poParentStreams})
        check child.waitForExit() == (if mode == "crash": 43 else: 0)
        child.close()

suite "Verifier clearance for a revised proposal":
  test "only action-specific review with fresh proof clears a completed guarded write":
    for scenario in ["reviewed","other_action","no_proof","ordinary_write"]:
      var version = 1
      var attempts = 0
      let provider = ScriptedProvider(options:defaultGenerationOptions(),scripts: @[
        assistantMsg("",@[ToolCall(id:"a",name:"replace",arguments:"""{"expected":1}""")]),
        assistantMsg("report"),assistantMsg("",@[ToolCall(id:"b",name:"replace",arguments:"""{"expected":2}""")]),
        assistantMsg("report")])
      var tool = inertTool("replace","",{tpSafe,tpWriteOnly})
      tool.revisionCheckedWrite = scenario != "ordinary_write"
      tool.action = proc(args: JsonNode): Future[string] {.async.} =
        inc attempts
        if args["expected"].getInt != version: return "stale"
        inc version
        return $version
      let agent = newAgent(provider,tools=[tool],config=cfg())
      var opts = defaultGoalStartOptions()
      opts.verifier = proc(g: GoalRecord, a: Agent): GoalCheckOutcome =
        for obs in g.observations:
          if obs.kind == $jekToolCompleted: result.reviewedActions.add(obs.proofRefs)
        if scenario == "other_action": result.reviewedActions = @["unrelated-action"]
        if scenario != "no_proof": result.proofRefs = @["verified-version-" & $version]
        result.partial = version == 2
        result.passed = version == 3
        result.detail = "Independent version " & $version
      let progress = agent.runTowardGoalSync("advance to v3",opts)
      if scenario == "reviewed":
        check progress.attainment == gaVerifiedSuccess
        check version == 3 and attempts == 2 and provider.calls == 4
      else:
        check progress.attainment == gaSuspended
        check version == 2 and attempts == 1 and provider.calls == 2


suite "Host-owned conversational goal intervention":
  test "cancelled run pauses only when opted in and resumes the same durable objective":
    let p=ScriptedProvider(options: defaultGenerationOptions(), scripts: @[assistantMsg("old"),assistantMsg("acknowledged")])
    let a=newAgent(p,config=cfg())
    let token=newRunCancellation(proc():bool=p.calls>=1)
    a.runCancellation=token
    let g=a.startGoal("immutable objective")
    let paused=a.advanceGoalSync(g.id,GoalAdvanceOptions(pauseOnCancellation:true))
    check paused.attainment==gaSuspended
    check paused.goal.phase==gpSuspended
    check paused.goal.resumeCondition=="operator_intervention_required"
    check not a.goalInterventionReady(g.id)
    a.runCancellation=nil
    check a.goalInterventionReady(g.id)
    let before=p.calls
    check a.advanceGoalSync(g.id).attainment==gaSuspended
    check p.calls==before
    let updated=a.supplyGoalIntervention(g.id,"OPERATOR-UPDATE")
    check updated.id==g.id and updated.requested=="immutable objective"
    check updated.observations[^1].kind=="host_intervention"
    check not a.goalInterventionReady(g.id)
    expect ValueError: discard a.supplyGoalIntervention(g.id,"another update")
    let completed=a.advanceGoalSync(g.id)
    check completed.attainment==gaFinalAnswerReceived
    check completed.run.text=="acknowledged"
    check p.calls==before+1
    check "OPERATOR-UPDATE" in p.received[^1][^1].content

  test "legacy cancellation remains terminal, and host intervention cannot release it":
    let p=ScriptedProvider(options: defaultGenerationOptions(), scripts: @[assistantMsg("old")])
    let a=newAgent(p,config=cfg())
    a.runCancellation=newRunCancellation(proc():bool=p.calls>=1)
    let g=a.startGoal("cancelled objective")
    let stopped=a.advanceGoalSync(g.id)
    check stopped.attainment==gaCancelled
    a.runCancellation=nil
    check not a.goalInterventionReady(g.id)
    expect ValueError: discard a.supplyGoalIntervention(g.id,"do not revive")
