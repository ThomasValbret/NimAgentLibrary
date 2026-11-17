## An independent public composition without editable memory or MCP imports.
import std/strutils
import nimagent
import nimagent/delegation

type Fixture = ref object of LLMProvider
  expected, forbidden: string
  started: ref int
  calls: int

method generate(p: Fixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  inc p.started[]
  requestOptions.sendRegistry.raiseIfNotReservable(newProviderSendId("Q-delegate"))
  var wire = ""
  for message in messages: wire.add(message.content & "\n")
  doAssert p.expected in wire and p.forbidden notin wire and "PARENT_PRIVATE" notin wire
  await sleepAsync(10)
  doAssert p.started[] == 2, "both children must start before either completes"
  return assistantMsg(p.expected, usage = TokenUsage(totalTokens: 2, isReported: true))

proc provider(expected, forbidden: string, started: ref int): Fixture =
  var options = defaultGenerationOptions()
  options.maxTokens = some(128)
  Fixture(expected: expected, forbidden: forbidden, started: started, options: options)

proc main() =
  let store = newAutonomousContextStore()
  discard store.putContextSource("a", "CHECK_A: 42", scope = "a")
  discard store.putContextSource("b", "CHECK_B: 60", scope = "b")
  var starts: ref int
  new(starts)
  let first = provider("CHECK_A: 42", "CHECK_B: 60", starts)
  let second = provider("CHECK_B: 60", "CHECK_A: 42", starts)
  let parent = newAgent(provider = first,
    config = AgentConfig(enableTracing: false, maxProviderSends: 2, maxProviderPosts: 2))
  parent.session.setFact("secret", "PARENT_PRIVATE")
  let controller = newDelegator(parent, maxToolCalls = 1)
  let handle = controller.startDelegation("Q-isolated", [
    DelegationChildSpec(id: "a", prompt: "Check CHECK_A", provider: first,
      context: store.contextRequest("CHECK_A", 2048, 128, allowedScopes = @["a"]),
      maxInferences: 1, maxPosts: 1, maxToolCalls: 0),
    DelegationChildSpec(id: "b", prompt: "Check CHECK_B", provider: second,
      context: store.contextRequest("CHECK_B", 2048, 128, allowedScopes = @["b"]),
      maxInferences: 1, maxPosts: 1, maxToolCalls: 0)])
  doAssert starts[] == 2
  let observed = waitFor handle.awaitStopped()
  doAssert observed.status == rsCompleted
  doAssert observed.parentSessionId == parent.session.sessionId
  doAssert observed.children[0].sessionId != observed.children[1].sessionId
  doAssert observed.children[0].outcome.text == "CHECK_A: 42"
  doAssert observed.children[1].outcome.text == "CHECK_B: 60"
  doAssert observed.children[0].context.get().includedFragments[0].scope == "a"
  doAssert observed.children[1].context.get().includedFragments[0].scope == "b"
  doAssert parent.session.providerSends.reservedCount == 2 and parent.session.providerPosts.reservedCount == 2
  var detached = handle.snapshot()
  detached.children[0].outcome.text = "caller mutation"
  doAssert handle.snapshot().children[0].outcome.text == "CHECK_A: 42"
  let resumed = controller.resumeDelegation("Q-isolated").snapshot()
  doAssert resumed.status == rsCompleted and first.calls == 1 and second.calls == 1
  doAssert resumed.children[0].control == dcStoppedConfirmed
  echo "PASS delegation contracts: concurrent scoped children, finite reservations, detached result, no replay"

main()
