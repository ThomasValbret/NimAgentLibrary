import std/[unittest, os, options, tempfiles, strutils]
import nimagent/memory

suite "Personal memory store":
  setup:
    let storePath = createTempDir("nimagent-pstore-", "") / "personal.json"

  teardown:
    let root = storePath.parentDir
    if dirExists(root): removeDir(root)

  test "preference persists and reloads":
    let store = newPersonalMemoryStore(storePath)
    let id = store.addPersonalMemory(PersonalMemoryRecord(
      kind: mckPreference, scope: csPersonal,
      content: "Je préfère les réponses courtes.",
      tags: @["style"]
    ))
    check id.len > 0
    check fileExists(storePath)
    let reloaded = loadPersonalMemoryStore(storePath)
    check reloaded.records.len == 1
    check reloaded.records[0].content.contains("réponses courtes")

  test "secret never persisted":
    let store = newPersonalMemoryStore(storePath)
    expect ValueError:
      discard store.addPersonalMemory(PersonalMemoryRecord(
        kind: mckSecret, scope: csPersonal, content: "sk-12345"
      ))
    check store.records.len == 0

  test "search respects personal scope":
    let store = newPersonalMemoryStore(storePath)
    discard store.addPersonalMemory(PersonalMemoryRecord(
      kind: mckProjectFact, scope: csProject, content: "Le projet utilise Nim."))
    discard store.addPersonalMemory(PersonalMemoryRecord(
      kind: mckPreference, scope: csPersonal, content: "J'aime Nim."))
    let results = store.searchPersonalMemory("Nim", some(csPersonal))
    check results.len == 1
    check results[0].kind == mckPreference
