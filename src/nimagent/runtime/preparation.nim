## Receipt shared by opt-in task preparation capabilities.
type
  PreparationState* = enum ready, partial, unavailable
  PreparationReceipt* = object
    state*: PreparationState
    taskId*: string
    elapsedUs*: int64
    requiredVerified*: bool
    filesVisited*, bytesReserved*, extracted*, reused*: int
    generation*: int
