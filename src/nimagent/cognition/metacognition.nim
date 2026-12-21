## Finite observation-driven strategy controller. No provider, dispatch or
## persistence dependency. The host supplies typed observations and digests.
import std/json
import ./catalog

type
  MetaTrigger* = enum
    mtNone = "none"
    mtRepeatedRead = "repeated_read"
    mtContractFailure = "contract_failure"
    mtKnownFailure = "known_failure"
    mtAuthorityDenied = "authority_denied"
    mtBudget = "budget_exhausted"
    mtUnresolved = "unresolved_effect"

  MetaObservation* = object
    trigger*: MetaTrigger
    signature*: string ## Digest of trusted observation identity; never raw body.

  MetaState* = object
    previous: MetaTrigger
    signature: string
    consecutive: int
    contractTurns: int

  MetaDecision* = object
    trigger*: MetaTrigger
    consecutive*, contractTurns*: int
    preferred*: CognitiveMethod
    revise*, suspend*: bool
    code*, hint*: string

proc observeMetacognition*(state: var MetaState, input: MetaObservation): MetaDecision =
  ## Equal signatures count toward stagnation. Changing argument-contract
  ## attempts receive one additional turn, but even alternating failures stop.
  ## Unknown effects and authority denial take precedence over progress.
  if input.trigger == mtNone or input.signature.len == 0:
    state = MetaState()
    return
  let contractTurns = if input.trigger == mtContractFailure:
      min(4,state.contractTurns+1) else: 0
  if state.previous == input.trigger and state.signature == input.signature:
    state.consecutive = min(3,state.consecutive+1)
  else:
    state = MetaState(previous:input.trigger,signature:input.signature,consecutive:1)
  state.contractTurns = contractTurns
  result.trigger = input.trigger
  result.consecutive = state.consecutive
  result.contractTurns = contractTurns
  case input.trigger
  of mtNone: discard
  of mtUnresolved:
    result.suspend = true
    result.code = "tool_outcome_unknown"
  of mtAuthorityDenied:
    result.suspend = true
    result.code = "cognitive_authority_denied"
  of mtBudget:
    result.suspend = true
    result.code = "tool_call_budget_exhausted"
  of mtRepeatedRead, mtContractFailure, mtKnownFailure:
    if state.consecutive >= 3 or state.contractTurns >= 4:
      result.suspend = true
      result.code = "cognitive_stagnation"
    elif input.trigger != mtRepeatedRead or state.consecutive >= 2:
      result.revise = true
      result.preferred = if input.trigger == mtRepeatedRead: cgmExploration else: cgmCritique
      result.hint = case input.trigger
        of mtRepeatedRead: "The same read-only observation set recurred. Change the information need or strategy; do not repeat the same observation without new grounds. Report a gap if no permitted alternative exists."
        of mtContractFailure: "A dispatch contract failed. Inspect the declared interface and correct the argument contract; do not substitute a different effect or expand authority."
        else: "A tool reported a known failure. Reassess the failed prerequisite and available evidence. Do not retry an uncertain effect or invent success."

proc applyMetaDecision*(plan: var CognitivePlan, decision: MetaDecision,
    allowed: set[CognitiveMethod]) =
  if not plan.active or not decision.revise or decision.suspend: return
  plan.metacognitiveBase = plan.primary
  if decision.preferred in allowed:
    plan.primary = decision.preferred
    plan.reason = cgrObservation
    if plan.primary == cgmVerification: plan.review = false
  plan.metacognitiveReason = $decision.trigger
  plan.metacognitiveCount = decision.consecutive
  plan.metacognitiveHint = decision.hint

proc metaDecisionJson*(decision: MetaDecision): JsonNode =
  %*{"policy":"nimagent/metacognition/1","reason": $decision.trigger,
    "consecutive":decision.consecutive,"contractTurns":decision.contractTurns,"revise":decision.revise,
    "suspend":decision.suspend,"code":decision.code,
    "preferred":(if decision.revise: $decision.preferred else: "")}
