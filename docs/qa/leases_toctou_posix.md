# Receipt: leases TOCTOU + off-POSIX (T3 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `7fc3c332955c41c601f01c6627388fdb00be7e63` (T2 merged, PR #86)  
**Branch:** `cursor/t3-leases-toctou-posix-fe62`  
**Scope:** Close the `releaseLease` TOCTOU window; make durable-scheduler off-POSIX degradation explicit via `NimAgentCapSchedulerLeases`; qualify Windows/macOS. No package version bump. No other lots. Offline / mock only.

## Plan (recorded before implementation)

### 1. Close `releaseLease` TOCTOU

- Today (`src/nimagent/scheduler/leases.nim`): read owner via path, then `removeFile` — between the two another supervisor can reclaim (`unlink` + `O_EXCL`) and the first process deletes the new lease. Empty `ownerId` on disk also allows deletion.
- Change: verify lease identity at delete time with the same POSIX file mechanism as acquisition (open fd → read owner from that inode → confirm path still names that inode → unlink). Strict owner match only; foreign owner → named rejection, file untouched. Return a small `LeaseReleaseResult` (released / rejected / message) analogous to acquire’s named result. Callers in `api.nim` keep best-effort `discard` in `finally`.
- No invented lock protocol beyond identity check + unlink.

### 2. Off-POSIX degradation (via `utils/platform.nim`)

- Keep `NimAgentCapSchedulerLeases = NimAgentPlatformPosix` as the sole decision.
- Every mutating lease entry (`acquire` / `heartbeat` / `release` / `defineSchedule` / `runScheduled`) refuses when the capacity is absent via `requireSchedulerLeases` — explicit `ValueError`, no silent pass-through delete on Windows, no emulated lease.
- Clarify the capacity comment in `platform.nim` and the durable-scheduler contract/guide: unavailable means refused, not stripped compile.

### 3. Qualify Windows and macOS

- Compilation: `nim check` façade + `src/nimagent/scheduler.nim` on the existing `compile-platforms` matrix (ubuntu / windows / macos).
- Behaviour: document Cap true on macOS (POSIX leases), Cap false on Windows (refuse). Run `tests/test_durable_scheduler.nim` on the matrix — Windows skips / refuse path; macOS exercises POSIX leases.
- Evidence recorded in this receipt after CI / local runs; no Windows lease invention.

### 4. Tests

- Existing lease suite `tests/test_durable_scheduler.nim` unchanged in intent.
- One new test only: foreign owner release is rejected and the on-disk lease remains.

### Out of scope

- T4 English docs, T1 Nimble index, version bump, paid campaigns, Windows lease emulation.

## Delivered

_(filled after implementation)_

## Verifications

_(filled after implementation)_

## Gaps / decisions awaiting mandate

None beyond the consigne: remaining theoretical race between final `stat` and `unlink` is accepted as the closed practical window; no further kernel lease API.
