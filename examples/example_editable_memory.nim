## Run twice with the same directory to inspect durable project knowledge.
import std/[options, os]
import nimagent/memory

let scope = projectMemoryScope("example-project")
let directory = if paramCount() > 0: paramStr(1) else: getTempDir() / "nimagent-memory-example"
let notes = openMemory(directory, @[scope])
let proof = notes.observeMemorySource(scope, "policy.txt", "RETENTION_DAYS: 30")
let previous = notes.readMemory(scope, "retention")
let saved =
  if previous.isNone:
    notes.createMemory(scope, "retention", "RETENTION_DAYS: 30", @[memoryDependency(proof)])
  else:
    notes.updateMemory(scope, "retention", previous.get().revision,
      "RETENTION_DAYS: 30", @[memoryDependency(proof)])
echo saved.status, " revision=", saved.currentRevision
echo notes.searchMemory("RETENTION_DAYS")[0].text
