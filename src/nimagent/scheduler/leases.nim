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

proc schedulerRoot*(store: FileStorageBackend): string =
  store.sessionDir / "scheduler"

proc leasesDir*(store: FileStorageBackend): string =
  schedulerRoot(store) / "leases"

proc leasePath*(store: FileStorageBackend, scheduleId: string): string =
  leasesDir(store) / (scheduleId & ".lease")

proc requireSchedulerLeases*() =
  when not NimAgentCapSchedulerLeases:
    raise newException(ValueError,
      "Durable scheduler leases require NimAgentCapSchedulerLeases (POSIX)")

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

proc releaseLease*(store: FileStorageBackend, scheduleId: string, ownerId: string) =
  ## Best-effort release; only removes if we still own the file.
  let path = leasePath(store, scheduleId)
  if not fileExists(path):
    return
  try:
    let current = readLeaseFile(path)
    if current.ownerId.len == 0 or current.ownerId == ownerId:
      removeFile(path)
  except CatchableError:
    discard
