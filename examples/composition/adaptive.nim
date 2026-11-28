## This consumer does not import working tools or a provider adapter.
import nimagent
import nimagent/adaptation/behavior

proc sourceAssistant*(provider: LLMProvider): Agent =
  result = newAgent(provider)
  result.configureBehavior(AdaptivePolicy(mode: pmReactive), TaskProfile(domain: "research"))

when isMainModule:
  let model = ModelProfile(identity: ModelIdentity(model: "unqualified"))
  let selection = selectBehavior(AdaptivePolicy(mode: pmModelTask), model,
    TaskProfile(domain: "research"), ["standard"])
  doAssert selection.rule == "compatibility_default" and selection.contextLimit == 0
