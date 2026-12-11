## Optional experiment configurations, not new Agent types or runtimes.
## No provider selection, credentials, tools, task loop or oracle here.
import std/[json, options]
import ../core/[config, runtime]
import ../controls/declarations
import ../cognition
import ../tools/registry
import ../providers/base

type AgentModel* = enum
  amReact = "react"
  amReview = "review"
  amMethods = "methods"
  amMeta = "metacognition"
  amCompute = "compute"
  amFinal = "finalization"
  amPostures = "postures"
  amExecutive = "executive"

proc modelCognitivePolicy*(model:AgentModel):Option[CognitivePolicy] =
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

proc modelControlPolicy*(model:AgentModel):ControlPolicy =
  ## Same embedded authority in every arm. Only cognition assembly varies.
  result=ControlPolicy(modes:{cmEmbedded},allowGoals:true)
  let p=modelCognitivePolicy(model)
  if p.isSome:
    var classifier:CognitiveClassifier
    if model==amReview:
      # Explicit neutral classifier, just as in the v3 review-only ablation.
      classifier=proc(input:CognitiveInput):CognitiveSignals = CognitiveSignals()
    result.modules.add(cognitionModule(p.get(),classifier))

proc inspectAgentModel*(agent:Agent,model:AgentModel):JsonNode =
  ## Check real attached state, not just the requested configuration.
  ## Require tool-capable live (or offline scripted test) providers in every arm.
  if agent==nil or agent.provider==nil or not agent.provider.supportsTools():
    raise newException(ValueError,"Model comparison requires a tool-capable provider")
  let expected=modelCognitivePolicy(model)
  let actual=agent.cognitivePolicySnapshot()
  if expected.isSome!=actual.isSome:
    raise newException(ValueError,"Effective model cognition presence mismatch")
  let shouldCompute=model in {amCompute,amExecutive}
  if agent.tools.hasTool(CognitiveComputeToolName)!=shouldCompute:
    raise newException(ValueError,"Effective model compute registration mismatch")
  result= %*{"model": $model,"cognition":actual.isSome,"methods":[],
    "review":false,"metacognition":false,"compute":false,"computeRegistered":shouldCompute,
    "finalization":false,"postures":false}
  if actual.isSome:
    let p=actual.get()
    let e=expected.get()
    if p.allowed!=e.allowed or p.reviewAfterObservation!=e.reviewAfterObservation or
        p.metacognition!=e.metacognition or p.executableProcedures!=e.executableProcedures or
        p.finalization!=e.finalization or p.polymorphism!=e.polymorphism or
        p.alwaysExposeComputations!=e.alwaysExposeComputations or
        p.maxComputeCallsPerRun!=e.maxComputeCallsPerRun or
        p.allowedPostures!=e.allowedPostures or p.maxPostureTransitions!=e.maxPostureTransitions or
        p.readinessCheck!=nil:
      raise newException(ValueError,"Effective model policy mismatch")
    for kind in p.allowed: result["methods"].add(%($kind))
    result["review"]= %p.reviewAfterObservation
    result["metacognition"]= %p.metacognition
    result["compute"]= %p.executableProcedures
    result["finalization"]= %p.finalization
    result["postures"]= %p.polymorphism
