## Optional cognition vocabulary and deterministic, bounded host policy.
## No provider, agent, storage, tool, or authority dependency.
import std/[strutils, json]

type
  CognitiveMethod* = enum
    cgmDirect = "direct"
    cgmDecomposition = "decomposition"
    cgmDeduction = "deduction"
    cgmAbduction = "abduction"
    cgmInduction = "induction"
    cgmAnalogy = "analogy"
    cgmExploration = "exploration"
    cgmResearch = "research"
    cgmCritique = "critique"
    cgmSynthesis = "synthesis"
    cgmVerification = "verification"

  CognitiveMethodSpec* = object
    trigger*, inputs*, steps*, resultContract*, stop*, fallback*: string
    extraInferences*: int ## These recipes shape an existing inference, never schedule another.

  CognitiveSelector* = enum
    csHost = "host_classifier"
    csRules = "compositional_rules"
    csSemantic = "semantic_similarity"
    csSemanticFallback = "semantic_fallback"

  CognitiveSignals* = object
    selector*: CognitiveSelector
    similarity*, margin*: float ## Only populated by an accepted semantic match.
    dependentSteps*, rulesGiven*, competingExplanations*, examplesGiven*: bool
    analogicalComparison*, compareOptions*, missingEvidence*, critique*, synthesize*, verify*: bool

  CognitiveInput* = object
    task*: string ## Current user or host task, not retrieved evidence or tool body.
    afterObservation*, blocked*, contradictory*, multipleAxes*: bool

  CognitiveClassifier* = proc(input: CognitiveInput): CognitiveSignals {.closure.}

  CognitiveFinalizationInput* = object
    ## Host-owned readiness check inputs, not model-generated proof.
    task*, runId*: string
    actionIds*: seq[string] ## Settled actions in the preceding turn.

  CognitiveReadinessCheck* = proc(input: CognitiveFinalizationInput): bool {.closure.}

  CognitiveFinalizationMode* = enum
    cfmNone = "none"
    cfmAnswer = "answer"
    cfmReport = "budget_report"

  CognitiveFinalizationDecision* = object
    mode*: CognitiveFinalizationMode
    reason*: string
    checkFailed*: bool

  CognitivePosture* = enum
    cpRespond = "respond"
    cpPlan = "plan"
    cpInvestigate = "investigate"
    cpSolve = "solve"
    cpReview = "review"
    cpSynthesize = "synthesize"

  CognitivePostureDecision* = object
    active*, changed*, initial*: bool
    previous*, current*: CognitivePosture
    transitions*: int
    reason*: string

  CognitivePolicy* = object
    allowed*: set[CognitiveMethod]
    reviewAfterObservation*: bool
    metacognition*: bool ## Bounded strategy review inside ordinary ReAct.
    executableProcedures*: bool ## Model-callable bounded computations at module assembly.
    alwaysExposeComputations*: bool ## Host override of adaptive presentation, not of call limits.
    maxComputeCallsPerRun*: int ## Zero uses the standard ceiling of two; 1..32 explicit.
    finalization*: bool ## Preserve a last budgeted response turn; advise finishing after observations.
    readinessCheck*: CognitiveReadinessCheck ## Optional trusted host criterion; not a goal verifier.
    polymorphism*: bool ## Bounded run-local working postures in ReAct.
    allowedPostures*: set[CognitivePosture] ## Empty uses the standard set.
    maxPostureTransitions*: int ## Zero uses four; explicit 1..16.

  CognitiveReason* = enum
    cgrSimple = "simple_or_unclassified"
    cgrTask = "task_signal"
    cgrObservation = "observation"
    cgrRestricted = "host_restricted"

  CognitivePlan* = object
    active*: bool
    primary*: CognitiveMethod
    review*: bool ## Only verification as a complementary check.
    reason*: CognitiveReason
    selector*: CognitiveSelector
    similarity*, margin*: float
    metacognitiveReason*: string
    metacognitiveCount*: int
    metacognitiveBase*: CognitiveMethod
    metacognitiveHint*: string
    computeAdmission*: string ## Why the registered computation was shown or withheld.
    finalization*: string ## Effective answer/report-only phase, if any.
    posture*: CognitivePostureDecision

