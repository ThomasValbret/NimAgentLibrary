# Receipt: durable scheduler (L5 / 0.4.0)

**Date:** 2026-12-01  
**Base:** `main` @ `bfd35a2` (post L4)  
**Branch:** `cursor/l5-durable-scheduler-9a0b`  
**Scope:** opt-in `import nimagent/scheduler`; no façade import; no tag.

## Compilation

- `nim check --path:src src/nimagent/scheduler.nim` — OK (Nim 2.4.0)
- Façade `import nimagent` unchanged (scheduler not pulled)
- Example `examples/example_durable_scheduler.nim` compiles under `--path:src`

## Simulated behaviour (offline, deterministic clock)

Suite `tests/test_durable_scheduler.nim` (8 vectors):

| # | Vector | Observed |
|---|---|---|
| 1 | Two contenders | Foreign live lease → `ssoLeaseLost`, 0 effects; after clear → one effect |
| 2 | Crash / stale lease | Expired lease → `reconcile_stale_lease`; after host resume, already-verified goal → no second write |
| 3 | Deadline | `seDone` / `deadline_exceeded`; subsequent pass empty |
| 4 | Envelope | `seSuspended` / `budget_exhausted`; host raises limit + `resumeSchedule` |
| 5 | Wake-after-restart | New `FileStorageBackend` on same store resumes suspended due entry |
| 6 | `goSystemProposed` | `defineSchedule` raises without `hostMandate`; accepts with mandate |
| 7 | Permissions | `scheduler/` + `leases/` 0700; lease file 0600 |
| 8 | No verifier | ReAct path through scheduler → `gaFinalAnswerReceived`, never `gaVerifiedSuccess` |

Command:  
`nim c -d:ssl --path:src -o:build/tests/test_durable_scheduler -r tests/test_durable_scheduler.nim`

## Limits not covered

- No multi-hour real campaign; long-running cadence is extrapolated from
  deterministic clock tests.
- Non-POSIX: module compiles, lease acquisition refused (`NimAgentCapSchedulerLeases`).
- Concurrent multi-process stress beyond the planted-lease two-contender vector
  is out of scope for this receipt.
- A separate real campaign requires an explicit envelope from Quentin.
