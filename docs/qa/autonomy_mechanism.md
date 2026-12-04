# Autonomy mechanism — plan and receipt

Base: `91ed92bf8f2b6b818dd0e22291c0bb29fa63156f`. Lot authorized 2026-12-04. Draft only; independent review and Nim 2.4.0 validation mandatory before merge. No model calls.

## Plan before implementation

- Opt-in composition over durable goals and scheduler, not a second runtime. One host-selected mission; active at construction or armed but inactive until explicit activation. No implicit inference in a constructor, no silent background loop.
- Require file storage, finite session inference/POST ceilings no wider than mission limits, finite positive advances and deadline, explicit positive cost per advance and ceiling. No permission grants. Preserve session ledger and leases; never re-create an existing schedule on activation. Host drives one existing scheduler pass; provide a convenient bounded continuation entry. Stop on suspension or terminal state; no automatic stale-lease acknowledgement.
- Fix scheduler preflight for remaining cost before effects (including partial remainder), without modifying D3. Document abstract cost units vs monetary reservation; no claim of provider spend enforcement from this envelope alone.
- Two targeted offline tests in the existing durable scheduler suite, one per activation form. No new runtime or test inventory. Reuse existing CI and keep version/tag untouched.

## Verification

Pending implementation and independent review. This environment has no local Nim and cannot clone GitHub; remote CI must not be presented as local replay.
