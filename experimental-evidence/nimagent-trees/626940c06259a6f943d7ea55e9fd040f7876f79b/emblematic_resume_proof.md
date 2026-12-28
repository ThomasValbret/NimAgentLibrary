# Receipt: emblematic resume-without-replay proof (F9)

**Date:** 2026-12-03  
**Base at start:** `main` @ `0037aef212936d10aa4741b1d91fbed26a1753ca` (merge #99 / F8)  
**Audit tip (consigne):** `db77025f` — main advanced by F1–F8; F9 starts from F8 merge tip  
**Branch:** `cursor/f9-emblematic-resume-proof-786b`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/100  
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
| Bounded policy | finite `TaskBudget` via `maxSteps = 8` + deterministic policy; schedule `maxAdvances` / cost envelope |
| Correlated approval | write tool with `mandatoryConfirmation`; host `approvalHandler` returns `ApprovalDecision` bound to session / run / actionId |
| Scheduler + leases | `defineSchedule` / `runScheduledSync` with POSIX lease; crash leaves a stale lease |
| Injectable clock | `FakeClock` + `ScheduleClockProc` (deterministic expiry / resume) |
| Scripted provider | offline stub wired on the agent; procedure path consumes zero provider calls |
| Candidates | `prepareCandidate` → `verifyCandidate` (independent oracle on durable receipt) → `publishCandidate` |

Sequence under test:

1. Process 1 opens durable `FileStorageBackend` (`sspFsync`), starts the goal,
   defines a due schedule (cost envelope set), installs correlated approval,
   wakes via `runScheduledSync`.
2. Approved write starts (`jekToolStarted` / effect begins), durable receipt is
   written, then the process exits before the tool returns a result
   (`jekToolCompleted` absent) — simulated crash after effect start, before
   result. Lease file remains.
3. Process 2 reopens the **same** store. Effect counter stays at 1. Indeterminate
   action without host reconcile → `reconcile_interrupted_run` (no second write).
4. Host reconciles by **independent proof** (`runProcedure` Phase-0
   `procedure.reconcile` reading the on-disk receipt) — never by replaying the
   tool — then applies `GoalVerifier` and records `gpVerified`.
5. Stale lease without ack → `reconcile_stale_lease` (no second write).
6. `resumeSchedule` + `acknowledgeStaleLease`; wake again → `gaVerifiedSuccess`
   without a second effect; schedule `seDone` with declared cost charged.
7. Publish: candidate artefacts (`publishCandidate`), journal events retained,
   declared mission cost visible on the schedule envelope (`costUsed` /
   `costCeiling` / `costPerExecution`).

### 2. Second failure scenario (scenario B)

Same primitives, offline: schedule already at/past `deadlineMs` → clean terminal
(`deadline_exceeded`), **zero** write effects, no silent relaunch on a second
pass.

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

| Change | Detail |
|---|---|
| `tests/test_emblematic_resume.nim` | Dedicated suite: scenario A (crash → resume → publish) + scenario B (deadline) |
| `nimagent.nimble` | Registers `test_emblematic_resume` in `nimble test` |
| `docs/sdk_capabilities.md` / `.fr.md` | F9 capabilities-map row |
| This receipt | Plan, decisions, full transcription |

## Décisions

| Decision | Choice | Rationale |
|---|---|---|
| Scenario B stop kind | **`deadline_exceeded`** (not cost ceiling) | Consigne allows either; ceiling already has dedicated `test_scheduler_cost_envelope`; deadline exercises the other clean-stop gate in the same composition |
| Mid-tool crash | Real OS `_exit(41)` after durable write, before tool return | Matches “après démarrage d’un effet avant son résultat”; leaves `jekToolStarted` without `jekToolCompleted` and an empty goal checkpoint |
| Independent-proof reconcile | `runProcedure` Phase-0 `reconcile` reading `receipt.txt`, then host `GoalVerifier` → `gpVerified` | Mid-tool crash empties the goal checkpoint, so `advanceGoal` cannot recover it; host uses the same procedure-reconcile primitive as F3/`test_simple_procedures`, then records verified success before scheduler resume |
| No-replay guard on resume | `isApplicable` refuses to re-propose the write when the receipt already exists | Prevents a fresh TaskState from re-executing the effect after checkpoint loss |
| Scripted provider | Wired on the agent; **0 calls** on the procedure path | Satisfies the consigne’s scripted-provider primitive without paid inference |

## Écarts à la consigne

Aucun sur le périmètre F9. Consolidation / gel non démarrés (lot suivant, autre worker).

## Verification / full transcription

**Environment:** Linux x86_64, Nim 2.4.0, zero paid model requests.  
**Command:**

```bash
nim c -d:ssl --path:src -o:build/tests/test_emblematic_resume -r tests/test_emblematic_resume.nim
```

**Full run transcript** (2026-12-03T22:44Z local offline replay; ids rotate per tempdir):

```
[Suite] F9 emblematic resume-without-replay
F9-A process1: wake schedule under correlated approval; crash after effect start
F9-A process1: exit=41 effects=1 goal=goal_9137921EA69D8025D8E36A2D64775451 schedule=sched_32DEE2FC921C608E24B71FA06452CD39
F9-A process2: reopen FileStorageBackend session=emblematic_f9
F9-A journal: approvalDecided=1 toolStarted=1 toolCompleted=0 indeterminate=1
F9-A expected-failure-1: outcome=suspended message=reconcile_interrupted_run effects=1
F9-A reconcile: status=tosCompleted verified=@["write"] indeterminate=0 effects=1
F9-A goal-verify: phase=verified detail=receipt attested
F9-A expected-failure-2: outcome=suspended message=reconcile_stale_lease effects=1
F9-A resume: outcome=done attainment=verified_success effects=1
F9-A declared-cost: costUsed=3/30 perExec=3 scheduleState=done
F9-A publish: published=true commit=70317634bda4f715f8c68624881bcd97d92469b7 revision=25157b359a100af651bfa9d124290099f9a6206e
F9-A journal-final: events=16 actionReconciled=1 providerCalls=0
  [OK] A. crash after approved write → restart → no replay → reconcile → resume → gaVerifiedSuccess → publish
F9-B: schedule due with deadlineMs already reached
F9-B expected-failure: outcome=done message=deadline_exceeded effects=0
F9-B second-pass: steps=0 effects=0
  [OK] B. deadline exceeded → clean stop, zero effects (expected failure)
```

| Vector | Observed |
|---|---|
| A — crash | `exit=41`, `effects=1`, `toolCompleted=0`, `indeterminate=1`, correlated `approvalDecided=1` |
| A — expected failure 1 | `reconcile_interrupted_run`, still `effects=1` |
| A — independent reconcile | `tosCompleted`, `verified=["write"]`, `indeterminate=0`, still `effects=1` |
| A — goal verify | `phase=verified` (`gaVerifiedSuccess` path) |
| A — expected failure 2 | `reconcile_stale_lease`, still `effects=1` |
| A — resume | `outcome=done`, `attainment=verified_success`, still `effects=1` |
| A — declared cost | `costUsed=3/30`, `scheduleState=done` |
| A — publish | `published=true`, journal `actionReconciled=1`, `providerCalls=0` |
| B — deadline | `deadline_exceeded`, `effects=0`; second pass empty, still `effects=0` |

**Result:** 2/2 OK.