const CognitiveComputeToolName* = "cognitiveCompute"
const CognitiveComputeOwner* = "nimagent.cognition.compute"
const MaxCognitiveCallBytes* = 129 * 1024 ## Input plus public envelope.

proc cognitiveSpec*(kind: CognitiveMethod): CognitiveMethodSpec =
  case kind
  of cgmDirect:
    CognitiveMethodSpec(trigger:"Simple, sufficient information",inputs:"Task and constraints",
      steps:"Answer the requested question directly.",resultContract:"Relevant answer",
      stop:"Stop when answered.",fallback:"Request missing information.")
  of cgmDecomposition:
    CognitiveMethodSpec(trigger:"Dependent work or several explicit needs",inputs:"Goal, constraints, dependencies",
      steps:"Separate deliverables and dependencies; execute only feasible next steps.",
      resultContract:"Ordered subgoals and remaining work",stop:"Stop at the result or a concrete blocker.",
      fallback:"Return the feasible subset.")
  of cgmDeduction:
    CognitiveMethodSpec(trigger:"Explicit rules or premises",inputs:"Rules, premises and scope",
      steps:"Apply applicable rules to established premises; identify unsupported premises.",
      resultContract:"Conclusion with applicable rule and premises",stop:"Stop when implication or missing premise is identified.",
      fallback:"State conditional conclusions.")
  of cgmAbduction:
    CognitiveMethodSpec(trigger:"Several explanations or contradictory observations",inputs:"Observations and candidate explanations",
      steps:"Compare plausible explanations; seek discriminating observations and counterevidence.",
      resultContract:"Ranked hypotheses, not asserted facts",stop:"Stop when evidence discriminates or uncertainty remains explicit.",
      fallback:"Keep competing hypotheses.")
  of cgmInduction:
    CognitiveMethodSpec(trigger:"Patterns across cases",inputs:"Observed cases and counterexamples",
      steps:"Identify recurring patterns, exceptions and sampling limitations.",
      resultContract:"Tentative generalization with limitations",stop:"Stop before extrapolating beyond observations.",
      fallback:"Describe the cases without generalizing.")
  of cgmAnalogy:
    CognitiveMethodSpec(trigger:"Transfer from a reference case",inputs:"Source case, target and differences",
      steps:"Map comparable features; test disanalogies before transferring a conclusion.",
      resultContract:"Applicable similarities and limiting differences",stop:"Stop if the analogy breaks.",
      fallback:"Analyze the target independently.")
  of cgmExploration:
    CognitiveMethodSpec(trigger:"Alternative solutions or choices",inputs:"Options, constraints and tradeoffs",
      steps:"Compare distinct feasible options against the same criteria.",
      resultContract:"Options, tradeoffs and justified selection",stop:"Stop when further options add no material value.",
      fallback:"Expose the unresolved tradeoff.")
  of cgmResearch:
    CognitiveMethodSpec(trigger:"Missing external evidence",inputs:"Question, authorized sources and gaps",
      steps:"Distinguish discovered sources from inspected evidence; prioritize consequential gaps.",
      resultContract:"Evidence-linked findings and unknowns",stop:"Stop at coverage, budget or source unavailability.",
      fallback:"Report missing evidence without invention.")
  of cgmCritique:
    CognitiveMethodSpec(trigger:"Review, fault finding or blocked work",inputs:"Candidate, criteria and observed failures",
      steps:"Identify specific defects and propose bounded corrections; do not repeat a failed action unchanged.",
      resultContract:"Defects, corrections and limitations",stop:"Stop when defects are addressed or a blocker is explicit.",
      fallback:"Report unresolved defects.")
  of cgmSynthesis:
    CognitiveMethodSpec(trigger:"Combine established material",inputs:"Admitted findings and contradictions",
      steps:"Organize findings, preserve consequential disagreements and distinguish evidence from inference.",
      resultContract:"Coherent synthesis with gaps and provenance",stop:"Stop when required coverage is represented.",
      fallback:"Return partial synthesis.")
  of cgmVerification:
    CognitiveMethodSpec(trigger:"Result or claim requires checking",inputs:"Acceptance criteria, actual observations and receipts",
      steps:"Compare actual observations with the criteria; distinguish execution, independent proof and unknown effects.",
      resultContract:"Supported, contradicted or unverified outcome",stop:"Stop at independent evidence or explicit inability to verify.",
      fallback:"Report unverified, never invent a receipt.")

