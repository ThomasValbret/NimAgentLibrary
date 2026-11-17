# Durable editable memory

`nimagent/memory` keeps observed knowledge across sessions and processes, on the
existing file backend, versioned fragments and evidence ledger. It is opt-in;
`import nimagent` does not load it. No Nim package or service dependency is added.

```nim
import nimagent
import nimagent/memory

let scope = projectMemoryScope("my-project")
let notes = openMemory("/data/my-project/knowledge", @[scope])
let proof = notes.observeMemorySource(scope, "policy.txt", "RETENTION_DAYS: 30")
let saved = notes.createMemory(scope, "retention", "RETENTION_DAYS: 30",
  @[memoryDependency(proof)])
let agent = newAgent() # configure the existing provider as usual
agent.useContext(notes.memoryContextStore(), 3072, 128,
  allowedScopes = notes.memoryScopes())
```

The example does not call a model. The host supplies source bytes and explicit
scopes. `sessionMemoryScope("S")`, `missionMemoryScope("M")` and
`projectMemoryScope("P")` grant different identities; no mission shares knowledge
implicitly. A second process can call `openMemory` with the same project grant and
directory after restart. It need not keep the first session or process alive.
A grant is a host policy, not an OS sandbox against code already able to read the
directory.

## Read and correct

```nim
let current = notes.readMemory(scope, "retention").get()
let freshProof = notes.observeMemorySource(scope, "policy.txt", "RETENTION_DAYS: 90")
let corrected = notes.updateMemory(scope, "retention", current.revision,
  "RETENTION_DAYS: 90", @[memoryDependency(freshProof)])
doAssert corrected.status == mwsApplied
let matches = notes.searchMemory("RETENTION_DAYS", limit = 5)
```

Every current card requires observed provenance: nonempty fragment/source/revision
references returned by `observeMemorySource` or `memoryDependency(card)`.
Dependencies are persisted, including links between cards. A changed source makes
only dependent knowledge require reverification; unrelated knowledge stays current.
Correcting a prerequisite does not silently reverify its derived conclusions.
Publish the verified derivative explicitly with `updateMemory` and fresh references.

Concurrent modifications use the expected revision under the existing backend
single-writer lock. A stale caller receives `mwsStaleRevision`; simultaneous lock
contention is the existing `StorageError`. No writer retries automatically.
A durable I/O failure can occur after publication: reopen/read the current card to
reconcile its revision before explicitly retrying. Never assume an exception means
that no durable effect occurred.

## Retire or invalidate

```nim
let current = notes.readMemory(scope, "retention").get()
discard notes.withdrawMemory(scope, "retention", current.revision, "policy retired")
# Alternatively invalidateMemory(..., "verification no longer valid").
```

These operations publish a new tombstone; they preserve history and invalidate
actual dependents. Search and context no longer offer that card as current.
`readMemory(scope, id, revision = oldRevision)` reads historical bytes with
`isCurrentRevision = false`. Withdrawal is not secure erasure. An explicit update
with fresh proofs can deliberately reinstate a withdrawn or invalidated card.
A source returning to earlier bytes gets a new observation revision, so an old
conclusion does not become current merely because the bytes reappear.

`MemoryCard.state` distinguishes `mcsCurrent`, `mcsWithdrawn`, `mcsInvalidated` and
`mcsNeedsReverification`. Provenance, source URI, revision, content hash and reason
remain inspectable. `memoryEvidence()` returns the existing ledger type as a
detached authorized snapshot, including supported versus stale conclusions.

## Context and imports

The live `memoryContextStore()` adapter reuses wave-1 selection, scope checks,
budgets and manifests. It refuses an old selection after the corresponding card
has changed or been retired. Previous prepared inference snapshots retain the
bytes and revision actually supplied. The application explicitly reobserves a
changed source; no watcher or automatic consolidation runs in the background.
Reattach the context binding after reopening an agent session.

For a standalone preparation, use public `nimagent/context` together with
`nimagent/memory`, then `notes.memoryContextRequest(query, window).prepareContext()`.
Memory-only CRUD needs just `nimagent/memory` plus normal stdlib imports. A generic
agent needs `nimagent` plus this namespace. No internal submodule import is needed.
The memory namespace does not import an agent runtime, concrete provider, SQL or
vector store. The standard profile still has the context layer's existing stdlib
HTTP compatibility; offline excludes it. Counts are measured by the installed
consumer recipe, not inferred from namespace names.

## Existing experience cards

`ExperienceCard` remains the specialized record of a verified trial: repository,
base commit, file/command applicability and observed outcome. It is not a generic
editable note. Its existing `assessCard` and mandate rules remain the authority for
relying on that trial; this module does not duplicate them or infer applicability.

If an application already has such a card, it may explicitly import the public
`nimagent/context/experience`, serialize it with `cardToText`, and pass those bytes
to `observeMemorySource(scope, "experience/" & card.cardId, cardToText(card))`.
A generic note can cite `memoryDependency(observedCard)` as its provenance, using
the exact persisted observation revision. Reassess/reobserve the experience when
its applicability changes; memory never verifies repository paths or commands
automatically. This composition adds no mandatory experience import to memory-only
consumers and creates no second experience-card engine.

## Proofs and limits

`tests/test_editable_memory.nim` has five behavioral contracts: persisted reads in
another process and explicit grants; two simultaneous real writers; correction
with persisted direct/transitive invalidation and an unaffected independent fact;
withdrawal/invalidation/history/return to old bytes; generic-agent refresh with an
unchanged earlier snapshot. The second-process CAS loser must be explicitly busy
or stale, and its attempted bytes must not overwrite the winner.

These tests use simulated provider decisions and real local files, backend locks,
processes and persisted evidence. They are not a reasoning benchmark or a user
pilot. The catalogue/index and ledger are rebuilt synchronously on each operation;
this first version targets modest local knowledge collections, without a performance
claim for very large catalogues. Card text is capped at 32 KiB and result limits at
1000. Historical retention uses the backend's existing unbounded default; no
hidden cleanup or secure deletion is provided.

See the [precise contract](contracts/editable_memory.md) and the short executable
[example](../examples/example_editable_memory.nim).
