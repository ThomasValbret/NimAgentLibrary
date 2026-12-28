# Receipt: release reference chain (F1)

**Date:** 2026-12-03  
**Base at start:** `main` @ `db77025f9e89ab9a614d318e3d1749315a1e17d7`  
**Audit tip (consigne):** `db77025f` — **unchanged** (main tip equals audit tip)  
**Branch:** `cursor/f1-release-reference-chain-92c9`  
**PR:** #92  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0`

## Scope

Lot F1 only: close the 0.5.0 reference-commit placeholders and trace post-tag
PR #91. No version bump. No tag move. No history rewrite. No new tests;
verification is a consigned re-read of the reference chain.

## Plan (committed before implementation)

1. Resolve full SHA of gel merge pointed by annotated tag `v0.5.0`.
2. Fill that SHA in `CHANGELOG.md` (`[0.5.0]` Reference commit) and
   `docs/qa/release_0.5.0.md` reference table — same value both places.
3. Add `CHANGELOG.md` **Unreleased** / Non publié for PR #91 (file, purpose,
   post-tag).
4. Re-read chain README → CHANGELOG → release receipt; record here.
5. One PR; merge when required CI is green.

## Recorded facts at open

| Fact | Value |
|---|---|
| Main tip at start | `db77025f9e89ab9a614d318e3d1749315a1e17d7` (merge #91) |
| Tip vs audit `db77025f` | Same tip (no advance past audit) |
| Tag object `v0.5.0` | `105699aca722e5aac384ae95bc5f18c4aa8e2d2f` (annotated) |
| `v0.5.0^{commit}` (gel merge) | `305f8032c036f052deece66f1fc169297e51905d` (merge #90) |
| Post-tag on main | `ecd3f699ced701129db233db21e83acb838b6375` then merge `db77025f…` (#91) |

## Delivered

| Change | Detail |
|---|---|
| `CHANGELOG.md` `[0.5.0]` Reference commit | `305f8032c036f052deece66f1fc169297e51905d` |
| `docs/qa/release_0.5.0.md` merge / tag rows | Same full SHA; placeholders removed |
| `CHANGELOG.md` Unreleased / Non publié | PR #91: `src/nimagent/version.nim`, pkgs2 `nimagent.nimble` resolution, post-tag |

## Chain re-read (verification — no new tests)

Re-read on this branch tip after the fills above:

| Hop | Source | Target | Result |
|---|---|---|---|
| 1 | `README.md` (install pin) | Points to Reference commit in `CHANGELOG.md` (or tag `v0.5.0`) | OK — no inline SHA; defers to CHANGELOG |
| 2 | `CHANGELOG.md` `[0.5.0]` | **Reference commit:** `305f8032c036f052deece66f1fc169297e51905d` | OK — full 40-char SHA; no placeholder |
| 3 | `CHANGELOG.md` text | Receipt `docs/qa/release_0.5.0.md` | OK — link/path present |
| 4 | `docs/qa/release_0.5.0.md` reference table | Merge commit = `305f8032c036f052deece66f1fc169297e51905d`; tag `v0.5.0` → same SHA | OK — matches CHANGELOG; no `(filled after merge)` |
| 5 | Annotated tag `v0.5.0` | `v0.5.0^{commit}` = `305f8032c036f052deece66f1fc169297e51905d` | OK — equals table and CHANGELOG |

Spot-check: `rg 'filled after merge' CHANGELOG.md docs/qa/release_0.5.0.md README.md` → no matches after F1.

## Limits

- No paid model calls.
- Tag `v0.5.0` not moved; history not rewritten; package version not bumped.
- PR #91 remains post-tag on `main`; Unreleased records that fact only.
- No new automated tests; verification is this re-read.
