import std/[json, options, strutils, unittest, os, tempfiles]
import nimagent
import nimagent/context
import nimagent/context/agent_binding
import nimagent/context/read_recall
import nimagent/cognition
import nimagent/roles/profiles
import nimagent/utils/platform
import ./campaigns/self_service_context_fixture

type CapturingContextProvider = ref object of LLMProvider
  captured: seq[Message]
  calls: int

method generate(p: CapturingContextProvider, messages: seq[Message],
                toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  await sleepAsync(1)
  inc p.calls
  p.captured = messages
  return assistantMsg("fixture response")

type ToolRoundtripContextProvider = ref object of LLMProvider
  captures: seq[seq[Message]]

method generate(p: ToolRoundtripContextProvider, messages: seq[Message],
                toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  p.captures.add(messages)
  if p.captures.len == 1:
    return assistantMsg("", @[ToolCall(id: "refresh-1", name: "refresh", arguments: "{}")])
  return assistantMsg("retention verified")

type DocumentaryReadProvider = ref object of LLMProvider
  captures: seq[seq[Message]]

method generate(p: DocumentaryReadProvider, messages: seq[Message],
                toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  p.captures.add(messages)
  if p.captures.len == 1:
    return assistantMsg("", @[ToolCall(id: "observed-page-1", name: ContextPaginationToolName,
      arguments: $(%*{"fragmentId":"doc-anchor-01", "startLine":150, "maxLines":1}))])
  return assistantMsg("inspection finished")

type SchemaCapturingContextProvider = ref object of LLMProvider
  schemas: seq[JsonNode]

method generate(p: SchemaCapturingContextProvider, messages: seq[Message],
                toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  p.schemas.add(if toolsSchema == nil: nil else: toolsSchema.copy())
  return assistantMsg("selected context accepted")

proc document(value: string): string =
  for i in 1 .. 170:
    result.add(if i == 132: "RETENTION_DAYS: " & value & "\n" else: "Unrelated operational paragraph " & $i & ".\n")

proc prompt(outcome: DecisionContextOutcome): string =
  for message in outcome.messages: result.add(message.content & "\n")

suite "Advisory context reference forecast":
  test "contributor reorder preserves only the existing current ranks":
    var candidates = @[RankedFragmentCandidate(rank:1,pin:PinnedFragmentRequest(fragmentId:"a",revision:"r1")),
      RankedFragmentCandidate(rank:2,pin:PinnedFragmentRequest(fragmentId:"b",revision:"r2"))]
    candidates.applyReferenceForecast(@[ReferenceForecastHint(fragmentId:"b",revision:"r2",probabilityBp:8000,observations:8),
      ReferenceForecastHint(fragmentId:"unknown",revision:"r3",probabilityBp:10000,observations:20)])
    check candidates.len == 2 and candidates[0].pin.fragmentId == "b"
    check candidates[0].rank == 1 and candidates[0].forecasted
    check candidates[1].rank == 2 and not candidates[1].forecasted

  test "exact revision hint reorders ordinary hits but cannot introduce content":
    let store = newAutonomousContextStore()
    let a = store.putContextSource("archive-a", "orbit shared evidence", fragmentId="a")
    let b = store.putContextSource("archive-b", "orbit shared evidence", fragmentId="b")
    discard store.putContextSource("archive-private", "orbit shared secret", scope="private", fragmentId="private")
    var req = contextRequest(store, "orbit", 8192, 256)
    let baseline = prepareContext(req)
    require baseline.ok and baseline.manifest.includedFragments.len == 2
    let first = baseline.manifest.includedFragments[0].fragmentId
    let desired = if first == a.fragmentId: b else: a
    req.referenceForecast = @[ReferenceForecastHint(fragmentId:desired.fragmentId,
      revision:desired.revision, probabilityBp:9000, observations:5),
      ReferenceForecastHint(fragmentId:"private",revision:desired.revision,probabilityBp:10000,observations:10)]
    let ranked = prepareContext(req)
    require ranked.ok and ranked.manifest.includedFragments.len == 2
    check ranked.manifest.includedFragments[0].fragmentId == desired.fragmentId
    check "reference_forecast" in ranked.manifest.includedFragments[0].selectionReason
    check "secret" notin prompt(ranked)
    req.referenceForecast[0].revision = "old"
    let stale = prepareContext(req)
    check stale.manifest.includedFragments[0].fragmentId == first
    req.referenceForecast[0].revision = desired.revision
    req.referenceForecast[0].observations = 4
    check prepareContext(req).manifest.includedFragments[0].fragmentId == first

suite "Documentary observation feedback (C03)":
  test "actual tool read becomes a current range and a reference expansion anchor":
    let store = newAutonomousContextStore()
    var text = ""
    for i in 1..200:
      text.add(if i == 150: "Inspected evidence at line 150; reference doc-linked-02.\n"
        else: "Padding paragraph " & $i & ".\n")
    let original = store.putContextSource("archive-anchor", text, fragmentId="doc-anchor-01")
    let linked = store.putContextSource("archive-linked", "Independent supporting evidence.",
      fragmentId="doc-linked-02")
    let ledger = newEvidenceLedger()
    let provider = DocumentaryReadProvider(options: defaultGenerationOptions())
    let agent = newAgent(provider=provider,
      config=AgentConfig(enableTracing:false, maxContextTokens:8192))
    agent.tools.registerContextPaginationTool(store, proc(): seq[string] = @["context"])
    agent.useContext(store, 8192, 256, ledger=ledger)
    let reply = agent.runSync("ORBITAL_KEY")
    check reply.status == rsCompleted
    require provider.captures.len == 2
    require agent.lastContextManifest.isSome
    var first, second = ""
    for m in provider.captures[0]: first.add(m.content & "\n")
    for m in provider.captures[1]: second.add(m.content & "\n")
    check "Inspected evidence at line 150" notin first
    check "Independent supporting evidence" in second
    var sawRange, sawLinked = false
    for f in agent.lastContextManifest.get().includedFragments:
      if f.fragmentId == original.fragmentId:
        sawRange = f.revision == original.revision and f.startLine == 150 and
          f.endLine == 150 and "observed_read" in f.selectionReason
      if f.fragmentId == linked.fragmentId:
        sawLinked = f.revision == linked.revision and "linked_reference" in f.selectionReason
    check sawRange
    check sawLinked

    let turn = agent.session.entries[^1].turnId
    let recalled = collectContextReads(agent.session, agent.journal, store, "ORBITAL_KEY",
      turn, @["context"], @[])
    require recalled.len == 1
    check recalled[0].sameTurn
    check recalled[0].startLine == 150
    check recalled[0].endLine == 150
    check recalled[0].actionId.len > 0
    let conclusion = ledger.recordConclusion(EvidenceConclusion(conclusionId:"observed-fact",
      statement:"Previously inspected witness",status:csSupported,
      dependencies: @[EvidenceDependency(fragmentId:original.fragmentId,
        sourceUri:original.sourceUri,requiredRevision:original.revision)]))
    check conclusion.status == csSupported
    discard ledger.observeSourceRevision(linked)
    let unrelated = ledger.recordConclusion(EvidenceConclusion(conclusionId:"independent-fact",
      statement:"Independent witness",status:csSupported,
      dependencies: @[EvidenceDependency(fragmentId:linked.fragmentId,
        sourceUri:linked.sourceUri,requiredRevision:linked.revision)]))
    check unrelated.status == csSupported
    discard agent.session.recordSummary("Previous witness",
      @[agent.session.entries[^1].messageId],@[turn],
      sourceRefs = @[SummarySourceRef(sourceUri:original.sourceUri,
        revision:original.revision,fragmentId:original.fragmentId)])
    check collectContextReads(agent.session, agent.journal, store, "ORBITAL_KEY",
      turn, @["private"], @[]).len == 0

    # Reconstruct the projection from the existing persisted records, not an
    # in-memory observation cache. No model or tool dispatch during recovery.
    let recoveredSession = recoverSession(storage=agent.storage, sessionId=agent.session.sessionId)
    let recoveredJournal = recoverJournal(agent.session.sessionId, agent.storage)
    check collectContextReads(recoveredSession, recoveredJournal, store, "ORBITAL_KEY",
      turn, @["context"], @[]) == recalled

    # A new unrelated question does not drag in a previously inspected source.
    discard agent.session.appendMessage(userMsg("UNRELATED_KEY"))
    check agent.contextRequestFactory(agent).searchQuery.observedReads.len == 0
    # An explicit reference in a later question recalls the current version,
    # never the coordinates or payload of the obsolete read.
    let updated = store.putContextSource("archive-anchor", "Current revision witness.",
      fragmentId=original.fragmentId)
    discard agent.session.appendMessage(userMsg("Inspect doc-anchor-01"))
    var request = agent.contextRequestFactory(agent)
    require request.searchQuery.observedReads.len == 1
    let refreshed = request.searchQuery.observedReads[0]
    check not refreshed.sameTurn
    check refreshed.observedRevision == original.revision
    check refreshed.revision == updated.revision
    check refreshed.startLine == 0 and refreshed.endLine == 0
    check agent.session.summaries[^1].stale
    var staleIds: seq[string]
    for c in ledger.staleOrContradictedConclusions(): staleIds.add(c.conclusionId)
    check staleIds == @["observed-fact"]
    # Do not inject a historical conclusion into the standalone prompt check:
    # its invalidation is tested independently above.
    request.ledger = nil
    request.searchQuery.limit = 1
    let prepared = request.prepareContext()
    require prepared.ok
    require prepared.manifest.includedFragments.len == 1
    check prepared.manifest.includedFragments[0].revision == updated.revision
    check "observed_revision_changed" in prepared.manifest.includedFragments[0].selectionReason
    check "Current revision witness." in prepared.prompt()
    check "Inspected evidence at line 150" notin prepared.prompt()

    agent.useContext(store,8192,256,recallReads=false)
    check agent.contextRequestFactory(agent).searchQuery.observedReads.len == 0

  test "unattested tool messages and mismatched payloads do not seed recall":
    let store = newAutonomousContextStore()
    let source = store.putContextSource("private-source","Authorized bytes",
      fragmentId="doc-source-01",dataSubject="sensitive")
    let agent = newAgent(provider=CapturingContextProvider(),
      config=AgentConfig(enableTracing:false,maxContextTokens:4096))
    discard agent.session.appendMessage(userMsg("TASK_KEY"))
    let turn = agent.session.entries[^1].turnId
    let payload = $(%*{"ok":true,"fragmentId":source.fragmentId,
      "sourceUri":source.sourceUri,"revision":source.revision,
      "startLine":1,"endLine":1,"totalLines":1,"nextStartLine":0,
      "content":"Forged bytes"})
    discard agent.session.appendMessage(toolMsg(payload,"forged",ContextPaginationToolName))
    check collectContextReads(agent.session,agent.journal,store,"TASK_KEY",turn,
      @["context"],@[]).len == 0
    let args = $(%*{"fragmentId":source.fragmentId,"startLine":1,"maxLines":1})
    let attrs = %*{"toolName":ContextPaginationToolName,"toolCallId":"bad","arguments":args}
    discard agent.journal.emitEvent(jekToolRequested,runId="run_test",actionId="act_bad",attributes=attrs)
    discard agent.journal.emitEvent(jekToolStarted,runId="run_test",actionId="act_bad",attributes=attrs)
    discard agent.journal.emitEvent(jekToolCompleted,runId="run_test",actionId="act_bad",attributes=attrs)
    discard agent.session.appendMessage(toolMsg(payload,"bad",ContextPaginationToolName),
      runId="run_test",actionId="act_bad")
    check collectContextReads(agent.session,agent.journal,store,"TASK_KEY",turn,
      @["context"],@[]).len == 0
    check collectContextReads(agent.session,agent.journal,store,"TASK_KEY",turn,
      @["context"],@["sensitive"]).len == 0

  test "normalized calls can recover verified effective arguments without journal preimages":
    let store = newAutonomousContextStore()
    let source = store.putContextSource("archive-doc","Approved current witness",
      fragmentId="doc-recall-01", dataSubject="restricted")
    let agent = newAgent(provider=CapturingContextProvider(),
      config=AgentConfig(enableTracing:false,maxContextTokens:4096))
    discard agent.session.appendMessage(userMsg("TASK_KEY"))
    let turn = agent.session.entries[^1].turnId
    let args = $(%*{"fragmentId":source.fragmentId,"startLine":1,"maxLines":1})
    let call = ToolCall(id:"normalized-1",name:ContextPaginationToolName,arguments:args)
    let request = agent.session.appendMessage(assistantMsg("",@[call]))
    let receipt = $(%*{"ok":true,"fragmentId":source.fragmentId,
      "sourceUri":source.sourceUri,"revision":source.revision,
      "startLine":1,"endLine":1,"totalLines":1,"nextStartLine":0,
      "content":"Approved current witness"})
    let attrs = %*{"toolName":ContextPaginationToolName,"toolCallId":call.id,
      "sessionMessageId":request.messageId,"callIndex":0,
      "argumentsSha256":computeContentSha256(args)}
    discard agent.journal.emitEvent(jekToolRequested,runId="run_normalized",actionId="act_normalized",attributes=attrs)
    discard agent.journal.emitEvent(jekToolStarted,runId="run_normalized",actionId="act_normalized",attributes=attrs)
    discard agent.journal.emitEvent(jekToolCompleted,runId="run_normalized",actionId="act_normalized",attributes=attrs)
    discard agent.session.appendMessage(toolMsg(receipt,call.id,ContextPaginationToolName),
      runId="run_normalized",actionId="act_normalized")
    let recalled = collectContextReads(agent.session,agent.journal,store,"TASK_KEY",turn,
      @["context"],@[])
    require recalled.len == 1
    check recalled[0].actionId == "act_normalized"
    check collectContextReads(agent.session,agent.journal,store,"TASK_KEY",turn,
      @["context"],@["restricted"]).len == 0
    # Corrupted hash must not recover arguments from the assistant entry.
    let badAttrs = attrs.copy()
    badAttrs["argumentsSha256"] = %"wrong"
    discard agent.journal.emitEvent(jekToolRequested,runId="run_normalized",actionId="act_bad_hash",attributes=badAttrs)
    discard agent.journal.emitEvent(jekToolStarted,runId="run_normalized",actionId="act_bad_hash",attributes=badAttrs)
    discard agent.journal.emitEvent(jekToolCompleted,runId="run_normalized",actionId="act_bad_hash",attributes=badAttrs)
    discard agent.session.appendMessage(toolMsg(receipt,call.id,ContextPaginationToolName),
      runId="run_normalized",actionId="act_bad_hash")
    let after = collectContextReads(agent.session,agent.journal,store,"TASK_KEY",turn,
      @["context"],@[])
    check after == recalled

suite "Relevance and explicit reference coverage (C01-C02)":
  test "exact compound identifier beats generic overlap and prefix collision":
    let store = newAutonomousContextStore()
    discard store.putContextSource("registry", "Project Aster-001 registry", fragmentId="doc-anchor")
    for i in 0..<40:
      discard store.putContextSource("other-" & $i,
        "Aster-0010 project retention reviewer archive approved policy", fragmentId="doc-other-" & $i)
    let query = ContextSearchQuery(lexicalTerms:"Aster-001 project retention reviewer archive approved policy",
      relevanceAware:true, limit:1)
    let hits = store.searchCandidates(query, @["context"])
    require hits.len == 1
    check hits[0].meta.fragmentId == "doc-anchor"
    check hits[0].exactIdentifiers == @["aster-001"]

  test "five required current sources at both corpus sizes without oracle input":
    for target in [16384, 65536]:
      for seed in [0, 17]:
        var fixture = buildContextFixture(target, seed)
        let store = newAutonomousContextStore()
        for doc in fixture.documents:
          discard store.putContextSource("campaign-context://" & doc.id,
            renderContextDocuments([doc]), fragmentId=doc.id)
        for i in 0..<fixture.questions.len:
          if i == 2:
            fixture.applyContextUpdate()
            discard store.putContextSource("campaign-context://" & fixture.update.id,
              renderContextDocuments([fixture.update]), fragmentId=fixture.update.id)
          let question = fixture.questions[i]
          var req = store.contextRequest(question.prompt, 98304, 2048)
          req.searchQuery.relevanceAware = true
          req.searchQuery.referenceHops = 2
          req.searchQuery.limit = 32
          let outcome = req.prepareContext()
          checkpoint question.id & " tier=" & $target & " seed=" & $seed
          require outcome.ok
          var ids: seq[string]
          for frag in outcome.manifest.includedFragments:
            ids.add(frag.fragmentId)
          for id in question.requiredSources: check id in ids
          check ids.len <= 32
          if i == 2:
            check fixture.update.text in outcome.prompt()

suite "Public relevant context API":
  test "independent axes receive a fair chance within the same retrieval limit":
    let store = newAutonomousContextStore()
    discard store.putContextSource("alpha-a", "ALPHA_KEY ALPHA_SECOND alpha result")
    discard store.putContextSource("alpha-b", "ALPHA_KEY ALPHA_SECOND another result")
    discard store.putContextSource("beta", "BETA_KEY beta result")
    discard store.putContextSource("secret", "BETA_KEY SECRET_WITNESS", scope="private")
    var baseline = store.contextRequest("ALPHA_KEY ALPHA_SECOND BETA_KEY", 4096, 256)
    baseline.searchQuery.limit = 2
    let flat = baseline.prepareContext()
    check flat.ok
    check "BETA_KEY beta result" notin flat.prompt()
    var balanced = baseline
    balanced.queryFacets = @["ALPHA_KEY ALPHA_SECOND", "BETA_KEY"]
    let projected = balanced.prepareContext()
    check projected.ok
    check "ALPHA_KEY ALPHA_SECOND" in projected.prompt()
    check "BETA_KEY beta result" in projected.prompt()
    check "SECRET_WITNESS" notin projected.prompt()
    check projected.manifest.includedFragments.len == 2
    check projected.manifest.facetSearch["axes"][0]["admitted"].getInt == 1
    check projected.manifest.facetSearch["axes"][1]["admitted"].getInt == 1
    check manifestFromJson(manifestToJson(projected.manifest)).facetSearch == projected.manifest.facetSearch
    check projected.manifest.estimatedPromptTokens <= projected.manifest.usableInputBudget

  test "distinct distant passages of the same revision and negative recall are retained":
    let store = newAutonomousContextStore()
    var text = ""
    for i in 1..200:
      text.add(if i == 20: "AXIS_FIRST: exact first witness\n"
        elif i == 175: "AXIS_SECOND: exact second witness\n"
        else: "unrelated filler line\n")
    discard store.putContextSource("report", text)
    let request = store.contextRequest("AXIS_FIRST AXIS_SECOND", 8192, 256,
      facets = @["AXIS_FIRST", "AXIS_SECOND", "MISSING_WITNESS"])
    let projected = request.prepareContext()
    check projected.ok
    check "AXIS_FIRST: exact first witness" in projected.prompt()
    check "AXIS_SECOND: exact second witness" in projected.prompt()
    check projected.manifest.includedFragments.len == 2
    check projected.manifest.facetSearch["axes"][2]["returned"].getInt == 0
    check projected.manifest.facetSearch["axes"][2]["admitted"].getInt == 0
    check questionFacets("One question? A subsequent instruction.").len == 0
    check questionFacets("ALPHA_KEY? BETA_KEY?") == @["ALPHA_KEY", "BETA_KEY"]
    expect ValueError: discard validateQueryFacets(@["a","b","c","d","e","f","g"])

  test "ordinary agent binding decomposes explicit multiple questions without another inference":
    let store = newAutonomousContextStore()
    discard store.putContextSource("first", "AXIS_FIRST: unique first witness")
    discard store.putContextSource("second", "AXIS_SECOND: unique second witness")
    let provider = CapturingContextProvider()
    let agent = newAgent(provider = provider, config = AgentConfig(enableTracing:false,maxContextTokens:4096))
    agent.useContext(store,3072,256)
    let reply = agent.runSync("AXIS_FIRST? AXIS_SECOND?")
    check reply.status == rsCompleted
    var transmitted = ""
    for message in provider.captured: transmitted.add(message.content & "\n")
    check "AXIS_FIRST? AXIS_SECOND?" in transmitted
    check "unique first witness" in transmitted
    check "unique second witness" in transmitted
    require agent.lastContextManifest.isSome
    check agent.lastContextManifest.get().facetSearch["axes"].len == 3

  test "local calibrated context exposes only supplied excerpts and constraints":
    let request = localCalibratedContextRequest(
      [LocalCalibratedExcerpt(id: "patch:fn", text: "proc add(a, b: int): int = a - b\n")],
      "Propose one micro-patch that fixes the return expression.",
      1024,
      constraints = ["Keep the signature", "Return only the new function body"],
      options = ["a + b", "a - b"],
      outputFormat = "single Nim statement")
    check request.allowedScopes == @["local_calibrated"]
    check request.store != nil
    let prepared = request.prepareContext()
    check prepared.ok
    let prompt = prepared.prompt()
    check "proc add(a, b: int): int = a - b" in prompt
    check "Keep the signature" in prompt
    check "a + b" in prompt
    check "single Nim statement" in prompt
    check prepared.manifest.includedFragments.len == 1
    check prepared.manifest.includedFragments[0].sourceUri == "patch:fn"

  test "late evidence, revisions and prepared snapshots use the shared store":
    let store = newAutonomousContextStore()
    let ledger = newEvidenceLedger()
    let first = store.putContextSource("handbook.md", document("400"), ledger = ledger)
    discard ledger.recordConclusion(EvidenceConclusion(
      conclusionId: "retention", criterion: "value", statement: "Retention is 400 days",
      status: csSupported, dependencies: @[EvidenceDependency(fragmentId: first.fragmentId,
        sourceUri: first.sourceUri, requiredRevision: first.revision)]))
    let request = store.contextRequest("What is RETENTION_DAYS?", 3072, ledger = ledger)
    let before = request.prepareContext()
    let repeated = request.prepareContext()
    check before.ok and repeated.ok
    check repeated.prompt() == before.prompt()
    check repeated.manifest.includedFragments == before.manifest.includedFragments
    check repeated.manifest.estimatedPromptTokens == before.manifest.estimatedPromptTokens
    check "RETENTION_DAYS: 400" in before.prompt()
    check before.manifest.includedFragments.len == 1
    check before.manifest.includedFragments[0].startLine > 60
    check before.manifest.includedFragments[0].revision == first.revision
    let snapshot = before.prompt()
    let manifest = $manifestToJson(before.manifest)
    let provider = CapturingContextProvider()
    let pending = provider.generate(before.messages)
    let second = store.putContextSource("handbook.md", document("180"), ledger = ledger)
    let after = request.prepareContext()
    check after.ok
    discard waitFor pending
    check "RETENTION_DAYS: 400" in provider.captured[^1].content
    check "RETENTION_DAYS: 180" notin provider.captured[^1].content
    check "retention" in after.manifest.staleConclusionIds
    check first.revision != second.revision
    check "RETENTION_DAYS: 180" in after.prompt()
    check "RETENTION_DAYS: 400" notin after.prompt()
    check after.manifest.includedFragments[0].revision == second.revision
    check before.prompt() == snapshot
    check $manifestToJson(before.manifest) == manifest
    let historical = store.getFragment(first.fragmentId, revision = first.revision, allowedScopes = @["context"])
    check historical.status == frsOk
    check "RETENTION_DAYS: 400" in historical.content

  test "budget accounts for messages, envelopes and selected tool schemas":
    let store = newAutonomousContextStore()
    for i in 0 .. 6:
      discard store.putContextSource("source-" & $i, document($(400 + i)))
    let schema = %*[{"type": "function", "function": {"name": "inspect", "description": "Inspect a source", "parameters": {"type": "object"}}}]
    let prepared = store.contextRequest("RETENTION_DAYS", 2048, 256).prepareContext(toolsSchema = schema)
    check prepared.ok
    var actualEstimate = estimateTextTokens(nil, $prepared.toolsSchema)
    for message in prepared.messages:
      actualEstimate += estimateMessageTokens(nil, message)
    check prepared.manifest.estimatedPromptTokens == actualEstimate
    check actualEstimate <= prepared.manifest.usableInputBudget
    check prepared.manifest.estimatedPromptTokens + prepared.manifest.reservedOutputTokens <= prepared.manifest.maxContextTokens
    check prepared.manifest.toolsSchemaTokens > 0
    check prepared.manifest.includedFragments.len > 0
    check prepared.manifest.omittedFragments.len > 0
    for omission in prepared.manifest.omittedFragments:
      check omission.omissionReason.len > 0
    schema[0]["function"]["name"] = %"changed_after_preparation"
    check prepared.toolsSchema[0]["function"]["name"].getStr() == "inspect"

  test "authorization, explicit failure and invalid inputs remain inspectable":
    let store = newAutonomousContextStore()
    discard store.putContextSource("public", "RETENTION_DAYS: 400")
    discard store.putContextSource("unrelated", "Meal service opens at noon.")
    discard store.putContextSource("private", "PRIVATE_WITNESS RETENTION_DAYS: 999", scope = "private")
    discard store.putContextSource("subject", "SUBJECT_WITNESS RETENTION_DAYS: 888", dataSubject = "restricted")
    let prepared = store.contextRequest("RETENTION_DAYS", 2048, forbiddenDataSubjects = @["restricted"]).prepareContext()
    check prepared.ok
    check "PRIVATE_WITNESS" notin prepared.prompt()
    check "SUBJECT_WITNESS" notin prepared.prompt()
    check prepared.manifest.includedFragments.len == 1
    var explainedIrrelevance = false
    for omission in prepared.manifest.omittedFragments:
      if omission.sourceUri == "unrelated":
        check omission.omissionReason == "not_selected_by_query_or_limit"
        explainedIrrelevance = true
    check explainedIrrelevance
    let tiny = store.contextRequest("RETENTION_DAYS", 64, 8).prepareContext()
    check not tiny.ok
    check tiny.messages.len == 0
    check tiny.failureCode == IndispensableBudgetExceededCode
    check tiny.manifest.budgetFailureCode == tiny.failureCode
    expect ValueError: discard store.contextRequest("x", 0)
    expect ValueError: discard store.contextRequest("x", 128, 128)

  test "serialized section overhead cannot silently exceed a boundary budget":
    let store = newAutonomousContextStore()
    for n in 1 .. 7:
      var content = ""
      for i in 1 .. 170:
        content.add(if i == 132: "RETENTION_DAYS: " & $n & "\n" else: "paragraph unrelated enough " & $i & "\n")
      discard store.putContextSource($n, content)
    let prepared = store.contextRequest("RETENTION_DAYS", 1020, 256).prepareContext()
    if prepared.ok:
      check prepared.manifest.estimatedPromptTokens <= prepared.manifest.usableInputBudget
    else:
      check prepared.messages.len == 0
      check prepared.failureCode.len > 0

  test "ordinary agent refreshes context across a tool roundtrip and preserves history":
    let store = newAutonomousContextStore()
    let original = store.putContextSource("handbook.md", document("400"))
    var refreshes = 0
    let refresh = Tool(name: "refresh", description: "Refresh the authorized source",
      schema: %*{"type": "object", "properties": {}},
      securityLevel: secStandard, permissions: {tpSafe, tpNoNetwork},
      action: proc(args: JsonNode): Future[string] {.async.} =
        inc refreshes
        discard store.putContextSource("handbook.md", document("180"))
        return "source refreshed")
    var options = defaultGenerationOptions()
    options.maxTokens = some(256)
    let provider = ToolRoundtripContextProvider(options: options)
    let agent = newAgent(provider = provider, tools = [refresh],
      config = AgentConfig(enableTracing: false, maxContextTokens: 4096))
    agent.useContext(store, 3072, 256)
    let reply = agent.runSync("What is RETENTION_DAYS? Refresh before concluding.")
    check reply.status == rsCompleted
    check refreshes == 1
    check provider.captures.len == 2
    var before = ""
    var after = ""
    for message in provider.captures[0]: before.add(message.content & "\n")
    for message in provider.captures[1]: after.add(message.content & "\n")
    check "RETENTION_DAYS: 400" in before
    check "RETENTION_DAYS: 180" notin before
    check "RETENTION_DAYS: 180" in after
    check "RETENTION_DAYS: 400" notin after
    var toolReplyKept = false
    for message in provider.captures[1]:
      if message.role == Role.Tool and message.toolCallId == "refresh-1":
        check message.content == "source refreshed"
        toolReplyKept = true
    check toolReplyKept
    check agent.lastContextManifest.isSome
    check agent.lastContextManifest.get().selectedMessageIds.len > 0
    check agent.lastContextManifest.get().estimatedPromptTokens <=
      agent.lastContextManifest.get().usableInputBudget
    let manifests = agent.storage.listRecords({srkContextManifest})
    check manifests.len == 2 # Only final requests, not intermediate history projections.
    check manifests[0].payload["includedFragments"][0]["revision"].getStr() == original.revision
    check manifests[1].payload["includedFragments"][0]["revision"].getStr() != original.revision
    discard store.putContextSource("recovery.md", "RTO_SECONDS: 45")
    let nextReply = agent.runSync("What is RTO_SECONDS?")
    check nextReply.status == rsCompleted
    check provider.captures.len == 3
    check agent.lastContextManifest.get().includedFragments.len == 1
    check agent.lastContextManifest.get().includedFragments[0].sourceUri == "recovery.md"

  test "irrelevant tool schemas do not exhaust the generic history budget before selection":
    let store = newAutonomousContextStore()
    discard store.putContextSource("source", "RETENTION_DAYS: 400")
    var request = store.contextRequest("RETENTION_DAYS", 2048, 128)
    request.relevantToolNames = @["small"]
    let small = Tool(name: "small", description: "small", schema: %*{
      "type": "object", "properties": {}}, securityLevel: secStandard, permissions: {tpSafe},
      action: proc(args: JsonNode): Future[string] {.async.} = return "ok")
    let huge = Tool(name: "irrelevant", description: repeat("heavy schema description ", 2000),
      schema: %*{"type": "object", "properties": {}}, securityLevel: secStandard,
      permissions: {tpSafe}, action: proc(args: JsonNode): Future[string] {.async.} = return "ok")
    var options = defaultGenerationOptions()
    options.maxTokens = some(128)
    let provider = SchemaCapturingContextProvider(options: options)
    let agent = newAgent(provider = provider, tools = [small, huge],
      config = AgentConfig(enableTracing: false, maxContextTokens: 2048))
    let prepared = request.prepareContext(toolsSchema = agent.getEffectiveToolsSchema(), provider = provider)
    check prepared.ok
    agent.contextRequestFactory = proc(active: Agent): DecisionContextRequest = request
    let reply = agent.runSync("RETENTION_DAYS")
    check reply.status == rsCompleted
    check provider.schemas.len == 1
    if provider.schemas.len == 1:
      check provider.schemas[0].len == 1
      check provider.schemas[0][0]["function"]["name"].getStr() == "small"
    check agent.lastContextManifest.isSome
    if agent.lastContextManifest.isSome:
      let manifest = agent.lastContextManifest.get()
      check manifest.selectedToolNames == @["small"]
      check manifest.omittedToolNames == @["irrelevant"]
      check manifest.estimatedPromptTokens <= manifest.usableInputBudget

  test "optional completed dialogue yields to live evidence without changing retained history":
    # Cover both starvation (ok but no fragment) and false indispensable failure.
    # Absolute fillers follow content-class-v2 (~(len+4)/5); v1 pads 1625/1725 no longer
    # pressure usableInputBudget=1920 after E4. Scale ≈5/3 keeps the same two regimes.
    for repetitions in [2700, 2900]:
      let store = newAutonomousContextStore()
      discard store.putContextSource("source", "RETENTION_DAYS: 400")
      var options = defaultGenerationOptions()
      options.maxTokens = some(128)
      let provider = CapturingContextProvider(options: options)
      var cfg = AgentConfig(enableTracing: false, maxContextTokens: 2048)
      cfg.contextBudget.compactionTriggerRatio = 1.0
      let agent = newAgent(provider = provider, config = cfg)
      let oldText = "OLD_COMPLETED_TURN_WITNESS " & repeat("old ", repetitions)
      let oldUser = agent.session.appendMessage(userMsg(oldText))
      let oldAssistant = agent.session.appendMessage(assistantMsg("old completed answer"))
      var preparations = 0
      agent.contextRequestFactory = proc(active: Agent): DecisionContextRequest =
        inc preparations
        store.contextRequest("What is RETENTION_DAYS?", 2048, 128)
      let reply = agent.runSync("What is RETENTION_DAYS?")
      check reply.status == rsCompleted
      check preparations == 1
      var transmitted = ""
      for message in provider.captured: transmitted.add(message.content & "\n")
      check "RETENTION_DAYS: 400" in transmitted
      check "What is RETENTION_DAYS?" in transmitted
      check "OLD_COMPLETED_TURN_WITNESS" notin transmitted
      check agent.lastContextManifest.isSome
      if agent.lastContextManifest.isSome:
        let manifest = agent.lastContextManifest.get()
        check manifest.includedFragments.len == 1
        check oldUser.turnId in manifest.omittedTurnIds
        check oldUser.messageId notin manifest.selectedMessageIds
        check oldAssistant.messageId notin manifest.selectedMessageIds
        var counted = 0
        for message in provider.captured: counted += estimateMessageTokens(provider, message)
        check counted == manifest.estimatedPromptTokens
        check counted <= manifest.usableInputBudget
      var oldUserRetained = false
      var oldAssistantRetained = false
      for entry in agent.session.entries:
        if entry.messageId == oldUser.messageId:
          check entry.message.content == oldText
          oldUserRetained = true
        if entry.messageId == oldAssistant.messageId:
          check entry.message.content == "old completed answer"
          oldAssistantRetained = true
      check oldUserRetained and oldAssistantRetained
      let manifests = agent.storage.listRecords({srkContextManifest})
      check manifests.len == 1 # Only the final prepared request, not failed retries.
      if manifests.len == 1 and agent.lastContextManifest.isSome:
        check manifests[0].payload["manifestId"].getStr() == agent.lastContextManifest.get().manifestId
        check manifests[0].payload["includedFragments"].len == 1

suite "Optional generic cognition":
  test "host catalogue is discriminating and has a zero-call direct fallback":
    let policy = defaultCognitivePolicy()
    for kind in CognitiveMethod:
      let spec = cognitiveSpec(kind)
      check spec.trigger.len > 0 and spec.inputs.len > 0 and spec.steps.len > 0
      check spec.resultContract.len > 0 and spec.stop.len > 0 and spec.fallback.len > 0
      check spec.extraInferences == 0
    check chooseCognition(policy,CognitiveInput(task:"Hello")).primary == cgmDirect
    check chooseCognition(policy,CognitiveInput(task:"Compare competing hypotheses")).primary == cgmAbduction
    check chooseCognition(policy,CognitiveInput(task:"Research the missing sources")).primary == cgmResearch
    check chooseCognition(policy,CognitiveInput(task:"Summarize findings",blocked:true)).primary == cgmCritique
    check chooseCognition(policy,CognitiveInput(task:"Verify the result")).primary == cgmVerification
    let restricted = CognitivePolicy(allowed:{cgmDirect})
    let refused = chooseCognition(restricted,CognitiveInput(task:"Research missing evidence",afterObservation:true))
    check refused.primary == cgmDirect and refused.reason == cgrRestricted and not refused.review
    expect ValueError: discard chooseCognition(CognitivePolicy(),CognitiveInput())

  test "constructor composition is optional, independent and headless":
    let cfg = buildConfig(interfaceEnabled = false, workspaceTools = false,
      modules = [cognitionModule()])
    let first = newAgent(offline = true, config = cfg)
    let second = buildAgent("explicit", AgentOptions(offline: true, config: cfg))
    let role = newAgent(offline = true,
      config = roleConfig(documentalist, modules = [cognitionModule()]))
    let plain = newAgent(offline = true, config = defaultConfig())
    check first.hasCognition() and second.hasCognition() and role.hasCognition()
    check not plain.hasCognition()
    check not first.allowsControl(cmInteractive)
    check not first.allowsControl(cmArguments)
    check first.tools.getToolsSchema() == nil
    first.detachCognition()
    check not first.hasCognition() and second.hasCognition()
    expect ValueError: discard cognitionModule(CognitivePolicy())
    expect ValueError:
      discard newAgent(offline = true, config = buildConfig(interfaceEnabled = false,
        workspaceTools = false, modules = [cognitionModule(), cognitionModule()]))

  test "simple request takes one ordinary inference and no method guidance":
    let provider = CapturingContextProvider()
    var cfg = buildConfig(interfaceEnabled = false, workspaceTools = false,
      modules = [cognitionModule()])
    cfg.maxContextTokens = 4096
    cfg.maxProviderSends = 1
    let agent = newAgent(provider = provider, config = cfg)
    check agent.runSync("Hello").status == rsCompleted
    check provider.calls == 1
    require agent.lastContextManifest.isSome
    check agent.lastContextManifest.get().cognition["primary"].getStr == "direct"
    for message in provider.captured:
      check "[ADVISORY COGNITIVE METHOD]" notin message.content

  test "same agent and budget, optional cognitive guidance reaches actual inference":
    let provider = CapturingContextProvider()
    var cfg = buildConfig(interfaceEnabled = false, workspaceTools = false,
      modules = [cognitionModule(classifier = proc(input: CognitiveInput): CognitiveSignals =
        CognitiveSignals(rulesGiven:true))])
    cfg.maxContextTokens = 4096
    let agent = buildAgent("cognitive", AgentOptions(provider: provider, config: cfg))
    check agent.runSync("Apply this rule to the given premise.").status == rsCompleted
    var sent = ""
    for message in provider.captured: sent.add(message.content & "\n")
    check "Selected method: deduction" in sent
    require agent.lastContextManifest.isSome
    let manifest = agent.lastContextManifest.get()
    check manifest.cognition["primary"].getStr == "deduction"
    check manifest.cognition["extraInferences"].getInt == 0
    check manifestFromJson(manifestToJson(manifest)).cognition == manifest.cognition
    check manifest.estimatedPromptTokens <= manifest.usableInputBudget
    agent.detachCognition()
    check agent.runSync("Hello").status == rsCompleted
    check not agent.hasCognition()
    sent = ""
    for message in provider.captured: sent.add(message.content & "\n")
    check "Selected method: deduction" notin sent

  test "observed tool result enables complementary verification without another call":
    var invoked = 0
    let refresh = Tool(name:"refresh",description:"Read current value",
      schema: %*{"type":"object","properties":{}},securityLevel:secStandard,
      permissions:{tpSafe,tpNoNetwork},action:proc(args:JsonNode):Future[string] {.async.} =
        inc invoked
        return "observed value 42")
    let provider = ToolRoundtripContextProvider()
    let agent = newAgent(provider = provider,tools = [refresh],
      config = AgentConfig(enableTracing:false,maxContextTokens:4096,maxProviderSends:3))
    agent.attachCognition()
    check agent.runSync("Research the current value.").status == rsCompleted
    check invoked == 1
    require provider.captures.len == 2
    var first, second: string
    for message in provider.captures[0]: first.add(message.content & "\n")
    for message in provider.captures[1]: second.add(message.content & "\n")
    check "Selected method: research" in first
    check "Complementary verification:" notin first
    check "Complementary verification:" in second
    check "observed value 42" in second
    check agent.lastContextManifest.get().cognition["review"].getBool


  test "compositional selector recognizes paraphrases and preserves direct requests":
    let policy = defaultCognitivePolicy()
    for example in [
      ("Hello there", cgmDirect),
      ("What is 6 times 7?", cgmDirect),
      ("What is a researcher?", cgmDirect),
      ("What is an auditor?", cgmDirect),
      ("Create a file, then compile it.", cgmDecomposition),
      ("Every approved parcel has a blue label. Parcel B is approved. What colour is parcel B's label?", cgmDeduction),
      ("Tous les colis autorisés ont une étiquette bleue. B est autorisé. Quelle couleur ?", cgmDeduction),
      ("Compare the conflicting sources and report the discrepancy.", cgmAbduction),
      ("Quelles sont les causes possibles de ce résultat ?", cgmAbduction),
      ("Identify a recurring pattern across these observations.", cgmInduction),
      ("Transposer le principe à cette situation.", cgmAnalogy),
      ("Choose between these two designs.", cgmExploration),
      ("Locate the relevant records.", cgmResearch),
      ("What is wrong with this candidate?", cgmCritique),
      ("Bring together the findings.", cgmSynthesis),
      ("Make sure the result meets the criteria.", cgmVerification)]:
      let plan = chooseCognition(policy,CognitiveInput(task:example[0]))
      check plan.primary == example[1]
      check plan.selector == csRules

  test "default routing reaches real inference without extra sends":
    let provider = CapturingContextProvider()
    var cfg = buildConfig(interfaceEnabled = false, workspaceTools = false,
      modules = [cognitionModule()])
    cfg.maxContextTokens = 4096
    cfg.maxProviderSends = 1
    let a = newAgent(provider = provider,config = cfg)
    check a.runSync("Every approved parcel has a blue label. Parcel B is approved. What colour is parcel B's label?").status == rsCompleted
    check provider.calls == 1
    require a.lastContextManifest.isSome
    check a.lastContextManifest.get().cognition["primary"].getStr == "deduction"
    check a.lastContextManifest.get().cognition["selector"].getStr == "compositional_rules"

  test "semantic vector selector is host bounded, ambiguous matches fall back":
    var calls = 0
    let embed: CognitiveEmbedder = proc(text:string): seq[float] =
      inc calls
      result = newSeq[float](ord(high(CognitiveMethod)) + 1)
      for methodKind in CognitiveMethod:
        if text == cognitivePrototype(methodKind):
          result[ord(methodKind)] = 1.0
          return
      case text
      of "opaque paraphrase":
        result[ord(cgmSynthesis)] = 1.0
      of "Hello":
        result[ord(cgmDirect)] = 1.0
      of "ambiguous":
        result[ord(cgmDeduction)] = 1.0
        result[ord(cgmAnalogy)] = 1.0
      of "Research the missing sources":
        result = @[1.0, 0.0] # malformed task vector
      else: discard
    let classify = semanticCognitiveClassifier(embed)
    check calls == ord(high(CognitiveMethod)) + 1
    let policy = defaultCognitivePolicy()
    let selected = chooseCognition(policy,CognitiveInput(task:"opaque paraphrase"),classify)
    check selected.primary == cgmSynthesis and selected.selector == csSemantic
    check selected.similarity > 0.99 and selected.margin > 0.99
    check calls == ord(high(CognitiveMethod)) + 2
    check chooseCognition(policy,CognitiveInput(task:"Hello"),classify).primary == cgmDirect
    let ambiguous = chooseCognition(policy,CognitiveInput(task:"ambiguous"),classify)
    check ambiguous.primary == cgmDirect and ambiguous.selector == csSemanticFallback
    let fallback = chooseCognition(policy,CognitiveInput(task:"Research the missing sources"),classify)
    check fallback.primary == cgmResearch and fallback.selector == csSemanticFallback
    let blocked = chooseCognition(policy,CognitiveInput(task:"opaque paraphrase",blocked:true),classify)
    check blocked.primary == cgmCritique
    let restricted = chooseCognition(CognitivePolicy(allowed:{cgmDirect}),
      CognitiveInput(task:"opaque paraphrase"),classify)
    check restricted.primary == cgmDirect and restricted.reason == cgrRestricted
    expect ValueError: discard semanticCognitiveClassifier(nil)
    expect ValueError: discard semanticCognitiveClassifier(embed,minMargin = 0.0)
    expect ValueError:
      discard semanticCognitiveClassifier(proc(text:string): seq[float] = @[0.0])


type MetaFixtureProvider = ref object of LLMProvider
  calls: int
  finishAfter: int
  captured: seq[string]
  toolName: string
  argumentAttempts: seq[string]

method generate(p: MetaFixtureProvider,messages:seq[Message],
    toolsSchema:JsonNode=nil,forceJson:bool=false):Future[Message] {.async.} =
  inc p.calls
  var sent = ""
  for message in messages: sent.add(message.content & "\n")
  p.captured.add(sent)
  if p.finishAfter > 0 and p.calls >= p.finishAfter: return assistantMsg("done")
  let raw = if p.calls <= p.argumentAttempts.len: p.argumentAttempts[p.calls-1] else: "{}"
  return assistantMsg("",@[ToolCall(id:"meta-" & $p.calls,name:p.toolName,arguments:raw)])

proc metaRead(): Tool =
  Tool(name:"metaRead",description:"Read a stable fixture",schema: %*{"type":"object"},
    permissions:{tpReadOnly,tpNoNetwork},action:proc(args:JsonNode):Future[string] {.async.} =
      return "unchanged observation")

suite "Bounded metacognition in ordinary ReAct":
  test "pure controller distinguishes new evidence, repeated observations and authority":
    var state: MetaState
    let repeated = MetaObservation(trigger:mtRepeatedRead,signature:"a")
    check not observeMetacognition(state,repeated).revise
    let revision = observeMetacognition(state,repeated)
    check revision.revise and revision.preferred == cgmExploration
    var plan = chooseCognition(defaultCognitivePolicy(),CognitiveInput(task:"Hello"))
    applyMetaDecision(plan,revision,{cgmDirect,cgmVerification})
    check plan.primary == cgmDirect
    applyMetaDecision(plan,revision,{cgmDirect,cgmExploration})
    check plan.primary == cgmExploration
    check observeMetacognition(state,repeated).suspend
    check not observeMetacognition(state,MetaObservation(trigger:mtRepeatedRead,signature:"b")).revise
    check observeMetacognition(state,MetaObservation(trigger:mtAuthorityDenied,signature:"x")).suspend
    check observeMetacognition(state,MetaObservation(trigger:mtUnresolved,signature:"x")).code == "tool_outcome_unknown"
    let failure = MetaObservation(trigger:mtContractFailure,signature:"schema")
    check observeMetacognition(state,failure).preferred == cgmCritique
    check not observeMetacognition(state,failure).suspend
    check observeMetacognition(state,failure).suspend

  test "changed contract attempts are bounded separately from identical failures":
    var state: MetaState
    for i in 1..3:
      let decision = observeMetacognition(state,MetaObservation(trigger:mtContractFailure,signature: $i))
      check decision.revise and not decision.suspend
      check decision.consecutive == 1 and decision.contractTurns == i
    let stopped = observeMetacognition(state,MetaObservation(trigger:mtContractFailure,signature:"four"))
    check stopped.suspend and stopped.contractTurns == 4
    discard observeMetacognition(state,MetaObservation())
    check observeMetacognition(state,MetaObservation(trigger:mtContractFailure,signature:"five")).contractTurns == 1

  test "actual argument correction can succeed after three distinct no-effect refusals":
    let p = MetaFixtureProvider(toolName:"metaRepair",finishAfter:5,
      argumentAttempts: @["{}","""{"n":"bad"}""","""{"n":0}""","""{"n":2}"""])
    var cfg = buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxContextTokens = 8192
    var executions = 0
    let tool = Tool(name:"metaRepair",schema: %*{"type":"object","required":["n"],
      "additionalProperties":false,"properties":{"n":{"type":"integer","minimum":1}}},
      permissions:{tpReadOnly,tpNoNetwork}, action:proc(args:JsonNode):Future[string] {.async.} =
        inc executions
        check args["n"].getInt == 2
        return "observed result")
    let a = newAgent(provider=p,config=cfg,tools=[tool])
    let r = a.runSync("Read the fixture")
    check r.status == rsCompleted
    check executions == 1 and p.calls == 5
    check "Missing required field" in p.captured[1]
    check "expected integer" in p.captured[2]
    check "numeric bounds" in p.captured[3]
    var decisions = 0
    for e in a.journal.events:
      if e.runId == r.runId and e.attributes{"policy"}.getStr == "nimagent/metacognition/1":
        inc decisions
        check e.attributes["contractTurns"].getInt == decisions
    check decisions == 3

  test "changing invalid calls cannot evade the hard contract-failure ceiling":
    let p = MetaFixtureProvider(toolName:"metaRepair",
      argumentAttempts: @["{}","""{"n":"bad"}""","""{"n":0}""","""{"n":-1}"""])
    var cfg = buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxContextTokens = 8192
    var executions = 0
    let tool = Tool(name:"metaRepair",schema: %*{"type":"object","required":["n"],
      "properties":{"n":{"type":"integer","minimum":1}}},
      permissions:{tpReadOnly,tpNoNetwork},action:proc(args:JsonNode):Future[string] {.async.} =
        inc executions
        return "unexpected")
    let a = newAgent(provider=p,config=cfg,tools=[tool])
    let r = a.runSync("Read the fixture")
    check r.status == rsSuspended and r.code == "cognitive_stagnation"
    check executions == 0 and p.calls == 4

  test "actual repeated reads change method in the next existing inference and then stop":
    let p = MetaFixtureProvider(toolName:"metaRead")
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxSteps=8
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()])
    let r=a.runSync("Read the fixture")
    check r.status==rsSuspended and r.code=="cognitive_stagnation"
    check p.calls==3
    require p.captured.len==3
    check "Selected method: exploration" in p.captured[2]
    check "same read-only observation set recurred" in p.captured[2]
    var decisions=0
    for event in a.journal.events:
      if event.runId==r.runId and event.kind==jekPolicyDecision and
          event.attributes{"policy"}.getStr=="nimagent/metacognition/1":
        inc decisions
        check event.attributes["observedActions"].len==1
    check decisions==2

  test "disabled policy preserves the consultative loop":
    let p=MetaFixtureProvider(toolName:"metaRead",finishAfter:4)
    var policy=defaultCognitivePolicy()
    policy.metacognition=false
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule(policy)])
    cfg.maxSteps=8
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()])
    check a.runSync("Read the fixture").status==rsCompleted
    check p.calls==4
    check "same read-only observation set recurred" notin p.captured[2]

  when NimAgentPlatformLinux:
    test "read locator mismatch is recoverable but real scope denial still suspends":
      let root = createTempDir("nimagent-meta-locator-", "")
      defer: removeDir(root)
      writeFile(root / "module.py", "def witness(): return 42\n")
      var cfg = buildConfig(interfaceEnabled=false,workspaceTools=false,
        modules=[workspaceModule(root), cognitionModule()])
      cfg.maxContextTokens = 8192
      let p = MetaFixtureProvider(toolName:"scopeDiscover", finishAfter:3,
        argumentAttempts: @[$(%*{"path":"."}), $(%*{"path":root})])
      let a = newAgent(provider=p, config=cfg)
      let r = a.runSync("List the project")
      check r.status == rsCompleted
      check p.calls == 3
      check "Expected an authorized absolute filesystem path" in p.captured[1]
      check "module.py" in p.captured[2]
      var blockedCfg = buildConfig(interfaceEnabled=false,workspaceTools=false,
        modules=[workspaceModule(root), cognitionModule()])
      blockedCfg.maxContextTokens = 8192
      let denied = MetaFixtureProvider(toolName:"scopeDiscover",
        argumentAttempts: @[$(%*{"path":"/etc"})])
      let b = newAgent(provider=denied, config=blockedCfg)
      let refusal = b.runSync("List the project")
      check refusal.status == rsSuspended and refusal.code == "cognitive_authority_denied"
      check denied.calls == 1

  test "authority denial suspends instead of prompting a substitute":
    let p=MetaFixtureProvider(toolName:"metaDenied")
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxContextTokens=8192
    var effects=0
    let tool=Tool(name:"metaDenied",description:"Host confirmation required",
      schema: %*{"type":"object"},permissions:{tpReadOnly,tpNoNetwork,tpRequiresConfirmation},
      mandatoryConfirmation:true,action:proc(args:JsonNode):Future[string] {.async.} =
        inc effects
        return "unexpected")
    let a=newAgent(provider=p,config=cfg,tools=[tool],
      confirmationHandler=proc(a:Agent,name:string,args:JsonNode,reason:string):Future[bool] {.async.} =
        return false)
    let r=a.runSync("Read restricted fixture")
    check r.status==rsSuspended and r.code=="cognitive_authority_denied"
    check effects==0 and p.calls==1


  test "run-local counters do not carry a previous read into the next invocation":
    let p=MetaFixtureProvider(toolName:"metaRead",finishAfter:3)
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxSteps=8
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()])
    check a.runSync("Read the fixture").status==rsCompleted
    check p.calls==3
    p.finishAfter=6
    check a.runSync("Read the fixture again").status==rsCompleted
    check p.calls==6

  test "explicit earlier read ceiling remains authoritative":
    let p=MetaFixtureProvider(toolName:"metaRead")
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxSteps=8
    cfg.maxRepeatedReadTurns=2
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()])
    let r=a.runSync("Read the fixture")
    check r.status==rsSuspended and r.code=="repeated_read_observations"
    check p.calls==2


