## Independent consumer tests: only public memory and context interfaces.
import std/[json, options, os, osproc, streams, strutils, tables, tempfiles]
import nimagent/context
import nimagent/memory

proc text(prepared: DecisionContextOutcome): string =
  for msg in prepared.messages: result.add(msg.content & "\n")

proc main() =
  if paramCount() == 2 and paramStr(1) == "--reopen":
    let notes = openMemory(paramStr(2), @[projectMemoryScope("Q-project")])
    doAssert notes.readMemory(projectMemoryScope("Q-project"), "base").get().text == "CHECK_VALUE: 41"
    doAssert notes.searchMemory("CHECK_VALUE").len == 1
    doAssert notes.readMemory(sessionMemoryScope("Q-private"), "secret").isNone
    echo "PASS child reopened shared project grant"
    return
  let root = createTempDir("wave2-Q-memory-", "")
  defer: removeDir(root)
  let scope = projectMemoryScope("Q-project")
  let hidden = sessionMemoryScope("Q-private")
  let notes = openMemory(root, @[scope, hidden])
  let source = notes.observeMemorySource(scope, "source", "CHECK_VALUE: 41")
  let first = notes.createMemory(scope, "base", "CHECK_VALUE: 41", @[memoryDependency(source)]).card.get()
  let secret = notes.observeMemorySource(hidden, "secret", "PRIVATE_VALUE")
  discard notes.createMemory(hidden, "secret", "PRIVATE_VALUE", @[memoryDependency(secret)])
  let child = startProcess(getAppFilename(), args = @["--reopen", root], options = {poStdErrToStdOut})
  let output = child.outputStream.readAll()
  doAssert child.waitForExit(10000) == 0, output
  child.close()
  doAssert "PASS child reopened" in output
  let shared = openMemory(root, @[scope])
  let derivative = shared.createMemory(scope, "derived", "ARCHIVE: 41", @[memoryDependency(first)]).card.get()
  let transitive = shared.createMemory(scope, "transitive", "ARCHIVE action", @[memoryDependency(derivative)]).card.get()
  let otherSource = shared.observeMemorySource(scope, "other", "INDEPENDENT: true")
  let independent = shared.createMemory(scope, "independent", "INDEPENDENT: true", @[memoryDependency(otherSource)]).card.get()
  let before = shared.memoryContextRequest("CHECK_VALUE", 4096, 128).prepareContext()
  doAssert before.ok and "CHECK_VALUE: 41" in before.text()
  let oldMessages = before.text()
  let oldManifest = $manifestToJson(before.manifest)
  let fresh = shared.observeMemorySource(scope, "source", "CHECK_VALUE: 42")
  for id in ["base", "derived", "transitive"]:
    doAssert shared.readMemory(scope, id).get().state == mcsNeedsReverification
  doAssert shared.readMemory(scope, "independent").get().revision == independent.revision
  doAssert shared.searchMemory().len == 1
  let fixed = shared.updateMemory(scope, "base", first.revision, "CHECK_VALUE: 42", @[memoryDependency(fresh)]).card.get()
  doAssert shared.updateMemory(scope, "base", first.revision, "BAD overwrite", @[memoryDependency(fresh)]).status == mwsStaleRevision
  let after = shared.memoryContextRequest("CHECK_VALUE", 4096, 128).prepareContext()
  doAssert after.ok and "CHECK_VALUE: 42" in after.text() and "CHECK_VALUE: 41" notin after.text()
  doAssert before.text() == oldMessages and $manifestToJson(before.manifest) == oldManifest
  doAssert shared.memoryContextStore().getFragment(first.fragmentId, first.revision, shared.memoryScopes()).status == frsRevisionMismatch
  doAssert shared.readMemory(scope, "base", first.revision).get().text == "CHECK_VALUE: 41"
  # Returned ledgers are detached; a caller mutation cannot modify persisted validity.
  let snapshot = shared.memoryEvidence()
  snapshot.conclusions.clear()
  doAssert shared.memoryEvidence().conclusions.len == 4
  discard shared.withdrawMemory(scope, "base", fixed.revision, "Q retired this observation")
  doAssert shared.readMemory(scope, "base").get().state == mcsWithdrawn
  doAssert shared.searchMemory("CHECK_VALUE").len == 0
  doAssert shared.readMemory(scope, "derived").get().revision == derivative.revision
  doAssert shared.readMemory(scope, "transitive").get().revision == transitive.revision
  doAssert shared.readMemory(scope, "independent").get().state == mcsCurrent
  let history = shared.readMemory(scope, "base", fixed.revision).get()
  doAssert history.text == "CHECK_VALUE: 42" and not history.isCurrentRevision
  echo "PASS memory contracts: restart, grants, CAS, direct/transitive invalidation, detached evidence, immutable snapshots"

main()