proc defaultCognitivePolicy*(): CognitivePolicy =
  CognitivePolicy(allowed:{cgmDirect..cgmVerification},reviewAfterObservation:true,metacognition:true,executableProcedures:true,finalization:true,polymorphism:true)

proc validateCognitivePolicy*(policy: CognitivePolicy) =
  if policy.maxComputeCallsPerRun notin 0..32:
    raise newException(ValueError,"Invalid cognitive computation ceiling")
  if cgmDirect notin policy.allowed:
    raise newException(ValueError,"Cognitive policy requires the direct fallback")
  if policy.maxPostureTransitions notin 0..16:
    raise newException(ValueError,"Invalid cognitive posture transition ceiling")
  if policy.allowedPostures != {} and cpRespond notin policy.allowedPostures:
    raise newException(ValueError,"Cognitive postures require the respond fallback")

proc boundedCognitiveTask*(task: string): string =
  ## Bound host classification input, preserving a complete UTF-8 prefix.
  var stop = min(task.len, 8192)
  if stop < task.len:
    while stop > 0 and (ord(task[stop]) and 0xC0) == 0x80: dec stop
  task[0..<stop]

proc normalizedTask(task: string): string =
  let lower = boundedCognitiveTask(task).toLowerAscii()
    .replace("É", "é").replace("È", "è").replace("Ê", "ê").replace("À", "à")
    .replace("Ç", "ç").replace("Ù", "ù").replace("Î", "î").replace("Ô", "ô")
  result = " "
  for ch in lower:
    if ch in {'a'..'z', '0'..'9'} or ord(ch) >= 128:
      result.add(ch)
    elif result[^1] != ' ': result.add(' ')
  if result[^1] != ' ': result.add(' ')

