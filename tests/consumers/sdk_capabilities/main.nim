## Installed consumer: shared memory/context, specialized entrypoints, no model.
import std/[os, strutils]
import nimagent
import nimagent/providers/openai_compatible
import nimagent/runtime/provider_usage
import nimagent/context/[passages, relations, experience]

static:
  doAssert not declared(newScriptedProvider)
  doAssert compiles(newAgent(skills = nil)) == NimAgentWithSkills
  doAssert compiles(newAgent(tools = [], vectorMemory = nil)) == NimAgentWithRag
  doAssert compiles(newAgent("named", tools = [], skills = nil)) == NimAgentWithSkills
  doAssert compiles(newAgent("named", vectorMemory = nil)) == NimAgentWithRag
  doAssert declared(projectSearchModule) == declared(workspaceModule)
  doAssert declared(projectEditModule) == declared(workModule)

block compatiblePositions:
  # confirmationHandler and forceJson must retain their original positions.
  when NimAgentWithSkills and NimAgentWithRag:
    discard newAgent("legacy", nil, nil, [], defaultConfig(), nil, nil, nil, nil, true, offline = true)
  else:
    discard newAgent("legacy", nil, nil, [], defaultConfig(), nil, nil, true, offline = true)
  when NimAgentWithSkills:
    let manager = newSkillManager()
    doAssert newAgent(skills = manager, offline = true).skills == manager
    doAssert newAgent("named", tools = [], skills = manager, offline = true).skills == manager
  when NimAgentWithRag:
    let vectors = newVectorMemory()
    doAssert newAgent(vectorMemory = vectors, offline = true).vectorMemory == vectors
    doAssert newAgent("named", tools = [], vectorMemory = vectors, offline = true).vectorMemory == vectors

block applicationDefaults:
  # No provider calls, even in the standard profile.
  let implicit = newAgent(offline = true)
  let configured = newAgent(offline = true, config = buildConfig())
  let canonical = newAgent(offline = true, config = applicationConfig())
  let disabled = newAgent(offline = true, config = buildConfig(workspaceTools = false))
  let omitted = newAgent(offline = true, tools = nil, config = applicationConfig())
  let registry = newAgent(offline = true, tools = newToolRegistry())
  let empty = newAgent(offline = true, tools = [], config = buildConfig())
  const available = NimAgentWithWorkspace and NimAgentWithBuiltinTools
  doAssert implicit.config.workspaceTools == available
  doAssert configured.config.workspaceTools == available
  for name in ["workspaceList", "workspaceRead", "workspaceSearch", "workspaceWrite"]:
    doAssert implicit.tools.hasTool(name) == available
    doAssert configured.tools.hasTool(name) == available
    doAssert canonical.tools.hasTool(name) == available
    doAssert omitted.tools.hasTool(name) == available
    doAssert not registry.tools.hasTool(name)
    doAssert not disabled.tools.hasTool(name)
    doAssert not empty.tools.hasTool(name)
  when not available:
    var refused = false
    try:
      discard newAgent(offline = true, config = buildConfig(workspaceTools = true))
    except ValueError as e:
      refused = "Workspace tools unavailable" in e.msg
    doAssert refused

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

let provider = newOpenAIProvider(apiKey = "", model = "fixture", baseUrl = "http://127.0.0.1:1")
let queueDir = "costs-" & NimAgentProfile
let emitter = attachUsageCostsEmitter(provider, "installed-bridge", queueDir = queueDir,
  qaProjection = qpKeepSources)
when NimAgentWithUsageCosts:
  doAssert emitter != nil and emitter.qaProjection == qpKeepSources
  doAssert usageCostsEmitterFromProvider(provider) == emitter
else:
  doAssert emitter == nil
  doAssert usageCostsEmitterFromProvider(provider) == nil
  doAssert not dirExists(queueDir)

echo "PASS installed capabilities: memory, scoped fragments, passages, links, cards; provider usage attachment"
