## Installed AllModels consumer; the only endpoint is the local HTTP fixture.
import std/[os, strutils, options]
import nimagent
import nimagent/memory/session

var route = defaultAllModelsRouting()
route.only = @["fixture-upstream"]
route.allowFallbacks = some(false)
route.sortByPrice = true
route.maxPromptPrice = some(1.0)
route.maxCompletionPrice = some(3.0)
var endpoint = getEnv("NIMAGENT_FIXTURE_URL")
endpoint.removeSuffix("/v1")
let p = newAllModelsProvider(model = "fixture", apiKey = "fixture-allmodels",
  routing = route, baseUrl = endpoint & "/oai")
let msg = waitFor p.generate(@[userMsg("fixture")])
doAssert msg.content == "42" and msg.servedProvider == "fixture-upstream"
doAssert msg.usage.totalTokens == 12
doAssert messageFromJson(messageToJson(msg)).servedProvider == "fixture-upstream"
let streamed = waitFor p.generateStream(@[userMsg("fixture")], nil)
doAssert streamed.content == "42" and streamed.servedProvider == msg.servedProvider
doAssert streamed.usage.totalTokens == 12
for model in ["unavailable", "wrong-route"]:
  let candidate = p.copyWithModel(model)
  var refused = false
  try: discard waitFor candidate.generate(@[userMsg("fixture")])
  except ValueError: refused = true
  doAssert refused
echo "ALLMODELS routing, streaming, refusal and receipt verified"
