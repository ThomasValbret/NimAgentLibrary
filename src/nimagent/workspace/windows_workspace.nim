## Host-owned disposable Windows workspace. Explicit seed bytes, never copy ACLs.
## No automatic publication or crash-time deletion of unidentified resources.
import std/[os, strutils, sysrand, locks, json]
import ../utils/platform
import ./[windows_sandbox, windows_bundle, windows_lease_journal, windows_job_guardian]
export windows_lease_journal
when NimAgentPlatformWindows:
  import ./[windows_snapshot, windows_worktree_lock]
import ../runtime/journal
import ../storage/backend
export windows_bundle

type
  WindowsWorkspaceState* = enum
    wwsReady, wwsRunning, wwsUncertain, wwsCleanupPending, wwsClosed
  WindowsWorkspace* = ref object
    root, profile, sid, physical, identity: string
    guard, lifecycleGuard: pointer
    durableRecord: WindowsLeaseRecord
    activeWitness: WindowsJobWitness
    rootCreated, profileCreated: bool
    hasRun: bool
    owner: ExecutionJournal
    ownerStorage: StorageBackend
    state: WindowsWorkspaceState
    lock: Lock

proc workspace*(lease:WindowsWorkspace):string = lease.root
proc sandboxProfile*(lease:WindowsWorkspace):string = lease.profile
proc sandboxSid*(lease:WindowsWorkspace):string = lease.sid
proc workspaceState*(lease:WindowsWorkspace):WindowsWorkspaceState =
  acquire(lease.lock)
  defer: release(lease.lock)
  lease.state


