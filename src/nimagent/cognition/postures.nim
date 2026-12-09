## Finite run-local posture controller. No authority, provider, storage or
## execution dependencies. The permanent host role is not a transition target.
import std/json
import ./catalog

type
  CognitivePostureState* = ref object
    initialized: bool
    current: CognitivePosture
    lastMethod: CognitiveMethod
    transitions: int

proc newCognitivePostureState*(): CognitivePostureState =
  CognitivePostureState()

proc methodPosture*(kind: CognitiveMethod): CognitivePosture =
  case kind
  of cgmDirect: cpRespond
  of cgmDecomposition: cpPlan
  of cgmResearch,cgmAbduction,cgmExploration: cpInvestigate
  of cgmDeduction,cgmInduction,cgmAnalogy: cpSolve
  of cgmCritique,cgmVerification: cpReview
  of cgmSynthesis: cpSynthesize

proc choosePosture*(state: CognitivePostureState, policy: CognitivePolicy,
    plan: CognitivePlan, settledObservation: bool,
    finalization = CognitiveFinalizationDecision()): CognitivePostureDecision =
  ## Call once per ordinary decision, after the method selector and before
  ## budgeting. Only a settled preceding batch, typed strategy revision or
  ## actual finalization phase can drive a transition. Never infer evidence
  ## sufficiency from a tool body, or change the selected method.
  if state == nil or not policy.polymorphism or not plan.active: return
  validateCognitivePolicy(policy)
  let allowed = if policy.allowedPostures == {}: {cpRespond..cpSynthesize}
                else: policy.allowedPostures
  let ceiling = if policy.maxPostureTransitions == 0: 4
                else: policy.maxPostureTransitions
  let base = methodPosture(plan.primary)
  var desired = if state.initialized: state.current else: base
  var reason = if state.initialized: "retained" else: "initial_method"
  if finalization.mode != cfmNone:
    desired = cpSynthesize
    reason = "finalization"
  elif plan.metacognitiveReason.len > 0:
    desired = base
    reason = "strategy_revision"
  elif state.initialized and plan.primary != state.lastMethod:
    desired = base
    reason = "method_changed"
  elif state.initialized and settledObservation and policy.reviewAfterObservation and
      cgmVerification in policy.allowed and state.current in {cpPlan,cpInvestigate,cpSolve}:
    desired = cpReview
    reason = "settled_observation"
  if desired notin allowed:
    desired = if base in allowed: base else: cpRespond
    reason = "host_restricted"
  result.active = true
  result.previous = state.current
  result.initial = not state.initialized
  if not state.initialized:
    state.initialized = true
    state.current = desired
    result.previous = desired
  elif desired != state.current:
    if state.transitions >= ceiling:
      reason = "transition_ceiling"
    else:
      inc state.transitions
      state.current = desired
      result.changed = true
  state.lastMethod = plan.primary
  result.current = state.current
  result.transitions = state.transitions
  result.reason = reason

proc postureDecisionJson*(decision: CognitivePostureDecision): JsonNode =
  if not decision.active: return newJNull()
  %*{"policy":"nimagent/posture/1","previous": $decision.previous,
    "current": $decision.current,"initial":decision.initial,
    "changed":decision.changed,"transitions":decision.transitions,
    "reason":decision.reason}
