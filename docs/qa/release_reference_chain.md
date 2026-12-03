# Receipt: release reference chain (F1)

**Date opened:** 2026-12-03  
**Base at start:** `main` @ `db77025f9e89ab9a614d318e3d1749315a1e17d7`  
**Audit tip (consigne):** `db77025f` — **unchanged** (main tip equals audit tip)  
**Branch:** `cursor/f1-release-reference-chain-92c9`  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0`

## Scope (plan — before implementation)

Lot F1 only: close the 0.5.0 reference-commit placeholders and trace post-tag
PR #91. No version bump. No tag move. No history rewrite. No new tests;
verification is a consigned re-read of the reference chain.

Planned steps:

1. Resolve full SHA of gel merge pointed by annotated tag `v0.5.0`
   (`v0.5.0^{commit}` = merge of gel PR #90).
2. Fill that SHA in `CHANGELOG.md` (`[0.5.0]` Reference commit) and in
   `docs/qa/release_0.5.0.md` reference table — same value both places;
   remove "(filled after merge)" placeholders.
3. Add `CHANGELOG.md` **Unreleased** / Non publié section tracing PR #91:
   file `src/nimagent/version.nim`, purpose (nimagent.nimble resolution for
   pkgs2 installs), and that the fix is post-tag.
4. Re-read chain README → CHANGELOG → release receipt → every link ends at a
   full SHA with no placeholders; record the re-read in this receipt.
5. One PR from current main tip; merge when required CI is green.

## Recorded facts at open

| Fact | Value |
|---|---|
| Main tip at start | `db77025f9e89ab9a614d318e3d1749315a1e17d7` (merge #91) |
| Tip vs audit `db77025f` | Same tip (no advance past audit) |
| Tag object `v0.5.0` | `105699aca722e5aac384ae95bc5f18c4aa8e2d2f` (annotated) |
| `v0.5.0^{commit}` (gel merge) | `305f8032c036f052deece66f1fc169297e51905d` (merge #90) |
| Post-tag on main | `ecd3f699…` then merge `db77025f…` (#91) |

## Status

Plan committed; implementation follows on this branch.
