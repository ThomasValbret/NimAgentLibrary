# Durable scheduler (0.4.0)

> **Language.** This is the English translation. The French text in [`durable_scheduler.fr.md`](durable_scheduler.fr.md) is the reference if the two diverge.

Opt-in module: wake persistent goals under POSIX leases, without a resident
loop and without a second journal.

```nim
import nimagent
import nimagent/scheduler

let store = newFileStorageBackend(root / "store", "demo", syncPolicy = sspFsync)
let agent = newAgent(offline = true, tools = [writeTool], storage = store)
let goal = agent.startGoal("Persister un reçu")
let entry = agent.defineSchedule(goal.id, ScheduleDefineOptions(
  intervalMs: 60_000,
  nextDueAtMs: nowMs,
  maxAdvances: 3,
  costPerExecution: 1,
  costCeiling: 10
))
let pass = agent.runScheduledSync(ScheduleRunConfig(
  advance: ScheduleAdvanceBundle(procedure: myProcedure)
))
```

## Role

The host (systemd timer, cron, application loop) calls `runScheduled` /
`runScheduledSync`. Each pass processes **active and due** entries in
due order: reconciliation if needed, acquire the `O_EXCL` lease,
a single `advanceGoal`, transitions (deadline, envelope, attainment),
release the lease.

Jobs (`nimagent/jobs`) remain a distinct module.

## Leases and resume

Lease files live under `<sessionDir>/scheduler/leases/` (0600/0700).
An expired lease is recorded (`staleLease`); advance waits for a host restart
(`resumeSchedule` + `acknowledgeStaleLease`). Two supervisors: only one
wins the `O_EXCL`. Release verifies the lease identity on the open inode
before `unlink`; a foreign owner is rejected without touching the file.
Off POSIX (`NimAgentCapSchedulerLeases` absent, typically Windows): the
module compiles, but acquire / release / `defineSchedule` / `runScheduled`
refuse explicitly — no lease emulation.

## Mission envelope

`maxInferences` / `maxProviderPosts` bound the mission **on top of** the
session ceilings. Exhaustion → `seSuspended` / `budget_exhausted` until
host restart.

`costPerExecution` / `costCeiling` (E2) add an abstract cost envelope
per mission. The ceiling is **mandatory** (`defineSchedule` refuses
`costCeiling <= 0`). Each attempted advance reserves `costPerExecution` durably in
`costUsed` before execution; insufficient remainder refuses the advance. Uncertain attempts retain their reservation. Overrun → `seDone` / `cost_ceiling_exceeded` (clean stop,
recorded in `_nimagent.schedules`, no silent restart). Distinct from
`budget_exhausted`.

## Opt-in mission controller

`newAutonomousAgent(name, options, goal, definition, enabled = true)` arms a mission; `enabled = false` keeps it dormant until `activateAutonomy()`. Invoke `tickAutonomy()` or `runAutonomy()` from the host to advance it. The constructor never sends an inference, and resuming a process still requires an external supervisor. The controller requires a dedicated file-backed session, finite session ceilings no wider than the mission, a deadline, and a positive cost envelope. `maxWaitMs` bounds waits between passes, not the duration of a provider call already in progress. See [receipt](qa/autonomy_mechanism.md).

## Readable projection (D4)

`projectSchedules(agent, clock)` rebuilds a readable view from the
`_nimagent.schedules` fact and existing lease files: mission (`goalId`),
state, lease (on disk or last known), lease age, next due time.
`renderScheduleProjection` produces stable, diffable text. The injectable
clock is mandatory (no fallback to the wall clock). No new
persistence.

## Forbidden

No autonomous activation of `goSystemProposed`, no tool grant, no
sub-agents, no resident loop, no second journal.

See the [contract](contracts/durable_scheduler.md), the example
`examples/example_durable_scheduler.nim`, the receipt
`docs/qa/durable_scheduler.md` and the D4 receipt
`docs/qa/schedule_projection.md`.