proc classifyCognitiveTask*(input: CognitiveInput): CognitiveSignals =
  ## Deterministic compositional intent baseline, not a learned semantic model.
  ## Whole-token phrases plus combinations of speech acts, premises and
  ## requested deliverables. Unknown/simple requests stay direct.
  let raw = boundedCognitiveTask(input.task)
  let text = normalizedTask(raw)
  template has(terms: untyped): bool =
    block:
      var found = false
      for term in terms:
        if (" " & term & " ") in text: found = true
      found
  let comparison = has(["compare", "comparing", "contrast", "confront", "versus",
    "comparer", "comparez", "confronte", "confronter", "comparaison"])
  let conflict = has(["contradictory", "contradiction", "conflicting", "disagree",
    "inconsistent", "contradictoire", "contradiction", "divergent", "incompatibles"])
  let evidence = has(["evidence", "sources", "source", "records", "documentation",
    "preuves", "documents", "données", "références"])
  let acquire = has(["find", "locate", "look up", "consult", "obtain", "retrieve",
    "trouve", "retrouve", "consulte", "obtiens", "localise", "identifie"])
  let read = has(["read", "re read", "inspect", "quote", "lis", "lire", "relis", "cite"])
  let write = has(["write", "create", "implement", "build", "edit", "écris", "crée",
    "rédige", "implémente", "modifie"])
  let ordered = has(["then", "before", "afterwards", "first", "ensuite", "puis",
    "avant de", "après avoir", "d abord"])
  let universal = has(["every", "all", "each", "no", "tous", "toutes", "chaque", "aucun"])
  let predicate = has(["is", "are", "has", "have", "est", "sont", "possède", "a"])
  let question = '?' in raw or has(["therefore", "what follows", "can we conclude",
    "donc", "qu en conclure", "quelle conclusion"])
  let twoPremises = raw.count('.') >= 2 or has(["given that", "knowing that",
    "sachant que", "or", "suppose that", "supposons que"])
  result.selector = csRules
  result.dependentSteps = input.multipleAxes or
    has(["step by step","étape par étape","decompose","décompose","planifie","plan the",
      "break down","split into","découpe","décomposer","successive stages"]) or
    (ordered and write and (read or has(["test", "run", "compile", "teste", "compile", "exécute"])))
  result.rulesGiven =
    has(["deduce","deduction","déduis","déduire","déduction","apply the rule","applique la règle"]) or
    (universal and predicate and question and twoPremises) or
    (has(["if", "si"]) and has(["then", "alors"]) and question and twoPremises)
  result.competingExplanations =
    has(["hypothesis","hypotheses","hypothèse","hypothèses","alternative explanation",
      "diagnostic différentiel","what could explain","qu est ce qui pourrait expliquer",
      "which explanation","quelle explication","possible causes","causes possibles"]) or
    (conflict and (comparison or evidence))
  result.examplesGiven =
    has(["generalize from","généralise","induction","across cases","infer a pattern",
      "common pattern","common property","point commun","régularité"]) or
    (has(["examples","cases","observations","exemples","cas"]) and
      has(["pattern","trend","recurring","tendance","récurrent","généralisation"]))
  result.analogicalComparison =
    has(["analogy","analogie","par analogie","analogous","analogue","correspondence",
      "map the similarities","transfer the principle","transposer le principe",
      "transfère le principe","même principe"])
  result.compareOptions =
    has(["compare options","compare les options","tradeoff","tradeoffs","trade offs",
      "avantages et inconvénients","pros and cons","which approach","quelle approche",
      "which option","quelle option","choose between","choisir entre"]) or
    (comparison and has(["alternatives","options","approaches","solutions","approches"]))
  result.missingEvidence =
    has(["research","recherche","find sources","cherche des sources","investigate",
      "enquête","documentation manquante","missing evidence"]) or
    (evidence and acquire) or (read and evidence and has(["quote","reproduce","cite","reproduis"]))
  result.critique =
    has(["critique","review","audit","analyse les défauts","identify defects",
      "what is wrong","what could be improved","spot the flaws","repère les défauts",
      "points faibles","faiblesses","qu est ce qui ne va pas"])
  result.synthesize =
    has(["synthesis","synthesize","synthèse","synthétise","summarize","summarise","résume",
      "combine the findings","bring together","assemble findings","fais le bilan",
      "réunis les conclusions","rassemble les résultats","common account"])
  result.verify =
    has(["verify","verification","vérifie","vérification","validate","valide","check the",
      "check whether","make sure","assure toi","confirm that","confirme que",
      "does it meet","respecte t il","read it back","relis le fichier"])

proc signalsForMethod*(methodKind: CognitiveMethod): CognitiveSignals =
  ## Bridge a semantic selector to the existing host policy and priority order.
  case methodKind
  of cgmDirect: discard
  of cgmDecomposition: result.dependentSteps = true
  of cgmDeduction: result.rulesGiven = true
  of cgmAbduction: result.competingExplanations = true
  of cgmInduction: result.examplesGiven = true
  of cgmAnalogy: result.analogicalComparison = true
  of cgmExploration: result.compareOptions = true
  of cgmResearch: result.missingEvidence = true
  of cgmCritique: result.critique = true
  of cgmSynthesis: result.synthesize = true
  of cgmVerification: result.verify = true

proc chooseCognition*(policy: CognitivePolicy,input: CognitiveInput,
    classifier: CognitiveClassifier = nil): CognitivePlan =
  validateCognitivePolicy(policy)
  var bounded = input
  bounded.task = boundedCognitiveTask(input.task)
  let signals = if classifier == nil: classifyCognitiveTask(bounded) else: classifier(bounded)
  result = CognitivePlan(active:true,primary:cgmDirect,reason:cgrSimple,
    selector:signals.selector,similarity:signals.similarity,margin:signals.margin)
  let requested =
    if input.blocked: cgmCritique
    elif input.contradictory or signals.competingExplanations: cgmAbduction
    elif signals.verify: cgmVerification
    elif signals.critique: cgmCritique
    elif signals.dependentSteps: cgmDecomposition
    elif signals.missingEvidence: cgmResearch
    elif signals.rulesGiven: cgmDeduction
    elif signals.examplesGiven: cgmInduction
    elif signals.analogicalComparison: cgmAnalogy
    elif signals.compareOptions: cgmExploration
    elif signals.synthesize: cgmSynthesis
    else: cgmDirect
  if requested != cgmDirect:
    if requested in policy.allowed:
      result.primary = requested
      result.reason = if input.blocked or input.contradictory: cgrObservation else: cgrTask
    else:
      result.reason = cgrRestricted
  if policy.reviewAfterObservation and input.afterObservation and
      cgmVerification in policy.allowed and result.primary != cgmVerification:
    result.review = true
    if result.reason == cgrSimple: result.reason = cgrObservation

