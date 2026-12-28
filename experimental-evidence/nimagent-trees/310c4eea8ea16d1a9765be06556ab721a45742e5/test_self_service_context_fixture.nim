## Deterministic fixture/oracle controls, never evidence of LLM task quality.
import std/[json, sequtils, strutils, unittest]
import ./self_service_context_fixture

proc answerFor(question: ContextQuestion): string =
  var answer = question.expectedJson.copy()
  answer["sources"] = %question.requiredSources
  $answer

suite "Context documentary workload":
  test "substantial tiers have measured deterministic distinct corpus identities":
    let medium = buildContextFixture(16384)
    let large = buildContextFixture(65536)
    check medium.sourceBytes >= 16384 * 4
    check large.sourceBytes >= 65536 * 4
    check medium.estimatedTokens == (medium.sourceBytes + 3) div 4
    check large.estimatedTokens == (large.sourceBytes + 3) div 4
    check medium.estimatedTokens < 16384 + 2048
    check large.estimatedTokens < 65536 + 2048
    check medium.documents.len < large.documents.len
    check medium.corpusSha256 != large.corpusSha256
    check medium.corpusSha256 == buildContextFixture(16384).corpusSha256
    check medium.corpusSha256 != buildContextFixture(16384, 1).corpusSha256
    check medium.questions[0].expectedJson == large.questions[0].expectedJson
    check medium.questions[1].expectedJson == large.questions[1].expectedJson
    check medium.questions[0].requiredSources == large.questions[0].requiredSources

  test "evidence is linked and spread across the corpus without a gold marker":
    let fixture = buildContextFixture(16384)
    let docs = fixture.documents
    let required = fixture.questions[0].requiredSources
    check docs[0].id == required[0]
    check docs[docs.len div 3].id == required[1]
    check docs[^1].id == required[2]
    check docs[docs.len div 2].id == required[3]
    check docs[(docs.len * 2) div 3].id == required[4]
    let corpus = renderContextDocuments(docs)
    check "gold" notin corpus
    check "expectedJson" notin corpus
    for id in required:
      check docs.anyIt(it.id == id)
    let registry = docs.filterIt(it.id == required[0])[0].text
    check required[1] in registry
    check required[2] in registry
    check required[3] in registry
    check fixture.questions[0].expectedJson["reviewer"].getStr notin registry
    check fixture.questions[0].expectedJson["storage_region"].getStr notin registry
    var changedOracle = fixture
    changedOracle.questions[0].expectedJson = %*{"host_only_marker": "NEVER-SEND-ANSWER-KEY"}
    changedOracle.questions[0].requiredSources = @["NEVER-SEND-GOLD-IDS"]
    check renderContextDocuments(changedOracle.documents) == corpus
    check "NEVER-SEND" notin changedOracle.questions[0].prompt

  test "the source update changes one fact and preserves copies and identities":
    let original = buildContextFixture(16384)
    let originalBytes = renderContextDocuments(original.documents)
    var updated = original
    updated.applyContextUpdate()
    check renderContextDocuments(original.documents) == originalBytes
    check updated.corpusSha256 != original.corpusSha256
    check updated.documents.len == original.documents.len
    check updated.documents.mapIt(it.id) == original.documents.mapIt(it.id)
    check updated.documents.filterIt(it.id == updated.update.id)[0].revision == "2"
    let updatedHash = updated.corpusSha256
    updated.applyContextUpdate()
    check updated.corpusSha256 == updatedHash
    var before = original.questions[0].expectedJson.copy()
    var after = original.questions[2].expectedJson.copy()
    check before["retention_days"] != after["retention_days"]
    before.delete("retention_days")
    after.delete("retention_days")
    check before == after
    check original.questions[0].requiredSources == original.questions[2].requiredSources

  test "small witness and supported tier bounds are explicit":
    let small = buildContextFixture(2048)
    check small.documents.len >= 12
    check small.questions.len == 3
    check small.sourceBytes >= 2048 * 4
    expect ValueError: discard buildContextFixture(8192)
    expect ValueError: discard buildContextFixture(16384, -1)
    expect ValueError: discard buildContextFixture(16384, 10001)

suite "Context quality oracle controls":
  let fixture = buildContextFixture(16384)
  let question = fixture.questions[0]

  test "all three authored answers independently pass facts format and provenance":
    for question in fixture.questions:
      let verdict = contextQualityVerdict(answerFor(question), question)
      check verdict.content and verdict.format and verdict.citations
      check verdict.totalFacts == 7
      check verdict.matchedFacts == verdict.totalFacts

  test "obsolete fact fails quality but is still a complete formatted response":
    let verdict = contextQualityVerdict(answerFor(question), fixture.questions[2])
    check not verdict.content
    check verdict.format and verdict.citations
    check verdict.matchedFacts == verdict.totalFacts - 1

  test "missing evidence and invented source fail provenance independently":
    var answer = parseJson(answerFor(question))
    answer["sources"] = %question.requiredSources[1..^1]
    var verdict = contextQualityVerdict($answer, question)
    check verdict.content and verdict.format
    check not verdict.citations
    answer = parseJson(answerFor(question))
    answer["sources"].add(%"invented-source")
    verdict = contextQualityVerdict($answer, question)
    check verdict.content and verdict.format
    check not verdict.citations
    answer = parseJson(answerFor(question))
    answer["sources"].add(%question.requiredSources[0])
    check not contextQualityVerdict($answer, question).citations

  test "known additional sources are accepted without a fabricated exact list":
    var answer = parseJson(answerFor(question))
    for id in question.allowedSources:
      if id notin question.requiredSources:
        answer["sources"].add(%id)
        break
    let verdict = contextQualityVerdict($answer, question)
    check verdict.content and verdict.format and verdict.citations

  test "extra fields wrong types duplicate keys and prose are not silently accepted":
    var answer = parseJson(answerFor(question))
    answer["unrequested"] = %"ignored factual claim"
    var verdict = contextQualityVerdict($answer, question)
    check verdict.content and verdict.citations
    check not verdict.format
    answer = parseJson(answerFor(question))
    answer["retention_days"] = %($answer["retention_days"].getInt())
    verdict = contextQualityVerdict($answer, question)
    check not verdict.content and not verdict.format
    check not contextQualityVerdict("{\"project\":\"Aster\",\"project\":\"Boreal\"}", question).format
    check not contextQualityVerdict("This policy should probably be correct.", question).content
    check not contextQualityVerdict(repeat('x', 16_385), question).content

  test "nonmatching project answer cannot borrow another dossier's proofs":
    let verdict = contextQualityVerdict(answerFor(fixture.questions[1]), question)
    check not verdict.content
    check not verdict.citations
