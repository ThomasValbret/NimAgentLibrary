## POSIX O_EXCL scheduler leases under `<sessionDir>/scheduler/leases/`.
## Compiles everywhere; acquisition requires `NimAgentCapSchedulerLeases`.

import std/[os, strutils, json, options, times, sysrand]
import ../utils/platform
import ../storage/backend
import ../storage/posix_perms
import ./types

when NimAgentCapSchedulerLeases:
  import std/posix

type
  LeaseAcquireResult* = object
    acquired*: bool
    lost*: bool
    reclaimedStale*: bool
    stale*: ScheduleLeaseInfo
    lease*: ScheduleLeaseInfo
    message*: string

  LeaseReleaseResult* = object
    ## Named release outcome. Foreign owner → rejected, on-disk lease untouched.
    released*: bool
    rejected*: bool
    message*: string

proc schedulerRoot*(store: FileStorageBackend): string =
  store.sessionDir / "scheduler"

proc leasesDir*(store: FileStorageBackend): string =
  schedulerRoot(store) / "leases"

proc leasePath*(store: FileStorageBackend, scheduleId: string): string =
  leasesDir(store) / (scheduleId & ".lease")

proc requireSchedulerLeases*() =
  ## Explicit refusal when `NimAgentCapSchedulerLeases` is absent (non-POSIX).
  ## Never silently emulate leases on Windows or other hosts without O_EXCL.
  when not NimAgentCapSchedulerLeases:
    raise newException(ValueError,
      "Durable scheduler leases unavailable: NimAgentCapSchedulerLeases requires POSIX (O_EXCL); no emulated lease on this platform")

proc newSchedulerOwnerId*(prefix: string = ""): string =
  var rid = ""
  for b in urandom(8): rid.add(toHex(b, 2))
  let boot = int64(epochTime() * 1000)
  result = prefix & "pid=" & $getCurrentProcessId() & ";rid=" & rid & ";boot=" & $boot

proc writeLeaseAtomic(path: string, lease: ScheduleLeaseInfo, policy: StorageSyncPolicy) =
  let parent = parentDir(path)
  createDurableDir(parent)
  let tmp = path & ".tmp." & $getCurrentProcessId()
  writeDurableFile(tmp, $leaseToJson(lease), policy = sspNone)
  when NimAgentCapFilePerms:
    # Flush tmp to durable media when the store asks for fsync.
    if policy == sspFsync:
      var f: File
      if open(f, tmp, fmRead):
        try:
          flushFile(f)
          when NimAgentCapSchedulerLeases:
            discard posix.fsync(getFileHandle(f))
        finally:
          f.close()
  try:
    moveFile(tmp, path)
  except CatchableError as e:
    try: removeFile(tmp) except CatchableError: discard
    raise newException(IOError, "Lease publish failed: " & e.msg)
  tightenDurableFile(path)
  when NimAgentCapFilePerms:
    if policy == sspFsync:
      let fd = posix.open(cstring(parent), O_RDONLY)
      if fd >= 0:
        discard posix.fsync(fd)
        discard posix.close(fd)

proc readLeaseFile(path: string): ScheduleLeaseInfo =
  if not fileExists(path):
    return ScheduleLeaseInfo()
  let raw = readFile(path).strip()
  if raw.len == 0:
    return ScheduleLeaseInfo()
  leaseFromJson(parseJson(raw))

proc peekLease*(store: FileStorageBackend, scheduleId: string): Option[ScheduleLeaseInfo] =
  ## Read-only view of an on-disk lease. Never acquires, heartbeats, or releases.
  if store == nil or scheduleId.strip().len == 0:
    return none(ScheduleLeaseInfo)
  let path = leasePath(store, scheduleId)
  if not fileExists(path):
    return none(ScheduleLeaseInfo)
  let lease = readLeaseFile(path)
  if lease.ownerId.len == 0 and lease.expiresAtMs <= 0 and lease.epoch <= 0:
    return none(ScheduleLeaseInfo)
  some(lease)

proc leaseExpired*(lease: ScheduleLeaseInfo, nowMs: int64): bool =
  ## Reclaimable only when past expiry plus the documented clock skew margin.
  if lease.expiresAtMs <= 0:
    return true
  nowMs >= lease.expiresAtMs + LeaseClockSkewMs

proc ensureLeasesDir*(store: FileStorageBackend) =
  createDurableDir(schedulerRoot(store))
  createDurableDir(leasesDir(store))

proc tryCreateExclusiveLease(path: string): bool =
  requireSchedulerLeases()
  when NimAgentCapSchedulerLeases:
    let parent = parentDir(path)
    createDurableDir(parent)
    let fd = posix.open(cstring(path), O_CREAT or O_EXCL or O_WRONLY, Mode(0o600))
    if fd < 0:
      return false
    discard posix.fchmod(fd, Mode(0o600))
    discard posix.close(fd)
    return true
  else:
    return false