when NimAgentPlatformWindows:
  {.passL:"-ladvapi32".}
  {.emit:"""
  #ifndef _WIN32_WINNT
  #define _WIN32_WINNT 0x0A00
  #endif
  #include <windows.h>
  #include <sddl.h>
  #include <aclapi.h>
  #include <stdint.h>
  #include <stdlib.h>
  #include <string.h>
  #include <wchar.h>

  static wchar_t *na_ws_wide(const char *s) {
    int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s,-1,NULL,0);
    if (!n) return NULL;
    wchar_t *w=(wchar_t*)calloc(n,sizeof(wchar_t));
    if (!w) return NULL;
    if (!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s,-1,w,n)) {
      free(w); return NULL;
    }
    return w;
  }
  static int na_ws_acl_equal(PACL a,PACL b) {
    if (!a || !b || a->AceCount!=b->AceCount) return 0;
    for (DWORD i=0;i<a->AceCount;i++) {
      void *x=NULL,*y=NULL;
      if (!GetAce(a,i,&x) || !GetAce(b,i,&y)) return 0;
      WORD n=((ACE_HEADER*)x)->AceSize;
      if (n!=((ACE_HEADER*)y)->AceSize || memcmp(x,y,n)) return 0;
    }
    return 1;
  }
  static int na_ws_verify(HANDLE h,PSECURITY_DESCRIPTOR expected) {
    PSECURITY_DESCRIPTOR actual=NULL;
    PACL a=NULL,b=NULL,labels=NULL,wanted=NULL;
    BOOL present=FALSE,defaulted=FALSE;
    SECURITY_DESCRIPTOR_CONTROL control=0;
    DWORD revision=0;
    int ok=0;
    if (GetSecurityInfo(h,SE_FILE_OBJECT,DACL_SECURITY_INFORMATION |
          LABEL_SECURITY_INFORMATION,NULL,NULL,&a,&labels,&actual)!=ERROR_SUCCESS)
      goto end;
    if (!GetSecurityDescriptorControl(actual,&control,&revision) ||
        !(control&SE_DACL_PROTECTED) ||
        !GetSecurityDescriptorDacl(expected,&present,&b,&defaulted) ||
        !present || !na_ws_acl_equal(a,b)) goto end;
    if (!GetSecurityDescriptorSacl(expected,&present,&wanted,&defaulted) ||
        !present || !na_ws_acl_equal(labels,wanted)) goto end;
    ok=1;
  end:
    if (actual) LocalFree(actual);
    return ok;
  }

  /* New directory only, with protected DACL and inheritable low IL from
     creation. No edits to existing paths or source/launcher ACLs. */
  static HANDLE na_ws_create(const char *path,const char *parent,const char *package,int *created) {
    wchar_t *w=na_ws_wide(path),*base=na_ws_wide(parent),*pkg=na_ws_wide(package),*user=NULL;
    wchar_t sddl[2048],vol[MAX_PATH];
    HANDLE token=NULL,h=NULL;
    PSECURITY_DESCRIPTOR sd=NULL;
    TOKEN_USER *tu=NULL;
    PSID check=NULL;
    DWORD n=0,flags=0;
    *created=0;
    if (!w || !base || !pkg || !ConvertStringSidToSidW(pkg,&check) ||
        !IsValidSid(check)) goto end;
    if (!GetVolumePathNameW(base,vol,MAX_PATH) || GetDriveTypeW(vol)!=DRIVE_FIXED ||
        !GetVolumeInformationW(vol,NULL,0,NULL,NULL,&flags,NULL,0) ||
        !(flags&FILE_PERSISTENT_ACLS)) goto end;
    if (!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&token)) goto end;
    GetTokenInformation(token,TokenUser,NULL,0,&n);
    if (!n || n>65536) goto end;
    tu=(TOKEN_USER*)calloc(1,n);
    if (!tu || !GetTokenInformation(token,TokenUser,tu,n,&n) ||
        !ConvertSidToStringSidW(tu->User.Sid,&user)) goto end;
    /* System + host full access; package root read/write/traverse but not
       DELETE/WRITE_DAC/WRITE_OWNER; child files inherit modify rights.
       OWNER RIGHTS suppresses implicit owner WRITE_DAC. Low IL is inherited. */
    int count=swprintf(sddl,2048,
      L"D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;%ls)(A;;0x001201bf;;;%ls)"
      L"(A;OICIIO;0x001301bf;;;%ls)(A;OICI;RC;;;OW)S:(ML;OICI;NW;;;LW)",
      user,pkg,pkg);
    if (count<=0 || count>=2048 ||
        !ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl,SDDL_REVISION_1,&sd,NULL))
      goto end;
    SECURITY_ATTRIBUTES sa={sizeof(sa),sd,FALSE};
    if (!CreateDirectoryW(w,&sa)) goto end;
    *created=1;
    h=CreateFileW(w,READ_CONTROL|FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ|FILE_SHARE_WRITE,NULL,OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,NULL);
    if (h==INVALID_HANDLE_VALUE) h=NULL;
    if (h && !na_ws_verify(h,sd)) { CloseHandle(h); h=NULL; }
  end:
    if (sd) LocalFree(sd);
    if (user) LocalFree(user);
    if (check) LocalFree(check);
    if (token) CloseHandle(token);
    free(tu); free(w); free(base); free(pkg);
    return h;
  }

  /* Do not follow a junction, symlink or other reparse point. Delete only
     the directory entry, never change attributes/DACL of possible hardlinks.
     Called after confirmed job teardown and with a trusted host parent. */
  static int na_ws_remove_tree(const wchar_t *path,unsigned depth,unsigned *budget) {
    if (!*budget || depth>64) return 0;
    --*budget;
    DWORD attrs=GetFileAttributesW(path);
    if (attrs==INVALID_FILE_ATTRIBUTES) return 0;
    if (!(attrs&FILE_ATTRIBUTE_DIRECTORY)) return DeleteFileW(path)!=0;
    if (attrs&FILE_ATTRIBUTE_REPARSE_POINT) return RemoveDirectoryW(path)!=0;
    size_t n=wcslen(path);
    if (n>32000) return 0;
    wchar_t *pattern=(wchar_t*)calloc(n+3,sizeof(wchar_t));
    if (!pattern) return 0;
    wcscpy(pattern,path); wcscat(pattern,L"\\*");
    WIN32_FIND_DATAW data;
    HANDLE find=FindFirstFileW(pattern,&data);
    free(pattern);
    if (find==INVALID_HANDLE_VALUE) {
      if (GetLastError()!=ERROR_FILE_NOT_FOUND) return 0;
      return RemoveDirectoryW(path)!=0;
    }
    int ok=1;
    do {
      if (!wcscmp(data.cFileName,L".") || !wcscmp(data.cFileName,L"..")) continue;
      size_t m=wcslen(data.cFileName);
      if (n+m+2>32760) { ok=0; break; }
      wchar_t *child=(wchar_t*)calloc(n+m+2,sizeof(wchar_t));
      if (!child) { ok=0; break; }
      wcscpy(child,path); wcscat(child,L"\\"); wcscat(child,data.cFileName);
      ok=na_ws_remove_tree(child,depth+1,budget);
      free(child);
      if (!ok) break;
    } while (FindNextFileW(find,&data));
    if (ok && GetLastError()!=ERROR_NO_MORE_FILES) ok=0;
    FindClose(find);
    return ok && RemoveDirectoryW(path)!=0;
  }
  static int na_ws_remove(const char *path) {
    wchar_t *w=na_ws_wide(path);
    if (!w) return 0;
    unsigned budget=100000;
    int ok=na_ws_remove_tree(w,0,&budget);
    free(w); return ok;
  }
  static int na_ws_remove_empty(const char *path) {
    wchar_t *w=na_ws_wide(path);
    if (!w) return 0;
    int ok=RemoveDirectoryW(w)!=0;
    free(w); return ok;
  }
  static void na_ws_release(HANDLE h) { if (h) CloseHandle(h); }
  /* A failed access check is not evidence that a root is absent. */
  static int na_ws_absent(const char *path) {
    wchar_t *w=na_ws_wide(path);
    if (!w) return 0;
    DWORD a=GetFileAttributesW(w);
    DWORD e=GetLastError();
    free(w);
    return a==INVALID_FILE_ATTRIBUTES && (e==ERROR_FILE_NOT_FOUND || e==ERROR_PATH_NOT_FOUND);
  }

  """.}
  proc cCreate(path,parent,sid:cstring,created:ptr cint):pointer {.importc:"na_ws_create",nodecl.}
  proc cRemove(path:cstring):cint {.importc:"na_ws_remove",nodecl.}
  proc cRemoveEmpty(path:cstring):cint {.importc:"na_ws_remove_empty",nodecl.}
  proc cRelease(h:pointer) {.importc:"na_ws_release",nodecl.}
  proc cAbsent(path:cstring):cint {.importc:"na_ws_absent",nodecl.}

  proc acquireLifecycleGuard(j:ExecutionJournal,profile:string):pointer =
    requireWindowsLeaseJournal(j)
    if not validWindowsLeaseName(profile):
      raise newException(ValueError,"Invalid Windows lease guard name")
    let path=FileStorageBackend(j.storage).sessionDir/("windows-" & profile & ".guard")
    var err:uint32
    result=tryWindowsWorktreeLock(path,err)
    if result==nil: raise newException(IOError,"Windows lease is active or guard unavailable: " & $err)

  proc recordPhase(lease:WindowsWorkspace,phase:WindowsLeasePhase) =
    if lease.lifecycleGuard!=nil:
      if lease.owner==nil or lease.ownerStorage!=lease.owner.storage:
        raise newException(ValueError,"Windows lease journal ownership changed")
      recordWindowsLease(lease.owner,lease.durableRecord,phase)
      lease.durableRecord.phase=phase

