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

## Compact live projection (C05e, development main)

After `LiveDocumentaryStore.refresh`, `newDocumentaryCatalogue(view)` and
`generateDocumentaryCatalogue(catalogue, allowedScopes, forbiddenDataSubjects)`
produce a bounded navigation report from the current admitted catalogue. A
row holds the relative path, one attachment-local edition handle, total
absolute lines and at most six lexical tags by default. Scope and subject
checks precede tags; the existing authorized corpus reader rechecks input
bytes and the current memory source identity before publishing any row.
An inaccessible, changed or withdrawn edition supplies no row or payload.

Tags are local, deterministic sparse TF-IDF signals from admitted passages,
not evidence, extracted facts, summaries or semantic embeddings. Default
bounds: 64 documents, 4000 UTF-8 bytes, 64 KiB sampled per document; at most
128 vocabulary entries per document, Unicode alphabetic words of 3 or more
runes and at most 48 UTF-8 bytes, common French/English stopwords excluded.
The cache retains only the selected authorized edition vectors and recomputes
rarity within that sample. No provider, external embedding or new durable
payload store is used. Coverage or handle/report limits mark the inventory
partial; tags are always a sample and may include sensitive vocabulary.

`attachLiveDocumentary(view, catalogue = true)` automatically contributes the
report as an optional untrusted navigation catalogue at inference boundaries.
Since C05f, materialization rechecks the live view during final projection
rather than before asynchronous compaction; the host placement and residual
budget follow the [runtime catalogue contract](runtime.md). It
composes the existing `read_context_fragment` tool. The scope-only ingestion
attachment excludes subject-labelled sources from the aggregate report and
its alias reader. Linked contributors cannot be detached independently of
their pager guard; handles are bound to the attachment and agent session.
The normal pager checks current scope, exact revision and identity, and
existing host reader denials remain authoritative. No raw pointer is
exposed; a former alias never retargets. This does not grant filesystem access
outside the host-selected corpus or replace normal ranked passage admission.

## Explicit on-demand navigation (C05v)

The declarative `documentaryModule(..., automaticRetrieval = false)`
opts out of automatic ranked passage admission, not ingestion or live
refresh. The existing pager remains available, and committed source reads
can be recalled by existing context mechanisms. A bounded lexical
`searchRelevantPassages` tool uses the very same bound live store and emits
at most eight exact current fragment IDs, revisions, source URIs and line
coordinates, never passage text. It uses no vector service or LLM and
is available regardless of catalogue placement (including omit).
Scope, subject and live revision checks precede metadata disclosure;
search neither grants a new scope nor constitutes a verified document read.
An existing tool with this name or an incompatible provider is refused
when the mode is activated. The lower-level `attachLiveDocumentary`
accepts the same option to suppress candidate collection; a caller assembling
its own low-level attachment supplies the appropriate search/pager tools.
Default automatic retrieval and the existing scope authority are unchanged.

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
