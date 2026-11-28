## A host composes a document reader from the ordinary agent, corpus and evidence APIs.
## Pass a directory containing a text file with a RETENTION_DAYS=... line. The bundled
## extractive provider reads only the delivered messages and uses no network service.
import std/[json, options, os, sequtils, strutils]
import nimagent
import nimagent/context
import nimagent/context/corpus

type
  Citation = object
    source: string
    excerpt: string
  ExtractiveReader = ref object of LLMProvider

method generate(p: ExtractiveReader, messages: seq[Message], toolsSchema: JsonNode,
                forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  if requestOptions.sendRegistry != nil:
    raiseIfNotReservable(requestOptions.sendRegistry, newProviderSendId("extractive"))
  for message in messages:
    if message.role != Role.User: continue
    var source = ""
    for line in message.content.splitLines():
      if line.startsWith("<untrusted_data ") and " source=\"" in line:
        source = line.split(" source=\"", 1)[1].split('"', 1)[0]
      elif line.startsWith("</untrusted_data>"):
        source = ""
      elif source.len > 0 and ": RETENTION_DAYS=" in line:
        let excerpt = line.split(": ", 1)[1]
        return assistantMsg($(%*{"source": source, "excerpt": excerpt}))
  return assistantMsg($(%*{"source": "", "excerpt": ""}))

proc investigate*(agent: Agent, root: string): EvidenceConclusion =
  let scopes = @["corpus"]
  let deniedSubjects = @["restricted"]
  let question = "Find RETENTION_DAYS and quote its source and exact line."
  let hits = discoverCorpusSourcesByDirectSearch(root, question,
    allowedScopes = scopes, forbiddenDataSubjects = deniedSubjects, limit = 4)
  let ledger = newEvidenceLedger()
  let store = newAutonomousContextStore()
  discard ensureCorpusSourcesIndexed(store, ledger, root, hits.mapIt(it.sourceUri),
    allowedScopes = scopes, forbiddenDataSubjects = deniedSubjects)
  agent.useContext(store, maxContextTokens = 4096, allowedScopes = scopes,
    forbiddenDataSubjects = deniedSubjects, ledger = ledger)

  let cited = waitFor agent.runStructured(Citation, question)
  var finding = EvidenceConclusion(conclusionId: "retention", criterion: question,
    statement: cited.excerpt, status: csInsufficientEvidence)
  if cited.excerpt.len > 0:
    for part in agent.lastContextManifest.get().includedFragments:
      if part.sourceUri != cited.source: continue
      let sent = store.getFragment(part.fragmentId, part.revision, scopes, deniedSubjects,
        startLine = part.startLine, maxLines = part.endLine - part.startLine + 1)
      let proof = EvidenceDependency(fragmentId: part.fragmentId, sourceUri: part.sourceUri,
        requiredRevision: part.revision)
      if sent.status == frsOk and cited.excerpt in sent.content.splitLines() and
          verifyCorpusCitation(root, proof, cited.excerpt, scopes, deniedSubjects).ok:
        finding.status = csSupported
        finding.dependencies = @[proof]
        break
  return ledger.recordConclusion(finding)

when isMainModule:
  if paramCount() != 1:
    quit("Usage: example_corpus_inquiry CORPUS_DIR", 2)
  let agent = newAgent(provider = ExtractiveReader(options: defaultGenerationOptions()), executionMode = emDirect)
  let finding = investigate(agent, paramStr(1))
  echo finding.status, " ", finding.statement
  for dep in finding.dependencies:
    echo dep.sourceUri, "@", dep.requiredRevision
  if finding.status != csSupported: quit(1)
