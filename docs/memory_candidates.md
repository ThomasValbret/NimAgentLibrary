# Memory candidates and prospective intentions

Gate a proposed memory write, then commit into durable editable memory (or personal JSON / conversation history). Prospective intentions carry deadlines and cancellation distinct from completion.

```nim
import std/options
import nimagent/memory

let scope = projectMemoryScope("demo")
let notes = openMemory(dir, @[scope])
let gate = evaluateMemoryCandidate(classifyMemoryCandidate("Je préfère les réponses courtes."))
let res = commitMemoryCandidate(gate, MemoryCommitBackends(
  editable: some(notes), editableScope: some(scope)))
# reopen + reread
let again = openMemory(dir, @[scope])
echo again.readMemory(scope, res.memoryId)
```

See the [contract](contracts/memory_candidates.md) and `examples/example_memory_commit.nim`.