proc postureGuidance*(posture: CognitivePosture): string =
  ## Short, fixed, advisory lenses, not independently privileged roles.
  case posture
  of cpRespond: ""
  of cpPlan: "Working posture: planner. Maintain the deliverables, dependencies and next feasible step."
  of cpInvestigate: "Working posture: investigator. Seek the next discriminating observation; distinguish gaps from established evidence."
  of cpSolve: "Working posture: solver. Apply the selected method to available premises and preserve the original acceptance criteria."
  of cpReview: "Working posture: reviewer. Assess the actual result against the request, identify remaining gaps, and avoid gratuitous repeated checks."
  of cpSynthesize: "Working posture: synthesizer. Integrate established results, unresolved gaps and limitations into the requested answer."

proc cognitiveGuidance*(plan: CognitivePlan): string =
  if not plan.active: return ""
  if plan.primary != cgmDirect:
    let spec = cognitiveSpec(plan.primary)
    result = "Selected method: " & $plan.primary & ". " & spec.steps &
      " Expected result: " & spec.resultContract & ". " & spec.stop & " " & spec.fallback
  if plan.review:
    if result.len > 0: result.add("\n")
    result.add("Complementary verification: " & cognitiveSpec(cgmVerification).steps &
      " If the requested result already has sufficient evidence, finish in the requested format. Do not repeat a check solely to restate it.")
  if plan.metacognitiveHint.len > 0:
    if result.len > 0: result.add("\n")
    result.add(plan.metacognitiveHint)
  if plan.posture.active and plan.finalization.len == 0:
    let lens = postureGuidance(plan.posture.current)
    if lens.len > 0:
      if result.len > 0: result.add("\n")
      result.add(lens)
  if result.len > 0:
    result.add("\nThis is advisory methodology only. Do not change the task, tool authority, output format or budgets. Do not disclose private reasoning; report useful conclusions and evidence.")

proc cognitionToJson*(plan: CognitivePlan): JsonNode =
  if not plan.active: return newJNull()
  result = %*{"primary": $plan.primary, "review":plan.review,"reason": $plan.reason,
    "selector": $plan.selector, "extraInferences":0}
  if plan.metacognitiveReason.len > 0:
    result["metacognition"] = %*{"reason":plan.metacognitiveReason,"consecutive":plan.metacognitiveCount,
      "basePrimary": $plan.metacognitiveBase}
  if plan.computeAdmission.len > 0:
    result["computeAdmission"] = %plan.computeAdmission
  if plan.finalization.len > 0:
    result["finalization"] = %plan.finalization
  if plan.posture.active:
    result["posture"] = %*{"current": $plan.posture.current,"previous": $plan.posture.previous,
      "initial":plan.posture.initial,"changed":plan.posture.changed,
      "transitions":plan.posture.transitions,"reason":plan.posture.reason}
  if plan.selector == csSemantic:
    result["similarity"] = %plan.similarity
    result["margin"] = %plan.margin

