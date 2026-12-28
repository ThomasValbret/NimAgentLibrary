# Receipt: empty excerpt guard in verifyCorpusCitation (F2)

**Date:** 2026-12-03  
**Base at start:** `main` @ `e9d771d84d1a2d30b45ddbcaf77a89c9feb5294a` (merge #92 / F1)  
**Audit tip (consigne):** `db77025f` — main advanced by F1; F2 starts from F1 merge tip  
**Branch:** `cursor/f2-empty-excerpt-guard-7fce`  
**PR:** #93  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0`

## Scope

Lot F2 only: reject empty or whitespace-only excerpts in
`verifyCorpusCitation` with a dedicated failure code. No version bump.
No paid model calls. One regression test covering empty / present / absent.
F3+ out of scope.

## Plan (committed before implementation)

1. In `src/nimagent/context/corpus.nim` `verifyCorpusCitation`: after the
   existing strip, if the excerpt is empty, return failure with a dedicated
   code distinct from `excerpt_missing` and from access codes
   (`stale_revision`, `fragment_mismatch`, `scope_denied`). Keep
   case-insensitive substring comparison for non-empty excerpts. Do not
   change other checks.
2. Implementation decision for the code name: **`excerpt_empty`** (parallel
   to `excerpt_missing`; means the caller supplied no usable excerpt).
3. Update docs (`docs/context_selection.md`, docstring) and check callers:
   `examples/example_corpus_inquiry.nim` (keeps its own excerpt-presence
   guard), `examples/deep/verifier.nim`, `tests/test_corpus_evidence.nim`.
4. One non-regression test: empty rejected (`excerpt_empty`), present
   accepted (`ok`), absent rejected (`excerpt_missing`). Nothing more.
5. One PR; merge when required CI is green.

## Recorded facts at open

| Fact | Value |
|---|---|
| Main tip at start | `e9d771d84d1a2d30b45ddbcaf77a89c9feb5294a` (merge #92) |
| Tip vs audit `db77025f` | Advanced by F1 reference-chain fix |
| Pre-fix behaviour | `excerpt.len > 0` gate: empty/whitespace returns `(true, "ok", "")` |

## Delivered

| Change | Detail |
|---|---|
| `verifyCorpusCitation` | After strip, empty excerpt → `(false, "excerpt_empty", …)`; non-empty still case-insensitive; missing → `excerpt_missing` |
| Docstring | Documents required non-empty excerpt and `excerpt_empty` / `excerpt_missing` |
| `docs/context_selection.md` | States empty/whitespace fails with `excerpt_empty` |
| Callers | `example_corpus_inquiry.nim` presence guard unchanged; `deep/verifier.nim` already surfaces `check.code` (no edit); test suite extended |
| Test | `tests/test_corpus_evidence.nim`: one new case — empty/`whitespace` → `excerpt_empty`, present → ok, absent → `excerpt_missing` |

## Verification

| Check | Result |
|---|---|
| Compile + run `tests/test_corpus_evidence.nim` (Nim 2.4.0) | Both suite cases OK |
| Required CI on PR #93 | _(filled after green)_ |

## Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Failure code for empty/whitespace excerpt | `excerpt_empty` | Distinct from `excerpt_missing` (content not found) and from access codes; naming parallel to existing excerpt failure |
| Whitespace handling | `strip()` then empty check | Same strip already used before the presence/missing check |
| Example host guard | Leave `example_corpus_inquiry.nim` presence guard unchanged | Consigne: host keeps its own excerpt-presence guard |