proc acquireLease*(
  store: FileStorageBackend,
  scheduleId: string,
  ownerId: string,
  nowMs: int64,
  ttlMs: int64,
  previousEpoch: int = 0
): LeaseAcquireResult =
  ## Acquire via O_EXCL. A second supervisor loses with a named result and no effect.
  requireSchedulerLeases()
  ensureLeasesDir(store)
  let path = leasePath(store, scheduleId)
  let ttl = if ttlMs > 0: ttlMs else: DefaultLeaseTtlMs
  var epoch = max(1, previousEpoch + 1)
  var lease = ScheduleLeaseInfo(
    ownerId: ownerId,
    epoch: epoch,
    expiresAtMs: nowMs + ttl
  )

  if tryCreateExclusiveLease(path):
    writeLeaseAtomic(path, lease, store.syncPolicy)
    return LeaseAcquireResult(acquired: true, lease: lease, message: "acquired")

  let existing = readLeaseFile(path)
  if not leaseExpired(existing, nowMs):
    return LeaseAcquireResult(
      lost: true,
      lease: existing,
      message: "lease_held_by_" & existing.ownerId
    )

  # Stale: record and attempt reclaim (unlink + O_EXCL).
  result = LeaseAcquireResult(
    reclaimedStale: true,
    stale: existing,
    message: "stale_lease_observed"
  )
  try:
    if fileExists(path):
      removeFile(path)
  except CatchableError:
    discard
  if not tryCreateExclusiveLease(path):
    let again = readLeaseFile(path)
    return LeaseAcquireResult(
      lost: true,
      reclaimedStale: true,
      stale: existing,
      lease: again,
      message: "lease_reclaim_lost"
    )
  epoch = max(existing.epoch + 1, epoch)
  lease.epoch = epoch
  lease.expiresAtMs = nowMs + ttl
  writeLeaseAtomic(path, lease, store.syncPolicy)
  result.acquired = true
  result.lease = lease
  result.message = "reclaimed_stale"

proc heartbeatLease*(
  store: FileStorageBackend,
  scheduleId: string,
  lease: var ScheduleLeaseInfo,
  nowMs: int64,
  ttlMs: int64
) =
  requireSchedulerLeases()
  let ttl = if ttlMs > 0: ttlMs else: DefaultLeaseTtlMs
  lease.expiresAtMs = nowMs + ttl
  writeLeaseAtomic(leasePath(store, scheduleId), lease, store.syncPolicy)

proc releaseLease*(
  store: FileStorageBackend,
  scheduleId: string,
  ownerId: string
): LeaseReleaseResult =
  ## Release only when the on-disk lease still belongs to `ownerId`.
  ## Identity is checked on the open inode (same POSIX file mechanism as O_EXCL
  ## acquisition), then the path is unlinked only if it still names that inode.
  ## Foreign owner → rejected; lease file left intact. Cap absent → raise.
  requireSchedulerLeases()
  when NimAgentCapSchedulerLeases:
    if ownerId.len == 0:
      return LeaseReleaseResult(rejected: true, message: "empty_owner")
    let path = leasePath(store, scheduleId)
    let fd = posix.open(cstring(path), O_RDONLY)
    if fd < 0:
      return LeaseReleaseResult(message: "absent")
    try:
      var stFd: Stat
      if posix.fstat(fd, stFd) != 0:
        return LeaseReleaseResult(message: "stat_failed")
      var buf = newString(8192)
      let n = posix.read(fd, addr buf[0], buf.len)
      var current = ScheduleLeaseInfo()
      if n > 0:
        buf.setLen(n)
        let raw = buf.strip()
        if raw.len > 0:
          try:
            current = leaseFromJson(parseJson(raw))
          except CatchableError:
            discard
      if current.ownerId != ownerId:
        return LeaseReleaseResult(
          rejected: true,
          message: "foreign_owner_" & current.ownerId
        )
      # Path must still refer to the inode we verified (closes replace/reclaim race).
      var stPath: Stat
      if posix.stat(cstring(path), stPath) != 0:
        return LeaseReleaseResult(message: "absent")
      if stFd.st_dev != stPath.st_dev or stFd.st_ino != stPath.st_ino:
        return LeaseReleaseResult(rejected: true, message: "lease_replaced")
      if posix.unlink(cstring(path)) != 0:
        return LeaseReleaseResult(message: "unlink_failed")
      return LeaseReleaseResult(released: true, message: "released")
    finally:
      discard posix.close(fd)
  else:
    # requireSchedulerLeases already raises when Cap is absent; keep a typed return
    # so non-POSIX builds still type-check the procedure body.
    return LeaseReleaseResult(message: "leases_unavailable")
