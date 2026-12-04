## Optional Windows AppContainer / Job Object execution boundary.
## Host-provisioned private workspace and profile; no ACL or firewall changes.
## Win32 structs are supplied by the compiler's native headers, never packed.
import std/[os, strutils, monotimes, times]
import ../utils/platform
import ./fingerprint

type
  WindowsSandboxLimits* = object
    memoryBytes*: int64 = 512 * 1024 * 1024
    maxProcesses*: int = 16
    cpuTimeMs*: int64 = 60_000 ## Aggregate user-mode CPU budget, not wall time.

proc quoteWindowsArgument*(arg: string): string =
  ## Microsoft CRT argv convention. Not a cmd.exe script quoting function.
  if '\0' in arg: raise newException(ValueError,"NUL in Windows argument")
  result = "\""
  var slashes = 0
  for c in arg:
    if c == '\\': inc slashes
    else:
      if c == '"': result.add(repeat('\\',slashes*2+1))
      else: result.add(repeat('\\',slashes))
      slashes = 0
      result.add(c)
  result.add(repeat('\\',slashes*2))
  result.add('"')

proc windowsCommandLine*(exe: string,args: openArray[string]): string =
  if exe.len == 0: raise newException(ValueError,"Missing executable")
  result = quoteWindowsArgument(exe)
  for arg in args: result.add(" " & quoteWindowsArgument(arg))

proc validWindowsProfile*(name: string): bool =
  name.len in 1..64 and name.startsWith("nimagent.") and
    name.allCharsInSet({'a'..'z','0'..'9','-','.'})

proc validateWindowsLimits*(limits: WindowsSandboxLimits) =
  if limits.memoryBytes <= 0 or uint64(limits.memoryBytes) > uint64(high(uint)) or
      limits.maxProcesses <= 0 or int64(limits.maxProcesses) > int64(high(uint32)) or
      limits.cpuTimeMs <= 0 or limits.cpuTimeMs > high(int64) div 10_000:
    raise newException(ValueError,"Invalid Windows sandbox limits")

