## Deterministic local recipe; replace the fixture with a budget-aware provider.
import nimagent
import nimagent/delegation

type Fixture = ref object of LLMProvider
method generate(p: Fixture, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  requestOptions.sendRegistry.raiseIfNotReservable(newProviderSendId("local_fixture"))
  await sleepAsync(5)
  return assistantMsg("evidence checked", usage = TokenUsage(totalTokens: 2, isReported: true))

proc fixture(): Fixture =
  var opts = defaultGenerationOptions()
  opts.maxTokens = some(128)
  Fixture(options: opts)

let store = newAutonomousContextStore()
discard store.putContextSource("retention.md", "RETENTION_DAYS: 42", scope = "retention")
discard store.putContextSource("recovery.md", "RTO_SECONDS: 60", scope = "recovery")
let parent = newAgent(name = "coordinator", provider = fixture(),
  config = AgentConfig(enableTracing: false, maxProviderSends: 4, maxProviderPosts: 4))
let delegator = newDelegator(parent, maxToolCalls = 2)
let handle = delegator.startDelegation("verify-documents", [
  DelegationChildSpec(id: "retention", prompt: "Check RETENTION_DAYS", provider: fixture(),
    context: store.contextRequest("RETENTION_DAYS", 2048, 128, allowedScopes = @["retention"]),
    maxInferences: 1, maxPosts: 1, maxToolCalls: 0),
  DelegationChildSpec(id: "recovery", prompt: "Check RTO_SECONDS", provider: fixture(),
    context: store.contextRequest("RTO_SECONDS", 2048, 128, allowedScopes = @["recovery"]),
    maxInferences: 1, maxPosts: 1, maxToolCalls: 0)])
let result = waitFor handle.awaitStopped()
doAssert result.status == rsCompleted
doAssert result.children[0].context.get().includedFragments[0].scope == "retention"
doAssert result.children[1].context.get().includedFragments[0].scope == "recovery"
echo result.status, ": ", result.children.len, " distinct scoped sessions"
