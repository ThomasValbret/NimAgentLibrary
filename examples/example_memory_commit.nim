## Classify → gate → commit into editable memory, then reopen and reread.
import std/[options, os]
import nimagent/memory

let scope = projectMemoryScope("example-commit")
let directory = if paramCount() > 0: paramStr(1) else: getTempDir() / "nimagent-memory-commit-example"
let notes = openMemory(directory, @[scope])
let gate = evaluateMemoryCandidate(
  classifyMemoryCandidate("Je préfère les réponses courtes."))
let committed = commitMemoryCandidate(gate, MemoryCommitBackends(
  editable: some(notes),
  editableScope: some(scope)))
echo "status=", committed.status, " id=", committed.memoryId, " rev=", committed.revision
let again = openMemory(directory, @[scope])
let card = again.readMemory(scope, committed.memoryId)
if card.isSome:
  echo "reread=", card.get().text