type ComputeFixtureProvider = ref object of LLMProvider
  calls: int
  received: bool
  requestMethod: string

method generate(p: ComputeFixtureProvider,messages:seq[Message],
    toolsSchema:JsonNode=nil,forceJson:bool=false):Future[Message] {.async.} =
  inc p.calls
  if p.calls == 1:
    check toolsSchema != nil and CognitiveComputeToolName in $toolsSchema
    return assistantMsg("",@[ToolCall(id:"compute-1",name:CognitiveComputeToolName,
      arguments: $(%*{"method":p.requestMethod,"input":{"facts":["approved"],
        "rules":[{"id":"r","premises":["approved"],"conclusion":"blue"}],"query":"blue"}}))])
  for message in messages:
    if message.role == Role.Tool:
      # Context may wrap tool output as untrusted data.
      if "\"status\":\"computed\"" in message.content and
          "\"status\":\"entailed\"" in message.content and
          "\"independent_verification\":false" in message.content:
        p.received = true
  return assistantMsg("blue")

suite "Cognitive computation in the existing ReAct dispatcher":
  test "standard cognition exposes a governed calculation and receives its result in two sends":
    let p=ComputeFixtureProvider(requestMethod:"deduction")
    let shared=newToolRegistry()
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxContextTokens=8192
    cfg.maxProviderSends=3
    let a=newAgent(provider=p,config=cfg,tools=shared)
    check a.tools.hasTool(CognitiveComputeToolName)
    check not shared.hasTool(CognitiveComputeToolName)
    let r=a.runSync("Use cognitiveCompute to derive the colour from the supplied premises")
    check r.status==rsCompleted and p.calls==2 and p.received
    let actions=a.toolActions(r)
    check actions.len==1
    check actions[0].toolName==CognitiveComputeToolName
    check actions[0].state==asCompleted
    a.detachCognition()
    check not a.tools.hasTool(CognitiveComputeToolName)

  test "restricted method cannot execute and advisory mode does not expose a tool":
    var policy=defaultCognitivePolicy()
    policy.allowed={cgmDirect,cgmVerification}
    let p=ComputeFixtureProvider(requestMethod:"deduction")
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule(policy)])
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg)
    let r=a.runSync("Use cognitiveCompute to derive the colour")
    check r.status==rsSuspended and p.calls==1
    check not p.received
    policy.executableProcedures=false
    let b=newAgent(provider=CapturingContextProvider(),config=buildConfig(
      interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule(policy)]))
    check not b.tools.hasTool(CognitiveComputeToolName)


