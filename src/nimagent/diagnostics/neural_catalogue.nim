## Explicit NimML-dependent, offline shadow learner. It predicts the next
## observed catalogue source choice; it never installs a ranker in an Agent.
## No imports from the NimAgent facade, core, default diagnostics or runtime.
import std/[json, math, strutils, tables]
import nimml
import ../context/catalogue_forecast
import ../validation/strict_json

const
  NeuralDatasetSchema* = "nimagent.catalogue-neural-dataset/1"
  NeuralReportSchema* = "nimagent.catalogue-neural-shadow/1"
  MaxGroups = 4096
  MaxCandidates = 65536
  FeatureCount = 8
  HiddenCount = 8

type
  ChoiceFeature = tuple[kind: string, phase: CataloguePhase, overlap, bucket: int]
  ChoiceGroup = object
    fold, selected: int
    candidates: seq[ChoiceFeature]
  NeuralCatalogueDataset* = object
    profileId: string
    groups: seq[ChoiceGroup]
  NeuralCatalogueReport* = object
    profileId*: string
    observed*, predicted*, neuralCorrect*, lexicalCorrect*, stableCorrect*,
      frequencyCorrect*, foldsWithPredictions*: int
    eligibleForReview*: bool
  Network = object
    hidden, output: DenseLayer
    activation: ActivationLayer

proc boundedInt(n: JsonNode, low, high: int): int =
  if n == nil or n.kind != JInt or n.getBiggestInt < low or n.getBiggestInt > high:
    raise newException(ValueError, "Invalid neural dataset integer")
  n.getInt

proc loadNeuralCatalogueDataset*(raw: string, expectedProfile: string): NeuralCatalogueDataset =
  if raw.len notin 1..8_388_608 or expectedProfile.len != 64 or
      not expectedProfile.allCharsInSet({'a'..'f','0'..'9'}):
    raise newException(ValueError, "Invalid neural dataset identity or size")
  let node = parseStrictObject(raw)
  if node{"schema"}.getStr != NeuralDatasetSchema or
      node{"profile_id"}.getStr != expectedProfile or
      node{"groups"} == nil or node["groups"].kind != JArray or
      node["groups"].len notin 1..MaxGroups:
    raise newException(ValueError, "Invalid neural dataset schema/profile")
  result.profileId = expectedProfile
  var total = 0
  for row in node["groups"]:
    if row.kind != JObject or row{"candidates"} == nil or
        row["candidates"].kind != JArray or
        row["candidates"].len notin 2..MaxForecastSources:
      raise newException(ValueError, "Invalid neural choice set")
    total += row["candidates"].len
    if total > MaxCandidates:
      raise newException(ValueError, "Neural dataset candidate ceiling exceeded")
    var group = ChoiceGroup(fold: boundedInt(row{"fold"},0,4),
      selected: boundedInt(row{"selected"},0,row["candidates"].len-1))
    for f in row["candidates"]:
      if f.kind != JArray or f.len != 4 or f[0].kind != JString or
          f[0].getStr notin ["code","document"] or f[1].kind != JString:
        raise newException(ValueError, "Malformed neural dataset feature")
      group.candidates.add((f[0].getStr, parseEnum[CataloguePhase](f[1].getStr),
        boundedInt(f[2],0,4), boundedInt(f[3],0,12)))
    result.groups.add(group)

proc putFeatures(x: Tensor, row: int, f: ChoiceFeature) =
  # Explicit one-hot source kind and phase; bounded numeric prefix features.
  x[row, (if f.kind == "code": 0 else: 1)] = 1'f32
  x[row, 2+ord(f.phase)] = 1'f32
  x[row, 6] = float32(f.overlap)/4'f32
  x[row, 7] = float32(f.bucket)/12'f32

proc newNetwork(): Network =
  result = Network(hidden: dense(FeatureCount, HiddenCount),
    activation: activationLayer("tanh"), output: dense(HiddenCount, 1))
  # Fix exported model parameters independently of the caller's RNG history.
  # dense() itself allocates using NimML's default RNG; this module is offline.
  let rng = newRng(42)
  for layer in [result.hidden, result.output]:
    for i in 0..<layer.W.shape[0]:
      for j in 0..<layer.W.shape[1]:
        layer.W[i,j] = rng.nextF32()-0.5'f32

