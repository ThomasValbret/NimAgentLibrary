# Receipt: emblematic resume-without-replay proof (F9)

**Date:** 2026-12-03  
**Base at start:** `main` @ `0037aef212936d10aa4741b1d91fbed26a1753ca` (merge #99 / F8)  
**Audit tip (consigne):** `db77025f` — main advanced by F1–F8; F9 starts from F8 merge tip  
**Branch:** `cursor/f9-emblematic-resume-proof-786b`  
**PR:** (filled after open)  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0`  
**Network / paid models:** none (offline + stubbed / scripted provider only)

## Scope

Lot F9 only: one public, replayable, end-to-end composition proving a mission
survives its process — crash after effect start before result, restart, no
replay, independent-proof reconciliation, resume, `gaVerifiedSuccess`, then
publish artefacts / journal / declared cost; plus a second failure scenario
that respects deadline or ceiling. Existing primitives only. No new runtime
or state machine. No consolidation / gel. No version bump. No paid model.

## Plan (committed before implementation)

### 1. Replayable reference mission (scenario A — success after crash)

Compose **only** existing primitives into one dedicated suite under `tests/`:

| Primitive | Role in the mission |
|---|---|
| Durable goal | `startGoal` / `advanceGoal` / `GoalVerifier` → `gaVerifiedSuccess` |
| Bounded policy | finite `TaskBudget` (tool / inference / step ceilings) on the procedure path |
| Correlated approval | write tool with `mandatoryConfirmation`; host `approvalHandler` returns `ApprovalDecision` bound to session / run / actionId |
| Scheduler + leases | `defineSchedule` / `runScheduledSync` with POSIX lease; crash leaves a stale lease |
| Injectable clock | `FakeClock` + `ScheduleClockProc` (deterministic expiry / resume) |
| Scripted provider | offline stub for any ReAct fallback path; procedure path stays model-free |
| Candidates | `prepareCandidate` → `verifyCandidate` (independent oracle on durable receipt) → `publishCandidate` |

Sequence under test:

1. Process 1 opens durable `FileStorageBackend` (`sspFsync`), starts the goal,
   defines a due schedule (cost envelope set), installs correlated approval,
   wakes via `runScheduledSync`.
2. Approved write starts (`jekToolStarted` / effect begins), durable receipt is
   written, then the process exits before the tool returns a result
   (`jekToolCompleted` absent) — simulated crash after effect start, before
   result. Lease file remains.
3. Process 2 reopens the **same** store. Effect counter stays at 1. Stale lease
   without host ack → `reconcile_stale_lease` (no second write).
4. Host reconciles by **independent proof** (read the on-disk receipt /
   destination; procedure `reconcile` and/or `markActionReconciled`) — never by
   replaying the tool.
5. `resumeSchedule` + `acknowledgeStaleLease`; wake again. Goal reaches
   `gaVerifiedSuccess` without a second effect.
6. Publish: candidate artefacts (`publishCandidate`), journal events retained,
   declared mission cost visible on the schedule envelope (`costUsed` /
   `costCeiling` / `costPerExecution`).

### 2. Second failure scenario (scenario B)

Same primitives, offline: schedule already at/past `deadlineMs` (or past
`costCeiling`) → clean terminal (`deadline_exceeded` or
`cost_ceiling_exceeded`), **zero** write effects, no silent relaunch on a
second pass. Choice of deadline vs ceiling is recorded in Décisions after
implementation (either satisfies the consigne).

### 3. Support artefacts

- Dedicated suite: `tests/test_emblematic_resume.nim`, registered in
  `nimagent.nimble` so CI replays it.
- This public receipt with the **full run transcript**, including the expected
  failure scenario.
- Capabilities-map row (documentation only).

### 4. Hard limits

- No new runtime, no new state machine, no façade import of scheduler /
  candidates (opt-in imports only, as today).
- `nimagent/optional_tools` untouched.
- Zero network / zero paid model / no real campaign.
- One branch, one PR; plan before implementation (this section).
- Consolidation / gel is out of scope (separate worker after F9).

## Recorded facts at open

| Fact | Value |
|---|---|
| Main tip at start | `0037aef212936d10aa4741b1d91fbed26a1753ca` (merge #99) |
| Tip vs audit `db77025f` | Advanced by F1–F8 |
| Gap named by audit | Primitives exist dispersed (L5 leases, D3 verified success, correlated approvals, candidates); missing the single public end-to-end composition proving process survival without replay |
| Existing vectors reused as composition inputs (not re-implemented) | `test_durable_scheduler` (stale lease / deadline / envelope), `test_simple_procedures` (OS crash + passive reconcile), `tests/consumers/external_hosts/approvals.nim` (correlated approval + independent destination proof), `test_candidate` (publish + crash recover), `test_scheduler_cost_envelope` (ceiling stop) |

## Delivered

_(filled after implementation)_

## Décisions

_(filled after implementation)_

## Écarts à la consigne

_(filled after implementation)_

## Verification / full transcription

_(filled after local offline run of `tests/test_emblematic_resume.nim`)_
