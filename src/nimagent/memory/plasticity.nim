## Pure evidence plasticity: no Agent, storage, clock, scheduler or NimML.
## The host supplies settled observations and the evaluation instant.
import std/[algorithm, math, sets]

type
  PlasticityHorizon* = object
    timeHalfLifeMs*: int64 ## Zero disables temporal forgetting.
    experienceHalfLife*: float ## Zero disables experiential forgetting.
    positiveWeight*, negativeWeight*: float
    priorMean*, priorStrength*: float
  PlasticityPolicy* = object
    fast*, slow*: PlasticityHorizon
    minEvidence*: float
    reviewBelow*, consolidateAbove*, driftThreshold*: float
    consolidateEvidence*: float
  PlasticityObservation* = object
    id*: string
    atMs*: int64
    passed*: bool
  PlasticityEstimate* = object
    confidence*, evidence*: float
  PlasticitySignal* = enum
    plsInsufficient, plsStable, plsDormant, plsReview, plsConsolidate
  PlasticityAssessment* = object
    fast*, slow*: PlasticityEstimate
    signal*: PlasticitySignal
    observations*: int
    drift*: bool

proc defaultPlasticityPolicy*():PlasticityPolicy =
  PlasticityPolicy(
    fast:PlasticityHorizon(timeHalfLifeMs:7'i64*86400000,
      experienceHalfLife:8,positiveWeight:1,negativeWeight:1,priorMean:0.5,priorStrength:2),
    slow:PlasticityHorizon(timeHalfLifeMs:90'i64*86400000,
      experienceHalfLife:64,positiveWeight:1,negativeWeight:1,priorMean:0.5,priorStrength:2),
    minEvidence:2,reviewBelow:0.4,consolidateAbove:0.8,
    driftThreshold:0.25,consolidateEvidence:8)

proc finiteBetween(x,low,high:float):bool =
  x>=low and x<=high

proc validateHorizon(h:PlasticityHorizon) =
  if h.timeHalfLifeMs<0 or not finiteBetween(h.experienceHalfLife,0,1e9) or
      not finiteBetween(h.positiveWeight,0,1e6) or
      not finiteBetween(h.negativeWeight,0,1e6) or
      h.positiveWeight+h.negativeWeight<=0 or
      not finiteBetween(h.priorMean,0,1) or
      not finiteBetween(h.priorStrength,1e-9,1e6):
    raise newException(ValueError,"Invalid plasticity horizon")

proc validatePlasticityPolicy*(p:PlasticityPolicy) =
  validateHorizon(p.fast)
  validateHorizon(p.slow)
  if not finiteBetween(p.minEvidence,1e-9,1e9) or
      not finiteBetween(p.reviewBelow,0,1) or
      not finiteBetween(p.consolidateAbove,0,1) or
      p.reviewBelow>=p.consolidateAbove or
      not finiteBetween(p.driftThreshold,0,1) or
      not finiteBetween(p.consolidateEvidence,p.minEvidence,1e9):
    raise newException(ValueError,"Invalid plasticity policy")

proc estimate(h:PlasticityHorizon,observations:seq[PlasticityObservation],
    nowMs:int64):PlasticityEstimate =
  var successes,failures:float
  # Equal-time observations have identical experiential age. Their arbitrary
  # identifiers must not change the result of a learning calculation.
  var later=0
  var i=observations.high
  while i>=0:
    let at=observations[i].atMs
    var j=i
    while j>=0 and observations[j].atMs==at: dec j
    var w=1.0
    if h.timeHalfLifeMs>0:
      w*=pow(2.0,-(nowMs-at).float/h.timeHalfLifeMs.float)
    if h.experienceHalfLife>0:
      w*=pow(2.0,-later.float/h.experienceHalfLife)
    for k in j+1..i:
      if observations[k].passed: successes+=w*h.positiveWeight
      else: failures+=w*h.negativeWeight
    later+=i-j
    i=j
  result.evidence=successes+failures
  result.confidence=(successes+h.priorMean*h.priorStrength)/
    (result.evidence+h.priorStrength)

proc assessPlasticity*(observations:openArray[PlasticityObservation],
    nowMs:int64,policy=defaultPlasticityPolicy()):PlasticityAssessment =
  ## Recompute from evidence. Never mutate or delete the original observations.
  validatePlasticityPolicy(policy)
  if nowMs<0 or observations.len>8192:
    raise newException(ValueError,"Invalid plasticity evaluation bounds")
  var ordered= @observations
  var ids=initHashSet[string]()
  for o in ordered:
    if o.id.len==0 or o.id.len>256 or o.id in ids or o.atMs<0 or o.atMs>nowMs:
      raise newException(ValueError,"Invalid or duplicate plasticity observation")
    ids.incl(o.id)
  ordered.sort(proc(a,b:PlasticityObservation):int =
    let c=cmp(a.atMs,b.atMs)
    if c!=0: c else: cmp(a.id,b.id))
  result.observations=ordered.len
  result.fast=estimate(policy.fast,ordered,nowMs)
  result.slow=estimate(policy.slow,ordered,nowMs)
  result.drift=result.fast.evidence>=policy.minEvidence and
    result.slow.evidence>=policy.minEvidence and
    abs(result.fast.confidence-result.slow.confidence)>=policy.driftThreshold
  if result.fast.evidence>=policy.minEvidence and
      (result.fast.confidence<policy.reviewBelow or
       (result.drift and result.fast.confidence<result.slow.confidence)):
    result.signal=plsReview
  elif result.slow.evidence<policy.minEvidence and result.fast.evidence<policy.minEvidence:
    result.signal=if ordered.len==0: plsInsufficient else: plsDormant
  elif result.slow.evidence>=policy.consolidateEvidence and
      result.fast.evidence>=policy.minEvidence and
      result.slow.confidence>=policy.consolidateAbove and
      result.fast.confidence>=policy.consolidateAbove and not result.drift:
    result.signal=plsConsolidate
  else:
    result.signal=plsStable