proc createWindowsWorkspace*(parent:string,seeds:openArray[WindowsSeedFile],
    maxSeedBytes=16*1024*1024,journal:ExecutionJournal=nil):WindowsWorkspace =
  validateWindowsSeeds(seeds,maxSeedBytes)
  when not NimAgentPlatformWindows:
    raise newException(ValueError,"Disposable Windows workspace requires Windows")
  else:
    if not parent.isAbsolute or not dirExists(parent):
      raise newException(ValueError,"Trusted existing workspace parent required")
    if journal!=nil:
      requireWindowsLeaseJournal(journal)
      if journal.indeterminateActions.len>0:
        raise newException(ValueError,"Reconcile pending effects before creating Windows workspace")
    let base=expandFilename(parent)
    checkWindowsSnapshotDir(base)
    if journal!=nil:
      let storageRoot=FileStorageBackend(journal.storage).sessionDir
      if not dirExists(storageRoot):
        raise newException(ValueError,"Windows lease storage unavailable")
    if base==base.parentDir:
      raise newException(ValueError,"Refuse volume root as workspace parent")
    let physicalParent=windowsFinalPath(base)
    var nonce:array[16,byte]
    if not urandom(nonce): raise newException(IOError,"Workspace name entropy unavailable")
    var name="nimagent."
    for b in nonce: name.add(toHex(b,2).toLowerAscii)
    let lease=WindowsWorkspace(root:base/name,profile:name,state:wwsCleanupPending)
    initLock(lease.lock)
    try:
      if journal!=nil:
        lease.owner=journal
        lease.ownerStorage=journal.storage
        lease.lifecycleGuard=acquireLifecycleGuard(journal,name)
        lease.durableRecord=WindowsLeaseRecord(profile:name,parent:base,
          physicalParent:physicalParent,parentIdentity: $getFileInfo(base).id)
        lease.recordPhase(wlpReserved)
      lease.sid=createWindowsSandboxProfile(name)
      lease.profileCreated=true
      lease.durableRecord.sid=lease.sid
      lease.recordPhase(wlpProfileCreated)
      var created:cint
      lease.guard=cCreate(lease.root.cstring,base.cstring,lease.sid.cstring,addr created)
      lease.rootCreated=created!=0
      if lease.guard==nil:
        raise newException(IOError,"Exclusive directory or ACL/low integrity verification failed")
      lease.physical=windowsFinalPath(lease.root)
      if not windowsPathWithin(lease.physical,physicalParent) or
          windowsSamePath(lease.physical,physicalParent):
        raise newException(IOError,"New workspace escaped trusted parent")
      lease.identity= $getFileInfo(lease.root).id
      lease.durableRecord.rootIdentity=lease.identity
      lease.durableRecord.physicalRoot=lease.physical
      lease.recordPhase(wlpRootBound)
      for seed in seeds:
        let dst=lease.root/seed.path
        createDir(dst.parentDir)
        if fileExists(dst) or dirExists(dst):
          raise newException(IOError,"Seed path aliases an existing entry")
        writeFile(dst,seed.content)
      lease.recordPhase(wlpReady)
      lease.state=wwsReady
      result=lease
    except CatchableError as err:
      if lease.guard!=nil: cRelease(lease.guard); lease.guard=nil
      if lease.lifecycleGuard!=nil:
        # Keep recorded resources for identity-checked recovery; never guess
        # whether a failed durable append reached disk.
        releaseWindowsWorktreeLock(lease.lifecycleGuard)
        lease.lifecycleGuard=nil
        raise newException(IOError,"Durable Windows workspace creation interrupted: " &
          name & "; inspect owning journal: " & err.msg)
      var cleaned=true
      if lease.rootCreated:
        if lease.identity.len>0:
          cleaned=cRemove(lease.physical.cstring)!=0
        else:
          cleaned=cRemoveEmpty(lease.root.cstring)!=0
      if lease.profileCreated:
        try: deleteWindowsSandboxProfile(lease.profile)
        except CatchableError: cleaned=false
      raise newException(IOError,"Windows workspace creation refused: " & err.msg &
        (if cleaned: "" else: "; cleanup unconfirmed: " & lease.root & " / " & lease.profile))

