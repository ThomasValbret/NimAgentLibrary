## Durable Windows resource lifecycle, carried by the existing execution journal.
## Only trusted host code creates lifecycle records; none are model tools.
import std/[json, strutils]
import ../runtime/journal
import ../storage/backend

type
  WindowsLeasePhase* = enum
    wlpNone, wlpReserved, wlpProfileCreated, wlpRootBound, wlpReady,
    wlpRunStarted, wlpRunConfirmed, wlpUncertain, wlpCleanupStarted,
    wlpRootRemoved, wlpClosed
  WindowsLeaseRecord* = object
    profile*, parent*, parentIdentity*, physicalParent*, sid*, rootIdentity*, physicalRoot*:string
    phase*: WindowsLeasePhase

proc validWindowsLeaseName*(name:string):bool =
  name.len==41 and name.startsWith("nimagent.") and
    name[9..^1].allCharsInSet({'0'..'9','a'..'f'})

proc requireWindowsLeaseJournal*(j:ExecutionJournal) =
  if j==nil or j.storage==nil or not (j.storage of FileStorageBackend) or
      j.storage.closed or not FileStorageBackend(j.storage).ownsLock or
      j.storage.syncPolicy!=sspFsync or
      FileStorageBackend(j.storage).sessionId!=j.sessionId:
    raise newException(ValueError,"Windows recovery requires the owning open fsync file journal")

proc validLeaseTransition(previous,next:WindowsLeasePhase):bool =
  case previous
  of wlpNone: next==wlpReserved
  of wlpReserved: next==wlpProfileCreated
  of wlpProfileCreated: next in {wlpRootBound,wlpCleanupStarted}
  of wlpRootBound: next in {wlpReady,wlpCleanupStarted}
  of wlpReady,wlpRunConfirmed: next in {wlpRunStarted,wlpCleanupStarted}
  of wlpRunStarted: next in {wlpRunConfirmed,wlpUncertain}
  of wlpCleanupStarted: next==wlpRootRemoved
  of wlpRootRemoved: next==wlpClosed
  of wlpUncertain,wlpClosed: false

proc windowsLeaseRecord*(j:ExecutionJournal,profile:string):WindowsLeaseRecord =
  if not validWindowsLeaseName(profile):
    raise newException(ValueError,"Invalid Windows lease name")
  if j==nil: raise newException(ValueError,"Missing journal")
  for ev in j.events:
    let a=ev.attributes
    if ev.kind!=jekPolicyDecision or ev.sessionId!=j.sessionId or
        a{"windowsLease"}.getStr!=profile: continue
    let next=parseEnum[WindowsLeasePhase](a{"phase"}.getStr)
    if not validLeaseTransition(result.phase,next):
      raise newException(ValueError,"Invalid Windows lease transition")
    let entry=WindowsLeaseRecord(profile:profile,parent:a{"parent"}.getStr,
      parentIdentity:a{"parentIdentity"}.getStr,physicalParent:a{"physicalParent"}.getStr,
      sid:a{"sid"}.getStr,rootIdentity:a{"rootIdentity"}.getStr,
      physicalRoot:a{"physicalRoot"}.getStr,phase:next)
    if entry.parent.len==0 or entry.parentIdentity.len==0 or entry.physicalParent.len==0:
      raise newException(ValueError,"Windows lease has no parent identity")
    if result.phase!=wlpNone and (entry.parent!=result.parent or
        entry.parentIdentity!=result.parentIdentity or entry.physicalParent!=result.physicalParent or
        (result.sid.len>0 and entry.sid!=result.sid) or
        (result.rootIdentity.len>0 and (entry.rootIdentity!=result.rootIdentity or
          entry.physicalRoot!=result.physicalRoot))):
      raise newException(ValueError,"Windows lease identity changed")
    if next==wlpReserved and (entry.sid.len>0 or entry.rootIdentity.len>0 or entry.physicalRoot.len>0):
      raise newException(ValueError,"Premature resource identity")
    if next!=wlpReserved and entry.sid.len==0:
      raise newException(ValueError,"Windows lease has no profile SID")
    if next in {wlpRootBound,wlpReady,wlpRunStarted,wlpRunConfirmed,wlpUncertain} and
        (entry.rootIdentity.len==0 or entry.physicalRoot.len==0):
      raise newException(ValueError,"Windows lease has no root identity")
    result=entry

proc recordWindowsLease*(j:ExecutionJournal,entry:WindowsLeaseRecord,phase:WindowsLeasePhase) =
  requireWindowsLeaseJournal(j)
  let previous=windowsLeaseRecord(j,entry.profile)
  if not validLeaseTransition(previous.phase,phase):
    raise newException(ValueError,"Refused Windows lease transition")
  discard j.emitEvent(jekPolicyDecision,message="Windows workspace " & $phase,
    attributes= %*{"windowsLease":entry.profile,"phase": $phase,"parent":entry.parent,
      "parentIdentity":entry.parentIdentity,"physicalParent":entry.physicalParent,
      "sid":entry.sid,"rootIdentity":entry.rootIdentity,"physicalRoot":entry.physicalRoot})

proc windowsLeaseCanClean*(entry:WindowsLeaseRecord):bool =
  ## Absence of the old host PID or of a named job is NOT termination proof.
  entry.phase in {wlpProfileCreated,wlpRootBound,wlpReady,wlpRunConfirmed,
    wlpCleanupStarted,wlpRootRemoved,wlpClosed}

proc outstandingWindowsLeases*(j:ExecutionJournal):seq[WindowsLeaseRecord] =
  if j==nil: raise newException(ValueError,"Missing journal")
  var names:seq[string]
  for ev in j.events:
    if ev.kind==jekPolicyDecision and ev.sessionId==j.sessionId:
      let name=ev.attributes{"windowsLease"}.getStr
      if name.len>0 and name notin names: names.add(name)
  for name in names:
    let entry=windowsLeaseRecord(j,name)
    if entry.phase!=wlpClosed: result.add(entry)
