## Optional generic cognition module, assembled at construction or attached explicitly.
import ./cognition/[catalog, semantic, procedures, metacognition, compute_tool, postures]
import ./tools/registry
import ./providers/base
import ./core/[config, runtime]
import ./controls/declarations
export catalog, semantic, procedures, metacognition, compute_tool, postures, attachCognition, detachCognition, hasCognition

proc cognitionModule*(policy = defaultCognitivePolicy(),
    classifier: CognitiveClassifier = nil): ControlModule =
  ## Host-owned cognitive policy, including bounded ReAct metacognition by
  ## default. Tool-capable online agents expose the bounded computation tool;
  ## no extra provider calls or interface required.
  ## The classifier, if supplied, is trusted host code. Its closure may be shared
  ## across agents; use a pure classifier or give each agent its own closure.
  validateCognitivePolicy(policy)
  operatorModule(proc(): ModuleInstance =
    result.attach = proc(agent: Agent) =
      if agent.hasCognition():
        raise newException(ValueError, "Duplicate cognition module")
      let expose = policy.executableProcedures and
        (policy.allowed * executableCognitiveMethods()) != {} and
        agent.provider != nil and agent.provider.supportsTools()
      if expose and agent.tools.hasTool(CognitiveComputeToolName):
        raise newException(ValueError,"Cognitive computation tool name already registered")
      agent.attachCognition(policy, classifier)
      if expose:
        # Keep host-shared registry registrations and security settings isolated.
        agent.tools = agent.tools.forkToolRegistry()
        agent.tools.register(cognitiveComputeTool(policy.allowed)))
