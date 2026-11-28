import std/[options, os, sequtils, strutils]
import nimagent
import nimagent/memory

type Witness = ref object of LLMProvider
  calls: int
method generate(p: Witness, messages: seq[Message], toolsSchema: JsonNode,
                forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  doAssert messages.anyIt("COTE_INDEPENDANTE_731" in it.content)
  return assistantMsg("notice validée")

let scope = projectMemoryScope("catalogue")
let notes = openMemory(paramStr(1), @[scope])
let source = notes.observeMemorySource(scope, "fiche-A", "COTE_INDEPENDANTE_731")
let card = notes.createMemory(scope, "fiche", "Classement: COTE_INDEPENDANTE_731",
                              @[memoryDependency(source)]).card.get()
let storage = newFileStorageBackend(paramStr(2), "lecture")
let p = Witness(options: defaultGenerationOptions())
let a = buildAgent("lecteur", AgentOptions(provider: p, storage: storage, executionMode: emDirect,
  config: AgentConfig(enableTracing: false, maxContextTokens: 4096)))
a.useContext(notes.memoryContextStore(), 4096, 256, allowedScopes = notes.memoryScopes())
let reply = waitFor a.runResult("Retrouve le classement de la fiche.")
doAssert reply.status == rsCompleted and reply.text == "notice validée" and p.calls == 1
doAssert a.lastContextManifest.get.includedFragments.anyIt(it.revision == card.revision)
a.session.setFact("run-verifie", reply.runId)
a.session.setFact("entree-verifiee", a.session.entries[^1].messageId)
storage.close()
echo "La mémoire a atteint la requête; la session et le run sont sauvegardés."
