## Lot E2: one stop-at-ceiling test on stubbed execution. Nothing else.
import std/[json, options, os, strutils, tempfiles, unittest]
import ../src/nimagent
import ../src/nimagent/scheduler
import ../src/nimagent/utils/platform

type
  FakeClock = ref object
    ms*: int64

proc clockProc(c: FakeClock): ScheduleClockProc =
  result = proc(): int64 = c.ms

type
  ScriptedProvider = ref object of LLMProvider
    scripts*: seq[Message]
    calls*: int

method generate(p: ScriptedProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  inc p.calls
  if p.scripts.len == 0: return assistantMsg("empty")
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
  result.maxSteps = 4

suite "E2 scheduler cost envelope":
  test "stops at cost ceiling on stubbed execution; no silent relaunch":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_e2_cost_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 9_000_000)
      let store = newFileStorageBackend(root / "store", "sess_e2_cost", syncPolicy = sspFsync)
      defer: store.close()
      let provider = ScriptedProvider(options: defaultGenerationOptions(),
        scripts: @[assistantMsg("stubbed wake without verification")])
      let agent = newAgent(provider, storage = store, config = cfg())
      let goal = agent.startGoal("Bounded-cost mission")
      var defOpts = defaultScheduleDefineOptions()
      defOpts.intervalMs = 1_000
      defOpts.nextDueAtMs = clock.ms
      defOpts.clock = clockProc(clock)
      defOpts.costPerExecution = 1
      defOpts.costCeiling = 1
      let entry = agent.defineSchedule(goal.id, defOpts)

      var runOpts = defaultRunConfig()
      runOpts.clock = clockProc(clock)
      # Stubbed offline advance (no procedure / verifier): charges cost, does not verify.
      let first = agent.runScheduledSync(runOpts)
      check first.steps.len == 1
      check first.steps[0].outcome == ssoDone
      check first.steps[0].message == "cost_ceiling_exceeded"

      let stopped = agent.getSchedule(entry.id).get
      check stopped.state == seDone
      check stopped.suspensionReason == "cost_ceiling_exceeded"
      check stopped.envelope.costUsed == 1
      check stopped.envelope.costCeiling == 1
      check stopped.envelope.costPerExecution == 1

      # Session fact records the terminal stop.
      let board = loadScheduleBoard(agent.session)
      check board.entries[entry.id].state == seDone
      check board.entries[entry.id].suspensionReason == "cost_ceiling_exceeded"
      check board.entries[entry.id].envelope.costUsed == 1

      # No silent relaunch: later due clock does not wake a done schedule.
      clock.ms += 10_000
      let again = agent.runScheduledSync(runOpts)
      check again.steps.len == 0
      check agent.getSchedule(entry.id).get.state == seDone
      check provider.calls == 1

  test "insufficient remainder refuses next advance without overspending":
    when not NimAgentCapSchedulerLeases:
      skip()
    else:
      let root = createTempDir("nimagent_cost_remainder_", "")
      defer: removeDir(root)
      let clock = FakeClock(ms: 9_000_000)
      let store = newFileStorageBackend(root / "store", "remainder", syncPolicy = sspFsync)
      defer: store.close()
      let provider = ScriptedProvider(options: defaultGenerationOptions(),
        scripts: @[assistantMsg("not verified")])
      let agent = newAgent(provider, storage = store, config = cfg())
      let goal = agent.startGoal("Bounded mission")
      var opts = defaultScheduleDefineOptions()
      opts.intervalMs = 1000
      opts.nextDueAtMs = clock.ms
      opts.clock = clockProc(clock)
      opts.costPerExecution = 2
      opts.costCeiling = 3
      let entry = agent.defineSchedule(goal.id, opts)
      var runOpts = defaultRunConfig()
      runOpts.clock = clockProc(clock)
      discard agent.runScheduledSync(runOpts)
      clock.ms += 1000
      discard agent.runScheduledSync(runOpts)
      let stopped = agent.getSchedule(entry.id).get
      check stopped.state == seDone
      check stopped.envelope.costUsed == 2
      check stopped.suspensionReason == "cost_ceiling_exceeded"
      check provider.calls == 1
