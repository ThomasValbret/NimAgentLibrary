## Optional generic cognition module, assembled at construction or attached explicitly.
import ./cognition/[catalog, semantic, procedures, metacognition]
import ./core/[config, runtime]
import ./controls/declarations
export catalog, semantic, procedures, metacognition, attachCognition, detachCognition, hasCognition

proc cognitionModule*(policy = defaultCognitivePolicy(),
    classifier: CognitiveClassifier = nil): ControlModule =
  ## Host-owned cognitive policy, including bounded ReAct metacognition by
  ## default; no new tools, provider calls or interface required.
  ## The classifier, if supplied, is trusted host code. Its closure may be shared
  ## across agents; use a pure classifier or give each agent its own closure.
  validateCognitivePolicy(policy)
  operatorModule(proc(): ModuleInstance =
    result.attach = proc(agent: Agent) =
      if agent.hasCognition():
        raise newException(ValueError, "Duplicate cognition module")
      agent.attachCognition(policy, classifier))
