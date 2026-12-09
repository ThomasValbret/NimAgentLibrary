## Optional semantic selector using host-owned local embeddings.
## No provider, network, storage or runtime dependency. The host callback is
## trusted, must be local and bounded, and must not perform unaccounted LLM calls.
import std/math
import ./catalog

type
  CognitiveEmbedder* = proc(text: string): seq[float] {.closure.}

const
  MaxCognitiveEmbeddingDimensions* = 4096
  DefaultCognitiveSimilarity* = 0.55
  DefaultCognitiveMargin* = 0.08

proc cognitivePrototype*(kind: CognitiveMethod): string =
  ## Fixed bilingual meaning descriptions, independent of tools and user data.
  case kind
  of cgmDirect: "Answer a simple question directly; recall a fact, calculate or translate. Répondre directement, rappeler un fait, calculer ou traduire."
  of cgmDecomposition: "Break a multi-stage objective into dependent deliverables and determine what comes first. Organiser une mission complexe en étapes dépendantes."
  of cgmDeduction: "Derive a necessary conclusion from supplied rules and premises; apply a general rule to a particular case. Tirer une conséquence logique de prémisses."
  of cgmAbduction: "Explain unexpected or conflicting observations by comparing possible causes and identifying discriminating evidence. Départager des explications possibles."
  of cgmInduction: "Infer a tentative recurring pattern from multiple examples or cases and exceptions. Généraliser prudemment à partir de cas observés."
  of cgmAnalogy: "Transfer a principle from a known situation to another by mapping comparable features and differences. Transposer un principe entre deux situations."
  of cgmExploration: "Compare feasible alternatives and choose using constraints and tradeoffs. Explorer des solutions possibles et leurs compromis."
  of cgmResearch: "Locate missing information, inspect relevant sources and establish provenance. Chercher des preuves externes manquantes et examiner les sources."
  of cgmCritique: "Find defects, assess weaknesses and propose repairs to an existing candidate. Identifier les défauts d'un résultat et les corrections."
  of cgmSynthesis: "Combine established findings into a coherent account without losing disagreements. Rassembler les conclusions dans une synthèse."
  of cgmVerification: "Compare a claim or artifact with acceptance criteria and independent observations. Vérifier un résultat à partir de critères et de preuves."

proc normalizedVector(raw: seq[float]): seq[float] =
  if raw.len == 0 or raw.len > MaxCognitiveEmbeddingDimensions: return
  var scale = 0.0
  for value in raw:
    if classify(value) in {fcNan, fcInf, fcNegInf}: return
    scale = max(scale, abs(value))
  if scale == 0.0: return
  var squared = 0.0
  for value in raw:
    let scaled = value / scale
    squared += scaled * scaled
  let norm = sqrt(squared)
  for value in raw: result.add((value / scale) / norm)

proc semanticCognitiveClassifier*(embed: CognitiveEmbedder,
    minSimilarity = DefaultCognitiveSimilarity,
    minMargin = DefaultCognitiveMargin): CognitiveClassifier =
  ## Compute the fixed catalogue vectors once at host composition. Each
  ## classification uses one local task vector and a bounded cosine comparison.
  ## Weak, ambiguous, malformed or failed task vectors fall back to rules.
  if embed == nil or classify(minSimilarity) in {fcNan,fcInf,fcNegInf} or
      classify(minMargin) in {fcNan,fcInf,fcNegInf} or
      minSimilarity < 0.0 or minSimilarity > 1.0 or minMargin <= 0.0 or minMargin > 2.0:
    raise newException(ValueError, "Invalid semantic cognitive classifier")
  var prototypes: array[CognitiveMethod, seq[float]]
  var dimension = 0
  for methodKind in CognitiveMethod:
    let vector = normalizedVector(embed(cognitivePrototype(methodKind)))
    if vector.len == 0 or (dimension > 0 and vector.len != dimension):
      raise newException(ValueError, "Invalid cognitive prototype embedding")
    dimension = vector.len
    prototypes[methodKind] = vector
  result = proc(input: CognitiveInput): CognitiveSignals =
    let task = boundedCognitiveTask(input.task)
    if task.len > 0:
      try:
        let vector = normalizedVector(embed(task))
        if vector.len == dimension:
          var best = -2.0
          var second = -2.0
          var selected = cgmDirect
          for methodKind in CognitiveMethod:
            var score = 0.0
            for i in 0..<dimension: score += vector[i] * prototypes[methodKind][i]
            if score > best:
              second = best
              best = score
              selected = methodKind
            elif score > second:
              second = score
          let margin = best - second
          if best >= minSimilarity and margin >= minMargin:
            result = signalsForMethod(selected)
            result.selector = csSemantic
            result.similarity = best
            result.margin = margin
            return
      except CatchableError:
        discard
    result = classifyCognitiveTask(input)
    result.selector = csSemanticFallback
