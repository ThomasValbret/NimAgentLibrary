## External consumer. No provider network, framework or application imports.
import std/[json, options, os, sequtils, strutils, tempfiles]
import nimagent
import nimagent/context
import nimagent/context/corpus

type Recorder = ref object of LLMProvider
  query: seq[float]
  sends: seq[seq[Message]]

method getEmbedding(p: Recorder, text: string): Future[seq[float]] {.async.} =
  return p.query

method generate(p: Recorder, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  p.sends.add(messages)
  return assistantMsg("received")

proc qualify() =
  let dir = createTempDir("vector-decision-", "")
  defer: removeDir(dir)
  let p = Recorder(query: @[1.0, 0.0], options: defaultGenerationOptions())
  let original = "The orchid code is OLD-218."
  let current = "The orchid code is NEW-635."
  let digest = computeContentSha256(current)
  # A pre-existing export with duplicate IDs has no retirement flag.
  let path = dir / "editions.json"
  writeFile(path, $(%*{"documents": [
    {"id":"orchid", "text":original, "embedding":[1,0]},
    {"id":"orchid", "text":current, "embedding":[1,0]}]}))
  let index = loadVectorMemoryFromDisk(path)
  index.addPrecomputed("private", "RESTRICTED-387", @[1.0, 0.0], %*{"scope":"private"})
  doAssert index.getDocument("orchid").get.text == current
  doAssert index.getDocument("orchid", computeContentSha256(original)).get.text == original
  doAssert index.searchByVector(p.query).countIt(it.document.id == "orchid") == 1
  let cfg = AgentConfig(maxContextTokens: 8192, ragTopK: 1, enableTracing: false)
  let agent = newAgent("Inquiry", p, config = cfg, executionMode = emDirect,
    systemPrompt = "Use admitted sources.")
  agent.vectorMemory = index
  let primary = newAutonomousContextStore()
  let catalog = primary.putContextSource("catalog", "Orchid catalog CAT-596.")
  agent.replaceContext(primary, 8192, 512)
  let labels = newAutonomousContextStore()
  let label = labels.putContextSource("labels", "Label LABEL-439.", scope = "desk")
  agent.addContextSource("desk", labels, label.fragmentId, required = true, allowedScopes = @["desk"])
  doAssert agent.runSync("Find orchid catalog.").status == rsCompleted
  doAssert p.sends.len == 1
  let manifest = agent.lastContextManifest.get
  doAssert manifest.preparations["sdk:vector"]["status"].getStr == "matched"
  doAssert manifest.ragSourceIds == @["orchid"]
  let wire = p.sends[0]
  for (uri, revision, witness) in [("orchid", digest, current),
      ("catalog", catalog.revision, "CAT-596"), ("labels", label.revision, "LABEL-439")]:
    doAssert manifest.includedFragments.anyIt(it.sourceUri == uri and it.revision == revision)
    doAssert wire.anyIt(it.role == Role.User and witness in it.content and
      ("source=\"" & uri & "\" revision=\"" & revision & "\"") in it.content)
    doAssert not wire.anyIt(it.role == Role.System and witness in it.content)
  doAssert not wire.anyIt(original in it.content or "RESTRICTED-387" in it.content)
  doAssert wire.anyIt(it.role == Role.System and "Use admitted sources." in it.content)

  # Changing only the primary store leaves the named attachment in place.
  agent.replaceContext(newAutonomousContextStore(), 8192, 512)
  p.query = @[0.0, 1.0]
  doAssert agent.runSync("Another search").status == rsCompleted
  let empty = agent.lastContextManifest.get
  doAssert empty.preparations["sdk:vector"]["status"].getStr == "empty"
  doAssert empty.includedFragments.mapIt(it.sourceUri) == @["labels"]
  p.query = @[]
  doAssert agent.runSync("Another search").status == rsCompleted
  doAssert agent.lastContextManifest.get.preparations["sdk:vector"]["status"].getStr == "unavailable"
  doAssert manifest.preparations["sdk:vector"]["status"].getStr == "matched"

  # A cited edition has now been superseded. Require that exact edition.
  discard labels.putContextSource("labels", "Reissued label.", scope = "desk")
  agent.addContextSource("citation", labels, label.fragmentId, revision = label.revision,
    required = true, allowedScopes = @["desk"])
  let before = p.sends.len
  let denied = agent.runSync("Verify the previous citation.")
  doAssert denied.status == rsSuspended and denied.code == "required_contribution_unavailable"
  doAssert p.sends.len == before
  doAssert agent.lastContextManifest.get.omittedFragments.anyIt(it.contributorId == "citation" and
    it.omissionReason == "stale_revision_superseded" and it.revision == label.revision)

  let corpusDir = dir / "corpus"
  let missing = searchCorpusSources(corpusDir, "orchid", allowedScopes = @["corpus"])
  doAssert missing.code == "corpus_root_missing"
  createDir(corpusDir)
  let scanned = searchCorpusSources(corpusDir, "orchid", allowedScopes = @["corpus"])
  doAssert scanned.code == "ok" and scanned.sources.len == 0

  # Replacing a chunked edition retires its old tail as a unit.
  let chunks = newVectorMemory(chunkSize = 64, chunkOverlap = 0)
  p.query = @[1.0, 0.0]
  let longText = "Long archive record. ".repeat(12)
  doAssert (waitFor chunks.ingestText(p, longText, "archive")) > 1
  doAssert (waitFor chunks.ingestText(p, current, "archive")) == 1
  chunks.saveToDisk(path)
  let reopened = loadVectorMemoryFromDisk(path)
  doAssert reopened.searchByVector(p.query).len == 1
  doAssert reopened.getDocument("archive#1").isNone
  doAssert reopened.getDocument("archive#1", computeContentSha256(longText)).isSome
  doAssert reopened.getDocument("archive#0").get.documentRevision == digest

qualify()
echo "Current editions, additive sources, governed data messages, refusal and search outcomes verified."
