# Receipt: short verified-citation composition (F5)

**Date:** 2026-12-03  
**Base at start:** `main` @ `753209535366fbfcb331603ef9e15dff68bd710f` (merge #95 / F4)  
**Audit tip (consigne):** `db77025f` — main advanced by F1–F4; F5 starts from F4 merge tip  
**Branch:** `cursor/f5-citation-short-form-5e22`  
**PR:** _(filled after open)_  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0`

## Scope

Lot F5 only: optional short composition helpers so the verified-citation
consumer path is about eight application lines, without hiding access,
budget, provider, or storage choices. Reuse `verifyCorpusCitation` (F2
`excerpt_empty`). Shrink `examples/example_corpus_inquiry.nim`. One fixture
test (two editions, verified citation, stale-revision rejection). Receipt
records before/after line measures. No version bump. No paid model calls.
F6+ out of scope.

## Plan (committed before implementation)

1. Add opt-in module `src/nimagent/context/citation_compose.nim` (not on the
   facade). Draft names adapted to existing APIs:
   - `openTextCorpus` — host-supplied `store` + `ledger` + scopes/subjects;
     returns a `TextCorpusSession` handle (does not pick storage).
   - `discover` — wraps `searchCorpusSources` (keeps scan failure codes;
     not the historical projection that drops them).
   - `attachSources` — `ensureCorpusSourcesIndexed` + `useContext`; requires
     explicit `maxContextTokens` (budget stays host-chosen).
   - `runStructured` — unchanged existing agent API (no wrapper).
   - `verifyPresentedQuote` — citation must appear in a range from
     `lastContextManifest`, then `verifyCorpusCitation` for live revision /
     excerpt / access codes.
   - `recordFinding` — thin wrap of `ledger.recordConclusion`.
2. Intangible contracts in `verifyPresentedQuote`:
   - no citation outside the range actually sent (`not_in_sent_range`);
   - refuse old revision (`stale_revision` via F2 verifier);
   - explicit absent-excerpt (`excerpt_empty` / `excerpt_missing`) vs
     inaccessible corpus (propagated `corpus_*` / scope / store denial codes).
3. Shrink `examples/example_corpus_inquiry.nim` to use the composition;
   measure application lines (physical code lines incl. imports/asserts;
   exclude blank and comment-only) before and after; consign here.
4. One targeted fixture test: two editions of the same source, one verified
   citation, one stale-revision rejection. Nothing more. Register in
   `nimagent.nimble` if a new suite file is used.
5. Document naming deltas and capabilities-map touch; one PR; merge when
   required CI is green.

## Decision (chosen before code)

| Decision | Choice | Rationale |
|---|---|---|
| Module placement | `nimagent/context/citation_compose` opt-in import | Specialized helpers stay off the facade; mirrors other opt-in context modules |
| `discover` backend | `searchCorpusSources` | Surfaces inaccessible/failed scan via `CorpusSearchOutcome.code`; draft name kept |
| Sent-range check | Exact line membership in the presented slice, then `verifyCorpusCitation` | Matches current example contract; keeps “no citation outside range sent” |
| Line-count convention | 28 Nov audit: physical code lines, imports/asserts included; blank and comment-only excluded | Consigne F5 step 4 |

## Recorded facts at open

| Fact | Value |
|---|---|
| Main tip at start | `753209535366fbfcb331603ef9e15dff68bd710f` (merge #95 / F4) |
| Tip vs audit `db77025f` | Advanced by F1–F4 |
| F4 confirmation | PR #95 merged; tip equals merge SHA above |
| Example before (application lines) | **62** (`examples/example_corpus_inquiry.nim`) |
| F2 reuse | `verifyCorpusCitation` already returns `excerpt_empty` for empty/whitespace |

## Delivered

_(filled after implementation)_

## Naming deltas (draft → delivered)

_(filled after implementation)_

## Line measures (28 Nov convention)

| Measure | Lines |
|---|---|
| `example_corpus_inquiry.nim` before | 62 |
| `example_corpus_inquiry.nim` after | _(filled)_ |
| Verified-citation sequence in `investigate` after | _(filled)_ |

## Verification

| Check | Result |
|---|---|
| Compile + run fixture test (Nim 2.4.0) | _(filled)_ |
| Required CI on PR | _(filled after green)_ |
