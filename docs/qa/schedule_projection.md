# Receipt: schedule state projection (D4 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `25bd8a627cc0b43152bede0529e20923b6226da7` (D3 campaign results, PR #80)  
**Branch:** `cursor/d4-schedule-projection-2ff2`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/81  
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

1. Module `src/nimagent/scheduler/projection.nim` — `ScheduleProjection` /
   `ScheduleProjectionRow`, `projectSchedules`, `renderScheduleProjection`.
2. Read-only `peekLease` on `src/nimagent/scheduler/leases.nim`.
3. Export via `src/nimagent/scheduler.nim` (opt-in; never façade).
4. Test unique: `tests/test_schedule_projection.nim` (fixture board + lease file).
5. Docs: ce récépissé, `docs/durable_scheduler.md`,
   `docs/contracts/durable_scheduler.md`, ligne D4 dans `docs/sdk_capabilities.md`.
6. Entrée `test_schedule_projection` dans `nimagent.nimble`.

## Écarts à la consigne

Aucun.

## Décisions

- Projection stays under `nimagent/scheduler` (same opt-in boundary as L5), not
  the façade — schedules/leases are already outside `import nimagent`.
- Lease age assumes the TTL passed to `projectSchedules` (default
  `DefaultLeaseTtlMs`) was the TTL used when the lease was last written or
  heartbeated: `age = now - (expiresAtMs - ttl)`. Documented; no new durable
  `acquiredAtMs` field.
- On-disk lease wins over `lastLease` when the file exists. Fact `staleLease`
  is still surfaced when present.
- `leasePresence`: `absent` / `live` / `expired` / `stale_recorded`.
- No bump of `ScheduleBoardSchemaVersion`: read-only of the existing fact.

## Vérifications

Environnement local: Linux x86_64, Nim 2.4.2 (compatible ≥ 2.4.0), zéro requête
modèle payante.

| Contrôle | Résultat |
|---|---|
| `nim check` `scheduler.nim` / `projection.nim` | OK |
| Façade `import nimagent` (`nim check src/nimagent.nim`) | OK (scheduler not pulled) |
| `test_schedule_projection` | 1/1 OK |
| `test_durable_scheduler` (périmètre touché / `peekLease`) | 8/8 OK |
| Version paquet | inchangée (`0.4.0` jusqu’au gel 0.5.0) |

## Fichiers touchés

- `src/nimagent/scheduler/projection.nim` (nouveau)
- `src/nimagent/scheduler/leases.nim`
- `src/nimagent/scheduler.nim`
- `tests/test_schedule_projection.nim` (nouveau)
- `nimagent.nimble`
- `docs/qa/schedule_projection.md` (ce récépissé)
- `docs/durable_scheduler.md`
- `docs/contracts/durable_scheduler.md`
- `docs/sdk_capabilities.md`
