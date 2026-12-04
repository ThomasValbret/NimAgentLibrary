# Memory candidates contract — DEM-5

Public opt-in: `import nimagent/memory` (same namespace as editable memory).

## Flow

1. `classifyMemoryCandidate` / host-built `MemoryCandidate` (kind, `CandidateScope`, confidence, sensitivity).
2. `evaluateMemoryCandidate(candidate, policy)` → `MemoryWriteGateResult` (`Allow` / `AskUser` / `Deny` / `EphemeralOnly` / `NeedsMoreContext`).
3. `commitMemoryCandidate(gate, backends)` writes only when the decision allows and a backend succeeds.

`mcsCommitted` requires a real write. Fabricating a memory id without persistence is forbidden.

## Backends

| Backend | Field | Effect |
| --- | --- | --- |
| Editable | `editable` + `editableScope` | observe + create/update card ; reopen/reread recipe |
| Personal JSON | `personal` | `addPersonalMemory` (secrets refused) |
| History | `basic` | appends a `System` memorized-fact message |

Missing backend → `mcsFailed` with warning, empty `memoryId`.

## Exclusions

- Origine `letta` (LLM + archival embeddings): suspended-deps.
- Origine `context_composer` (skills/episodic/mission): replaced by NAL context assembler.
- Origine episodic/semantic/procedural/local_backend stores: not added; lacunes proven in `test_memory_store_gaps`.
- Hub HTTP / postgres_vector: protocol only (`hub_protocol`); transport/deps → host/nimblue.

### Candidate admission safety

Choose the destination before attempting a write: editable (when configured), otherwise explicitly supplied personal store, otherwise explicitly supplied history. A failed or uncertain write cannot cause a second write in a less restricted store. Inspect the selected destination before retry. Editable candidate IDs use full SHA-256; the legacy ID is checked before creating a new card so withdrawal/invalidation cannot be bypassed by upgrading the ID algorithm. A current identical card is an idempotent committed result referencing an existing verified record; its revision is not changed. A stale, withdrawn, invalidated or colliding card requires explicit review via the editable-memory API. This is not global erasure or cross-scope exclusion. The heuristic secret guard also checks candidate metadata and is reapplied at commit even if the gate is forged. It is not a comprehensive secret detector. Candidate provenance remains host supplied, not proof of actual user authorship.
