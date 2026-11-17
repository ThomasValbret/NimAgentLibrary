# Editable memory contract — wave 2

Public opt-in namespace: `nimagent/memory`. No changes to the default facade,
backend contract, EvidenceLedger format or context selection runtime.

## Authority and storage

`openMemory(dir, allowedScopes)` receives host-granted exact identities created by
`sessionMemoryScope(id)`, `missionMemoryScope(id)` or `projectMemoryScope(id)`.
An empty grant list is invalid; there is no implicit default scope or wildcard.
Two missions share knowledge only when the host explicitly grants the same
project identity and storage directory. IDs and source URIs must be nonempty,
without control characters and no more than 256 bytes. Text is capped at 32 KiB.
These are application authorities, not an OS filesystem sandbox against the host.

The handle retains only its directory and a copied grant list. Each synchronous
operation acquires the existing `FileStorageBackend` single-writer lock, rebuilds
the existing `AutonomousContextStore`, performs its work and closes the backend.
No new persistent backend, lock file protocol, background service or automatic
consolidation is introduced. POSIX cross-process locking is exercised by tests;
other backend platforms retain their existing single-writer limitations.

The existing fragment catalogue is authoritative. A card is an immutable document
fragment containing a one-line JSON metadata header (exact scope, source
dependencies, state, creation time and previous revision), followed by the original
text with its real line breaks. This preserves the existing targeted-passages
selector rather than flattening multiline text inside JSON. Its revision is the full SHA-256 of that envelope.
The standard serialized `EvidenceLedger` is also persisted as an artifact; it is
reconstructible from catalogue history and immutable card dependencies if a crash
occurs after catalogue publication and before ledger publication.

## Revisions, provenance and correction

`observeMemorySource` explicitly records bytes supplied by the host. A URI is an
identifier, never an instruction to fetch a URL or read a file. The returned
`EvidenceFragmentMeta` can be converted by `memoryDependency` into the existing
`EvidenceDependency(fragmentId, sourceUri, requiredRevision)` contract. At least
one observed, authorized and current dependency is required to publish a current
card. A card itself can be cited with `memoryDependency(card)` for a derived fact.

Observed source `contentSha256` and `subjectRevision` are exact content hashes.
Its opaque observation `revision` also incorporates the predecessor when content
changes, so A → B → A cannot silently revive a conclusion verified against the
first observation of A. Repeating identical current bytes is idempotent.

`createMemory` refuses an existing ID. `updateMemory`, `withdrawMemory` and
`invalidateMemory` require a nonempty expected revision, checked while holding
the existing backend lock. Stale writes return `mwsStaleRevision`; live lock
contention raises the existing `StorageError`. Neither overwrites another writer.
There is no automatic retry. A storage failure can follow catalogue publication:
reopen/read the current revision to reconcile before any explicit retry.

Updating a card or observing a changed source reuses EvidenceLedger invalidation.
Dependent cards have persisted explicit conclusions. Direct and transitive
card-dependency links are checked; only affected knowledge becomes
`mcsNeedsReverification`. Independent conclusions retain `csSupported`. A derived
card becomes current only after an explicit revision-checked update citing fresh
current proofs. Merely correcting its prerequisite does not reverify it.

Withdrawal/invalidation publishes a new tombstone revision, with a required
reason. It retains historical bytes and provenance; it is not secure erasure.
An explicit update with fresh provenance can reinstate knowledge. Historical reads
report `isCurrentRevision = false` and reproduce the recorded old card; they never
claim to be current search results.

## Query and context

`readMemory` returns `Option[MemoryCard]`; an unknown/ungranted scope yields none.
`searchMemory(query, limit=20)` returns only authorized current cards, never
withdrawn, invalidated or stale ones; limit must be 1..1000. Empty query lists the
current authorized cards. Existing lexical scoring is reused for nonempty query.

`memoryContextStore()` exposes a read-only `ContextFragmentStore` adapter.
Each operation reopens the authoritative store; search/list filter non-current
knowledge and exact reads refuse superseded selections. `memoryScopes()` supplies
the explicit scopes for the existing `useContext` binding. `memoryContextRequest`
is a convenience around the wave-1 request helper and the same live view.
Prepared inference messages/manifests remain immutable; later preparations see
new revisions. This does not impose a database vector store or a file watcher.

`memoryEvidence()` returns a detached ordinary ledger restricted to granted
scopes. It cannot mutate durable knowledge. Low-level storage access by a trusted
host remains possible and is outside this API's scope boundary.