proc bindWindowsWorkspaceJournal*(lease:WindowsWorkspace,journal:ExecutionJournal) =
  ## Optional durable export authority; bind before the first admitted run.
  ## The Windows lease is in-memory only, so no adoption by another journal
  ## or recovered journal object is supported in this lot.
  if lease==nil or journal==nil or journal.storage==nil or
      not journal.storage.isDurable or journal.storage.closed or
      journal.storage.syncPolicy!=sspFsync or journal.indeterminateActions.len>0:
    raise newException(ValueError,"Windows workspace binding requires an open fsync journal without unresolved actions")
  acquire(lease.lock)
  defer: release(lease.lock)
  if lease.state!=wwsReady:
    raise newException(ValueError,"Windows workspace not available for binding")
  if lease.owner!=nil:
    if lease.owner!=journal or lease.ownerStorage!=journal.storage:
      raise newException(ValueError,"Windows workspace belongs to another journal")
    return
  if lease.hasRun:
    raise newException(ValueError,"Bind export journal before first workspace run")
  discard journal.emitEvent(jekPolicyDecision,message="Windows workspace journal bound",
    attributes= %*{"profile":lease.profile,"rootIdentity":lease.identity})
  lease.owner=journal
  lease.ownerStorage=journal.storage

proc beginWindowsWorkspaceRun*(lease:WindowsWorkspace,guardianExecutable=""):WindowsJobWitness {.discardable.} =
  ## Host-only admission; serialized across cooperating callers.
  if lease==nil: raise newException(ValueError,"Missing workspace lease")
  acquire(lease.lock)
  defer: release(lease.lock)
  if lease.state!=wwsReady: raise newException(ValueError,"Windows workspace not available")
  when NimAgentPlatformWindows:
    if lease.guard==nil or not dirExists(lease.root) or
        $getFileInfo(lease.root).id!=lease.identity or
        not windowsSamePath(windowsFinalPath(lease.root),lease.physical):
      lease.state=wwsUncertain
      raise newException(IOError,"Windows workspace identity changed")
    # Optional one-shot witness, chosen exclusively by trusted host.
    lease.durableRecord.runNonce=""
    if guardianExecutable.len>0:
      if lease.lifecycleGuard==nil or not guardianExecutable.isAbsolute or
          not fileExists(guardianExecutable) or
          not guardianExecutable.toLowerAscii.endsWith(".exe"):
        raise newException(ValueError,"Windows job witness requires a durable lease and trusted .exe")
      var entropy:array[16,byte]
      if not urandom(entropy): raise newException(IOError,"Windows run nonce unavailable")
      for b in entropy: lease.durableRecord.runNonce.add(toHex(b,2).toLowerAscii)
      let receipt=FileStorageBackend(lease.owner.storage).sessionDir/
        ("windows-job-" & lease.profile & "-" & lease.durableRecord.runNonce & ".proof")
      result=WindowsJobWitness(executable:expandFilename(guardianExecutable),
        receipt:receipt,nonce:lease.durableRecord.runNonce)
    # Persist the barrier before exposing the workspace to any process.
    try: lease.recordPhase(wlpRunStarted)
    except CatchableError:
      lease.state=wwsUncertain
      raise
    lease.activeWitness=result
    lease.hasRun=true
    lease.state=wwsRunning
  else: raise newException(ValueError,"Disposable Windows workspace requires Windows")

