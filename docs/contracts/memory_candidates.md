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
