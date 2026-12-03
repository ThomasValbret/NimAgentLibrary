# Documentary ingestion contract

Opt-in: `import nimagent/context/documentary_ingestion` (never via the façade).

## Purpose

Host-composed admission of a bounded local corpus: extract passages at
admission, register pieces with provenance and revision in editable memory’s
existing fragment store, track modification and deletion, and expose a
persisted revalidation notice queue. No agent and no closed documentaliste
chain — the host drives admit / sync / read.

## Extractor

`DocumentExtractor` is a pure `(relativePath, content) → seq[ExtractedPassage]`
callback. Each passage carries inclusive 1-based line bounds and optional
metadata. `defaultTextExtractor` splits UTF-8 text on blank lines. OCR
(including X11 screen OCR) is out of scope and never invoked.

## Admission and catalogue

Bounded discovery reuses `enumerateAuthorizedCorpusFiles` /
`readAuthorizedCorpusFile`. Each admitted file is registered with
`observeMemorySource` (provenance + content-derived revision). Extracted
passages are stored in artifact `documentary_catalogue_v1` on the existing
`FileStorageBackend`. Reading APIs (`listAdmittedDocuments`,
`listAdmittedPassages`) load that catalogue only — they do not re-walk the
corpus or re-extract.

## Tracking and dependents

`syncDocumentaryCorpus` detects fingerprint/revision changes and deletions.
Modification re-observes the source so dependent memory cards move to
`mcsNeedsReverification` through the existing reconcile path. Deletion
withdraws current dependent cards via `withdrawMemory`. New files are
admitted on sync within `maxFiles`.

## Revalidation notices

Notices persist as artifact `documentary_revalidation_notices_v1` on the same
file backend (dedicated store — not a session fact, not a second journal).
The host lists and may acknowledge them.

## Non-goals

No OCR, no façade export, no version bump, no agent product / closed chain,
no paid model calls.
