## A host composes a document reader from the ordinary agent and opt-in citation helpers.
## Pass a directory containing a text file with a RETENTION_DAYS=... line. The bundled
## extractive provider reads only the delivered messages and uses no network service.
import std/[json, os, strutils]
import nimagent
import nimagent/context/citation_compose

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
  let session = openTextCorpus(root, newAutonomousContextStore(), newEvidenceLedger(), @["corpus"], @["restricted"])
  let question = "Find RETENTION_DAYS and quote its source and exact line."
  attachSources(agent, session, discover(session, question, limit = 4).sources, maxContextTokens = 4096)
  let cited = waitFor agent.runStructured(Citation, question)
  let check = verifyPresentedQuote(agent, session, PresentedQuote(source: cited.source, excerpt: cited.excerpt))
  let status = if check.ok: csSupported else: csInsufficientEvidence
  let deps = if check.ok: @[check.proof] else: @[]
  return recordFinding(session, "retention", question, cited.excerpt, status, deps)

when isMainModule:
  if paramCount() != 1:
    quit("Usage: example_corpus_inquiry CORPUS_DIR", 2)
  let agent = newAgent(provider = ExtractiveReader(options: defaultGenerationOptions()), executionMode = emDirect)
  let finding = investigate(agent, paramStr(1))
  echo finding.status, " ", finding.statement
  for dep in finding.dependencies:
    echo dep.sourceUri, "@", dep.requiredRevision
  if finding.status != csSupported: quit(1)
