## Thin approval checkpoint for sensitive memory commits / plan steps.
## Adapted from origine approval_checkpoint without mission_plan dependency.
## Hosts wire this to Goal / journal checkpoints for stop / intervene / resume.
import std/[times, sysrand, strutils]

type
  ApprovalKind* = enum
    akContinuePlan
    akMemoryCommitSensitive
    akUnknown

  ApprovalStatus* = enum
    apsPending
    apsApproved
    apsRejected
    apsExpired
    apsConsumed

  ApprovalRequest* = object
    id*: string
    sessionId*: string
    planStepId*: string
    kind*: ApprovalKind
    title*: string
    rationale*: string
    allowedAction*: string
    createdAt*: float
    expiresAt*: float
    status*: ApprovalStatus

  ApprovalToken* = object
    tokenId*: string
    requestId*: string
    allowedAction*: string
    planStepId*: string
    expiresAt*: float
    consumed*: bool

proc randomHexId(prefix: string, nbytes: int): string =
  ## Same entropy source as scheduler lease ownerIds / schedule ids (`urandom`).
  result = prefix
  for b in urandom(nbytes):
    result.add(toHex(b, 2))

proc createApprovalRequest*(sessionId, planStepId: string, kind: ApprovalKind,
    rationale: string, expirationSeconds: float = 3600.0): ApprovalRequest =
  let now = epochTime()
  ApprovalRequest(
    id: randomHexId("ar_", 8),
    sessionId: sessionId,
    planStepId: planStepId,
    kind: kind,
    title: "Approval: " & $kind,
    rationale: rationale,
    allowedAction: case kind
    of akMemoryCommitSensitive: "memory_commit"
    of akContinuePlan: "continue_plan"
    of akUnknown: "none",
    createdAt: now,
    expiresAt: now + expirationSeconds,
    status: apsPending
  )

proc approveRequest*(request: var ApprovalRequest, reason = ""): ApprovalToken =
  discard reason
  if request.status != apsPending:
    raise newException(ValueError, "ApprovalRequest is no longer pending")
  let now = epochTime()
  if now > request.expiresAt:
    request.status = apsExpired
    raise newException(ValueError, "ApprovalRequest expired")
  request.status = apsApproved
  ApprovalToken(
    tokenId: randomHexId("tok_", 8),
    requestId: request.id,
    allowedAction: request.allowedAction,
    planStepId: request.planStepId,
    expiresAt: request.expiresAt,
    consumed: false
  )

proc rejectRequest*(request: var ApprovalRequest) =
  if request.status != apsPending:
    raise newException(ValueError, "ApprovalRequest is no longer pending")
  request.status = apsRejected

proc consumeToken*(token: var ApprovalToken): bool =
  ## One-shot; cancelled/expired tokens do not authorize.
  let now = epochTime()
  if token.consumed or now > token.expiresAt:
    return false
  token.consumed = true
  true