proc windowsWorkspaceRunWitness*(lease:WindowsWorkspace):WindowsJobWitness =
  acquire(lease.lock)
  defer: release(lease.lock)
  if lease.state!=wwsRunning:
    raise newException(ValueError,"No admitted Windows workspace run")
  lease.activeWitness

proc finishWindowsWorkspaceRun*(lease:WindowsWorkspace,confirmed:bool) =
  acquire(lease.lock)
  defer: release(lease.lock)
  if lease.state!=wwsRunning: raise newException(ValueError,"No admitted Windows run")
  lease.state=wwsUncertain
  lease.activeWitness=WindowsJobWitness()
  when NimAgentPlatformWindows:
    lease.recordPhase(if confirmed: wlpRunConfirmed else: wlpUncertain)
  if confirmed: lease.state=wwsReady

proc closeWindowsWorkspace*(lease:WindowsWorkspace):bool =
  ## Explicit host cleanup. Never reuse an uncertain or partly cleaned lease.
  ## No force override; unresolved process termination needs external review.
  if lease==nil: return false
  acquire(lease.lock)
  defer: release(lease.lock)
  if lease.state==wwsClosed: return true
  if lease.state in {wwsRunning,wwsUncertain}: return false
  when NimAgentPlatformWindows:
    lease.state=wwsCleanupPending
    try:
      if lease.lifecycleGuard!=nil and lease.durableRecord.phase notin
          {wlpCleanupStarted,wlpRootRemoved}:
        lease.recordPhase(wlpCleanupStarted)
      if lease.rootCreated:
        if not dirExists(lease.root) or $getFileInfo(lease.root).id!=lease.identity or
            not windowsSamePath(windowsFinalPath(lease.root),lease.physical):
          return false
        checkWindowsSnapshotDir(lease.root)
        if lease.guard!=nil: cRelease(lease.guard); lease.guard=nil
        if cRemove(lease.physical.cstring)==0: return false
        lease.rootCreated=false
      if lease.lifecycleGuard!=nil and lease.durableRecord.phase==wlpCleanupStarted:
        lease.recordPhase(wlpRootRemoved)
      if lease.profileCreated:
        deleteWindowsSandboxProfile(lease.profile)
        lease.profileCreated=false
      lease.recordPhase(wlpClosed)
      if lease.lifecycleGuard!=nil:
        releaseWindowsWorktreeLock(lease.lifecycleGuard)
        lease.lifecycleGuard=nil
      lease.state=wwsClosed
      return true
    except CatchableError: return false
  else: return false

