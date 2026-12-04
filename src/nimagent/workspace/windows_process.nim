## Shared native Windows process boundary. Optional AppContainer admission.
## Native Win32 structures, no shell, explicit handle allowlist and job membership.
import std/[os, strutils, strtabs, monotimes, times, algorithm, sets]
import ../utils/platform
import ../runtime/command_output
import ./[subprocess_result, windows_job_guardian]
export subprocess_result

type WindowsJobWitness* = object
  ## Host-only, one-shot, optional. The receipt must be in trusted storage.
  executable*, receipt*, nonce*:string

type
  WindowsContainerMode* = enum
    wcmAppContainer, wcmLessPrivileged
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
  #ifndef PROC_THREAD_ATTRIBUTE_ALL_APPLICATION_PACKAGES_POLICY
  #define PROC_THREAD_ATTRIBUTE_ALL_APPLICATION_PACKAGES_POLICY 0x0002000F
  #endif
  #ifndef PROCESS_CREATION_ALL_APPLICATION_PACKAGES_OPT_OUT
  #define PROCESS_CREATION_ALL_APPLICATION_PACKAGES_OPT_OUT 0x00000001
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
    HANDLE job, process, outread, errread, inwrite, writer, guardian, done;
    char *input;
    SIZE_T inputlen;
    volatile LONG stopwriter;
    DWORD writerError;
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
  static wchar_t *na_environment(const char *s,int bytes) {
    if (!s || bytes<2) return NULL;
    int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s,bytes,NULL,0);
    if (!n || n>524288) return NULL;
    wchar_t *w=(wchar_t*)calloc(n+1,sizeof(wchar_t));
    if (!w) return NULL;
    if (!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s,bytes,w,n)) {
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
      if (b>0 && a>=b && CompareStringOrdinal(c,(int)b,r,(int)b,TRUE)==CSTR_EQUAL)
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
  /* AccessCheck operates on a duplicate impersonation token and synthetic
     descriptors only. No filesystem ACLs are changed. A positive control
     with the actual package SID prevents an API error or over-restricted
     token being mistaken for an LPAC. */
  static int na_access_probe(HANDLE token,const wchar_t *sddl,int *allowed) {
    PSECURITY_DESCRIPTOR sd=NULL;
    GENERIC_MAPPING mapping={1,2,4,7};
    union { PRIVILEGE_SET align; unsigned char bytes[4096]; } priv;
    DWORD size=sizeof(priv),granted=0;
    BOOL status=FALSE;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl,SDDL_REVISION_1,
        &sd,NULL)) return 0;
    BOOL ok=AccessCheck(sd,token,1,&mapping,(PPRIVILEGE_SET)&priv,&size,&granted,&status);
    LocalFree(sd);
    if (!ok) return 0;
    *allowed=status && (granted&1);
    return 1;
  }
  static int na_lpac_token_matches(HANDLE token,PSID sid) {
    HANDLE impersonation=NULL;
    wchar_t *package=NULL,control[1024];
    int ok=0,positive=0,aap=1,world=1;
    DWORD value=0,n=0;
    /* Class 46 is TokenIsLessPrivilegedAppContainer. Some Win32 builds
       reject that query; a successful contradictory result still refuses.
       In every case require independent effective-access probes. */
    if (GetTokenInformation(token,(TOKEN_INFORMATION_CLASS)46,&value,sizeof(value),&n)) {
      if (n!=sizeof(value) || !value) return 0;
    } else {
      DWORD error=GetLastError();
      if (error!=ERROR_INVALID_PARAMETER && error!=ERROR_NOT_SUPPORTED &&
          error!=ERROR_INVALID_FUNCTION) return 0;
    }
    if (!DuplicateToken(token,SecurityImpersonation,&impersonation) ||
        !ConvertSidToStringSidW(sid,&package)) goto end;
    int count=swprintf(control,1024,L"O:SYG:SYD:(A;;0x1;;;WD)(A;;0x1;;;%ls)",package);
    if (count<=0 || count>=1024) goto end;
    if (!na_access_probe(impersonation,control,&positive) || !positive ||
        !na_access_probe(impersonation,L"O:SYG:SYD:(A;;0x1;;;WD)(A;;0x1;;;S-1-15-2-1)",&aap) || aap ||
        !na_access_probe(impersonation,L"O:SYG:SYD:(A;;0x1;;;WD)",&world) || world)
      goto end;
    ok=1;
  end:
    if (package) LocalFree(package);
    na_close(&impersonation);
    return ok;
  }

  static int na_token_matches(HANDLE process,PSID sid,int lpac) {
    HANDLE token = NULL;
    DWORD n = 0, yes = 0;
    int ok = 0;
    void *buf = NULL;
    if (!OpenProcessToken(process,TOKEN_QUERY|(lpac?TOKEN_DUPLICATE:0),&token)) return 0;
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
    if (lpac && !na_lpac_token_matches(token,sid)) goto end;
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

  /* Only this native worker touches stdin. Its buffer is C-owned, so no
     Nim GC memory crosses threads. A blocked write cannot starve the
     timeout/cancellation/dual-output pump on the calling thread. */
  static DWORD WINAPI na_write_stdin(LPVOID ctx) {
    NA_WIN_RUN *r=(NA_WIN_RUN*)ctx;
    SIZE_T offset=0;
    while (offset<r->inputlen && !InterlockedCompareExchange(&r->stopwriter,0,0)) {
      DWORD n=0,chunk=(DWORD)((r->inputlen-offset)>65536?65536:(r->inputlen-offset));
      if (!WriteFile(r->inwrite,r->input+offset,chunk,&n,NULL)) {
        DWORD e=GetLastError();
        if (e!=ERROR_BROKEN_PIPE && e!=ERROR_NO_DATA &&
            !(e==ERROR_OPERATION_ABORTED && InterlockedCompareExchange(&r->stopwriter,0,0)))
          r->writerError=e;
        break;
      }
      if (!n) { r->writerError=ERROR_WRITE_FAULT; break; }
      offset+=n;
    }
    CloseHandle(r->inwrite); /* parent never closes it before writer joins */
    return 0;
  }
  static int na_join_writer(NA_WIN_RUN *r) {
    if (!r->writer) { na_close(&r->inwrite); return 1; }
    InterlockedExchange(&r->stopwriter,1);
    ULONGLONG start=GetTickCount64();
    do {
      CancelSynchronousIo(r->writer);
      DWORD wait=WaitForSingleObject(r->writer,5);
      if (wait==WAIT_OBJECT_0) {
        na_close(&r->writer); r->inwrite=NULL;
        return r->writerError? -1:1;
      }
      if (wait==WAIT_FAILED) return 0;
    } while (GetTickCount64()-start<2000);
    return 0;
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
  /* Start the independent trusted witness BEFORE creating the suspended
     payload. No witness capabilities are inherited by the payload.
     The receipt is exclusively created outside the writable workspace. */
  static int na_start_guardian(NA_WIN_RUN *r,const char *exe,const char *receipt,
                               const char *nonce) {
    wchar_t *we=na_wide(exe),*wr=na_wide(receipt),*wn=na_wide(nonce),*cmd=NULL;
    HANDLE inherited[5]={NULL,NULL,NULL,NULL,NULL};
    HANDLE self=GetCurrentProcess(),ready=NULL;
    SECURITY_ATTRIBUTES sa={sizeof(sa),NULL,TRUE};
    STARTUPINFOEXW si;
    PROCESS_INFORMATION pi;
    LPPROC_THREAD_ATTRIBUTE_LIST attrs=NULL;
    SIZE_T size=0;
    int initialized=0,ok=0;
    ZeroMemory(&si,sizeof(si)); ZeroMemory(&pi,sizeof(pi));
    if (!we || !wr || !wn) goto end;
    if (!DuplicateHandle(self,r->job,self,&inherited[0],
          JOB_OBJECT_QUERY|JOB_OBJECT_TERMINATE,TRUE,0) ||
        !DuplicateHandle(self,self,self,&inherited[1],SYNCHRONIZE,TRUE,0)) goto end;
    ready=CreateEventW(NULL,TRUE,FALSE,NULL);
    r->done=CreateEventW(NULL,TRUE,FALSE,NULL);
    if (!ready || !r->done ||
        !DuplicateHandle(self,ready,self,&inherited[2],EVENT_MODIFY_STATE,TRUE,0) ||
        !DuplicateHandle(self,r->done,self,&inherited[3],SYNCHRONIZE,TRUE,0)) goto end;
    inherited[4]=CreateFileW(wr,GENERIC_WRITE,FILE_SHARE_READ,&sa,CREATE_NEW,
      FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT,NULL);
    if (inherited[4]==INVALID_HANDLE_VALUE) goto end;
    size_t cap=wcslen(we)+256;
    cmd=(wchar_t*)calloc(cap,sizeof(wchar_t));
    if (!cmd || swprintf(cmd,cap,L"\"%ls\" --nimagent-job-guardian-v1 %llu %llu %llu %llu %llu %ls",
        we,(unsigned long long)(uintptr_t)inherited[0],(unsigned long long)(uintptr_t)inherited[1],
        (unsigned long long)(uintptr_t)inherited[2],(unsigned long long)(uintptr_t)inherited[3],
        (unsigned long long)(uintptr_t)inherited[4],wn)<=0) goto end;
    InitializeProcThreadAttributeList(NULL,1,0,&size);
    if (!size) goto end;
    attrs=(LPPROC_THREAD_ATTRIBUTE_LIST)calloc(1,size);
    if (!attrs || !InitializeProcThreadAttributeList(attrs,1,0,&size)) goto end;
    initialized=1;
    if (!UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
         inherited,sizeof(inherited),NULL,NULL)) goto end;
    si.StartupInfo.cb=sizeof(si); si.lpAttributeList=attrs;
    /* No child job assignment: the witness must outlive the payload job.
       An enclosing external job may still terminate both: fail closed. */
    wchar_t systemDir[MAX_PATH];
    UINT sys=GetSystemDirectoryW(systemDir,MAX_PATH);
    if (!sys || sys>=MAX_PATH) goto end;
    if (!CreateProcessW(we,cmd,NULL,NULL,TRUE,EXTENDED_STARTUPINFO_PRESENT |
         CREATE_NO_WINDOW,NULL,systemDir,&si.StartupInfo,&pi)) goto end;
    r->guardian=pi.hProcess;
    CloseHandle(pi.hThread);
    HANDLE waits[2]={ready,r->guardian};
    if (WaitForMultipleObjects(2,waits,FALSE,5000)!=WAIT_OBJECT_0 ||
        WaitForSingleObject(r->guardian,0)!=WAIT_TIMEOUT) goto end;
    ok=1;
  end:
    if (initialized) DeleteProcThreadAttributeList(attrs);
    free(attrs); free(we); free(wr); free(wn); free(cmd);
    na_close(&ready);
    for (int i=0;i<5;i++) na_close(&inherited[i]);
    if (!ok) {
      if (r->done) SetEvent(r->done);
      na_close(&r->done); na_close(&r->guardian);
    }
    return ok;
  }

  static int na_finish_guardian(NA_WIN_RUN *r) {
    if (!r->guardian) return 1;
    int ok=0;
    if (r->done && SetEvent(r->done) &&
        WaitForSingleObject(r->guardian,12000)==WAIT_OBJECT_0) {
      DWORD code=1;
      ok=GetExitCodeProcess(r->guardian,&code) && !code;
    }
    na_close(&r->done); na_close(&r->guardian);
    return ok;
  }

  static NA_WIN_RUN *na_win_start(const char *profile,const char *exe,
    const char *cmd,const char *cwd,uint64_t memory,uint32_t count,
    int64_t cpu,const char *input,SIZE_T inputlen,int separate,
    const char *environment,int envlen,const char *guardianExe,
    const char *receipt,const char *nonce,int lpac,uint32_t *err,int *unknown) {
    NA_WIN_RUN *r=(NA_WIN_RUN*)calloc(1,sizeof(*r));
    wchar_t *wp=na_wide(profile),*we=na_wide(exe),*wc=na_wide(cmd),*wd=na_wide(cwd);
    wchar_t env[32768],sys[1024],win[1024],*customEnv=NULL;
    LPVOID childEnv=NULL;
    int confined=profile && *profile;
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
    if (!r || !wp || !we || !wc || !wd || (lpac && !confined)) goto fail;
    if (confined) {
      dll=na_userenv();
      if (!dll) goto fail;
      NA_DERIVE derive=(NA_DERIVE)GetProcAddress(dll,"DeriveAppContainerSidFromAppContainerName");
      if (!derive || FAILED(derive(wp,&sid)) || !IsValidSid(sid)) goto fail;
    }
    if (inputlen) {
      r->input=(char*)malloc(inputlen);
      if (!r->input) goto fail;
      memcpy(r->input,input,inputlen); r->inputlen=inputlen;
    }
    r->job=CreateJobObjectW(NULL,NULL);
    if (!r->job) goto fail;
    lim.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (count) lim.BasicLimitInformation.LimitFlags|=JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
    if (memory) lim.BasicLimitInformation.LimitFlags|=JOB_OBJECT_LIMIT_JOB_MEMORY;
    if (cpu) lim.BasicLimitInformation.LimitFlags|=JOB_OBJECT_LIMIT_JOB_TIME;
    if (confined) lim.BasicLimitInformation.LimitFlags|=JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION;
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
        (count && observed.BasicLimitInformation.ActiveProcessLimit != count) ||
        (memory && observed.JobMemoryLimit != (SIZE_T)memory) ||
        (cpu && observed.BasicLimitInformation.PerJobUserTimeLimit.QuadPart != cpu*10000))
      goto fail;
    if (*guardianExe && !na_start_guardian(r,guardianExe,receipt,nonce)) {
      SetLastError(ERROR_ACCESS_DENIED); goto fail;
    }
    if (!CreatePipe(&r->outread,&outwrite,&sa,0) ||
        (separate && !CreatePipe(&r->errread,&errwrite,&sa,0)) ||
        !CreatePipe(&inread,&inwrite,&sa,0)) goto fail;
    if (!SetHandleInformation(r->outread,HANDLE_FLAG_INHERIT,0) ||
        (separate && !SetHandleInformation(r->errread,HANDLE_FLAG_INHERIT,0)) ||
        !SetHandleInformation(inwrite,HANDLE_FLAG_INHERIT,0)) goto fail;
    if (!inputlen) na_close(&inwrite);
    inherited[0]=inread; inherited[1]=outwrite; inherited[2]=errwrite;
    jobs[0]=r->job;
    sc.AppContainerSid=sid; /* zero capability SIDs */
    DWORD attrCount=(confined?3:2)+(lpac?1:0);
    DWORD allPackagesPolicy=PROCESS_CREATION_ALL_APPLICATION_PACKAGES_OPT_OUT;
    InitializeProcThreadAttributeList(NULL,attrCount,0,&size);
    if (!size) goto fail;
    attrs=(LPPROC_THREAD_ATTRIBUTE_LIST)calloc(1,size);
    if (!attrs || !InitializeProcThreadAttributeList(attrs,attrCount,0,&size)) goto fail;
    initialized=TRUE;
    if ((confined && !UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES,
          &sc,sizeof(sc),NULL,NULL)) ||
        (lpac && !UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_ALL_APPLICATION_PACKAGES_POLICY,
          &allPackagesPolicy,sizeof(allPackagesPolicy),NULL,NULL)) ||
        !UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
          inherited,(separate?3:2)*sizeof(HANDLE),NULL,NULL) ||
        !UpdateProcThreadAttribute(attrs,0,PROC_THREAD_ATTRIBUTE_JOB_LIST,
          jobs,sizeof(jobs),NULL,NULL)) goto fail;
    si.StartupInfo.cb=sizeof(si); si.StartupInfo.dwFlags=STARTF_USESTDHANDLES;
    si.StartupInfo.hStdInput=inread; si.StartupInfo.hStdOutput=outwrite;
    si.StartupInfo.hStdError=separate?errwrite:outwrite; si.lpAttributeList=attrs;
    /* AppContainer never inherits environment. Generic trusted processes
       inherit only if the caller supplied nil; otherwise exact Unicode block. */
    if (confined) {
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
    *p=0; childEnv=env;
    } else if (envlen>0) {
      customEnv=na_environment(environment,envlen);
      if (!customEnv) goto fail;
      childEnv=customEnv;
    }
    if (!CreateProcessW(we,wc,NULL,NULL,TRUE,EXTENDED_STARTUPINFO_PRESENT |
          CREATE_SUSPENDED | CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT,
          childEnv,*wd?wd:NULL,&si.StartupInfo,&pi)) goto fail;
    r->process=pi.hProcess;
    /* Job membership is atomic at creation, eliminating the suspended
       process orphan window. Independently check token and membership. */
    if (!IsProcessInJob(pi.hProcess,r->job,&member) || !member ||
        (confined && !na_token_matches(pi.hProcess,sid,lpac))) { SetLastError(ERROR_ACCESS_DENIED); goto fail; }
    na_close(&outwrite); na_close(&errwrite); na_close(&inread);
    if (inputlen) {
      r->inwrite=inwrite; inwrite=NULL;
      r->writer=CreateThread(NULL,0,na_write_stdin,r,0,NULL);
      if (!r->writer) goto fail;
    }
    if (r->guardian && WaitForSingleObject(r->guardian,0)!=WAIT_TIMEOUT) {
      SetLastError(ERROR_ACCESS_DENIED); goto fail;
    }
    if (ResumeThread(pi.hThread)!=1) goto fail;
    na_close(&pi.hThread);
    DeleteProcThreadAttributeList(attrs); free(attrs);
    if (sid) FreeSid(sid);
    if (dll) FreeLibrary(dll);
    free(customEnv); free(wp); free(we); free(wc); free(wd);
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
      if (!na_finish_guardian(r)) *unknown=1;
      na_close(&r->job);
      int joined=na_join_writer(r);
      if (!joined) { *unknown=1; /* retain live worker's storage, never free it */ }
      else { free(r->input); free(r); }
    }
    if (initialized) DeleteProcThreadAttributeList(attrs);
    free(attrs);
    if (sid) FreeSid(sid);
    if (dll) FreeLibrary(dll);
    free(customEnv); free(wp); free(we); free(wc); free(wd);
    *err=failure;
    return NULL;
  }
  static int na_win_read(NA_WIN_RUN *r,int stream,char *buf,int cap) {
    HANDLE h=stream?r->errread:r->outread;
    if (!h) return -2;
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
  static int na_win_close(NA_WIN_RUN *r) {
    if (!r) return 1;
    na_close(&r->outread); na_close(&r->errread); na_close(&r->process);
    int witnessed=na_finish_guardian(r);
    na_close(&r->job);
    int joined=na_join_writer(r);
    if (!joined) return 0; /* worker storage must remain valid */
    free(r->input); free(r);
    return joined>0 && witnessed;
  }
  """.}
  proc cFinalPath(path,buf:cstring,cap:cint):cint {.importc:"na_final_path",nodecl.}
  proc cPathRelation(child,root:cstring):cint {.importc:"na_path_relation",nodecl.}
  proc cProfile(name:cstring,create:cint):uint32 {.importc:"na_profile",nodecl.}
  proc cSid(name:cstring,buf:cstring,cap:cint):cint {.importc:"na_profile_sid",nodecl.}
  proc cStart(profile,exe,cmd,cwd:cstring,memory:uint64,count:uint32,cpu:int64,
    input:cstring,inputlen:uint,separate:cint,environment:cstring,envlen:cint,
    guardianExe,receipt,nonce:cstring,lpac:cint,
    err:ptr uint32,unknown:ptr cint):pointer {.importc:"na_win_start",nodecl.}
  proc cRead(r:pointer,stream:cint,buf:pointer,cap:cint):cint {.importc:"na_win_read",nodecl.}
  proc cPoll(r:pointer,code:ptr uint32):cint {.importc:"na_win_poll",nodecl.}
  proc cStop(r:pointer):cint {.importc:"na_win_stop",nodecl.}
  proc cClose(r:pointer):cint {.importc:"na_win_close",nodecl.}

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


proc windowsEnvironmentBlock*(env:StringTableRef):string =
  ## Exact explicit environment, never merge it with the host's. The empty
  ## table is distinct from nil (inherit). NUL-delimited UTF-8 before Win32
  ## converts the complete block to UTF-16.
  if env==nil: return ""
  var keys:seq[string]
  var seen=initHashSet[string]()
  for key,value in env.pairs:
    if key.len==0 or not key.allCharsInSet({'a'..'z','A'..'Z','0'..'9','_','(',')','-'}) or
        '\0' in value or key.toLowerAscii in seen:
      raise newException(ValueError,"Invalid or duplicate Windows environment name")
    seen.incl(key.toLowerAscii)
    keys.add(key)
  keys.sort(proc(a,b:string):int=cmpIgnoreCase(a,b))
  for key in keys:
    if key.len+env[key].len+2>524288-result.len:
      raise newException(ValueError,"Windows environment exceeds bound")
    result.add(key & "=" & env[key] & '\0')
  if result.len==0: result.add('\0')
  result.add('\0')

when NimAgentPlatformWindows:
  proc resolveWindowsExe(exe:string,env:StringTableRef,usePath:bool):string =
    if exe.len==0 or '\0' in exe: return ""
    proc candidate(path:string):string =
      let p=if path.toLowerAscii.endsWith(".exe"): path else: path & ".exe"
      if fileExists(p) and not dirExists(p): return absolutePath(p)
    if '/' in exe or '\\' in exe or ':' in exe or not usePath:
      return candidate(exe)
    var path=""
    if env==nil: path=getEnv("PATH")
    else:
      for key,value in env.pairs:
        if cmpIgnoreCase(key,"PATH")==0: path=value
    for part in path.split(';'):
      let dir=part.strip(chars={'"'})
      if dir.len>0 and dir.isAbsolute:
        let found=candidate(dir/exe)
        if found.len>0: return found

proc runWindowsCore(profile,exe:string,args:seq[string],cwd,stdinData:string,
    env:StringTableRef,memory:uint64,count:uint32,cpu:int64,timeoutMs:int,
    separateOutput:bool,maxOutputBytes:int,stop:proc():bool {.closure.},
    onOutput:ProcessOutputObserver,witness:WindowsJobWitness,
    mode:WindowsContainerMode):SubprocessRunResult =
  result.exitCode = -1
  when not NimAgentPlatformWindows:
    result.launchFailed=true
    result.launchError="Native Windows runner requires Windows"
  else:
    let started=getMonoTime()
    defer: result.durationMs=inMilliseconds(getMonoTime()-started)
    let cmd=windowsCommandLine(exe,args)
    let envBlock=windowsEnvironmentBlock(env)
    if witness.executable.len>0 or witness.receipt.len>0 or witness.nonce.len>0:
      if not witness.executable.isAbsolute or not fileExists(witness.executable) or
          not witness.executable.toLowerAscii.endsWith(".exe") or
          not witness.receipt.isAbsolute or not dirExists(witness.receipt.parentDir) or
          '\0' in witness.executable or '\0' in witness.receipt or
          not validWindowsRunNonce(witness.nonce):
        result.launchFailed=true
        result.launchError="Invalid Windows job witness"
        return
      if cwd.len>0 and (windowsPathWithin(windowsFinalPath(witness.executable),windowsFinalPath(cwd)) or
          windowsPathWithin(windowsFinalPath(witness.receipt.parentDir),windowsFinalPath(cwd))):
        result.launchFailed=true
        result.launchError="Windows witness must remain outside payload workspace"
        return
    if stop!=nil:
      try: result.cancelled=stop()
      except CatchableError: result.cancelled=true
      if result.cancelled: return
    var err,code:uint32
    var unknown:cint
    let handle=cStart(profile.cstring,exe.cstring,cmd.cstring,cwd.cstring,memory,count,cpu,
      stdinData.cstring,uint(stdinData.len),cint(ord(separateOutput)),
      envBlock.cstring,cint(envBlock.len),witness.executable.cstring,witness.receipt.cstring,
      witness.nonce.cstring,cint(ord(mode==wcmLessPrivileged)),addr err,addr unknown)
    if handle==nil:
      result.launchFailed=true
      result.groupUnconfirmed=unknown!=0
      result.launchError=(if mode==wcmLessPrivileged: "Windows LPAC admission refused" else:
        "Windows process/job setup refused") & " (Win32 " & $err & ")"
      return
    result.sandboxLimitsApplied=profile.len>0 or count>0
    result.windowsLpacVerified=mode==wcmLessPrivileged
    var buf:array[4096,char]
    var eof=[false,not separateOutput]
    var observer=onOutput
    var ioUnknown=false
    template drain() =
      # Bounded work per pass, even with unlimited capture, to keep
      # deadline and cancellation checks responsive under continuous output.
      for stream in 0..1:
        if not eof[stream] and not result.outputLimitExceeded:
          let remaining=if maxOutputBytes>0: maxOutputBytes-result.output.len else: buf.len
          let n=cRead(handle,cint(stream),addr buf[0],cint(min(buf.len,max(1,remaining))))
          if n == -2: eof[stream]=true
          elif n < 0: ioUnknown=true
          elif n > 0:
            let take=min(int(n),remaining)
            if stream==0: result.stdoutBytes+=int64(n)
            else: result.stderrBytes+=int64(n)
            if take>0:
              var chunk=newString(take)
              copyMem(addr chunk[0],addr buf[0],take)
              result.output.add(chunk)
              if stream==0: result.stdout.add(chunk)
              else: result.stderr.add(chunk)
              if observer!=nil:
                try: observer(if stream==0: psStdout else: psStderr,chunk)
                except CatchableError: observer=nil
            if int(n)>remaining: result.outputLimitExceeded=true
    var leaderObserved=false
    try:
      while true:
        drain()
        if result.outputLimitExceeded or ioUnknown: break
        if stop!=nil:
          try: result.cancelled=stop()
          except CatchableError: result.cancelled=true
          if result.cancelled: break
        if inMilliseconds(getMonoTime()-started)>=int64(timeoutMs):
          result.timedOut=true
          break
        let polled=cPoll(handle,addr code)
        if polled<0: ioUnknown=true; break
        if polled==1:
          leaderObserved=true
          result.exitCode=int(cast[int32](code))
          break
        sleep(2)
    finally:
      try:
        if cStop(handle)==0: result.groupUnconfirmed=true
        else:
          let until=getMonoTime()
          while not (eof[0] and eof[1]) and not result.outputLimitExceeded and not ioUnknown:
            drain()
            if inMilliseconds(getMonoTime()-until)>=2000:
              result.groupUnconfirmed=true
              break
            if not (eof[0] and eof[1]): sleep(1)
      finally:
        if cClose(handle)==0: result.groupUnconfirmed=true
    if ioUnknown:
      result.groupUnconfirmed=true
      result.launchError="Windows process status or pipe outcome unavailable"
    if not leaderObserved or result.groupUnconfirmed or result.timedOut or
        result.cancelled or result.outputLimitExceeded:
      result.exitCode = -1

proc runWindowsProcess*(executable:string,args:seq[string],cwd,stdinData:string,
    env:StringTableRef,usePath:bool,timeoutMs:int,separateOutput:bool,
    maxOutputBytes,maxProcesses:int,stop:proc():bool {.closure.}=nil,
    onOutput:ProcessOutputObserver=nil,witness=WindowsJobWitness()):SubprocessRunResult =
  ## Trusted native process runner, NOT AppContainer or a security sandbox.
  when not NimAgentPlatformWindows:
    return SubprocessRunResult(exitCode: -1,launchFailed:true,launchError:"Windows runner requires Windows")
  else:
    try:
      if timeoutMs<=0 or maxOutputBytes<0 or maxProcesses<0 or
          int64(maxProcesses)>int64(high(uint32)) or '\0' in cwd or
          (cwd.len>0 and not dirExists(cwd)):
        raise newException(ValueError,"Invalid Windows process arguments or limits")
      discard windowsEnvironmentBlock(env)
      let exe=resolveWindowsExe(executable,env,usePath)
      if exe.len==0: raise newException(ValueError,"Executable not found in explicit Windows path")
      let cmd=windowsCommandLine(exe,args)
      if cmd.len>32766: raise newException(ValueError,"Windows command line exceeds conservative bound")
      let dir=if cwd.len>0: absolutePath(cwd) else: ""
      return runWindowsCore("",exe,args,dir,stdinData,env,0,uint32(maxProcesses),0,
        timeoutMs,separateOutput,maxOutputBytes,stop,onOutput,witness,wcmAppContainer)
    except ValueError as err:
      return SubprocessRunResult(exitCode: -1,launchFailed:true,launchError:err.msg)

proc runWindowsConfinedProcess*(profile,exe:string,args:seq[string],cwd:string,
    limits:WindowsSandboxLimits,timeoutMs,outputBytes:int,
    stop:proc():bool {.closure.}=nil,witness=WindowsJobWitness(),
    mode=wcmAppContainer):SubprocessRunResult =
  ## AppContainer remains an explicit, independently checked profile.
  validateWindowsLimits(limits)
  if not validWindowsProfile(profile) or not exe.isAbsolute or not fileExists(exe) or
      not cwd.isAbsolute or not dirExists(cwd) or '\0' in exe or '\0' in cwd or
      timeoutMs<=0 or outputBytes<=0:
    return SubprocessRunResult(exitCode: -1,launchFailed:true,launchError:"Invalid Windows sandbox invocation")
  runWindowsCore(profile,exe,args,cwd,"",nil,uint64(limits.memoryBytes),
    uint32(limits.maxProcesses),limits.cpuTimeMs,timeoutMs,true,outputBytes,stop,nil,witness,mode)
