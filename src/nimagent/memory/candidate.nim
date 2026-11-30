## Memory write candidates — proposal kinds, scopes and gate decisions.
## Adapted from nimagent_origine memory_candidate (1140710). Uses CandidateScope
## to avoid colliding with editable.MemoryScope (host-granted identities).
type
  MemoryCandidateKind* = enum
    mckPreference
    mckHabit
    mckProjectFact
    mckTechnicalDecision
    mckEpisodic
    mckUserInstruction
    mckSensitive
    mckSecret
    mckUnknown

  CandidateScope* = enum
    csSession
    csPersonal
    csProject
    csTechnical
    csFamilyOrShared
    csGlobal

  MemoryWriteDecision* = enum
    mwdAllow
    mwdAskUser
    mwdDeny
    mwdEphemeralOnly
    mwdNeedsMoreContext

  MemoryCandidate* = object
    kind*: MemoryCandidateKind
    scope*: CandidateScope
    content*: string
    sourcePrompt*: string
    confidence*: float
    sensitivity*: int
    expiryHint*: string
    rationale*: string
    tags*: seq[string]

  MemoryWriteGateResult* = object
    decision*: MemoryWriteDecision
    candidate*: MemoryCandidate
    warnings*: seq[string]
    reason*: string

  MemoryWritePolicy* = object
    ## Host policy replacing origine AssistantMissionPolicy for the gate.
    allowMemoryWriteCandidate*: bool

proc defaultMemoryWritePolicy*(): MemoryWritePolicy =
  MemoryWritePolicy(allowMemoryWriteCandidate: true)