when NimAgentPlatformWindows:
  {.passL: "-ladvapi32".}
  {.emit: """
  #ifndef _WIN32_WINNT
  #define _WIN32_WINNT 0x0A00
  #endif
  #include <windows.h>
  #include <stdint.h>
  #include <stdlib.h>
  #include <string.h>
  #include <wchar.h>
  #include <sddl.h>

  /* Native ABI layout, including on 64-bit Windows. Some MinGW versions
     lack the newer symbolic attribute names; these are documented values. */
  #ifndef PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES
  #define PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES 0x00020009
  #endif
  #ifndef PROC_THREAD_ATTRIBUTE_JOB_LIST
  #define PROC_THREAD_ATTRIBUTE_JOB_LIST 0x0002000D
  #endif
  #ifndef PROC_THREAD_ATTRIBUTE_HANDLE_LIST
  #define PROC_THREAD_ATTRIBUTE_HANDLE_LIST 0x00020002
  #endif
  typedef struct {
    PSID AppContainerSid;
    PSID_AND_ATTRIBUTES Capabilities;
    DWORD CapabilityCount;
    DWORD Reserved;
  } NA_SECURITY_CAPABILITIES;
  typedef HRESULT (WINAPI *NA_DERIVE)(PCWSTR,PSID*);
  typedef HRESULT (WINAPI *NA_CREATE)(PCWSTR,PCWSTR,PCWSTR,PSID_AND_ATTRIBUTES,DWORD,PSID*);
  typedef HRESULT (WINAPI *NA_DELETE)(PCWSTR);
  typedef struct {
    HANDLE job, process, outread, errread;
  } NA_WIN_RUN;

  static wchar_t *na_wide(const char *s) {
    int n = MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s,-1,NULL,0);
    if (!n) return NULL;
    wchar_t *w = (wchar_t*)calloc(n,sizeof(wchar_t));
    if (!w) { SetLastError(ERROR_OUTOFMEMORY); return NULL; }
    if (!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s,-1,w,n)) {
      free(w); return NULL;
    }
    return w;
  }
  /* Resolve through a filesystem handle, including junctions/reparse points.
     Only host-controlled paths enter this check. */
  static int na_final_path(const char *path,char *out,int cap) {
    wchar_t *w=na_wide(path);
    if (!w) return 0;
    HANDLE h=CreateFileW(w,FILE_READ_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE|
      FILE_SHARE_DELETE,NULL,OPEN_EXISTING,FILE_FLAG_BACKUP_SEMANTICS,NULL);
    free(w);
    if (h==INVALID_HANDLE_VALUE) return 0;
    DWORD size=GetFinalPathNameByHandleW(h,NULL,0,FILE_NAME_NORMALIZED|VOLUME_NAME_DOS);
    if (!size || size>32768) { CloseHandle(h); return 0; }
    wchar_t *final=(wchar_t*)calloc(size+1,sizeof(wchar_t));
    if (!final) { CloseHandle(h); return 0; }
    DWORD n=GetFinalPathNameByHandleW(h,final,size+1,FILE_NAME_NORMALIZED|VOLUME_NAME_DOS);
    CloseHandle(h);
    int ok=n>0 && n<=size && WideCharToMultiByte(CP_UTF8,0,final,-1,out,cap,NULL,NULL)>0;
    free(final);
    return ok;
  }
  static int na_path_relation(const char *child,const char *root) {
    wchar_t *c=na_wide(child), *r=na_wide(root);
    int result=0;
    if (c && r) {
      size_t a=wcslen(c), b=wcslen(r);
      if (a>=b && CompareStringOrdinal(c,(int)b,r,(int)b,TRUE)==CSTR_EQUAL)
        result=a==b ? 1 : (c[b]==L'\\' || r[b-1]==L'\\' ? 2 : 0);
    }
    free(c); free(r);
    return result;
  }
  static HMODULE na_userenv(void) {
    return LoadLibraryExW(L"userenv.dll",NULL,LOAD_LIBRARY_SEARCH_SYSTEM32);
  }
  static void na_close(HANDLE *h) {
    if (*h && *h != INVALID_HANDLE_VALUE) CloseHandle(*h);
    *h = NULL;
  }
  static int na_token_matches(HANDLE process,PSID sid) {
    HANDLE token = NULL;
    DWORD n = 0, yes = 0;
    int ok = 0;
    void *buf = NULL;
    if (!OpenProcessToken(process,TOKEN_QUERY,&token)) return 0;
    /* TokenIsAppContainer (29), TokenAppContainerSid (31),
       TokenCapabilities (30): use the SDK enum, not hand-packed structs. */
    if (!GetTokenInformation(token,TokenIsAppContainer,&yes,sizeof(yes),&n) || !yes)
      goto end;
    GetTokenInformation(token,TokenAppContainerSid,NULL,0,&n);
    if (!n || n > 65536) goto end;
    buf = calloc(1,n);
    if (!buf || !GetTokenInformation(token,TokenAppContainerSid,buf,n,&n) ||
        !EqualSid(((TOKEN_APPCONTAINER_INFORMATION*)buf)->TokenAppContainer,sid)) goto end;
    free(buf); buf=NULL; n=0;
    GetTokenInformation(token,TokenCapabilities,NULL,0,&n);
    if (!n || n > 65536) goto end;
    buf=calloc(1,n);
    if (!buf || !GetTokenInformation(token,TokenCapabilities,buf,n,&n) ||
        ((TOKEN_GROUPS*)buf)->GroupCount != 0) goto end;
    ok=1;
  end:
    free(buf);
    na_close(&token);
    return ok;
  }

  /* Returns Win32/HRESULT error code, not a generic boolean. Profile names
     must be fresh. ERROR_ALREADY_EXISTS is not silently adopted. */
  static uint32_t na_profile(const char *name,int create) {
    wchar_t *w=na_wide(name);
    HMODULE dll=na_userenv();
    PSID sid=NULL;
    HRESULT hr=E_FAIL;
    if (w && dll) {
      if (create) {
        NA_CREATE fn=(NA_CREATE)GetProcAddress(dll,"CreateAppContainerProfile");
        if (fn) hr=fn(w,w,L"NimAgent private execution profile",NULL,0,&sid);
      } else {
        NA_DELETE fn=(NA_DELETE)GetProcAddress(dll,"DeleteAppContainerProfile");
        if (fn) hr=fn(w);
      }
    }
    if (sid) FreeSid(sid);
    if (dll) FreeLibrary(dll);
    free(w);
    return (uint32_t)hr;
  }
  static int na_profile_sid(const char *name,char *out,int cap) {
    wchar_t *w=na_wide(name), *sidtext=NULL;
    HMODULE dll=na_userenv();
    PSID sid=NULL;
    int ok=0;
    if (w && dll) {
      NA_DERIVE fn=(NA_DERIVE)GetProcAddress(dll,"DeriveAppContainerSidFromAppContainerName");
      if (fn && SUCCEEDED(fn(w,&sid)) && IsValidSid(sid) &&
          ConvertSidToStringSidW(sid,&sidtext)) {
        int n=WideCharToMultiByte(CP_UTF8,0,sidtext,-1,out,cap,NULL,NULL);
        ok=n>0;
      }
    }
    if (sidtext) LocalFree(sidtext);
    if (sid) FreeSid(sid);
    if (dll) FreeLibrary(dll);
    free(w);
    return ok;
  }

  static int na_empty_job(HANDLE job,DWORD timeout) {
    ULONGLONG start=GetTickCount64();
    do {
      JOBOBJECT_BASIC_ACCOUNTING_INFORMATION info;
      if (!QueryInformationJobObject(job,JobObjectBasicAccountingInformation,
                                     &info,sizeof(info),NULL)) return 0;
      if (!info.ActiveProcesses) return 1;
      Sleep(5);
    } while (GetTickCount64()-start<timeout);
    return 0;
  }
  static NA_WIN_RUN *na_win_start(const char *profile,const char *exe,
    const char *cmd,const char *cwd,uint64_t memory,uint32_t count,
    int64_t cpu,uint32_t *err,int *unknown) {
    NA_WIN_RUN *r=(NA_WIN_RUN*)calloc(1,sizeof(*r));
    wchar_t *wp=na_wide(profile),*we=na_wide(exe),*wc=na_wide(cmd),*wd=na_wide(cwd);
    wchar_t env[32768],sys[1024],win[1024];
    HMODULE dll=NULL; PSID sid=NULL;
    HANDLE outwrite=NULL,errwrite=NULL,inread=NULL,inwrite=NULL;
    LPPROC_THREAD_ATTRIBUTE_LIST attrs=NULL;
    SIZE_T size=0;
    BOOL initialized=FALSE;
    PROCESS_INFORMATION pi;
    STARTUPINFOEXW si;
    SECURITY_ATTRIBUTES sa={sizeof(sa),NULL,TRUE};
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION lim;
    NA_SECURITY_CAPABILITIES sc;
    HANDLE inherited[3],jobs[1];
    BOOL member=FALSE;
    DWORD failure=ERROR_GEN_FAILURE;
    ZeroMemory(&pi,sizeof(pi)); ZeroMemory(&si,sizeof(si));
    ZeroMemory(&lim,sizeof(lim)); ZeroMemory(&sc,sizeof(sc));
    *unknown=0;
    if (!r || !wp || !we || !wc || !wd) goto fail;
    dll=na_userenv();
    if (!dll) goto fail;
    NA_DERIVE derive=(NA_DERIVE)GetProcAddress(dll,"DeriveAppContainerSidFromAppContainerName");
    if (!derive || FAILED(derive(wp,&sid)) || !IsValidSid(sid)) goto fail;
    r->job=CreateJobObjectW(NULL,NULL);
    if (!r->job) goto fail;
    lim.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE |
      JOB_OBJECT_LIMIT_ACTIVE_PROCESS | JOB_OBJECT_LIMIT_JOB_MEMORY |
      JOB_OBJECT_LIMIT_JOB_TIME | JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION;
    lim.BasicLimitInformation.ActiveProcessLimit=count;
    lim.BasicLimitInformation.PerJobUserTimeLimit.QuadPart=cpu*10000;
    lim.JobMemoryLimit=(SIZE_T)memory;
    if (!SetInformationJobObject(r->job,JobObjectExtendedLimitInformation,&lim,sizeof(lim)))
      goto fail;
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION observed;
    if (!QueryInformationJobObject(r->job,JobObjectExtendedLimitInformation,
        &observed,sizeof(observed),NULL) ||
        (observed.BasicLimitInformation.LimitFlags & lim.BasicLimitInformation.LimitFlags)
          != lim.BasicLimitInformation.LimitFlags ||
        (observed.BasicLimitInformation.LimitFlags &
          (JOB_OBJECT_LIMIT_BREAKAWAY_OK | JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK)) ||
        observed.BasicLimitInformation.ActiveProcessLimit != count ||
        observed.JobMemoryLimit != (SIZE_T)memory ||
        observed.BasicLimitInformation.PerJobUserTimeLimit.QuadPart != cpu*10000)
      goto fail;
    if (!CreatePipe(&r->outread,&outwrite,&sa,0) ||
        !CreatePipe(&r->errread,&errwrite,&sa,0) ||
        !CreatePipe(&inread,&inwrite,&sa,0)) goto fail;
    if (!SetHandleInformation(r->outread,HANDLE_FLAG_INHERIT,0) ||
        !SetHandleInformation(r->errread,HANDLE_FLAG_INHERIT,0) ||
        !SetHandleInformation(inwrite,HANDLE_FLAG_INHERIT,0)) goto fail;
    /* stdin is immediate EOF; only these three handles can cross boundary. */
    na_close(&inwrite);
    inherited[0]=inread; inherited[1]=outwrite; inherited[2]=errwrite;
    jobs[0]=r->job;
    sc.AppContainerSid=sid; /* zero capability SIDs */
    InitializeProcThreadAttributeList(NULL,3,0,&size);
    if (!size) goto fail;
    attrs=(LPPROC_THREAD_ATTRIBUTE_LIST)calloc(1,size);
    if (!attrs || !InitializeProcThreadAttributeList(attrs,3,0,&size)) goto fail;
    initialized=TRUE;
    if (!UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES,
          &sc,sizeof(sc),NULL,NULL) ||
        !UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
          inherited,sizeof(inherited),NULL,NULL) ||
        !UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_JOB_LIST,
          jobs,sizeof(jobs),NULL,NULL)) goto fail;
    si.StartupInfo.cb=sizeof(si); si.StartupInfo.dwFlags=STARTF_USESTDHANDLES;
    si.StartupInfo.hStdInput=inread; si.StartupInfo.hStdOutput=outwrite;
    si.StartupInfo.hStdError=errwrite; si.lpAttributeList=attrs;
    /* Fixed environment, not inherited credentials/loader variables. */
    UINT ns=GetSystemDirectoryW(sys,1024), nw=GetWindowsDirectoryW(win,1024);
    if (!ns || ns>=1024 || !nw || nw>=1024) goto fail;
    /* Unicode environment block: sorted entries and a double NUL. */
    wchar_t *p=env;
    const wchar_t *keys[]={L"PATH",L"SystemRoot",L"TEMP",L"TMP",L"WINDIR"};
    const wchar_t *values[]={sys,win,wd,wd,win};
    for (unsigned i=0;i<5;i++) {
      size_t a=wcslen(keys[i]), b=wcslen(values[i]);
      if ((size_t)(p-env)+a+b+3>=32768) goto fail;
      memcpy(p,keys[i],a*sizeof(wchar_t)); p+=a; *p++=L'=';
      memcpy(p,values[i],b*sizeof(wchar_t)); p+=b; *p++=0;
    }
    *p=0;
    if (!CreateProcessW(we,wc,NULL,NULL,TRUE,EXTENDED_STARTUPINFO_PRESENT |
          CREATE_SUSPENDED | CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT,
          env,wd,&si.StartupInfo,&pi)) goto fail;
    r->process=pi.hProcess;
    /* Job membership is atomic at creation, eliminating the suspended
       process orphan window. Independently check token and membership. */
    if (!IsProcessInJob(pi.hProcess,r->job,&member) || !member ||
        !na_token_matches(pi.hProcess,sid)) { SetLastError(ERROR_ACCESS_DENIED); goto fail; }
    na_close(&outwrite); na_close(&errwrite); na_close(&inread);
    if (ResumeThread(pi.hThread)!=1) goto fail;
    na_close(&pi.hThread);
    DeleteProcThreadAttributeList(attrs); free(attrs);
    FreeSid(sid); FreeLibrary(dll); free(wp); free(we); free(wc); free(wd);
    *err=0;
    return r;
  fail:
    failure=GetLastError(); if (!failure) failure=ERROR_GEN_FAILURE;
    if (pi.hProcess) {
      /* Never resume a process whose job/token could not be verified. */
      TerminateProcess(pi.hProcess,125);
      if (r && r->job) TerminateJobObject(r->job,125);
      if (WaitForSingleObject(pi.hProcess,2000)!=WAIT_OBJECT_0 ||
          (r && r->job && !na_empty_job(r->job,2000))) *unknown=1;
    }
    na_close(&pi.hThread);
    na_close(&outwrite); na_close(&errwrite); na_close(&inread); na_close(&inwrite);
    if (r) {
      na_close(&r->process); na_close(&r->outread); na_close(&r->errread);
      na_close(&r->job); free(r);
    }
    if (initialized) DeleteProcThreadAttributeList(attrs);
    free(attrs);
    if (sid) FreeSid(sid);
    if (dll) FreeLibrary(dll);
    free(wp); free(we); free(wc); free(wd);
    *err=failure;
    return NULL;
  }
  static int na_win_read(NA_WIN_RUN *r,int stream,char *buf,int cap) {
    HANDLE h=stream?r->errread:r->outread;
    DWORD avail=0,n=0;
    if (!PeekNamedPipe(h,NULL,0,NULL,&avail,NULL))
      return GetLastError()==ERROR_BROKEN_PIPE ? -2 : -1;
    if (!avail) return 0;
    DWORD wanted=avail<(DWORD)cap?avail:(DWORD)cap;
    if (!ReadFile(h,buf,wanted,&n,NULL))
      return GetLastError()==ERROR_BROKEN_PIPE ? -2 : -1;
    return (int)n;
  }
  static int na_win_poll(NA_WIN_RUN *r,uint32_t *code) {
    DWORD w=WaitForSingleObject(r->process,0);
    if (w==WAIT_TIMEOUT) return 0;
    if (w!=WAIT_OBJECT_0 || !GetExitCodeProcess(r->process,(DWORD*)code)) return -1;
    return 1;
  }
  static int na_win_stop(NA_WIN_RUN *r) {
    if (!TerminateJobObject(r->job,125) && !na_empty_job(r->job,0)) return 0;
    return na_empty_job(r->job,2000) &&
      WaitForSingleObject(r->process,2000)==WAIT_OBJECT_0;
  }
  static void na_win_close(NA_WIN_RUN *r) {
    if (!r) return;
    na_close(&r->outread); na_close(&r->errread); na_close(&r->process);
    na_close(&r->job); free(r);
  }
  """.}
  proc cFinalPath(path,buf:cstring,cap:cint):cint {.importc:"na_final_path",nodecl.}
  proc cPathRelation(child,root:cstring):cint {.importc:"na_path_relation",nodecl.}
  proc cProfile(name:cstring,create:cint):uint32 {.importc:"na_profile",nodecl.}
  proc cSid(name:cstring,buf:cstring,cap:cint):cint {.importc:"na_profile_sid",nodecl.}
  proc cStart(profile,exe,cmd,cwd:cstring,memory:uint64,count:uint32,cpu:int64,
    err:ptr uint32,unknown:ptr cint):pointer {.importc:"na_win_start",nodecl.}
  proc cRead(r:pointer,stream:cint,buf:pointer,cap:cint):cint {.importc:"na_win_read",nodecl.}
  proc cPoll(r:pointer,code:ptr uint32):cint {.importc:"na_win_poll",nodecl.}
  proc cStop(r:pointer):cint {.importc:"na_win_stop",nodecl.}
  proc cClose(r:pointer) {.importc:"na_win_close",nodecl.}

