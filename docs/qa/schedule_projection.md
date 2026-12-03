# Receipt: schedule state projection (D4 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `25bd8a627cc0b43152bede0529e20923b6226da7` (D3 campaign results, PR #80)  
**Branch:** `cursor/d4-schedule-projection-2ff2`  
**Scope:** Readable projection of durable-scheduler missions, states, leases, lease age, and next due. No package version bump. No other lots. No agent product. No paid LLM. No second journal. No new persistence.

## Plan (recorded before implementation)

### 1. Projection from existing facts only

- Read session fact `_nimagent.schedules` via existing `loadScheduleBoard`.
- Read on-disk leases under `<sessionDir>/scheduler/leases/<id>.lease` via a
  read-only peek (no acquire / release / heartbeat).
- No new `StoredRecordKind`, no new durable fact key, no second journal.

### 2. Readable fields

Per schedule entry, project:

| Field | Source |
|---|---|
| Mission (`goalId`) | schedule board entry |
| State | `seActive` / `seSuspended` / `seDone` (+ suspension / resume when set) |
| Lease | on-disk lease when present, else `lastLease` / `staleLease` from the fact |
| Lease age | `nowMs - (expiresAtMs - leaseTtlMs)` using the injectable clock and the TTL used for age derivation (default `DefaultLeaseTtlMs`) |
| Next due | `nextDueAtMs` and `dueInMs = nextDueAtMs - nowMs` |

### 3. Clock discipline

- Public API requires a non-nil `ScheduleClockProc`. No fallback to wall clock.
- Projection timestamp `atMs` comes only from that clock.

### 4. Stable diffable text

- `renderScheduleProjection` emits keyed lines, entries sorted by `scheduleId`,
  deterministic field order. Suitable for text diffs across two host reads.

### 5. Tests (strict — one only)

One projection test on a lease fixture: seed `_nimagent.schedules`, plant a
lease file, inject a fake clock, assert missions / state / lease / age / next due
and the rendered text. Nothing else.

### 6. Docs

- This receipt; line in `docs/sdk_capabilities.md`; note in
  `docs/durable_scheduler.md` / contract.

## Périmètre livré

*(filled after implementation)*

## Écarts à la consigne

*(filled after implementation)*

## Décisions

*(filled after implementation)*

## Vérifications

*(filled after implementation)*