proc exportWindowsCandidate*(lease:WindowsWorkspace,journal:ExecutionJournal,
    baseCommit:string):WindowsCandidateBundle =
  ## Host-only snapshot of a quiescent private workspace. Not a publication
  ## or an oracle receipt. The host chooses the base and transfer destination.
  if journal==nil or journal.storage==nil or not journal.storage.isDurable or
      journal.storage.closed or journal.storage.syncPolicy!=sspFsync or
      journal.indeterminateActions.len>0:
    raise newException(ValueError,"Export requires open fsync journal without unresolved actions")
  result.baseCommit=baseCommit
  validateWindowsBundle(result)
  when not NimAgentPlatformWindows:
    raise newException(ValueError,"Windows candidate export requires Windows")
  else:
    lease.beginWindowsWorkspaceRun()
    defer: lease.finishWindowsWorkspaceRun(true)
    if lease.owner!=journal or lease.ownerStorage!=journal.storage:
      raise newException(ValueError,"Export requires the bound owner journal")
    var pending = @[""]
    var entries,total=0
    while pending.len>0:
      let parent=pending.pop()
      var count=0
      checkWindowsSnapshotDir(lease.root/parent)
      for kind,name in walkDir(lease.root/parent,relative=true,checkDir=true):
        inc count
        inc entries
        if entries>4096: raise newException(ValueError,"Windows export entry limit exceeded")
        let rel=if parent.len==0: name else: parent & "/" & name
        validateWindowsSeeds(@[WindowsSeedFile(path:rel)],0)
        if kind==pcDir:
          checkWindowsSnapshotDir(lease.root/rel)
          pending.add(rel)
        elif kind==pcFile:
          let bytes=readWindowsSnapshotFile(lease.root,rel,
            min(16*1024*1024,WindowsBundleMaxBytes-total))
          total+=bytes.len
          result.files.add(WindowsSeedFile(path:rel,content:bytes))
        else:
          raise newException(ValueError,"Windows export refuses reparse or special entry: " & rel)
      if parent.len>0 and count==0:
        raise newException(ValueError,"Empty directory outside Git tree: " & parent)
    validateWindowsBundle(result)
    discard journal.emitEvent(jekPolicyDecision,message="Windows candidate exported",
      attributes= %*{"profile":lease.profile,"base":baseCommit,
        "bundleSha256":windowsBundleDigest(result),"files":result.files.len,"bytes":total})


