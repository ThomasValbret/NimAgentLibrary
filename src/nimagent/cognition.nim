## Optional generic cognition module, assembled at construction or attached explicitly.
import std/options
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
  operatorModule(cmkCognition, proc(): ModuleInstance =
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

## Named policy presets are ordinary SDK modules, not different Agent types.
type CognitiveProfile* = enum
  amReact = "react"
  amReview = "review"
  amMethods = "methods"
  amMeta = "metacognition"
  amCompute = "compute"
  amFinal = "finalization"
  amPostures = "postures"
  amExecutive = "executive"

proc cognitiveProfilePolicy*(model:CognitiveProfile):Option[CognitivePolicy] =
  if model==amReact: return none(CognitivePolicy)
  var p=defaultCognitivePolicy()
  p.reviewAfterObservation=true
  p.metacognition=model in {amMeta,amExecutive}
  p.executableProcedures=model in {amCompute,amExecutive}
  p.finalization=model in {amFinal,amExecutive}
  p.polymorphism=model in {amPostures,amExecutive}
  if model==amReview:
    p.allowed={cgmDirect,cgmVerification}
  some(p)

proc cognitionModule*(profile: CognitiveProfile): ControlModule =
  let p = cognitiveProfilePolicy(profile)
  if p.isNone:
    raise newException(ValueError, "Plain ReAct needs no cognition module")
  var classifier: CognitiveClassifier
  if profile == amReview:
    classifier = proc(input: CognitiveInput): CognitiveSignals = CognitiveSignals()
  cognitionModule(p.get(), classifier)