type ComputeAdmissionFixture = ref object of LLMProvider
  calls: int
  schemas: seq[JsonNode]
  unsolicited: bool

method generate(p: ComputeAdmissionFixture,messages:seq[Message],
    toolsSchema:JsonNode=nil,forceJson:bool=false):Future[Message] {.async.} =
  inc p.calls
  p.schemas.add(if toolsSchema == nil: newJNull() else: toolsSchema.copy())
  if p.unsolicited and p.calls == 1:
    return assistantMsg("",@[ToolCall(id:"hidden",name:CognitiveComputeToolName,
      arguments: $(%*{"method":"deduction","input":{"facts":["a"],"rules":[],"query":"a"}}))])
  return assistantMsg("42")

suite "Adaptive cognitive computation admission":
  test "registered calculations are absent from ordinary direct and short deduction schemas":
    let p=ComputeAdmissionFixture()
    let a=newAgent(provider=p,config=buildConfig(interfaceEnabled=false,
      workspaceTools=false,modules=[cognitionModule()]))
    check a.tools.hasTool(CognitiveComputeToolName)
    check a.runSync("What is 6 times 7? Answer only the integer.").status==rsCompleted
    check a.runSync("Every approved parcel has a blue label. Parcel B is approved. What colour?").status==rsCompleted
    check p.calls==2
    for schema in p.schemas: check CognitiveComputeToolName notin $schema

  test "an unsolicited hidden computation is denied before execution":
    let p=ComputeAdmissionFixture(unsolicited:true)
    let a=newAgent(provider=p,config=buildConfig(interfaceEnabled=false,
      workspaceTools=false,modules=[cognitionModule()]))
    let r=a.runSync("What is 6 times 7?")
    check r.status==rsCompleted
    check p.calls==2
    check CognitiveComputeToolName notin $p.schemas[0]
    let actions=a.toolActions(r)
    check actions.len==1 and actions[0].state==asDenied

  test "policy admission is bounded, explicit and independent of complementary verification":
    var policy=defaultCognitivePolicy()
    let direct=chooseCognition(policy,CognitiveInput(task:"Hello",afterObservation:true))
    check computationAdmission(policy,direct,"Hello",0).methods=={}
    let longTask="Deduce a conclusion from the premises. " & repeat("premise ",40)
    let deduction=chooseCognition(policy,CognitiveInput(task:longTask))
    check computationAdmission(policy,deduction,longTask,0).methods=={cgmDeduction}
    check cgmDeduction in computationAdmission(policy,direct,"Use cognitiveCompute",0).methods
    check computationAdmission(policy,direct,"Use cognitiveCompute",2).reason=="call_ceiling"
    policy.alwaysExposeComputations=true
    check cgmDeduction in computationAdmission(policy,direct,"Hello",0).methods
    policy.executableProcedures=false
    check computationAdmission(policy,direct,"Hello",0).methods=={}