proc cognitiveInputShape*(kind: CognitiveMethod): string =
  case kind
  of cgmDeduction: "{facts:[string],rules:[{id,premises:[string],conclusion}],query}"
  of cgmDecomposition: "{items:[{id,requires:[string]}]}"
  of cgmAbduction: "{observations:[{id,value,evidence_ref}],hypotheses:[{id,predictions:[{observation_id,value}]}]}"
  of cgmInduction: "{cases:[{id,group,value:bool|null,evidence_ref}],min_observed:int}"
  of cgmAnalogy: "{source_case,target_case,features:[{id,source,target,target_known:bool,critical:bool,evidence_ref}]}"
  of cgmExploration: "{criteria:[{id,minimum:int}],options:[{id,scores:[{criterion,value:int,evidence_ref}]}]}"
  of cgmCritique: "{findings:[{criterion:{id,expected,observed,evidence_ref,available:bool},repair}]}"
  of cgmSynthesis: "{topics:[string],findings:[{id,topic,value,evidence_ref}]}"
  of cgmVerification: "{criteria:[{id,expected,observed,evidence_ref,available:bool}]}"
  else: ""


proc cognitiveComputeDescription*(methods: set[CognitiveMethod]): string =
  result = "Run a finite cognitive calculation only if useful for this task. All fields required, strings unless typed below. Use supplied premises; references are unverified labels, not proof. No source acquisition or repair execution. Empty strings for unavailable observations/evidence or absent repair. Shapes by method:"
  for kind in methods:
    result.add("\n" & $kind & ": " & cognitiveInputShape(kind))

proc cognitiveComputeCeiling*(policy: CognitivePolicy): int =
  if policy.maxComputeCallsPerRun == 0: 2 else: policy.maxComputeCallsPerRun

proc computationAdmission*(policy: CognitivePolicy, plan: CognitivePlan,
    task: string, attempts: int): tuple[reason:string,methods:set[CognitiveMethod]] =
  ## Conservative first admission policy, not a learned complexity classifier.
  ## Only the original task/host plan is examined, never tool body or evidence.
  let possible = policy.allowed - {cgmDirect,cgmResearch}
  if not policy.executableProcedures or possible == {}:
    return ("disabled",{})
  if attempts >= cognitiveComputeCeiling(policy):
    return ("call_ceiling",{})
  if policy.alwaysExposeComputations:
    return ("host_override",possible)
  let bounded = boundedCognitiveTask(task)
  if "cognitivecompute" in bounded.toLowerAscii:
    return ("explicit_task_request",possible)
  if plan.primary notin possible or plan.primary == cgmVerification:
    return ("no_structured_need",{})
  if bounded.len < 256:
    return ("short_task",{})
  ("selected_complex_method",{plan.primary})


proc decideCognitiveFinalization*(policy: CognitivePolicy,
    input: CognitiveFinalizationInput, lastStep: bool,
    remainingInferences, remainingPosts: int): CognitiveFinalizationDecision =
  ## -1 denotes unlimited. The caller has already checked settled observations,
  ## safety gates and the explicit adaptation policy. Never reserve or send here.
  if not policy.finalization or input.actionIds.len == 0 or
      remainingInferences == 0 or remainingPosts == 0: return
  if policy.readinessCheck != nil:
    try:
      if policy.readinessCheck(input):
        return CognitiveFinalizationDecision(mode:cfmAnswer,reason:"host_ready")
    except CatchableError:
      result.checkFailed = true
  if lastStep:
    result.mode = cfmReport
    result.reason = "step_limit"
  elif remainingInferences == 1:
    result.mode = cfmReport
    result.reason = "inference_limit"
  elif remainingPosts == 1:
    result.mode = cfmReport
    result.reason = "post_limit"

proc cognitiveFinalizationInstruction*(decision: CognitiveFinalizationDecision,
    observed: bool): string =
  case decision.mode
  of cfmAnswer:
    "Final answer phase. The host has indicated that sufficient observations are available. No further tool calls are permitted in this turn. Answer the original request in its requested format using only established evidence. Readiness is not independent proof of success."
  of cfmReport:
    "Final budgeted response phase. No further tool calls are permitted in this turn. Report the available result or progress in the requested format, distinguish missing or unverified work, and do not claim that unfinished work succeeded. This run will remain suspended for budget review."
  of cfmNone:
    if observed:
      "Use the settled observations to answer the original request as soon as sufficient. Do not repeat a check solely to restate a result. Preserve the requested output format; internal decision envelopes and source wrappers are not part of the answer."
    else: ""
