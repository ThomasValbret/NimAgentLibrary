## Durable Windows resource lifecycle, carried by the existing execution journal.
## Only trusted host code creates lifecycle records; none are model tools.
import std/[json, strutils]
import ../runtime/journal
import ../storage/backend
import ./windows_job_guardian

type
  WindowsLeasePhase* = enum
    wlpNone, wlpReserved, wlpProfileCreated, wlpRootBound, wlpReady,
    wlpRunStarted, wlpRunConfirmed, wlpUncertain, wlpCleanupStarted,
    wlpRootRemoved, wlpClosed
  WindowsLeaseRecord* = object
    profile*, parent*, parentIdentity*, physicalParent*, sid*, rootIdentity*, physicalRoot*:string
    runNonce*:string
    phase*: WindowsLeasePhase

proc validWindowsLeaseName*(name:string):bool =
  name.len==41 and name.startsWith("nimagent.") and
    name[9..^1].allCharsInSet({'0'..'9','a'..'f'})

proc windowsJobReceiptName*(profile,nonce:string):string =
  if not validWindowsLeaseName(profile) or not validWindowsRunNonce(nonce):
    raise newException(ValueError,"Invalid Windows job receipt identity")
  # Conservative Windows snapshot profile admits at most 80 chars/component.
  "job-" & profile[9..^1] & "-" & nonce & ".proof"

proc matchesWindowsJobReceipt*(entry:WindowsLeaseRecord,observed:string):bool =
  entry.phase in {wlpRunStarted,wlpUncertain} and
    validWindowsRunNonce(entry.runNonce) and observed=="nimagent-job-empty-v1:" & entry.runNonce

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
  of wlpUncertain: next==wlpRunConfirmed
  of wlpClosed: false

proc validateLeaseIdentity(previous,entry:WindowsLeaseRecord,phase:WindowsLeasePhase) =
  if entry.parent.len==0 or entry.parentIdentity.len==0 or entry.physicalParent.len==0:
    raise newException(ValueError,"Windows lease has no parent identity")
  if previous.phase!=wlpNone and (entry.parent!=previous.parent or
      entry.parentIdentity!=previous.parentIdentity or entry.physicalParent!=previous.physicalParent or
      (previous.sid.len>0 and entry.sid!=previous.sid) or
      (previous.rootIdentity.len>0 and (entry.rootIdentity!=previous.rootIdentity or
        entry.physicalRoot!=previous.physicalRoot))):
    raise newException(ValueError,"Windows lease identity changed")
  if phase==wlpRunStarted:
    if entry.runNonce.len>0 and (not validWindowsRunNonce(entry.runNonce) or
        entry.runNonce==previous.runNonce):
      raise newException(ValueError,"Invalid or reused Windows run nonce")
  elif entry.runNonce!=previous.runNonce:
    raise newException(ValueError,"Windows run nonce changed outside run admission")
  if phase==wlpReserved and (entry.sid.len>0 or entry.rootIdentity.len>0 or entry.physicalRoot.len>0):
    raise newException(ValueError,"Premature resource identity")
  if phase!=wlpReserved and entry.sid.len==0:
    raise newException(ValueError,"Windows lease has no profile SID")
  if phase in {wlpRootBound,wlpReady,wlpRunStarted,wlpRunConfirmed,wlpUncertain} and
      (entry.rootIdentity.len==0 or entry.physicalRoot.len==0):
    raise newException(ValueError,"Windows lease has no root identity")

proc windowsLeaseRecord*(j:ExecutionJournal,profile:string):WindowsLeaseRecord =
  if not validWindowsLeaseName(profile):
    raise newException(ValueError,"Invalid Windows lease name")
  if j==nil: raise newException(ValueError,"Missing journal")
  var usedNonces:seq[string]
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
      physicalRoot:a{"physicalRoot"}.getStr,runNonce:a{"runNonce"}.getStr,phase:next)
    validateLeaseIdentity(result,entry,next)
    if next==wlpRunStarted and entry.runNonce.len>0:
      if entry.runNonce in usedNonces:
        raise newException(ValueError,"Windows job receipt nonce reused")
      usedNonces.add(entry.runNonce)
    result=entry

proc recordWindowsLease*(j:ExecutionJournal,entry:WindowsLeaseRecord,phase:WindowsLeasePhase) =
  requireWindowsLeaseJournal(j)
  let previous=windowsLeaseRecord(j,entry.profile)
  if not validLeaseTransition(previous.phase,phase):
    raise newException(ValueError,"Refused Windows lease transition")
  validateLeaseIdentity(previous,entry,phase)
  if phase==wlpRunStarted and entry.runNonce.len>0:
    for ev in j.events:
      if ev.kind==jekPolicyDecision and ev.attributes{"windowsLease"}.getStr==entry.profile and
          ev.attributes{"phase"}.getStr=="wlpRunStarted" and
          ev.attributes{"runNonce"}.getStr==entry.runNonce:
        raise newException(ValueError,"Windows job receipt nonce reused")
  discard j.emitEvent(jekPolicyDecision,message="Windows workspace " & $phase,
    attributes= %*{"windowsLease":entry.profile,"phase": $phase,"parent":entry.parent,
      "parentIdentity":entry.parentIdentity,"physicalParent":entry.physicalParent,
      "sid":entry.sid,"rootIdentity":entry.rootIdentity,"physicalRoot":entry.physicalRoot,
      "runNonce":entry.runNonce})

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
