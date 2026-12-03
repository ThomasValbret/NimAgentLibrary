# Receipt: audit residues (T2 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `dc276e9515bdb1976f4c3d9fdf97614fb93302ed` (E4 merged, PR #85)  
**Branch:** `cursor/t2-audit-residues-9d9d`  
**Scope:** Close the four open audit residues for 0.5.0: MCP `clientInfo` version, approval-token entropy, `std/sha1` internal hashes, and the five standalone oracle files — plus clear the known suite failures that still red CI on main (`test_context_selection_lab`, `test_code_zero_experience_cards`). No package version bump. No other lots. Offline / mock only.

## Plan (recorded before implementation)

### 1. MCP `clientInfo` version

- Today: `src/nimagent/mcp/client.nim` hardcodes `"version": "0.2.0"` in the `initialize` payload.
- Change: announce the package version from `nimagent.nimble` (single source of truth). Prefer a compile-time read / shared constant already aligned with the manifest; no invented intermediate version string.
- Verify: existing MCP client tests still pass; `nim check` on the MCP module + façade.

### 2. Approval tokens → urandom

- Today: `src/nimagent/jobs/approval.nim` builds `ar_…` / `tok_…` ids with `rand(1000..9999)`.
- Change: same entropy source as scheduler lease `ownerId` / schedule ids — `urandom` + hex (`std/sysrand`), keeping the `ar_` / `tok_` prefixes so consumers that only parse prefixes keep working.
- Verify: existing approval tests (`test_background_jobs_session` and related); confirm consumed token length/format still satisfy `consumeToken` (prefix + opaque suffix, no fixed-length contract beyond non-empty id).

### 3. Replace `std/sha1` for internal control hashes

- Inventory (current):
  - `providers/openai_compatible.nim`, `providers/anthropic.nim`, `providers/gemini.nim` — `secureHash` for `modelSelectionId` (internal control identity).
  - `workspace/fingerprint.nim` — pure SHA-1 for **Git blob object IDs** (protocol requirement; keep).
  - QA Python harnesses / evidence fields named `request_sha1` — out of SDK control-hash path; leave unless a consumer of `modelSelectionId` format breaks.
- Change: provider `modelSelectionId` → SHA-256 via the existing pure helper `utils/digest.sha256Hex` (Nim 2.4.0 has no `std/sha256`; `checksums/sha2` is not a declared package dependency). Document the digest length/format change (40 hex → 64 hex) in this receipt.
- Git blob SHA-1 stays: it is not an internal control hash; it mirrors Git.

### 4. Five oracle files (standalone `nim check` failures)

Identified by checking every `tests/*.nim` with `nim check --path:src -d:ssl` on this tip:

| File | Standalone failure | Source of truth |
|---|---|---|
| `tests/accept_corrective_lookup.nim` | needs `corrective_lookup` | `examples/composition/` + `scripts/qa/a2_ci.sh` consumer layout |
| `tests/accept_edit_verdict.nim` | needs `corrective_editor` | same |
| `tests/accept_normalized_lookup.nim` | needs `normalized_lookup` | same |
| `tests/test_installed_composition.nim` | needs `coding`, `duration` | same |
| `tests/bench_native_edit.nim` | requires `-d:nimAllocStats` | `scripts/qa/native_edit_bench.py` / a2 benchmark step |

Plan: regenerate only if a cheap in-tree path can keep the installed-consumer contract intact (companions live beside the oracle under `/work/consumer`). Otherwise document status here: they are **not** members of `nimble test`; CI green for them is the A2 / native-edit recipes, not bare `nim check tests/<file>`.

### 5. Known suite failures (post-merge main CI)

Investigate as **product / lab wiring** first (prefs: do not casually rewrite tests):

- `tests/test_context_selection_lab.nim` — late proof / relations / cards verdicts failing under both budgets.
- `tests/test_code_zero_experience_cards.nim` — applicable card path / obsolete revalidate (StorageError / incomplete delivery).

Root-cause analysis before any assertion change. Prefer fixing product or lab scenario helpers so existing expectations hold.

### 6. Verification

- `nim check` on every touched module + façade `src/nimagent.nim`.
- Run the existing suites that cover the changed surface and the two red files (no new tests).
- End criterion: existing `nimble test` inventory has no known failures remaining for this lot.

### 7. Docs

- This receipt under `docs/qa/`.
- Capability map row / pointer only if the public surface description needs it (MCP version announcement).

## Status

Plan committed; implementation follows on this branch.