proc windowsFinalPath*(path:string):string =
  ## Actual normalized path from the kernel, not just string normalization.
  when NimAgentPlatformWindows:
    if not path.isAbsolute or '\0' in path:
      raise newException(ValueError,"Windows path must be absolute")
    var buf=newString(131072)
    if cFinalPath(path.cstring,cast[cstring](addr buf[0]),cint(buf.len))==0:
      raise newException(IOError,"Cannot resolve Windows filesystem identity")
    result = $cast[cstring](addr buf[0])
  else: raise newException(ValueError,"Windows path identity requires Windows")

proc windowsPathWithin*(child,root:string):bool =
  when NimAgentPlatformWindows:
    cPathRelation(child.cstring,root.cstring)>0
  else: false

proc windowsSamePath*(a,b:string):bool =
  when NimAgentPlatformWindows:
    cPathRelation(a.cstring,b.cstring)==1
  else: false

proc windowsProfileSid*(name:string):string =
  if not validWindowsProfile(name): raise newException(ValueError,"Invalid dedicated profile name")
  when NimAgentPlatformWindows:
    var buf:array[256,char]
    if cSid(name.cstring,cast[cstring](addr buf[0]),cint(buf.len))==0:
      raise newException(IOError,"Cannot derive AppContainer SID")
    result = $cast[cstring](addr buf[0])
  else: raise newException(ValueError,"AppContainer requires Windows")

