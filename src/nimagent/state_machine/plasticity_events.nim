## Pure opt-in projection of a plasticity assessment into a machine event.
## No dependency on procedural memory, Agent, session or storage.
import ../state_machine
import ../memory/plasticity

proc plasticityMachineEvent*(assessment:PlasticityAssessment,eventId,subjectId,revision:string):MachineEvent =
  ## Host supplies a stable assessment ID and explicit subject/revision.
  ## A signal is advisory; it neither grants rights nor changes a skill.
  if eventId.len==0 or subjectId.len==0 or revision.len==0:
    raise newException(ValueError,"Plasticity event requires an explicit identity")
  result.id=eventId
  result.kind=case assessment.signal
    of plsInsufficient: "plasticity.insufficient"
    of plsStable: "plasticity.stable"
    of plsDormant: "plasticity.dormant"
    of plsReview: "plasticity.review"
    of plsConsolidate: "plasticity.consolidate"
  result.facts= @[("subject",subjectId),("revision",revision),("drift",$assessment.drift)]
