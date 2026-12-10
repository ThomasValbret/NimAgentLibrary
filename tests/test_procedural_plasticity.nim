import std/[math, unittest]
import nimagent/memory/plasticity

proc sample(id:string,atMs:int64,passed:bool):PlasticityObservation =
  PlasticityObservation(id:id,atMs:atMs,passed:passed)

suite "Pure configurable evidence plasticity":
  test "disabled decay and equal weights reproduce Beta(1,1)":
    var p=defaultPlasticityPolicy()
    p.fast.timeHalfLifeMs=0
    p.fast.experienceHalfLife=0
    p.slow=p.fast
    let a=assessPlasticity([sample("a",0,true),sample("b",1,true),
      sample("c",2,false)],100000,p)
    check abs(a.fast.confidence-0.6)<1e-9
    check abs(a.fast.evidence-3)<1e-9
    check a.fast==a.slow
  test "temporal and experiential half lives are independent":
    var p=defaultPlasticityPolicy()
    p.fast.timeHalfLifeMs=100
    p.fast.experienceHalfLife=0
    p.slow=p.fast
    let a=assessPlasticity([sample("a",0,true)],100,p)
    check abs(a.fast.evidence-0.5)<1e-9
    p.fast.timeHalfLifeMs=0
    p.fast.experienceHalfLife=1
    let b=assessPlasticity([sample("a",0,true),sample("b",1,false)],100,p)
    check abs(b.fast.evidence-1.5)<1e-9
    check abs(b.fast.confidence-1.5/3.5)<1e-9
  test "old evidence becomes dormant, not negative":
    var p=defaultPlasticityPolicy()
    p.fast.timeHalfLifeMs=10
    p.slow.timeHalfLifeMs=100
    let a=assessPlasticity([sample("a",0,true),sample("b",1,true)],100000,p)
    check a.signal==plsDormant
    check abs(a.fast.confidence-0.5)<1e-9
  test "recent failures can overturn a long successful history":
    var p=defaultPlasticityPolicy()
    p.fast.timeHalfLifeMs=0
    p.fast.experienceHalfLife=2
    p.slow.timeHalfLifeMs=0
    p.slow.experienceHalfLife=0
    var observations:seq[PlasticityObservation]
    for i in 0..<100: observations.add(sample($i,i.int64,true))
    for i in 100..<110: observations.add(sample($i,i.int64,false))
    let a=assessPlasticity(observations,110,p)
    check a.fast.confidence<0.4
    check a.slow.confidence>0.8
    check a.drift and a.signal==plsReview
  test "same-time evidence is order independent and negative weighting is tunable":
    var p=defaultPlasticityPolicy()
    p.fast.negativeWeight=3
    let a=assessPlasticity([sample("a",10,true),sample("b",10,false)],10,p)
    let b=assessPlasticity([sample("b",10,false),sample("a",10,true)],10,p)
    check a.fast==b.fast
    check abs(a.fast.confidence-2.0/6.0)<1e-9
  test "invalid policy, duplicate and future evidence refused":
    var p=defaultPlasticityPolicy()
    p.fast.priorStrength=0
    expect ValueError: discard assessPlasticity([],0,p)
    expect ValueError: discard assessPlasticity([sample("a",0,true),sample("a",1,false)],2)
    expect ValueError: discard assessPlasticity([sample("future",2,true)],1)