type FinalizationFixture = ref object of LLMProvider
  calls:int
  finishAfter:int
  insistOnTool:bool
  schemas:seq[JsonNode]
  contexts:seq[string]

method generate(p:FinalizationFixture,messages:seq[Message],
    toolsSchema:JsonNode=nil,forceJson:bool=false):Future[Message] {.async.} =
  inc p.calls
  p.schemas.add(if toolsSchema==nil: newJNull() else: toolsSchema.copy())
  var context=""
  for message in messages: context.add(message.content & "\n")
  p.contexts.add(context)
  if p.calls>=p.finishAfter and not p.insistOnTool: return assistantMsg("OBSERVED-42")
  return assistantMsg("",@[ToolCall(id:"final-" & $p.calls,name:"metaRead",arguments:"{}")])

suite "Budget-aware cognitive finalization":
  test "pure decision distinguishes host readiness, finite allowance and disabled policy":
    var policy=defaultCognitivePolicy()
    let input=CognitiveFinalizationInput(task:"Read evidence",runId:"r",actionIds: @["a"])
    check decideCognitiveFinalization(policy,input,false,-1,-1).mode==cfmNone
    check decideCognitiveFinalization(policy,input,true,-1,-1).reason=="step_limit"
    check decideCognitiveFinalization(policy,input,false,1,-1).reason=="inference_limit"
    check decideCognitiveFinalization(policy,input,false,-1,1).reason=="post_limit"
    policy.readinessCheck=proc(i:CognitiveFinalizationInput):bool = i.actionIds== @["a"]
    check decideCognitiveFinalization(policy,input,false,1,1).mode==cfmAnswer
    check decideCognitiveFinalization(policy,input,false,0,1).mode==cfmNone
    policy.readinessCheck=proc(i:CognitiveFinalizationInput):bool =
      raise newException(ValueError,"fixture")
    let failed=decideCognitiveFinalization(policy,input,false,1,-1)
    check failed.mode==cfmReport and failed.checkFailed
    policy.finalization=false
    check decideCognitiveFinalization(policy,input,true,1,1).mode==cfmNone

  test "last step gives a report without another tool, without claiming completion":
    let p=FinalizationFixture(finishAfter:2)
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxSteps=2
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()])
    let r=a.runSync("Read the fixture")
    check r.status==rsSuspended and r.code==RunCodeMaxSteps
    check r.text=="OBSERVED-42" and p.calls==2
    check a.toolActions(r).len==1
    check "metaRead" in $p.schemas[0]
    check p.schemas[1].kind==JNull
    check "Final budgeted response phase" in p.contexts[1]
    require a.lastContextManifest.isSome
    check a.lastContextManifest.get().cognition["finalization"].getStr=="step_limit"
    var decisionSeen=false
    for ev in a.journal.events:
      if ev.kind==jekPolicyDecision and ev.runId==r.runId and
          ev.attributes{"policy"}.getStr=="nimagent/finalization/1":
        decisionSeen=ev.attributes{"mode"}.getStr=="budget_report" and
          ev.attributes{"observedActions"}.len==1
    check decisionSeen

  test "host readiness leads to an answer-only turn within the ordinary run":
    var policy=defaultCognitivePolicy()
    var checked=0
    policy.readinessCheck=proc(input:CognitiveFinalizationInput):bool =
      inc checked
      input.task=="Read the fixture" and input.actionIds.len==1
    let p=FinalizationFixture(finishAfter:2)
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule(policy)])
    cfg.maxSteps=8
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()])
    let r=a.runSync("Read the fixture")
    check r.status==rsCompleted and r.text=="OBSERVED-42"
    check p.calls==2 and checked==1 and p.schemas[1].kind==JNull
    check a.toolActions(r).len==1
    check "Final answer phase" in p.contexts[1]
    check a.lastContextManifest.get().cognition["finalization"].getStr=="host_ready"

  test "an unsolicited tool call in the final response never reaches dispatch":
    let p=FinalizationFixture(finishAfter:2,insistOnTool:true)
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxSteps=2
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()])
    let r=a.runSync("Read the fixture")
    check r.status==rsSuspended and r.code==RunCodeFinalizationToolCall
    check p.calls==2 and a.toolActions(r).len==1
    check p.schemas[1].kind==JNull
    check a.session.entries[^1].message.toolCalls.len==0

  test "last finite inference reservation is used for reporting rather than more tools":
    let p=FinalizationFixture(finishAfter:2)
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxSteps=8
    cfg.maxProviderSends=2
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()])
    let r=a.runSync("Read the fixture")
    check r.status==rsSuspended and r.code==RunCodeProviderSendExhausted
    check r.text=="OBSERVED-42" and p.calls==2
    check p.schemas[1].kind==JNull and a.toolActions(r).len==1

  test "disabled finalization preserves normal tool schema and protocol completion":
    var policy=defaultCognitivePolicy()
    policy.finalization=false
    let p=FinalizationFixture(finishAfter:2)
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule(policy)])
    cfg.maxSteps=2
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()])
    check a.runSync("Read the fixture").status==rsCompleted
    check p.calls==2 and "metaRead" in $p.schemas[1]


