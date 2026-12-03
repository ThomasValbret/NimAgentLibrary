## Readable schedule-state projection (lot D4).
## Reconstructs from `_nimagent.schedules` + on-disk leases. No second journal,
## no new durable persistence, no implicit wall clock.

import std/[algorithm, options, strutils, tables]
import ../core/runtime
import ../storage/backend
import ./types
import ./leases
import ./api

type
  ScheduleLeasePresence* = enum
    slpAbsent = "absent"
    slpLive = "live"
    slpExpired = "expired"
    slpStaleRecorded = "stale_recorded"

  ScheduleProjectionRow* = object
    ## One mission row in the readable projection.
    scheduleId*: string
    goalId*: string                 ## Mission id
    state*: ScheduleState
    suspensionReason*: string
    resumeCondition*: string
    nextDueAtMs*: int64
    dueInMs*: int64                 ## nextDueAtMs - atMs (negative when overdue)
    leasePresence*: ScheduleLeasePresence
    leaseOwnerId*: string
    leaseEpoch*: int
    leaseExpiresAtMs*: int64
    leaseAgeMs*: int64              ## Age since last write/heartbeat under assumed TTL
    leaseFromDisk*: bool            ## True when the projected lease came from the file
    hasStaleLease*: bool
    staleLeaseOwnerId*: string
    staleLeaseEpoch*: int
    staleLeaseExpiresAtMs*: int64

  ScheduleProjection* = object
    atMs*: int64
    leaseTtlMs*: int64
    rows*: seq[ScheduleProjectionRow]

proc requireInjectableClock(clock: ScheduleClockProc): int64 =
  if clock == nil:
    raise newException(ValueError,
      "projectSchedules requires an injectable ScheduleClockProc (no implicit wall clock)")
  clock()

proc fileStoreOrNil(agent: Agent): FileStorageBackend =
  if agent == nil or agent.storage == nil: return nil
  if agent.storage of FileStorageBackend: return FileStorageBackend(agent.storage)
  nil

proc leaseAgeMs(expiresAtMs, nowMs, ttlMs: int64): int64 =
  ## Age since the last lease write/heartbeat, assuming `ttlMs` was used then.
  if expiresAtMs <= 0 or ttlMs <= 0: return 0
  let writtenAt = expiresAtMs - ttlMs
  max(0'i64, nowMs - writtenAt)

proc classifyLease(
  disk: Option[ScheduleLeaseInfo],
  entry: ScheduleEntry,
  nowMs: int64
): tuple[presence: ScheduleLeasePresence, lease: ScheduleLeaseInfo, fromDisk: bool] =
  if disk.isSome:
    let l = disk.get
    if leaseExpired(l, nowMs):
      return (slpExpired, l, true)
    return (slpLive, l, true)
  if entry.staleLease.isSome:
    return (slpStaleRecorded, entry.staleLease.get, false)
  if entry.lastLease.ownerId.len > 0 or entry.lastLease.expiresAtMs > 0 or
      entry.lastLease.epoch > 0:
    if leaseExpired(entry.lastLease, nowMs):
      return (slpExpired, entry.lastLease, false)
    return (slpLive, entry.lastLease, false)
  (slpAbsent, ScheduleLeaseInfo(), false)

proc projectRow(
  entry: ScheduleEntry,
  disk: Option[ScheduleLeaseInfo],
  nowMs, ttlMs: int64
): ScheduleProjectionRow =
  let classified = classifyLease(disk, entry, nowMs)
  let lease = classified.lease
  result = ScheduleProjectionRow(
    scheduleId: entry.id,
    goalId: entry.goalId,
    state: entry.state,
    suspensionReason: entry.suspensionReason,
    resumeCondition: entry.resumeCondition,
    nextDueAtMs: entry.nextDueAtMs,
    dueInMs: entry.nextDueAtMs - nowMs,
    leasePresence: classified.presence,
    leaseOwnerId: lease.ownerId,
    leaseEpoch: lease.epoch,
    leaseExpiresAtMs: lease.expiresAtMs,
    leaseAgeMs: leaseAgeMs(lease.expiresAtMs, nowMs, ttlMs),
    leaseFromDisk: classified.fromDisk,
    hasStaleLease: entry.staleLease.isSome,
    staleLeaseOwnerId: "",
    staleLeaseEpoch: 0,
    staleLeaseExpiresAtMs: 0
  )
  if entry.staleLease.isSome:
    let stale = entry.staleLease.get
    result.staleLeaseOwnerId = stale.ownerId
    result.staleLeaseEpoch = stale.epoch
    result.staleLeaseExpiresAtMs = stale.expiresAtMs

proc projectSchedules*(
  agent: Agent,
  clock: ScheduleClockProc,
  leaseTtlMs: int64 = DefaultLeaseTtlMs
): ScheduleProjection =
  ## Build a readable projection from `_nimagent.schedules` and existing leases.
  ## Requires an injectable clock; never reads the wall clock.
  if agent == nil or agent.session == nil:
    raise newException(ValueError, "projectSchedules requires an agent session")
  let now = requireInjectableClock(clock)
  let ttl = if leaseTtlMs > 0: leaseTtlMs else: DefaultLeaseTtlMs
  let board = loadScheduleBoard(agent.session)
  let store = fileStoreOrNil(agent)
  result = ScheduleProjection(atMs: now, leaseTtlMs: ttl, rows: @[])
  var ids: seq[string] = @[]
  for id in board.entries.keys:
    ids.add(id)
  ids.sort(cmp)
  for id in ids:
    let entry = board.entries[id]
    let disk =
      if store != nil: peekLease(store, entry.id)
      else: none(ScheduleLeaseInfo)
    result.rows.add(projectRow(entry, disk, now, ttl))

proc renderScheduleProjection*(proj: ScheduleProjection): string =
  ## Stable, keyed, sorted text suitable for diffs across host reads.
  var lines: seq[string] = @[]
  lines.add("atMs=" & $proj.atMs)
  lines.add("leaseTtlMs=" & $proj.leaseTtlMs)
  lines.add("entryCount=" & $proj.rows.len)
  for row in proj.rows:
    lines.add("---")
    lines.add("scheduleId=" & row.scheduleId)
    lines.add("goalId=" & row.goalId)
    lines.add("state=" & $row.state)
    if row.suspensionReason.len > 0:
      lines.add("suspensionReason=" & row.suspensionReason)
    if row.resumeCondition.len > 0:
      lines.add("resumeCondition=" & row.resumeCondition)
    lines.add("nextDueAtMs=" & $row.nextDueAtMs)
    lines.add("dueInMs=" & $row.dueInMs)
    lines.add("leasePresence=" & $row.leasePresence)
    lines.add("leaseFromDisk=" & $(if row.leaseFromDisk: "true" else: "false"))
    if row.leasePresence != slpAbsent:
      lines.add("leaseOwnerId=" & row.leaseOwnerId)
      lines.add("leaseEpoch=" & $row.leaseEpoch)
      lines.add("leaseExpiresAtMs=" & $row.leaseExpiresAtMs)
      lines.add("leaseAgeMs=" & $row.leaseAgeMs)
    if row.hasStaleLease:
      lines.add("staleLeaseOwnerId=" & row.staleLeaseOwnerId)
      lines.add("staleLeaseEpoch=" & $row.staleLeaseEpoch)
      lines.add("staleLeaseExpiresAtMs=" & $row.staleLeaseExpiresAtMs)
  lines.join("\n")
