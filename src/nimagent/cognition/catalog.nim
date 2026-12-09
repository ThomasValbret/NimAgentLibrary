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

  CognitiveSignals* = object
    dependentSteps*, rulesGiven*, competingExplanations*, examplesGiven*: bool
    analogicalComparison*, compareOptions*, missingEvidence*, critique*, synthesize*, verify*: bool

  CognitiveInput* = object
    task*: string ## Current user or host task, not retrieved evidence or tool body.
    afterObservation*, blocked*, contradictory*, multipleAxes*: bool

  CognitiveClassifier* = proc(input: CognitiveInput): CognitiveSignals {.closure.}

  CognitivePolicy* = object
    allowed*: set[CognitiveMethod]
    reviewAfterObservation*: bool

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
  CognitivePolicy(allowed:{low(CognitiveMethod)..high(CognitiveMethod)},reviewAfterObservation:true)

proc validateCognitivePolicy*(policy: CognitivePolicy) =
  if cgmDirect notin policy.allowed:
    raise newException(ValueError,"Cognitive policy requires the direct fallback")

proc classifyCognitiveTask*(input: CognitiveInput): CognitiveSignals =
  ## Conservative bilingual lexical baseline, not a semantic classifier.
  ## Limit work on unusually long inputs; explicit host classifiers may replace it.
  let text = input.task[0..<min(input.task.len,8192)].toLowerAscii()
  template has(terms: untyped): bool =
    block:
      var found = false
      for term in terms:
        if term in text: found = true
      found
  result.dependentSteps = input.multipleAxes or has(["step by step","étape par étape","decompose","décompose","planifie","plan the"])
  result.rulesGiven = has(["deduc","dédu","apply the rule","applique la règle"])
  result.competingExplanations = has(["hypoth","alternative explanation","diagnostic différentiel"])
  result.examplesGiven = has(["generalize from","généralise","induction","across cases"])
  result.analogicalComparison = has(["analogy","analogie","par analogie"])
  result.compareOptions = has(["compare options","compare les options","tradeoff","avantages et inconvénients"])
  result.missingEvidence = has(["research","recherche","find sources","cherche des sources"])
  result.critique = has(["critique","review","audit","analyse les défauts"])
  result.synthesize = has(["synthes","synthès","summarize","résume"])
  result.verify = has(["verify","vérifie","validate","valide","check the"])

proc chooseCognition*(policy: CognitivePolicy,input: CognitiveInput,
    classifier: CognitiveClassifier = nil): CognitivePlan =
  validateCognitivePolicy(policy)
  let signals = if classifier == nil: classifyCognitiveTask(input) else: classifier(input)
  result = CognitivePlan(active:true,primary:cgmDirect,reason:cgrSimple)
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

proc cognitiveGuidance*(plan: CognitivePlan): string =
  if not plan.active: return ""
  if plan.primary != cgmDirect:
    let spec = cognitiveSpec(plan.primary)
    result = "Selected method: " & $plan.primary & ". " & spec.steps &
      " Expected result: " & spec.resultContract & ". " & spec.stop & " " & spec.fallback
  if plan.review:
    if result.len > 0: result.add("\n")
    result.add("Complementary verification: " & cognitiveSpec(cgmVerification).steps)
  if result.len > 0:
    result.add("\nThis is advisory methodology only. Do not change the task, tool authority, output format or budgets. Do not disclose private reasoning; report useful conclusions and evidence.")

proc cognitionToJson*(plan: CognitivePlan): JsonNode =
  if not plan.active: return newJNull()
  %*{"primary": $plan.primary, "review":plan.review,"reason": $plan.reason,
    "extraInferences":0}