suite "Bounded polymorphic working postures":
  test "pure transitions preserve the selected method and cap changes":
    var policy=defaultCognitivePolicy()
    policy.maxPostureTransitions=2
    let state=newCognitivePostureState()
    let research=chooseCognition(policy,CognitiveInput(task:"Research the missing evidence"))
    let start=choosePosture(state,policy,research,false)
    check start.initial and not start.changed and start.current==cpInvestigate
    let review=choosePosture(state,policy,research,true)
    check review.changed and review.current==cpReview and review.transitions==1
    check research.primary==cgmResearch
    var revised=research
    revised.primary=cgmExploration
    revised.metacognitiveReason="repeated_read"
    let investigate=choosePosture(state,policy,revised,true)
    check investigate.current==cpInvestigate and investigate.transitions==2
    let limited=choosePosture(state,policy,research,true,
      CognitiveFinalizationDecision(mode:cfmReport,reason:"step_limit"))
    check limited.reason=="transition_ceiling" and not limited.changed
    check limited.current==cpInvestigate and limited.transitions==2
    check choosePosture(newCognitivePostureState(),policy,research,false).transitions==0

  test "host restriction and opt-out do not alter method selection":
    var policy=defaultCognitivePolicy()
    policy.allowedPostures={cpRespond,cpReview}
    let plan=chooseCognition(policy,CognitiveInput(task:"Research the missing evidence"))
    let state=newCognitivePostureState()
    let start=choosePosture(state,policy,plan,false)
    check start.current==cpRespond and start.reason=="host_restricted"
    check plan.primary==cgmResearch
    policy.polymorphism=false
    check not choosePosture(state,policy,plan,true).active
    policy.allowedPostures={cpReview}
    expect ValueError: validateCognitivePolicy(policy)
    policy.allowedPostures={}
    policy.maxPostureTransitions=17
    expect ValueError: validateCognitivePolicy(policy)

  test "same run changes posture while preserving role, provider, history, tools and reservations":
    let p=MetaFixtureProvider(toolName:"metaRead",finishAfter:2)
    var cfg=roleConfig(RoleProfile(id:"fixed",instructions:"HOST ROLE FIXED"),
      buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()]))
    cfg.maxSteps=6
    cfg.maxProviderSends=4
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()],systemPrompt="HOST MANDATE FIXED")
    let originalSession=a.session.sessionId
    let originalRole=a.controlRole("show")
    let r=a.runSync("Research the current fixture evidence")
    check r.status==rsCompleted and p.calls==2
    check a.provider==p and a.session.sessionId==originalSession
    check a.controlRole("show")==originalRole
    check a.session.providerSends.reservedCount()==2
    check a.toolActions(r).len==1 and a.tools.hasTool("metaRead")
    check "Working posture: investigator" in p.captured[0]
    check "Working posture: reviewer" in p.captured[1]
    check "HOST ROLE FIXED" in p.captured[0] and "HOST ROLE FIXED" in p.captured[1]
    check "HOST MANDATE FIXED" in p.captured[0] and "HOST MANDATE FIXED" in p.captured[1]
    var decisions:seq[JsonNode]
    for event in a.journal.events:
      if event.runId==r.runId and event.kind==jekPolicyDecision and
          event.attributes{"policy"}.getStr=="nimagent/posture/1":
        check event.attributes["baseRoleId"].getStr=="fixed"
        check event.attributes["contextReady"].getBool
        check event.manifestId.len>0
        decisions.add(event.attributes)
    require decisions.len==2
    check decisions[0]["current"].getStr=="investigate"
    check decisions[1]["current"].getStr=="review"
    check decisions[1]["observedActions"].len==1
    check decisions[0]["baseRoleRevision"]==decisions[1]["baseRoleRevision"]
    check a.lastContextManifest.get().cognition["posture"]["current"].getStr=="review"
    # A new invocation starts without the preceding run's posture counter.
    p.finishAfter=3
    let next=a.runSync("Research another question")
    check next.status==rsCompleted and p.calls==3
    check "Working posture: investigator" in p.captured[2]
    check a.lastContextManifest.get().cognition["posture"]["transitions"].getInt==0

  test "finalization takes precedence over posture guidance":
    let p=FinalizationFixture(finishAfter:2)
    var cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,modules=[cognitionModule()])
    cfg.maxSteps=2
    cfg.maxContextTokens=8192
    let a=newAgent(provider=p,config=cfg,tools=[metaRead()])
    let r=a.runSync("Research the current fixture evidence")
    check r.status==rsSuspended and r.code==RunCodeMaxSteps
    check p.calls==2 and p.schemas[1].kind==JNull
    check "Final budgeted response phase" in p.contexts[1]
    check "Working posture:" notin p.contexts[1]
    check a.lastContextManifest.get().cognition["posture"]["current"].getStr=="synthesize"
