## Installed consumer: shared memory/context, specialized entrypoints, no model.
import nimagent
import nimagent/[codezero, deep]
import nimagent/context/[passages, relations, experience]

let backend = newMemoryStorageBackend()
let first = newSession(storage = backend, sessionId = "consumer")
first.setFact("revision", "r1")
first.addOpenQuestion("which passage?")
first.resolveOpenQuestion("which passage?")
let reopened = recoverSession(backend, "consumer")
doAssert reopened.getFact("revision") == "r1"
doAssert reopened.workingMemory.openQuestions.len == 0

let store = newAutonomousContextStore(backend, "consumer")
discard store.putFragment(fragmentId = "doc", sourceUri = "doc.txt", revision = "r1",
  scope = "corpus", content = "intro\nRETENTION_DAYS: 400\n")
let loaded = store.getFragment("doc", allowedScopes = @["corpus"])
doAssert loaded.status == frsOk
doAssert store.getFragment("doc", allowedScopes = @["other"]).status != frsOk
let passage = selectBestPassage(loaded.content,
  ContextSearchQuery(lexicalTerms: "RETENTION_DAYS"), 4)
doAssert passage.found and passage.startLine <= 2
doAssert passage.startLine + passage.lineCount > 2

let links = newLinkRegistry()
discard links.addLink(ContextLink(fromFragmentId: "doc", fromRevision: "r1",
  toFragmentId: "doc", toSourceUri: "doc.txt", toRevision: "r1", kind: clkCitesReference))
links.persistLinkRegistry(backend, "consumer")
doAssert loadLinkRegistry(backend).links.len == 1
let card = ExperienceCard(cardId: "card", repoId: "repo", result: "verified failure")
doAssert cardFromText(cardToText(card)).get().cardId == "card"

let coding = CodeZeroTaskConfig(experienceDir: "")
let research = DeepTaskConfig(selectionPolicy: cspTargetedPassages)
doAssert coding.experienceDir.len == 0
doAssert research.selectionPolicy == cspTargetedPassages
echo "PASS installed capabilities: memory, scoped fragments, passages, links, cards; Code Zero/Deep types"
