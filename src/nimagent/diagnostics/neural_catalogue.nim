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
  EnrichedNeuralDatasetSchema* = "nimagent.catalogue-neural-dataset/2"
  EnrichedNeuralReportSchema* = "nimagent.catalogue-neural-shadow/2"
  MaxGroups = 4096
  MaxCandidates = 65536
  FeatureCount = 8
  EnrichedFeatureCount = 16
  HiddenCount = 8

type
  BaseFeature = tuple[kind: string, phase: CataloguePhase, overlap, bucket: int]
  ChoiceFeature = object
    base: BaseFeature
    extra: array[8,int]
  ChoiceGroup = object
    fold, selected: int
    candidates: seq[ChoiceFeature]
  NeuralCatalogueDataset* = object
    profileId: string
    enriched: bool
    groups: seq[ChoiceGroup]
  NeuralCatalogueReport* = object
    profileId*: string
    observed*, predicted*, neuralCorrect*, lexicalCorrect*, stableCorrect*,
      frequencyCorrect*, foldsWithPredictions*: int
    enriched*: bool
    baseNeuralCorrect*, reactiveCorrect*: int
    eligibleForReview*: bool
  Network = object
    hidden, output: DenseLayer
    activation: ActivationLayer
    enriched: bool

proc boundedInt(n: JsonNode, low, high: int): int =
  if n == nil or n.kind != JInt or n.getBiggestInt < low or n.getBiggestInt > high:
    raise newException(ValueError, "Invalid neural dataset integer")
  n.getInt

proc loadNeuralCatalogueDataset*(raw: string, expectedProfile: string): NeuralCatalogueDataset =
  if raw.len notin 1..8_388_608 or expectedProfile.len != 64 or
      not expectedProfile.allCharsInSet({'a'..'f','0'..'9'}):
    raise newException(ValueError, "Invalid neural dataset identity or size")
  let node = parseStrictObject(raw)
  if node{"schema"}.getStr notin [NeuralDatasetSchema, EnrichedNeuralDatasetSchema] or
      node{"profile_id"}.getStr != expectedProfile or
      node{"groups"} == nil or node["groups"].kind != JArray or
      node["groups"].len notin 1..MaxGroups:
    raise newException(ValueError, "Invalid neural dataset schema/profile")
  result.profileId = expectedProfile
  result.enriched = node{"schema"}.getStr == EnrichedNeuralDatasetSchema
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
      if f.kind != JArray or f.len != (if result.enriched: 12 else: 4) or f[0].kind != JString or
          f[0].getStr notin ["code","document"] or f[1].kind != JString:
        raise newException(ValueError, "Malformed neural dataset feature")
      var choice = ChoiceFeature(base:(f[0].getStr, parseEnum[CataloguePhase](f[1].getStr),
        boundedInt(f[2],0,4), boundedInt(f[3],0,12)))
      if result.enriched:
        const ceilings = [64,4,64,8,1,16,10,10]
        for j, ceiling in ceilings:
          choice.extra[j] = boundedInt(f[j+4], (if j == 0: 1 else: 0), ceiling)
        if choice.base.overlap > choice.extra[0] or choice.extra[1] > choice.extra[2] or
            (choice.extra[3] > 0 and choice.base.phase notin {cpAfterSearch,cpAfterBoth}) or
            (choice.extra[4] > 0 and choice.base.phase notin {cpAfterRead,cpAfterBoth}):
          raise newException(ValueError,"Inconsistent enriched prefix features")
      group.candidates.add(choice)
    result.groups.add(group)

