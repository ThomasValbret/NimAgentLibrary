# Receipt: documentary ingestion chain (F7)

**Date:** 2026-12-03  
**Base at start:** `main` @ `0b235f7a3c59a60cda3a61759527d6e861a38eb3` (merge #97 / F6)  
**Audit tip (consigne):** `db77025f` — main advanced by F1–F6; F7 starts from F6 merge tip  
**Branch:** `cursor/f7-documentary-ingestion-d1eb`  
**PR:** #98  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0`

## Scope

Lot F7 only: documentary ingestion chain for a host-composed documentaliste —
replaceable extractor, bounded admission into the revisioned fragment store,
modification/deletion tracking with propagation to dependent editable-memory
cards via existing withdraw / revalidation, persisted revalidation notice
queue, extract-at-admission (reading view does not re-walk the corpus). Four
tests max (one per step). No OCR. No agent / closed chain. No version bump.
No paid model calls. F8+ out of scope.

## Plan (committed before implementation)

1. **Replaceable extractor contract** — opt-in module
   `src/nimagent/context/documentary_ingestion.nim` (never the façade). Pure
   `DocumentExtractor` interface: `(relativePath, content) → seq[ExtractedPassage]`
   with inclusive 1-based line bounds and optional metadata. Ship
   `defaultTextExtractor` (UTF-8 text / blank-line paragraphs). Explicit
   exclusion of X11 screen OCR / any OCR engine as ingestion.
2. **Admission** — bounded local discovery via existing
   `enumerateAuthorizedCorpusFiles` / `readAuthorizedCorpusFile`. Register each
   piece through `EditableMemory.observeMemorySource` (existing fragment store
   + provenance + revision) and persist extracted passages in a dedicated
   admission catalogue artifact on the same file backend. Bound by
   `maxFiles`.
3. **Tracking** — `syncDocumentaryCorpus` re-enumerates the authorized root,
   compares content fingerprint / revision to the catalogue: modification →
   re-observe (memory dependents → `mcsNeedsReverification` via existing
   reconcile) + notice; deletion → `withdrawMemory` on cards whose provenance
   names that source + notice. New files admitted on sync.
4. **Revalidation notice queue** — persisted JSON artifact
   `documentary_revalidation_notices_v1` on the existing `FileStorageBackend`
   (dedicated store, **not** a session fact and **not** a second journal).
   Host-readable via `listRevalidationNotices` / optional acknowledge.
5. **Extract at admission, not at read** — `listAdmittedDocuments` /
   `listAdmittedPassages` read only the catalogue artifact; they never call
   `walkDir` / re-extract.
6. **Four tests** (`tests/test_documentary_ingestion.nim`): (1) admission;
   (2) modification → revalidation; (3) deletion → withdrawal; (4) injected
   extractor. Nothing more. Register in `nimagent.nimble`.
7. Short contract `docs/contracts/documentary_ingestion.md`; touch
   `docs/sdk_capabilities.md` / `.fr.md` and a pointer in
   `docs/context_selection.md`. Complete this receipt after local verification.

## Decision (chosen before code)

| Decision | Choice | Rationale |
|---|---|---|
| Module placement | `nimagent/context/documentary_ingestion` opt-in | Specialized; off façade (same pattern as F5/F6) |
| Fragment registration | `EditableMemory.observeMemorySource` | Consigne: reuse existing provenance/revision; dependents already cascade |
| Notice queue | Dedicated store: JSON artifact `documentary_revalidation_notices_v1` on `FileStorageBackend` | Host-consumable without a Session; not a second journal; mirrors memory evidence artifact pattern. Session fact rejected (needs Session; wrong lifetime for corpus tracking) |
| Admission catalogue | Same backend, artifact `documentary_catalogue_v1` | Reading view without corpus re-walk; extract stays at admission |
| Default extractor | Blank-line paragraphs, line bounds, path in metadata | Pure text; no OCR |
| Deletion propagation | `withdrawMemory` on current cards whose provenance lists the deleted source | Existing withdraw mechanism |
| Modification propagation | Re-`observeMemorySource` → existing reconcile → `mcsNeedsReverification` | Existing revalidation mechanism |
| Bound | `maxFiles` (default 256) on admit/sync enumeration | Bounded discovery |
| Agent / closed chain | None | Host composition only |

## Recorded facts at open

| Fact | Value |
|---|---|
| Main tip at start | `0b235f7a3c59a60cda3a61759527d6e861a38eb3` (merge #97 / F6) |
| Tip vs audit `db77025f` | Advanced by F1–F6 |
| F6 confirmation | PR #97 merged; tip equals merge SHA above |

## Delivered

| Change | Detail |
|---|---|
| `src/nimagent/context/documentary_ingestion.nim` | Opt-in: replaceable `DocumentExtractor` + `defaultTextExtractor`; `admitCorpus` / `syncDocumentaryCorpus`; catalogue + notice artifacts; reading APIs without corpus re-walk; withdraw/revalidate via editable memory |
| `docs/contracts/documentary_ingestion.md` | Short contract |
| `tests/test_documentary_ingestion.nim` | Four tests: admission; modification→revalidation; deletion→withdrawal; injected extractor |
| `nimagent.nimble` | Registers `test_documentary_ingestion` |
| Docs | `docs/context_selection.md`, `docs/sdk_capabilities.md` / `.fr.md` |

## Verification

| Check | Result |
|---|---|
| Compile + run `tests/test_documentary_ingestion.nim` (Nim 2.4.0) | Suite OK — 4/4 |
| Required CI on PR #98 | _(filled after green)_ |
