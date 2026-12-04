## Durable scheduler types (opt-in 0.4.0).
## Session fact `_nimagent.schedules`, schema v1. No new StoredRecordKind.

import std/[json, options, tables]

const
  SchedulesFact* = "_nimagent.schedules"
  ScheduleBoardSchemaVersion* = 1
  ## Heartbeat rewrite interval used as the unit for reclaim skew.
  LeaseHeartbeatIntervalMs* = 5_000'i64
  ## Clock margin before an expired lease may be reclaimed (2× heartbeat).
  LeaseClockSkewMs* = 2 * LeaseHeartbeatIntervalMs
  DefaultLeaseTtlMs* = 30_000'i64
  DefaultScheduleIntervalMs* = 60_000'i64

type
  ScheduleClockProc* = proc(): int64 {.closure.}
    ## Same pattern as `WorkspaceClockProc`: injectable milliseconds clock.

  ScheduleState* = enum
    seActive = "active"
    seSuspended = "suspended"
    seDone = "done"

  ScheduleLeaseInfo* = object
    ownerId*: string
    epoch*: int
    expiresAtMs*: int64

  ScheduleEnvelope* = object
    maxInferences*: int      ## 0 = unlimited (mission envelope)
    maxProviderPosts*: int   ## 0 = unlimited
    inferencesUsed*: int
    providerPostsUsed*: int
    ## Abstract cost units (host-chosen; token-economy axis). Distinct from
    ## maxInferences / maxProviderPosts. costCeiling must be > 0 at define time.
    costPerExecution*: int
    costCeiling*: int        ## Required mission ceiling; 0 = undefined (refused)
    costUsed*: int

  ScheduleEntry* = ref object
    id*: string
    goalId*: string
    intervalMs*: int64
    nextDueAtMs*: int64
    deadlineMs*: int64       ## 0 = none
    maxAdvances*: int        ## 0 = unlimited
    advancesUsed*: int
    envelope*: ScheduleEnvelope
    state*: ScheduleState
    suspensionReason*: string
    resumeCondition*: string
    lastLease*: ScheduleLeaseInfo
    staleLease*: Option[ScheduleLeaseInfo]
    createdAtMs*: int64
    updatedAtMs*: int64

  ScheduleBoard* = object
    schemaVersion*: int
    entries*: OrderedTable[string, ScheduleEntry]

  ScheduleDefineOptions* = object
    intervalMs*: int64
    nextDueAtMs*: int64      ## 0 = now (immediately due)
    deadlineMs*: int64
    maxAdvances*: int
    maxInferences*: int
    maxProviderPosts*: int
    costPerExecution*: int   ## Reserved before each attempted wake; uncertain attempts retain cost
    costCeiling*: int        ## Required; defineSchedule refuses if <= 0
    clock*: ScheduleClockProc
    hostMandate*: bool       ## Required to schedule `goSystemProposed` goals
    ownerId*: string

  ScheduleRunOptions* = object
    clock*: ScheduleClockProc
    ownerId*: string
    leaseTtlMs*: int64
    ## Host-supplied advance options (verifier, procedure, policy).
    ## Imported as opaque Json-free fields via the API module.

  ScheduleStepOutcome* = enum
    ssoSkipped = "skipped"
    ssoLeaseLost = "lease_lost"
    ssoAdvanced = "advanced"
    ssoSuspended = "suspended"
    ssoDone = "done"
    ssoError = "error"

proc defaultScheduleDefineOptions*(): ScheduleDefineOptions =
  ScheduleDefineOptions(
    intervalMs: DefaultScheduleIntervalMs,
    nextDueAtMs: 0,
    deadlineMs: 0,
    maxAdvances: 0,
    maxInferences: 0,
    maxProviderPosts: 0,
    costPerExecution: 0,
    costCeiling: 0,
    hostMandate: false
  )

proc emptyScheduleBoard*(): ScheduleBoard =
  ScheduleBoard(
    schemaVersion: ScheduleBoardSchemaVersion,
    entries: initOrderedTable[string, ScheduleEntry]()
  )

proc parseScheduleState*(s: string): ScheduleState =
  for st in ScheduleState:
    if $st == s: return st
  raise newException(ValueError, "Unknown schedule state: " & s)

proc leaseToJson*(l: ScheduleLeaseInfo): JsonNode =
  %*{
    "ownerId": l.ownerId,
    "epoch": l.epoch,
    "expiresAtMs": l.expiresAtMs
  }

