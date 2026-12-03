# Citable snapshot contract

Opt-in: `import nimagent/context/citable_snapshot` (never via the façade).

## Purpose

Register a citable snapshot of an already-acquired source so a cited passage
can be verified against a frozen revision in the existing fragment store.

## Registration

`registerCitableSnapshot` / `acquireAndRegisterCitableSnapshot` retain:

| Field | Rule |
|---|---|
| `source` | Non-empty URL or path string (caller identity of the acquisition) |
| `acquiredAtMs` | From a mandatory injectable `SnapshotClockProc`; nil is refused; never the wall clock |
| content / fingerprint | Host-supplied body; full SHA-256 fingerprint and 16-hex revision (same convention as corpus) |
| cited passage | Non-empty excerpt with inclusive 1-based line bounds inside the body |
| provenance | Non-empty; stored as `producerActionId` (`citable_snapshot:…`) on `putFragment` |

The snapshot is written only through `ContextFragmentStore.putFragment` (optional
ledger observe). No second journal and no parallel persistence.

## Acquisition

Out of scope for this module: generic web discovery. The host acquires bytes with
the existing bounded HTTP reader / `httpFetchTool` (URL) or a path read under
host control, then passes the body — or injects `SnapshotAcquireProc` (tests stub
it; no network).

## Citation

`verifySnapshotCitation` re-reads the stored fragment at the snapshot revision
and bounds, checks the excerpt (case-insensitive), then requires that revision
to still be `latestRevision(source)`. A later registration of the same source
with different content yields `stale_revision`.

## Non-goals

No OCR, no crawler, no façade export, no version bump.
