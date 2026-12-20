import std/[json, strutils, unittest]
import nimagent/diagnostics/neural_catalogue

const id = repeat("a",64)

proc dataset(folds = 5, unknown = false): JsonNode =
  result = %*{"schema":NeuralDatasetSchema,"profile_id":id,"groups":[]}
  for fold in 0..<folds:
    for _ in 0..<6:
      result["groups"].add(%*{"fold":fold,"selected":1,"candidates":[
        ["code","initial",4,0],["code","initial",0,1]]})
  if unknown:
    result["groups"].add(%*{"fold":0,"selected":0,"candidates":[
      ["document","after_read",0,0],["code","initial",0,1]]})

suite "Explicit NimML shadow catalogue":
  test "learns a choice that contradicts lexical and stable rankings":
    let data = loadNeuralCatalogueDataset($dataset(),id)
    let r = evaluateNeuralCatalogue(data)
    check r.observed == 30
    check r.predicted == 30
    check r.neuralCorrect == 30
    check r.lexicalCorrect == 0
    check r.stableCorrect == 0
    check r.frequencyCorrect == 30
    check not r.eligibleForReview # never beat the frequency baseline
    check reportJson(r) == reportJson(evaluateNeuralCatalogue(data))
  test "only held-out supported choices are compared":
    let r = evaluateNeuralCatalogue(loadNeuralCatalogueDataset($dataset(unknown=true),id))
    check r.observed == 31
    check r.predicted == 30
    let one = evaluateNeuralCatalogue(loadNeuralCatalogueDataset($dataset(1),id))
    check one.observed == 6
    check one.predicted == 0
  test "invalid profile and feature data fail closed":
    expect ValueError: discard loadNeuralCatalogueDataset($dataset(),repeat("b",64))
    let bad = dataset()
    bad["groups"][0]["selected"] = %2
    expect ValueError: discard loadNeuralCatalogueDataset($bad,id)
    bad["groups"][0]["selected"] = %0
    bad["groups"][0]["candidates"][0].elems[2] = %5
    expect ValueError: discard loadNeuralCatalogueDataset($bad,id)
    expect ValueError: discard evaluateNeuralCatalogue(loadNeuralCatalogueDataset($dataset(),id),301)
