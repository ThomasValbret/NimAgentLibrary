## Host-owned disposable Windows workspace. Explicit seed bytes, never copy ACLs.
## No automatic publication or crash-time deletion of unidentified resources.
import std/[os, strutils, sysrand, locks, json]
import ../utils/platform
import ./[windows_sandbox, windows_bundle]
import ../runtime/journal
import ../storage/backend
export windows_bundle

type
  WindowsWorkspaceState* = enum
    wwsReady, wwsRunning, wwsUncertain, wwsCleanupPending, wwsClosed
  WindowsWorkspace* = ref object
    root, profile, sid, physical, identity: string
    guard: pointer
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

  /* Refuse all reparse points, not merely symlinks recognized by Nim. */
  static int na_ws_entry_type(const char *path) {
    wchar_t *w=na_ws_wide(path);
    if (!w) return -1;
    DWORD a=GetFileAttributesW(w); free(w);
    if (a==INVALID_FILE_ATTRIBUTES ||
        (a&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DEVICE))) return -1;
    return (a&FILE_ATTRIBUTE_DIRECTORY)?2:1;
  }
  static int na_ws_read(const char *path,char *buf,int cap) {
    wchar_t *w=na_ws_wide(path);
    if (!w) return -1;
    HANDLE h=CreateFileW(w,GENERIC_READ,FILE_SHARE_READ,NULL,OPEN_EXISTING,
      FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_SEQUENTIAL_SCAN,NULL);
    free(w);
    if (h==INVALID_HANDLE_VALUE) return -1;
    BY_HANDLE_FILE_INFORMATION info;
    int result=-1;
    DWORD got=0,total=0;
    if (GetFileType(h)!=FILE_TYPE_DISK || !GetFileInformationByHandle(h,&info) ||
        (info.dwFileAttributes&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_DEVICE)) ||
        info.nNumberOfLinks!=1 || info.nFileSizeHigh || info.nFileSizeLow>(DWORD)cap)
      goto end;
    while (total<info.nFileSizeLow) {
      if (!ReadFile(h,buf+total,info.nFileSizeLow-total,&got,NULL) || !got) goto end;
      total+=got;
    }
    char extra;
    if (!ReadFile(h,&extra,1,&got,NULL) || got) goto end;
    result=(int)total;
  end:
    CloseHandle(h);
    return result;
  }
  """.}
  proc cCreate(path,parent,sid:cstring,created:ptr cint):pointer {.importc:"na_ws_create",nodecl.}
  proc cRemove(path:cstring):cint {.importc:"na_ws_remove",nodecl.}
  proc cRemoveEmpty(path:cstring):cint {.importc:"na_ws_remove_empty",nodecl.}
  proc cRelease(h:pointer) {.importc:"na_ws_release",nodecl.}
  proc cEntryType(path:cstring):cint {.importc:"na_ws_entry_type",nodecl.}
  proc cReadSeed(path:cstring,buf:pointer,cap:cint):cint {.importc:"na_ws_read",nodecl.}

proc createWindowsWorkspace*(parent:string,seeds:openArray[WindowsSeedFile],
    maxSeedBytes=16*1024*1024):WindowsWorkspace =
  validateWindowsSeeds(seeds,maxSeedBytes)
  when not NimAgentPlatformWindows:
    raise newException(ValueError,"Disposable Windows workspace requires Windows")
  else:
    if not parent.isAbsolute or not dirExists(parent):
      raise newException(ValueError,"Trusted existing workspace parent required")
    let base=expandFilename(parent)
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
      lease.sid=createWindowsSandboxProfile(name)
      lease.profileCreated=true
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
      for seed in seeds:
        let dst=lease.root/seed.path
        createDir(dst.parentDir)
        if fileExists(dst) or dirExists(dst):
          raise newException(IOError,"Seed path aliases an existing entry")
        writeFile(dst,seed.content)
      lease.state=wwsReady
      result=lease
    except CatchableError as err:
      if lease.guard!=nil: cRelease(lease.guard); lease.guard=nil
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

proc beginWindowsWorkspaceRun*(lease:WindowsWorkspace) =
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
    lease.hasRun=true
    lease.state=wwsRunning
  else: raise newException(ValueError,"Disposable Windows workspace requires Windows")

proc finishWindowsWorkspaceRun*(lease:WindowsWorkspace,confirmed:bool) =
  acquire(lease.lock)
  defer: release(lease.lock)
  if lease.state!=wwsRunning: raise newException(ValueError,"No admitted Windows run")
  lease.state=if confirmed: wwsReady else: wwsUncertain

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
      if lease.rootCreated:
        if not dirExists(lease.root) or $getFileInfo(lease.root).id!=lease.identity or
            not windowsSamePath(windowsFinalPath(lease.root),lease.physical):
          return false
        if lease.guard!=nil: cRelease(lease.guard); lease.guard=nil
        if cRemove(lease.physical.cstring)==0: return false
        lease.rootCreated=false
      if lease.profileCreated:
        deleteWindowsSandboxProfile(lease.profile)
        lease.profileCreated=false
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
      for kind,name in walkDir(lease.root/parent,relative=true,checkDir=true):
        inc count
        inc entries
        if entries>4096: raise newException(ValueError,"Windows export entry limit exceeded")
        let rel=if parent.len==0: name else: parent & "/" & name
        validateWindowsSeeds(@[WindowsSeedFile(path:rel)],0)
        let path=lease.root/rel
        let actual=cEntryType(path.cstring)
        if actual==2 and kind==pcDir:
          pending.add(rel)
        elif actual==1 and kind==pcFile:
          let remaining=WindowsBundleMaxBytes-total
          # Fixed upper bound; read from a single no-follow file handle.
          var bytes=newString(max(1,remaining))
          let n=cReadSeed(path.cstring,addr bytes[0],cint(remaining))
          if n<0: raise newException(IOError,"Windows export refused file: " & rel)
          bytes.setLen(int(n))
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