proc leaseFromJson*(n: JsonNode): ScheduleLeaseInfo =
  if n == nil or n.kind != JObject:
    return ScheduleLeaseInfo()
  ScheduleLeaseInfo(
    ownerId: n{"ownerId"}.getStr(""),
    epoch: n{"epoch"}.getInt(0),
    expiresAtMs: n{"expiresAtMs"}.getBiggestInt(0)
  )

proc envelopeToJson*(e: ScheduleEnvelope): JsonNode =
  %*{
    "maxInferences": e.maxInferences,
    "maxProviderPosts": e.maxProviderPosts,
    "inferencesUsed": e.inferencesUsed,
    "providerPostsUsed": e.providerPostsUsed,
    "costPerExecution": e.costPerExecution,
    "costCeiling": e.costCeiling,
    "costUsed": e.costUsed
  }

proc envelopeFromJson*(n: JsonNode): ScheduleEnvelope =
  if n == nil or n.kind != JObject:
    return ScheduleEnvelope()
  ScheduleEnvelope(
    maxInferences: n{"maxInferences"}.getInt(0),
    maxProviderPosts: n{"maxProviderPosts"}.getInt(0),
    inferencesUsed: n{"inferencesUsed"}.getInt(0),
    providerPostsUsed: n{"providerPostsUsed"}.getInt(0),
    costPerExecution: n{"costPerExecution"}.getInt(0),
    costCeiling: n{"costCeiling"}.getInt(0),
    costUsed: n{"costUsed"}.getInt(0)
  )

proc entryToJson*(e: ScheduleEntry): JsonNode =
  result = %*{
    "id": e.id,
    "goalId": e.goalId,
    "intervalMs": e.intervalMs,
    "nextDueAtMs": e.nextDueAtMs,
    "deadlineMs": e.deadlineMs,
    "maxAdvances": e.maxAdvances,
    "advancesUsed": e.advancesUsed,
    "envelope": envelopeToJson(e.envelope),
    "state": $e.state,
    "suspensionReason": e.suspensionReason,
    "resumeCondition": e.resumeCondition,
    "lastLease": leaseToJson(e.lastLease),
    "createdAtMs": e.createdAtMs,
    "updatedAtMs": e.updatedAtMs
  }
  if e.staleLease.isSome:
    result["staleLease"] = leaseToJson(e.staleLease.get)

proc entryFromJson*(n: JsonNode): ScheduleEntry =
  if n == nil or n.kind != JObject:
    raise newException(ValueError, "Malformed schedule entry")
  result = ScheduleEntry(
    id: n{"id"}.getStr(""),
    goalId: n{"goalId"}.getStr(""),
    intervalMs: n{"intervalMs"}.getBiggestInt(DefaultScheduleIntervalMs),
    nextDueAtMs: n{"nextDueAtMs"}.getBiggestInt(0),
    deadlineMs: n{"deadlineMs"}.getBiggestInt(0),
    maxAdvances: n{"maxAdvances"}.getInt(0),
    advancesUsed: n{"advancesUsed"}.getInt(0),
    envelope: envelopeFromJson(n{"envelope"}),
    state: parseScheduleState(n{"state"}.getStr($seActive)),
    suspensionReason: n{"suspensionReason"}.getStr(""),
    resumeCondition: n{"resumeCondition"}.getStr(""),
    lastLease: leaseFromJson(n{"lastLease"}),
    staleLease: none(ScheduleLeaseInfo),
    createdAtMs: n{"createdAtMs"}.getBiggestInt(0),
    updatedAtMs: n{"updatedAtMs"}.getBiggestInt(0)
  )
  if n.hasKey("staleLease") and n["staleLease"].kind == JObject:
    result.staleLease = some(leaseFromJson(n["staleLease"]))

proc scheduleBoardToJson*(board: ScheduleBoard): JsonNode =
  var entries = newJObject()
  for id, e in board.entries.pairs:
    entries[id] = entryToJson(e)
  %*{
    "schemaVersion": board.schemaVersion,
    "entries": entries
  }

proc scheduleBoardFromJson*(n: JsonNode): ScheduleBoard =
  result = emptyScheduleBoard()
  if n == nil or n.kind != JObject:
    raise newException(ValueError, "Malformed schedule board")
  let version = n{"schemaVersion"}.getInt(0)
  if version != ScheduleBoardSchemaVersion:
    raise newException(ValueError, "Unsupported schedule board schema version: " & $version)
  result.schemaVersion = version
  if n.hasKey("entries") and n["entries"].kind == JObject:
    for id, enode in n["entries"].pairs:
      let e = entryFromJson(enode)
      if e.id.len == 0: e.id = id
      if e.id != id:
        raise newException(ValueError, "Schedule entry key mismatch")
      result.entries[e.id] = e
