## Public context entrypoints, including the generic-agent inference boundary.
import std/[strutils]
import nimagent

type ContextFixture = ref object of LLMProvider
  expected: string
  snapshots: seq[string]
  schemas: seq[JsonNode]

proc flatten(messages: seq[Message]): string =
  for message in messages: result.add(message.content & "\n")

method getMaxContextTokens(provider: ContextFixture): Future[int] {.async.} = return 8192
method generate(provider: ContextFixture, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  let rendered = flatten(messages)
  doAssert "LIVE_VALUE: " & provider.expected in rendered
  doAssert "PRIVATE_CONTEXT_WITNESS" notin rendered
  provider.snapshots.add(rendered)
  provider.schemas.add(if toolsSchema != nil: toolsSchema.copy() else: nil)
  await sleepAsync(1)
  return assistantMsg("fixture confirmed", usage = TokenUsage(promptTokens: 10,
    completionTokens: 2, totalTokens: 12, isReported: true))

proc document(value: string): string =
  for i in 1 .. 170:
    result.add(if i == 132: "LIVE_VALUE: " & value & "\n" else: "Unrelated operations paragraph " & $i & ".\n")

proc estimate(prepared: DecisionContextOutcome, provider: LLMProvider = nil): int =
  if prepared.toolsSchema != nil: result += estimateTextTokens(provider, $prepared.toolsSchema)
  for message in prepared.messages: result += estimateMessageTokens(provider, message)

proc main() =
  let storage = newMemoryStorageBackend()
  let session = newSession(storage = storage, sessionId = "Q-context")
  let store = newAutonomousContextStore(storage, session.sessionId)
  let original = store.putContextSource("handbook.md", document("41"))
  discard store.putContextSource("private", "PRIVATE_CONTEXT_WITNESS LIVE_VALUE: 99", scope = "private")
  discard store.putContextSource("unrelated", "The canteen opens at noon.")
  var request = store.contextRequest("What is LIVE_VALUE?", 2048, reservedOutputTokens = 128)
  request.relevantToolNames = @["inspect"]
  let schema = %*[
    {"type": "function", "function": {"name": "inspect", "description": "inspect", "parameters": {"type": "object"}}},
    {"type": "function", "function": {"name": "irrelevant", "description": repeat("large irrelevant schema ", 2000), "parameters": {"type": "object"}}}]
  let prepared = request.prepareContext(session = session, toolsSchema = schema)
  doAssert prepared.ok
  doAssert prepared.manifest.includedFragments.len == 1
  doAssert prepared.manifest.includedFragments[0].startLine > 60
  doAssert prepared.manifest.includedFragments[0].revision == original.revision
  doAssert prepared.toolsSchema.len == 1
  doAssert prepared.manifest.omittedToolNames == @["irrelevant"]
  doAssert estimate(prepared) == prepared.manifest.estimatedPromptTokens
  doAssert estimate(prepared) <= prepared.manifest.usableInputBudget
  doAssert prepared.manifest.estimatedPromptTokens + prepared.manifest.reservedOutputTokens <= 2048
  doAssert prepared.manifest.omittedFragments.len >= 2
  let oldMessages = flatten(prepared.messages)
  let oldManifest = $manifestToJson(prepared.manifest)
  let oldSchema = $prepared.toolsSchema
  let pendingProvider = ContextFixture(expected: "41", options: defaultGenerationOptions())
  let pending = pendingProvider.generate(prepared.messages, prepared.toolsSchema)
  let updated = store.putContextSource("handbook.md", document("42"))
  schema[0]["function"]["name"] = %"mutated_after_preparation"
  discard waitFor pending
  doAssert original.revision != updated.revision
  doAssert flatten(prepared.messages) == oldMessages
  doAssert $manifestToJson(prepared.manifest) == oldManifest
  doAssert $prepared.toolsSchema == oldSchema
  doAssert "LIVE_VALUE: 41" in pendingProvider.snapshots[0]

  let boundaryStore = newAutonomousContextStore()
  for i in 0 .. 6: discard boundaryStore.putContextSource("source-" & $i, document($(41 + i)))
  for budget in [1020, 1111, 1349, 2048]:
    let outcome = boundaryStore.contextRequest("LIVE_VALUE", budget, 256).prepareContext()
    if outcome.ok:
      doAssert estimate(outcome) == outcome.manifest.estimatedPromptTokens
      doAssert estimate(outcome) <= outcome.manifest.usableInputBudget
    else:
      doAssert outcome.messages.len == 0 and outcome.failureCode.len > 0

  var options = defaultGenerationOptions()
  options.maxTokens = some(128)
  let provider = ContextFixture(expected: "42", options: options)
  let agent = newAgent(provider = provider, session = session,
    config = AgentConfig(enableTracing: false, maxContextTokens: 2048))
  agent.useContext(store, maxContextTokens = 2048, reservedOutputTokens = 128)
  doAssert agent.runSync("What is LIVE_VALUE?").status == rsCompleted
  let firstWireSnapshot = provider.snapshots[0]
  let firstManifest = $manifestToJson(agent.lastContextManifest.get())
  doAssert "LIVE_VALUE: 42" in firstWireSnapshot and "LIVE_VALUE: 41" notin firstWireSnapshot
  let newest = store.putContextSource("handbook.md", document("43"))
  provider.expected = "43"
  doAssert agent.runSync("What is LIVE_VALUE?").status == rsCompleted
  doAssert "LIVE_VALUE: 43" in provider.snapshots[1] and "LIVE_VALUE: 42" notin provider.snapshots[1]
  doAssert provider.snapshots[0] == firstWireSnapshot
  doAssert agent.lastContextManifest.get().includedFragments[0].revision == newest.revision
  let records = storage.listRecords({srkContextManifest})
  doAssert records.len >= 3
  doAssert $records[^2].payload == firstManifest
  echo "PASS context contracts: late evidence, exact estimated budget, revisions, immutable snapshots, generic agent"

main()