proc createWindowsSandboxProfile*(name:string):string =
  ## Explicit host operation. Never grant ACLs to existing source trees.
  if not validWindowsProfile(name): raise newException(ValueError,"Invalid dedicated profile name")
  when NimAgentPlatformWindows:
    let code=cProfile(name.cstring,1)
    if code != 0: raise newException(IOError,"CreateAppContainerProfile HRESULT " & $code)
    try:
      result=windowsProfileSid(name)
    except CatchableError as err:
      let removed=cProfile(name.cstring,0)
      raise newException(IOError,err.msg &
        (if removed==0: "" else: "; new profile cleanup unconfirmed: " & name))
  else: raise newException(ValueError,"AppContainer requires Windows")

proc deleteWindowsSandboxProfile*(name:string) =
  ## Host calls only after confirming all jobs using this profile are gone.
  if not validWindowsProfile(name): raise newException(ValueError,"Invalid dedicated profile name")
  when NimAgentPlatformWindows:
    let code=cProfile(name.cstring,0)
    if code != 0: raise newException(IOError,"DeleteAppContainerProfile HRESULT " & $code)
  else: raise newException(ValueError,"AppContainer requires Windows")

proc runWindowsSandbox*(profile,exe:string,args:seq[string],cwd:string,
    limits:WindowsSandboxLimits,timeoutMs,outputBytes:int,
    stop:proc():bool {.closure.}=nil):SubprocessRunResult =
  ## Host must supply a dedicated AppContainer profile and private ACL-granted
  ## workspace; this runner does not provision ACLs or claim namespace equivalence.
  result.exitCode = -1
  when not NimAgentPlatformWindows:
    result.launchFailed=true
    result.launchError="AppContainer requires Windows"
  else:
    let started=getMonoTime()
    defer: result.durationMs=inMilliseconds(getMonoTime()-started)
    validateWindowsLimits(limits)
    if not validWindowsProfile(profile) or not exe.isAbsolute or not fileExists(exe) or
        not cwd.isAbsolute or not dirExists(cwd) or '\0' in exe or '\0' in cwd or
        timeoutMs<=0 or outputBytes<=0:
      result.launchFailed=true
      result.launchError="Invalid Windows sandbox invocation"
      return
    let cmd=windowsCommandLine(exe,args)
    if stop!=nil and stop():
      result.cancelled=true
      return
    var err,code:uint32
    var unknown:cint
    let handle=cStart(profile.cstring,exe.cstring,cmd.cstring,cwd.cstring,
      uint64(limits.memoryBytes),uint32(limits.maxProcesses),limits.cpuTimeMs,addr err,addr unknown)
    if handle==nil:
      result.launchFailed=true
      result.groupUnconfirmed=unknown!=0
      result.launchError="AppContainer/Job setup refused (Win32 " & $err & ")"
      return
    result.sandboxLimitsApplied=true
    var buf:array[4096,char]
    var eof:array[2,bool]
    template drain() =
      for stream in 0..1:
        if not eof[stream] and not result.outputLimitExceeded:
          let remaining=outputBytes-result.stdout.len-result.stderr.len
          let n=cRead(handle,cint(stream),addr buf[0],cint(min(buf.len,max(1,remaining))))
          if n == -2: eof[stream]=true
          elif n < 0: raise newException(IOError,"Windows sandbox output pipe failed")
          elif n > 0:
            let take=min(int(n),remaining)
            if stream==0:
              result.stdoutBytes+=int64(n)
              for i in 0..<take: result.stdout.add(buf[i])
            else:
              result.stderrBytes+=int64(n)
              for i in 0..<take: result.stderr.add(buf[i])
            if int(n)>remaining: result.outputLimitExceeded=true
    try:
      while true:
        drain()
        if result.outputLimitExceeded: break
        if stop!=nil and stop(): result.cancelled=true; break
        if inMilliseconds(getMonoTime()-started)>=int64(timeoutMs):
          result.timedOut=true; break
        let polled=cPoll(handle,addr code)
        if polled<0: raise newException(IOError,"Windows sandbox leader status unknown")
        if polled==1:
          result.exitCode=int(cast[int32](code))
          break
        sleep(5)
    finally:
      # Terminate even after normal leader exit to dispose of descendants.
      # Never infer successful teardown from closing the last handle alone.
      try:
        if cStop(handle)==0: result.groupUnconfirmed=true
        else:
          let until=getMonoTime()
          while not (eof[0] and eof[1]) and not result.outputLimitExceeded:
            drain()
            if inMilliseconds(getMonoTime()-until)>=2000:
              result.groupUnconfirmed=true
              break
            if not (eof[0] and eof[1]): sleep(1)
      finally:
        cClose(handle)
    result.output=result.stdout & result.stderr