proc putFeatures(x: Tensor, row: int, f: ChoiceFeature, enriched: bool) =
  # Explicit one-hot source kind and phase; bounded numeric prefix features.
  x[row, (if f.base.kind == "code": 0 else: 1)] = 1'f32
  x[row, 2+ord(f.base.phase)] = 1'f32
  x[row, 6] = float32(f.base.overlap)/4'f32
  x[row, 7] = float32(f.base.bucket)/12'f32

  if enriched:
    const ceilings = [64'f32,4,64,8,1,16,10,10]
    for j, ceiling in ceilings:
      # Higher signal for earlier search hits; zero means no confirmed hit.
      x[row,8+j] = if j == 3 and f.extra[j] > 0:
        float32(9-f.extra[j])/ceiling
      else: float32(f.extra[j])/ceiling

proc width(enriched: bool): int =
  if enriched: EnrichedFeatureCount else: FeatureCount

proc newNetwork(enriched: bool): Network =
  result = Network(hidden: dense(width(enriched), HiddenCount),
    activation: activationLayer("tanh"), output: dense(HiddenCount, 1), enriched:enriched)
  # Fix exported model parameters independently of the caller's RNG history.
  # dense() itself allocates using NimML's default RNG; this module is offline.
  let rng = newRng(42)
  for layer in [result.hidden, result.output]:
    for i in 0..<layer.W.shape[0]:
      for j in 0..<layer.W.shape[1]:
        layer.W[i,j] = rng.nextF32()-0.5'f32

proc train(groups: seq[ChoiceGroup], epochs: int, enriched: bool): Network =
  var size = 0
  for g in groups: size += g.candidates.len
  let x = zeros([size,width(enriched)])
  var offset = 0
  for g in groups:
    for f in g.candidates:
      putFeatures(x,offset,f,enriched)
      inc offset
  result = newNetwork(enriched)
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
  let x = zeros([candidates.len,width(network.enriched)])
  for i,f in candidates: putFeatures(x,i,f,network.enriched)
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
  result.enriched = dataset.enriched
  for fold in 0..4:
    var training, heldOut: seq[ChoiceGroup]
    var support: Table[BaseFeature,tuple[n,yes:int]]
    for g in dataset.groups:
      if g.fold == fold: heldOut.add(g)
      else:
        training.add(g)
        for i,f in g.candidates:
          var c = support.getOrDefault(f.base)
          inc c.n
          if i == g.selected: inc c.yes
          support[f.base] = c
    if heldOut.len == 0 or training.len < 5: continue
    var supported: seq[ChoiceGroup]
    for g in heldOut:
      var valid = true
      for f in g.candidates:
        if support.getOrDefault(f.base).n < 5: valid = false
      if valid: supported.add(g)
    if supported.len == 0: continue
    let network = train(training,epochs,dataset.enriched)
    var baseNetwork: Network
    if dataset.enriched: baseNetwork = train(training,epochs,false)
    inc result.foldsWithPredictions
    for g in supported:
      var lexical,frequency,reactive = 0
      proc reactiveScore(f: ChoiceFeature): int =
        let relevance = if f.extra[2] > 0: f.extra[1] else: f.base.overlap
        4*relevance + (if f.extra[3] > 0: 21-f.extra[3] else: 0) + f.extra[4]
      proc score(f: ChoiceFeature): float64 =
        let c = support[f.base]
        round(10000*(float64(c.yes)+1)/(float64(c.n)+2))
      for j in 1..<g.candidates.len:
        if g.candidates[j].base.overlap > g.candidates[lexical].base.overlap: lexical = j
        if score(g.candidates[j]) > score(g.candidates[frequency]): frequency = j
        if reactiveScore(g.candidates[j]) > reactiveScore(g.candidates[reactive]): reactive = j
      inc result.predicted
      if predict(network,g.candidates) == g.selected: inc result.neuralCorrect
      if dataset.enriched:
        if predict(baseNetwork,g.candidates) == g.selected: inc result.baseNeuralCorrect
        if reactive == g.selected: inc result.reactiveCorrect
      if lexical == g.selected: inc result.lexicalCorrect
      if frequency == g.selected: inc result.frequencyCorrect
      if g.selected == 0: inc result.stableCorrect
  result.eligibleForReview = result.predicted >= 10 and
    result.predicted*5 >= result.observed*4 and result.foldsWithPredictions >= 3 and
    result.neuralCorrect > result.stableCorrect and
    result.neuralCorrect > result.lexicalCorrect and
    result.neuralCorrect > result.frequencyCorrect
  if dataset.enriched:
    result.eligibleForReview = result.eligibleForReview and
      result.neuralCorrect > result.baseNeuralCorrect and result.neuralCorrect > result.reactiveCorrect

proc reportJson*(r: NeuralCatalogueReport): JsonNode =
  result = %*{"schema":(if r.enriched: EnrichedNeuralReportSchema else: NeuralReportSchema),"profile_id":r.profileId,"deployment":"shadow_only",
    "observed_choices":r.observed,"predicted_choices":r.predicted,
    "abstained":r.observed-r.predicted,"folds_with_predictions":r.foldsWithPredictions,
    "neural_top1_correct":r.neuralCorrect,"lexical_top1_correct":r.lexicalCorrect,
    "stable_top1_correct":r.stableCorrect,"frequency_top1_correct":r.frequencyCorrect,
    "eligible_for_review":r.eligibleForReview}

  if r.enriched:
    result["feature_count"] = %EnrichedFeatureCount
    result["base_neural_top1_correct"] = %r.baseNeuralCorrect
    result["reactive_top1_correct"] = %r.reactiveCorrect
    result["support_basis"] = %"v1_feature_support"
