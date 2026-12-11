## Assembly contracts only; no model inference, shell or real API key.
import std/[json, options, unittest]
import nimagent
import nimagent/lab/agent_models
import nimagent/cognition

type UncalledProvider = ref object of LLMProvider
  calls:int

method generate(p:UncalledProvider,messages:seq[Message],toolsSchema:JsonNode,
    forceJson:bool,requestOptions:GenerationOptions):Future[Message] {.async.} =
  inc p.calls
  return assistantMsg("Unexpected call")

suite "Independent SDK model configurations":
  test "all eight models construct with exact capabilities, no inference":
    for model in AgentModel:
      let p=UncalledProvider(options:defaultGenerationOptions())
      let cfg=buildConfig(interfaceEnabled=false,workspaceTools=false,
        modules=modelControlPolicy(model).modules)
      let a=newAgent(provider=p,config=cfg,tools=newToolRegistry())
      let receipt=inspectAgentModel(a,model)
      check receipt["model"].getStr== $model
      check receipt["computeRegistered"].getBool==(model in {amCompute,amExecutive})
      check receipt["metacognition"].getBool==(model in {amMeta,amExecutive})
      check receipt["finalization"].getBool==(model in {amFinal,amExecutive})
      check receipt["postures"].getBool==(model in {amPostures,amExecutive})
      check p.calls==0
      check a.session.entries.len==0
      for other in AgentModel:
        if other!=model:
          expect ValueError: discard inspectAgentModel(a,other)
      a.storage.close()
