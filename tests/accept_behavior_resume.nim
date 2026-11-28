## Invoke successively with 'start DIR' and 'resume DIR' in separate processes.
import std/[os, json, asyncdispatch]
import nimagent
import nimagent/adaptation/behavior

type TextFixture = ref object of LLMProvider
  sends: int

method generate(p: TextFixture, messages: seq[Message], schema: JsonNode, forceJson: bool,
                options: GenerationOptions): Future[Message] {.async.} =
  inc p.sends
  return assistantMsg("fixture text")

proc main() =
  if paramCount() != 2 or paramStr(1) notin ["start","resume"]: quit("start|resume DIR", 64)
  let store = newFileStorageBackend(paramStr(2), "behavior")
  defer: store.close()
  var cfg = defaultConfig()
  cfg.maxSteps = 1
  cfg.maxProviderSends = 3
  cfg.enableTracing = false
  let provider = TextFixture(options: defaultGenerationOptions())
  let agent = newAgent(provider, storage=store, config=cfg)
  agent.tools.register Tool(name:"observe",schema: %*{"type":"object"},
    permissions:defaultSafePermissions(), action:proc(args: JsonNode): Future[string] {.async.} =
      raise newException(ValueError,"No call expected from a text response"))
  if paramStr(1) == "resume":
    doAssert agent.runSync("inspect").code == "behavior_reattach_required"
    doAssert provider.sends == 0
  agent.configureBehavior(AdaptivePolicy(mode: pmReactive),
    TaskProfile(domain:"inspection",relevantTools: @["observe"],requiredAction:"observe"))
  if paramStr(1) == "start":
    let first = agent.startGoal("Obtain observation A")
    let progress = agent.advanceGoalSync(first.id)
    doAssert progress.run.code == RunCodeMaxSteps and provider.sends == 1
    doAssert agent.session.providerSends.reservedCount == 1
  else:
    let recovered = agent.session.loadGoalBoard().activeGoalId
    doAssert recovered.len > 0
    let resumed = agent.advanceGoalSync(recovered)
    doAssert resumed.run.code == "required_action_unobserved" and provider.sends == 1
    let second = agent.startGoal("Obtain observation B")
    doAssert second.id != recovered
    doAssert agent.advanceGoalSync(second.id).run.code == RunCodeProviderSendExhausted
    doAssert agent.session.providerSends.reservedCount == 3 and provider.sends == 2
  echo "PASS ", paramStr(1), " goal-scoped correction and durable send allowance"

main()
