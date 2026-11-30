# Background jobs contract — DEM-5

Public opt-in: `import nimagent/jobs`.

## Invariants

- Jobs are session-scoped; `getJobForSession` / `cancelJob(..., sessionId)` deny cross-session access.
- Empty session save does not create a file.
- Persisting a `bjsRunning` job stores `bjsInterrupted` and a restart warning; restore never auto-starts.
- Second `tryMarkRunning` while already running fails.
- Partial JSON restore keeps complete objects; invalid kind → `bjsBlockedByPolicy`.
- Approval tokens are one-shot (`consumeToken`).

## Replacement

Origine `mission_resume` / `mission_plan` / `mission_loop` and autonomous_harness long-term/threading stacks are **not** re-ported. Stop, intervention, resume and plan revision use existing NAL `Goal` / journal / procedure checkpoints (`startGoal`, `advanceGoal`, `exportTaskCheckpoint`, `resumeFromCheckpoint`).
