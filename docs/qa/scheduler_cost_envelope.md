# Receipt: scheduler cost envelope (E2 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `253ee14a4db6c8238052e6585ff04d159c63e54d` (E1 merged, PR #82)  
**Branch:** `cursor/e2-scheduler-cost-envelope-b048`  
**Scope:** Cost-per-execution + mission cost ceiling in the durable scheduler. No package version bump. No other lots. No agent product. No paid LLM.

## Plan (recorded before implementation)

### 1. Mission schema fields

Extend `ScheduleEnvelope` / `ScheduleDefineOptions` (session fact `_nimagent.schedules`, schema version **unchanged at 1** — new fields default to 0 on read):

| Field | Meaning |
|---|---|
| `costPerExecution` | Abstract cost units charged after each successful `advanceGoal` wake |
| `costCeiling` | Hard mission ceiling in the same units (**required**, must be `> 0`) |
| `costUsed` | Accumulated cost (persisted on the envelope) |

Units are host-chosen abstract cost units (token-economy axis), not a SDK currency ledger. Distinct from the existing optional `maxInferences` / `maxProviderPosts` envelope (unchanged).

### 2. Refuse without ceiling

- `defineSchedule` raises if `costCeiling <= 0`.
- `runScheduled`: if an entry has `costCeiling <= 0` (legacy board), clean stop without advance (`seDone` / `cost_ceiling_required`), recorded in the session fact. No effect.

### 3. Exceed → clean stop, no silent relaunch

- Before wake: if `costUsed >= costCeiling` → `seDone` / `cost_ceiling_exceeded` (no lease, no `advanceGoal`).
- After a successful advance: `costUsed += costPerExecution`; if then `costUsed >= costCeiling` → same terminal transition.
- `seDone` (not `seSuspended`): host cannot `resumeSchedule` a done entry; next `runScheduled` pass skips it (no silent relaunch). Distinct from inference/posts `budget_exhausted` suspension.

### 4. Tests (strict — one only)

One stop-at-ceiling test on stubbed offline execution: define with a finite ceiling, one wake that consumes it, assert `seDone` / `cost_ceiling_exceeded` in the session fact, second pass empty with no further effects. Nothing else.

Existing perimeter callers (`test_durable_scheduler`, `test_schedule_projection` fixture, example) receive a defined ceiling so they keep compiling under the new contract — not new behavioural tests.

### 5. Docs

- This receipt; contract + guide lines for the cost envelope; `docs/sdk_capabilities.md` row update.

## Périmètre livré

_(filled after implementation)_

## Écarts à la consigne

_(filled after implementation)_

## Décisions

_(filled after implementation)_

## Vérifications

_(filled after implementation)_
