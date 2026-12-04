# Durable scheduler contract — L5 (0.4.0)

Public opt-in: `import nimagent/scheduler`. Never imported by `import nimagent`.

## Purpose

Wake persistent goals on a host-driven cadence. The scheduler calls
`advanceGoal` only. It does not own a second journal, grant tools, spawn
sub-agents, or run a resident loop.

Distinct from `nimagent/jobs` (work items). Schedules wake goals; jobs track work.

## Persistence

- Session fact `_nimagent.schedules`, schema version **1**.
- Unknown schema version → error (no guessing).
- No new `StoredRecordKind`.
- Entry fields: id (urandom), goalId, intervalMs, nextDueAtMs, deadlineMs,
  maxAdvances, mission envelope (`maxInferences` / `maxProviderPosts` + used;
  `costPerExecution` / `costCeiling` / `costUsed` — ceiling required `> 0`),
  state (`seActive` / `seSuspended` / `seDone`), suspensionReason,
  resumeCondition, lastLease, optional staleLease, timestamps.

## Leases (POSIX, `NimAgentCapSchedulerLeases`)

- Path: `<sessionDir>/scheduler/leases/<scheduleId>.lease`
- Created with `O_CREAT|O_EXCL`, mode **0600**; directory **0700** (L2 helpers).
- Content: `{ownerId, epoch, expiresAtMs}`.
- Acquire only if absent, or expired beyond `LeaseClockSkewMs` (2× heartbeat).
- Heartbeat: atomic rewrite (tmp + rename + fsync policy of the store).
- Release at end of step, including failure: open the lease inode, verify
  `ownerId` on that inode, confirm the path still names it, then unlink.
  Foreign owner → `LeaseReleaseResult.rejected` (file untouched). Empty caller
  `ownerId` is rejected.
- Expired lease → copied to entry as `staleLease`; advance blocked until host
  `resumeSchedule` / `acknowledgeStaleLease`. Otherwise `seSuspended` with
  `resumeCondition = reconcile_stale_lease`.
- Two supervisors: one `O_EXCL` winner; loser returns `ssoLeaseLost` with no effect.
- No effect replay: only `advanceGoal` runs, which reconciles by construction.

Non-POSIX builds compile the module and refuse execution when the capacity is
absent (`requireSchedulerLeases` → `ValueError`). No silent lease emulation
(Windows included).

## API

- `defineSchedule` — refuses unknown / cancelled goals; refuses
  `goSystemProposed` without `hostMandate`; refuses duplicate active goalId;
  refuses `costCeiling <= 0` (mission cost ceiling required).
- `listSchedules` / `getSchedule` / `cancelSchedule` / `resumeSchedule`
- `runScheduled` / `runScheduledSync` — one pass over due active entries in
  due order: reconcile gates → acquire lease → reserve abstract cost durably → `advanceGoal` → transitions →
  update `nextDueAtMs` → release lease.
- Injectable `ScheduleClockProc` for deterministic tests.
- `projectSchedules` / `renderScheduleProjection` (D4) — readable projection of
  missions, states, leases, lease age, and next due from the existing session
  fact and on-disk leases. Requires a non-nil injectable clock (no wall-clock
  fallback). Read-only: no second journal, no new persistence.

The cost of an advance must fit in the remaining envelope before it starts. An uncertain or failed advance retains its reservation. These are abstract units, not a provider currency guarantee.

## Optional foreground controller

`newAutonomousAgent(..., enabled = true)` registers a schedule; `enabled = false` registers only its explicit goal. `activateAutonomy()` arms it without widening its mandate. `tickAutonomy()` delegates to one scheduler pass; `runAutonomy()` is a bounded host-side foreground driver, never an implicit worker. A dedicated file-backed session and finite inference, POST, advance, deadline and cost limits are required. No constructor sends a model request. See `docs/qa/autonomy_mechanism.md`.

## Transitions

| Condition | Result |
|---|---|
| deadline exceeded | `seDone` / `deadline_exceeded` |
| maxAdvances reached | `seDone` / `max_advances_reached` |
| cost ceiling missing (legacy) | `seDone` / `cost_ceiling_required` |
| cost ceiling exceeded | `seDone` / `cost_ceiling_exceeded` (no silent relaunch) |
| envelope exhausted | `seSuspended` / `budget_exhausted` |
| goal verified / failed / cancelled | `seDone` |
| stale lease without host ack | `seSuspended` / `reconcile_stale_lease` |
| indeterminate goal / journal | `seSuspended` / `reconcile_interrupted_run` |

## Explicit prohibitions

- No autonomous activation of `goSystemProposed`
- No tool grants outside governed dispatch
- No implicit resident loop (`runScheduled` returns; the foreground driver is opt-in)
- No sub-agents
- No second journal
