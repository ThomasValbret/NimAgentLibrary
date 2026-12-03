# Receipt: short verified-citation composition (F5)

**Date:** 2026-12-03  
**Base at start:** `main` @ `753209535366fbfcb331603ef9e15dff68bd710f` (merge #95 / F4)  
**Audit tip (consigne):** `db77025f` — main advanced by F1–F4; F5 starts from F4 merge tip  
**Branch:** `cursor/f5-citation-short-form-5e22`  
**PR:** #96  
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

| Change | Detail |
|---|---|
| `src/nimagent/context/citation_compose.nim` | Opt-in helpers: `openTextCorpus`, `discover`, `attachSources`, `verifyPresentedQuote`, `recordFinding` |
| `examples/example_corpus_inquiry.nim` | Uses composition; host still picks store/ledger/scopes/budget/provider |
| `tests/test_citation_short_form.nim` | One fixture: verified quote OK, then second edition → `stale_revision` |
| `nimagent.nimble` | Registers `test_citation_short_form` |
| Docs | `docs/context_selection.md`, `docs/sdk_capabilities.md` / `.fr.md` |

## Naming deltas (draft → delivered)

| Draft | Delivered | Note |
|---|---|---|
| `openTextCorpus` | `openTextCorpus` | Requires explicit store + ledger + scopes |
| `discover` | `discover` → `searchCorpusSources` | Returns `CorpusSearchOutcome` (code + sources) |
| `attachSources` | `attachSources` | Indexes then `useContext`; `maxContextTokens` required |
| `runStructured` | `agent.runStructured` | Unchanged existing API |
| `verifyPresentedQuote` | `verifyPresentedQuote` | Sent-range gate + `verifyCorpusCitation` |
| `recordFinding` | `recordFinding` | Wraps `ledger.recordConclusion` |

## Line measures (28 Nov convention)

| Measure | Lines |
|---|---|
| `example_corpus_inquiry.nim` before | **62** |
| `example_corpus_inquiry.nim` after | **42** |
| Verified-citation sequence in `investigate` after (incl. `proc` signature) | **9** |
| Consumer path body inside `investigate` (excl. signature) | **8** |

## Verification

| Check | Result |
|---|---|
| Compile + run `tests/test_citation_short_form.nim` (Nim 2.4.0) | Suite OK — verified quote then `stale_revision` |
| Compile + run `tests/test_corpus_evidence.nim` (Nim 2.4.0) | Suite OK (F2 regression) |
| Compile + smoke `examples/example_corpus_inquiry.nim` | `supported RETENTION_DAYS=30` on fixture dir |
| Required CI on PR #96 | _(filled after green)_ |
