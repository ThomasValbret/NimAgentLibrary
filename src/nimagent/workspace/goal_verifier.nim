## Optional binding between the existing candidate snapshot oracle and goal loop.
## No new agent type, automatic shell grant, or publication.
import std/strutils
import ./candidate
import ../core/[goal, runtime]
import ../runtime/journal

type CandidateGoalCheck* = proc(projection:string):GoalCheckOutcome {.closure.}
  ## Trusted host executes its selected acceptance checks in the read-only-by-contract
  ## snapshot projection. Return fixed, sanitized diagnostics, not raw tool content.

proc candidateGoalVerifier*(c:CandidateWorkspace,name:string,
    check:CandidateGoalCheck):GoalVerifier =
  if c==nil or name.strip().len==0 or check==nil:
    raise newException(ValueError,"Explicit candidate acceptance check required")
  result=proc(g:GoalRecord,a:Agent):GoalCheckOutcome =
    if a==nil or a.journal==nil:
      return GoalCheckOutcome(unverifiable:true,detail:"No candidate verification journal")
    var invoked=false
    var evaluated:GoalCheckOutcome
    let proof=c.verifyCandidate(a.journal,name,proc(projection:string):bool =
      invoked=true
      evaluated=check(projection)
      evaluated.passed and not evaluated.unverifiable and evaluated.needsInformation.strip().len==0)
    if proof.passed and proof.revision.len>0 and proof.eventId.len>0:
      return GoalCheckOutcome(passed:true,detail:"Independent acceptance passed for tree " & proof.revision,
        proofRefs: @[proof.eventId])
    if not invoked or not proof.oracleRejected or evaluated.unverifiable or
        proof.revision.len==0 or proof.eventId.len==0:
      return GoalCheckOutcome(unverifiable:true,detail:"Candidate acceptance unavailable or snapshot integrity unconfirmed")
    if evaluated.needsInformation.strip().len>0:
      return GoalCheckOutcome(needsInformation:evaluated.needsInformation.substr(0,1023),
        detail:"Host acceptance requires missing information",proofRefs: @[proof.eventId])
    # Negative check bound to an unchanged tree; the existing goal revision
    # loop may reconsider. Never automatically clear opaque/pending effects.
    let detail=if evaluated.detail.strip().len>0: evaluated.detail.substr(0,1023)
               else: "Independent candidate acceptance failed"
    return GoalCheckOutcome(partial:evaluated.partial,detail:detail,proofRefs: @[proof.eventId])
