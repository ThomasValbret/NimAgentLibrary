# Receipt: citable snapshot interface (F6)

**Date:** 2026-12-03  
**Base at start:** `main` @ `09570c290d38976fdc7e57c367515efb046444a1` (merge #96 / F5)  
**Audit tip (consigne):** `db77025f` — main advanced by F1–F5; F6 starts from F5 merge tip  
**Branch:** `cursor/f6-citable-snapshot-dfa1`  
**PR:** #97  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0`

## Scope

Lot F6 only: optional interface to register a citable snapshot retaining
source (URL or path), acquisition date (injected clock), content or
fingerprint, computed revision, cited passage with bounds, and provenance.
Snapshot feeds the existing revisioned fragment store with provenance —
no second journal, no parallel persistence. Acquisition stays the existing
bounded HTTP reader / `httpFetchTool` (stubbed in the one test). One test:
stubbed acquisition → snapshot recorded → citation verifiable at fresh
revision → refuse after simulated source change. Short contract documented.
No version bump. No paid model calls. F7+ out of scope.

## Plan (committed before implementation)

1. Add opt-in module `src/nimagent/context/citable_snapshot.nim` (not on the
   facade). Define registration types and API:
   - `source` — URL or path string
   - `acquiredAtMs` — from mandatory injectable `SnapshotClockProc` (nil →
     error; never wall clock)
   - content (host-supplied after acquisition) or fingerprint of that content
   - `revision` — content-derived (`computeCorpusDocRevision` / same 16-hex
     content SHA convention as corpus)
   - cited passage with line bounds (`FragmentRange` / excerpt)
   - `provenance` — non-empty string stored via `producerActionId` on
     `putFragment`
2. `registerCitableSnapshot` writes into the caller-owned
   `ContextFragmentStore` (+ optional ledger observe) with provenance; no
   second store or journal.
3. Acquisition is not reimplemented: host acquires via existing
   `httpFetchTool` / bounded HTTP reader (or path read), then passes bytes.
   Tests inject content via a stub acquire proc — no network.
4. One targeted test (`tests/test_citable_snapshot.nim`): stubbed
   acquisition, snapshot registered, citation OK at the recorded fresh
   revision, refuse after a second edition of the same source
   (`stale_revision` / latest mismatch). Nothing more. Register in
   `nimagent.nimble`.
5. Short contract at `docs/contracts/citable_snapshot.md`; touch
   `docs/sdk_capabilities.md` / `.fr.md` and a one-line pointer in
   `docs/context_selection.md`. Receipt completed after local verification.

## Decision (chosen before code)

| Decision | Choice | Rationale |
|---|---|---|
| Module placement | `nimagent/context/citable_snapshot` opt-in | Specialized; off facade (same pattern as `citation_compose`) |
| Clock | Required `SnapshotClockProc`; nil refused | Consigne: never implicit wall clock; mirrors scheduler projection |
| Acquisition | Host-supplied content; optional stub/acquire helper for tests | Consigne: reuse `httpFetchTool` / bounded HTTP; no generic web discovery |
| Persistence | Only `ContextFragmentStore.putFragment` + ledger observe | No second journal / parallel persistence |
| Revision | Same 16-hex content SHA as `computeCorpusDocRevision` | Aligns with corpus citation freshness |
| Cite verification | Against stored fragment at recorded revision; refuse when latest diverges after re-register | Matches “fresh revision OK / refuse after source change” |

## Recorded facts at open

| Fact | Value |
|---|---|
| Main tip at start | `09570c290d38976fdc7e57c367515efb046444a1` (merge #96 / F5) |
| Tip vs audit `db77025f` | Advanced by F1–F5 |
| F5 confirmation | PR #96 merged; tip equals merge SHA above |
| F2 empty-excerpt | Already on main (`excerpt_empty`) |

## Delivered

| Change | Detail |
|---|---|
| `src/nimagent/context/citable_snapshot.nim` | Opt-in: `registerCitableSnapshot`, `acquireAndRegisterCitableSnapshot`, `verifySnapshotCitation`; injected clock; passage bounds; provenance via `producerActionId` |
| `docs/contracts/citable_snapshot.md` | Short contract |
| `tests/test_citable_snapshot.nim` | One fixture: stubbed acquire → fresh cite OK → second edition → `stale_revision` |
| `nimagent.nimble` | Registers `test_citable_snapshot` |
| Docs | `docs/context_selection.md`, `docs/sdk_capabilities.md` / `.fr.md` |

## Verification

| Check | Result |
|---|---|
| Compile + run `tests/test_citable_snapshot.nim` (Nim 2.4.0) | Suite OK — stubbed acquire, fresh cite, then `stale_revision` |
| Required CI on PR #97 | _(filled after green)_ |
