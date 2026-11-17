import std/[options, os, tempfiles]
import nimagent/memory

proc main() =
  let root = createTempDir("wave2-Q-memory-only-", "")
  defer: removeDir(root)
  let scope = projectMemoryScope("Q-only")
  let notes = openMemory(root, @[scope])
  let source = notes.observeMemorySource(scope, "fixture", "CHECK_VALUE: 42")
  let saved = notes.createMemory(scope, "fact", "CHECK_VALUE: 42", @[memoryDependency(source)])
  doAssert saved.status == mwsApplied
  let reopened = openMemory(root, @[scope])
  doAssert reopened.readMemory(scope, "fact").get().revision == saved.currentRevision
  echo "PASS memory-only"

main()
