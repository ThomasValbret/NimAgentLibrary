## Headless provider round trips through the public SDK. No live API calls.
import std/[json, os, strutils, tempfiles, unicode]
import nimagent
when not defined(withDelegation):
  import nimagent/delegation

type
  Observations = ref object
    parent, child: int
    models: seq[string]
    reply: JsonNode
  Fixture = ref object of LLMProvider
    model: string
    observations: Observations
    delayMs: int

const
  tag = "PRIVATE_PARENT_TURN"
  proof = "EXPLICIT_SCOPE_EVIDENCE"
  answer = "Résumé 🟢 — " & repeat("private working material ", 120)

method resolvedModel(p: Fixture): string = p.model
method modelSelectionId(p: Fixture): string = p.model
method copyWithModel(p: Fixture, model: string): LLMProvider =
  Fixture(model: model, observations: p.observations, delayMs:p.delayMs, options: snapshotGenerationOptions(p.options))

method generate(p: Fixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  requestOptions.sendRegistry.raiseIfNotReservable(newProviderSendId("subagent-fixture"))
  var body = ""
  for message in messages: body.add(message.content & "\n")
  if toolsSchema != nil and "consultNotes" in $toolsSchema:
    inc p.observations.parent
    doAssert tag in body and proof notin body and "private working material" notin body
    if p.observations.parent == 1:
      return assistantMsg("", @[ToolCall(id:"invoke",name:"consultNotes",
        arguments: $(%*{"requestId":"first","question":"Check EXPLICIT_SCOPE_EVIDENCE"}) )])
    for message in messages:
      if message.role == Role.Tool: p.observations.reply = parseJson(message.content)
    return assistantMsg("Received the bounded observation")
  inc p.observations.child
  p.observations.models.add(p.model)
  doAssert proof in body and tag notin body and "OTHER_SCOPE_CONTENT" notin body
  if p.delayMs > 0: await sleepAsync(p.delayMs)
  return assistantMsg(answer)

proc fixture(model: string, delayMs = 0): Fixture =
  Fixture(model:model, observations: Observations(), delayMs:delayMs, options:defaultGenerationOptions())

proc context(): DecisionContextRequest =
  let store = newAutonomousContextStore()
  discard store.putContextSource("notes", proof, scope="notes")
  discard store.putContextSource("other", proof & " OTHER_SCOPE_CONTENT", scope="other")
  result = contextRequest(store, "", 3072, reservedOutputTokens=200, allowedScopes = @["notes"])
  result.conversation.messages = @[userMsg(tag)]

proc integration(root: string, mode: int) =
  let main = fixture("main")
  let other = fixture("specialist")
  let backend = newFileStorageBackend(root, "host")
  let config = AgentConfig(enableTracing:false,maxProviderSends:3,maxProviderPosts:3)
  let host = newAgent(provider=main, storage=backend, config=config)
  let controller = newDelegator(host, maxToolCalls=4)
  let worker = controller.newSubagent("consultNotes", context(),
    provider = (if mode == 1: other else: nil),
    model = (if mode == 2: "smaller" else: ""), replyBytes=10)
  worker.installTool("Examine the scoped project notes.")
  let result = host.runSync(tag & " Consult the analyst and report.")
  doAssert result.status == rsCompleted, result.message
  doAssert main.model == "main" and main.observations.parent == 2
  let reply = main.observations.reply
  doAssert reply != nil and reply["requestId"].getStr == "first"
  doAssert reply["status"].getStr == $rsCompleted and reply["control"].getStr == $dcStoppedConfirmed
  doAssert reply["truncated"].getBool and reply["totalBytes"].getInt == answer.len
  doAssert reply["reply"].getStr == "Résumé " and validateUtf8(reply["reply"].getStr) == -1
  let workerProvider = if mode == 1: other else: main
  doAssert workerProvider.observations.child == 1
  let expectedModels = ["main", "specialist", "smaller"]
  doAssert workerProvider.observations.models == @[expectedModels[mode]]
  doAssert host.session.providerSends.reservedCount == 3 and host.session.providerPosts.reservedCount == 3
  let state = worker.resume("first").snapshot()
  doAssert state.children[0].sessionId != host.session.sessionId and state.children[0].outcome.text == answer
  doAssert state.children[0].context.get.includedFragments.len == 1
  doAssert state.children[0].context.get.includedFragments[0].scope == "notes"
  proc dispatch(args: JsonNode): ToolDispatchResult =
    waitFor host.dispatchToolCall(ToolCall(id:"probe",name:"consultNotes",arguments: $args), "", host.journal.newRunId())
  doAssert dispatch(%*{"requestId":"other","question":"expand","model":"override"}).state != asCompleted
  let duplicate = dispatch(%*{"requestId":"first","question":"some other question"})
  doAssert duplicate.state != asCompleted and workerProvider.observations.child == 1
  var exhausted = false
  try: discard worker.start("larger", proof)
  except ProviderSendExhaustedError: exhausted = true
  doAssert exhausted and workerProvider.observations.child == 1
  backend.close()

  let reopened = newFileStorageBackend(root, "host")
  let restored = newAgent(provider=main, storage=reopened, session=recoverSession(reopened), config=config)
  let restoredWorker = newDelegator(restored, 4).newSubagent("consultNotes",context())
  doAssert restoredWorker.resume("first").snapshot().children[0].outcome.text == answer
  doAssert workerProvider.observations.child == 1 and main.observations.parent == 2
  reopened.close()

proc declarative() =
  let p = fixture("main")
  let spec = DelegationChildSpec(id:"consultNotes", context:context(),
    maxInferences:1, maxPosts:1, maxSteps:1, maxToolCalls:0)
  let module = subagentModule(spec, "Examine the scoped project notes.", 4, replyBytes=10)
  let config = AgentConfig(enableTracing:false, maxProviderSends:3, maxProviderPosts:3,
    control:some(ControlPolicy(modes:{cmEmbedded}, modules: @[module])))
  let host = newAgent(provider=p, config=config)
  let run = host.runSync(tag & " Consult the analyst and report.")
  doAssert run.status == rsCompleted, run.message
  doAssert p.observations.parent == 2 and p.observations.child == 1
  doAssert p.observations.reply["reply"].getStr == "Résumé "
  doAssert host.session.providerSends.reservedCount == 3
  doAssert host.session.providerPosts.reservedCount == 3
  let independent = newAgent(provider=fixture("main"), config=config)
  doAssert independent.session.providerSends.reservedCount == 0
  doAssert independent.tools.hasTool("consultNotes")
  doAssert not newAgent(provider=fixture("main")).tools.hasTool("consultNotes")

proc interruptAndLock() =
  let p = fixture("main", delayMs=100)
  let host = newAgent(provider=p, config=AgentConfig(enableTracing:false, maxProviderSends:3, maxProviderPosts:3))
  host.runCancellation = newRunCancellation()
  let d = newDelegator(host, 2)
  p.lockModel = true
  let locked = d.newSubagent("locked", context(), model="other")
  var refused = false
  try: discard locked.start("attempt", proof)
  except ValueError: refused = true
  doAssert refused and host.session.providerSends.reservedCount == 0
  let worker = d.newSubagent("reader", context())
  let active = worker.start("cancel", proof)
  host.runCancellation.requestCancellation()
  let pending = waitFor active.awaitDelegation()
  doAssert pending.children[0].control == dcCancellationRequested
  let stopped = waitFor active.awaitStopped()
  doAssert stopped.children[0].control == dcStoppedConfirmed and p.observations.child == 1

let root = createTempDir("nimagent-ask-", "")
try:
  for mode in 0..2: integration(root / $mode, mode)
  declarative()
  interruptAndLock()
finally: removeDir(root)
echo "PASS subagent constructor, governed host dialogue, bounded UTF-8 reply, cancellation and durable reopen"