proc recoverWindowsWorkspace*(journal:ExecutionJournal,profile:string):bool =
  ## Explicit host recovery from the same reopened fsync journal.
  ## Does not adopt/replay an agent, reconcile a tool effect, or override
  ## unconfirmed job teardown. The persistent guard excludes live leases.
  requireWindowsLeaseJournal(journal)
  when not NimAgentPlatformWindows:
    return false
  else:
    let guard=acquireLifecycleGuard(journal,profile)
    defer: releaseWindowsWorktreeLock(guard)
    var entry=windowsLeaseRecord(journal,profile)
    if entry.phase==wlpClosed: return true
    if entry.phase in {wlpRunStarted,wlpUncertain} and validWindowsRunNonce(entry.runNonce):
      # A separate witness held the actual one-shot job handle. Only its
      # exact bounded receipt can clear the resource barrier. Never infer
      # emptiness from absence, host PID, or object name.
      let receipt="windows-job-" & profile & "-" & entry.runNonce & ".proof"
      try:
        let observed=readWindowsSnapshotFile(FileStorageBackend(journal.storage).sessionDir,receipt,64)
        if observed!="nimagent-job-empty-v1:" & entry.runNonce: return false
        recordWindowsLease(journal,entry,wlpRunConfirmed)
        entry.phase=wlpRunConfirmed
      except CatchableError: return false
    if not windowsLeaseCanClean(entry): return false
    try:
      if not entry.parent.isAbsolute or not dirExists(entry.parent):
        return false
      checkWindowsSnapshotDir(entry.parent)
      if $getFileInfo(entry.parent).id!=entry.parentIdentity or
          not windowsSamePath(windowsFinalPath(entry.parent),entry.physicalParent) or
          windowsProfileSid(profile)!=entry.sid:
        return false
      let root=entry.parent/profile
      let absent=cAbsent(root.cstring)!=0
      # Reservation/profile-created without a bound directory cannot prove
      # ownership of an existing directory. Never delete such an entry.
      if not absent:
        if entry.phase==wlpRootRemoved or entry.rootIdentity.len==0: return false
        checkWindowsSnapshotDir(root)
        if $getFileInfo(root).id!=entry.rootIdentity or
            not windowsSamePath(windowsFinalPath(root),entry.physicalRoot) or
            not windowsPathWithin(entry.physicalRoot,entry.physicalParent):
          return false
      elif entry.rootIdentity.len>0 and entry.phase notin {wlpCleanupStarted,wlpRootRemoved}:
        return false
      if entry.phase notin {wlpCleanupStarted,wlpRootRemoved}:
        recordWindowsLease(journal,entry,wlpCleanupStarted)
      if entry.phase!=wlpRootRemoved:
        if not absent and cRemove(entry.physicalRoot.cstring)==0: return false
        if cAbsent(root.cstring)==0: return false
        recordWindowsLease(journal,entry,wlpRootRemoved)
      # A failed/missing-profile HRESULT is not interpreted as successful
      # cleanup. The remaining receipt needs explicit host inspection.
      deleteWindowsSandboxProfile(profile)
      recordWindowsLease(journal,entry,wlpClosed)
      return true
    except CatchableError:
      return false