proc train(groups: seq[ChoiceGroup], epochs: int): Network =
  var size = 0
  for g in groups: size += g.candidates.len
  let x = zeros([size,FeatureCount])
  var offset = 0
  for g in groups:
    for f in g.candidates:
      putFeatures(x,offset,f)
      inc offset
  result = newNetwork()
  for epoch in 0..<epochs:
    zeroLayerGrads(result.hidden)
    zeroLayerGrads(result.output)
    let h = forward(result.hidden,x)
    let a = forward(result.activation,h)
    let y = forward(result.output,a)
    let grad = zeros([size,1])
    offset = 0
    # Listwise cross-entropy, each verified choice group has equal weight.
    # Do NOT turn unchosen candidates into independent relevance negatives.
    for g in groups:
      var highest = float64(y[offset,0])
      for j in 1..<g.candidates.len:
        highest = max(highest,float64(y[offset+j,0]))
      if classify(highest) in {fcNan,fcInf,fcNegInf}:
        raise newException(ValueError,"Non-finite neural model")
      var total = 0.0
      for j in 0..<g.candidates.len:
        total += exp(float64(y[offset+j,0])-highest)
      if classify(total) in {fcNan,fcInf,fcNegInf} or total <= 0:
        raise newException(ValueError,"Non-finite neural choice loss")
      for j in 0..<g.candidates.len:
        let probability = exp(float64(y[offset+j,0])-highest)/total
        grad[offset+j,0] = float32((probability - (if j == g.selected: 1.0 else: 0.0))/float64(groups.len))
      offset += g.candidates.len
    let da = backward(result.output,grad)
    let dh = backward(result.activation,da)
    discard backward(result.hidden,dh)
    sgdStep(result.hidden,0.2'f32)
    sgdStep(result.output,0.2'f32)

proc predict(network: Network, candidates: seq[ChoiceFeature]): int =
  let x = zeros([candidates.len,FeatureCount])
  for i,f in candidates: putFeatures(x,i,f)
  # forwardCtx avoids retaining training state for the shadow evaluation.
  let h = forwardCtx(network.hidden,x).y
  let a = forwardCtx(network.activation,h).y
  let y = forwardCtx(network.output,a).y
  for i in 0..<candidates.len:
    if classify(y[i,0]) in {fcNan,fcInf,fcNegInf}:
      raise newException(ValueError,"Non-finite neural ranking")
    if y[i,0] > y[result,0]: result = i

proc evaluateNeuralCatalogue*(dataset: NeuralCatalogueDataset, epochs = 80): NeuralCatalogueReport =
  ## Disjoint whole-family folds. Identical scored sets for all four rankers.
  ## Restricted to the same observed-feature support as the frequency ranker.
  if dataset.groups.len == 0 or epochs notin 1..300:
    raise newException(ValueError,"Invalid neural evaluation")
  result.profileId = dataset.profileId
  result.observed = dataset.groups.len
  for fold in 0..4:
    var training, heldOut: seq[ChoiceGroup]
    var support: Table[ChoiceFeature,tuple[n,yes:int]]
    for g in dataset.groups:
      if g.fold == fold: heldOut.add(g)
      else:
        training.add(g)
        for i,f in g.candidates:
          var c = support.getOrDefault(f)
          inc c.n
          if i == g.selected: inc c.yes
          support[f] = c
    if heldOut.len == 0 or training.len < 5: continue
    var supported: seq[ChoiceGroup]
    for g in heldOut:
      var valid = true
      for f in g.candidates:
        if support.getOrDefault(f).n < 5: valid = false
      if valid: supported.add(g)
    if supported.len == 0: continue
    let network = train(training,epochs)
    inc result.foldsWithPredictions
    for g in supported:
      var lexical,frequency = 0
      proc score(f: ChoiceFeature): float64 =
        let c = support[f]
        round(10000*(float64(c.yes)+1)/(float64(c.n)+2))
      for j in 1..<g.candidates.len:
        if g.candidates[j].overlap > g.candidates[lexical].overlap: lexical = j
        if score(g.candidates[j]) > score(g.candidates[frequency]): frequency = j
      inc result.predicted
      if predict(network,g.candidates) == g.selected: inc result.neuralCorrect
      if lexical == g.selected: inc result.lexicalCorrect
      if frequency == g.selected: inc result.frequencyCorrect
      if g.selected == 0: inc result.stableCorrect
  result.eligibleForReview = result.predicted >= 10 and
    result.predicted*5 >= result.observed*4 and result.foldsWithPredictions >= 3 and
    result.neuralCorrect > result.stableCorrect and
    result.neuralCorrect > result.lexicalCorrect and
    result.neuralCorrect > result.frequencyCorrect

proc reportJson*(r: NeuralCatalogueReport): JsonNode =
  %*{"schema":NeuralReportSchema,"profile_id":r.profileId,"deployment":"shadow_only",
    "observed_choices":r.observed,"predicted_choices":r.predicted,
    "abstained":r.observed-r.predicted,"folds_with_predictions":r.foldsWithPredictions,
    "neural_top1_correct":r.neuralCorrect,"lexical_top1_correct":r.lexicalCorrect,
    "stable_top1_correct":r.stableCorrect,"frequency_top1_correct":r.frequencyCorrect,
    "eligible_for_review":r.eligibleForReview}
