# Receipt: leases TOCTOU + off-POSIX (T3 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `7fc3c332955c41c601f01c6627388fdb00be7e63` (T2 merged, PR #86)  
**Branch:** `cursor/t3-leases-toctou-posix-fe62`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/87  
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

1. **`releaseLease` TOCTOU close** — open/`fstat`/read owner from fd / path `stat` inode match / `unlink`. Foreign or empty caller owner → `LeaseReleaseResult(rejected=true, …)`; file untouched. Own release → `released=true`.
2. **Off-POSIX** — `releaseLease` now calls `requireSchedulerLeases` (was the silent hole). Cap comment + contract/guide wording: refuse, do not emulate. Message names POSIX / `O_EXCL` / no emulation.
3. **CI matrix** — `compile-platforms` runs `nim check` on `scheduler.nim` and executes `test_durable_scheduler` on ubuntu / windows / macos.
4. **Test 9** — foreign-owner release rejection in `tests/test_durable_scheduler.nim`.
5. Docs: this receipt, `docs/contracts/durable_scheduler.md`, `docs/durable_scheduler.md`, `docs/sdk_capabilities.md`, `CHANGELOG` Unreleased.

## Verifications

### Compilation (local Linux, Nim 2.4.0)

| Target | Result |
|---|---|
| `nim check --path:src src/nimagent/scheduler/leases.nim` | OK |
| `nim check --path:src src/nimagent/scheduler/api.nim` | OK |
| `nim check --path:src src/nimagent/scheduler.nim` | OK |
| `nim check --path:src src/nimagent/utils/platform.nim` | OK |
| `nim check --path:src -d:nimagentProfile=offline src/nimagent.nim` | OK |

### Simulated behaviour (local Linux)

| Suite | Result |
|---|---|
| `tests/test_durable_scheduler.nim` (9 vectors) | 9/9 OK |
| `tests/test_scheduler_cost_envelope.nim` (perimeter) | 1/1 OK |
| `tests/test_schedule_projection.nim` (perimeter) | 1/1 OK |

Command:  
`nim c -d:ssl --path:src -o:build/tests/test_durable_scheduler -r tests/test_durable_scheduler.nim`

Local Cap probe (`import nimagent/utils/platform`):  
`Posix=true`, `Windows=false`, `MacOS=false`, `SchedulerLeases=true`.

### Platform matrix (compile-time + CI)

| Surface | Linux | Windows | macOS |
|---|---|---|---|
| `NimAgentCapSchedulerLeases` | true (POSIX) | **false** → `requireSchedulerLeases` raises; suite tests `skip()` | true (POSIX) |
| `nim check` scheduler module | CI `compile-platforms` | CI `compile-platforms` | CI `compile-platforms` |
| `test_durable_scheduler` | full exercise | Cap-absent skips (degradation observed, no lease emulation) | full exercise |
| Silent Windows lease | — | **none** (explicit refuse) | — |

Windows/macOS execution evidence is the `compile-platforms` job on this PR tip (added scheduler check + lease suite). Local agent host is Linux only.

### Distinction

| Kind | Covered | Not covered |
|---|---|---|
| Compilation | touched modules + façade offline; matrix scheduler check | JS target |
| Simulated / offline | lease suite + foreign release; cost/projection perimeter | Multi-process stress beyond two-contender + foreign release |
| Real campaign | none | Paid model / multi-hour host campaign |

## Gaps / decisions awaiting mandate

None beyond the consigne: remaining theoretical race between final `stat` and `unlink` is accepted as the closed practical window; no further kernel lease API. No Windows lease mechanism invented.
