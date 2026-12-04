## Trusted NTFS fixture only. No shell, external command or symlink privilege.
import nimagent/workspace/subprocess_result
import nimagent/utils/platform

when NimAgentPlatformWindows:
  {.emit:"""
  #include <windows.h>
  #include <winioctl.h>
  #include <stdlib.h>
  #include <wchar.h>
  #include <stddef.h>
  #include <string.h>

  static wchar_t *na_fixture_wide(const char *s) {
    int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s,-1,NULL,0);
    if (!n) return NULL;
    wchar_t *w=(wchar_t*)calloc(n,sizeof(wchar_t));
    if (!w) { SetLastError(ERROR_OUTOFMEMORY); return NULL; }
    if (!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s,-1,w,n)) {
      free(w); return NULL;
    }
    return w;
  }

  /* Documented mount-point REPARSE_DATA_BUFFER layout. Lengths and
     offsets are bytes relative to PathBuffer, not UTF-16 code units.
     Use native field alignment, and verify the fixed header offsets. */
  typedef struct {
    DWORD tag;
    WORD dataLength, reserved;
    WORD substituteOffset, substituteLength, printOffset, printLength;
    WCHAR path[1];
  } NA_FIXTURE_MOUNT_POINT;

  static DWORD na_fixture_junction(const wchar_t *path,const wchar_t *target) {
    wchar_t full[32768];
    DWORD n=GetFullPathNameW(target,32768,full,NULL);
    if (!n || n>=32768) return ERROR_INVALID_NAME;
    for (DWORD i=0;i<n;i++) if (full[i]==L'/') full[i]=L'\\';
    if (n<3 || full[1]!=L':' || full[2]!=L'\\') return ERROR_INVALID_NAME;
    DWORD attrs=GetFileAttributesW(full);
    if (attrs==INVALID_FILE_ATTRIBUTES || !(attrs&FILE_ATTRIBUTE_DIRECTORY))
      return ERROR_DIRECTORY;
    size_t sub=(size_t)n+4, print=(size_t)n;
    size_t bytes=(sub+1+print+1)*sizeof(WCHAR);
    size_t header=offsetof(NA_FIXTURE_MOUNT_POINT,path);
    if (header!=16 || header+bytes>MAXIMUM_REPARSE_DATA_BUFFER_SIZE ||
        bytes+8>65535) return ERROR_INVALID_DATA;
    NA_FIXTURE_MOUNT_POINT *buf=(NA_FIXTURE_MOUNT_POINT*)calloc(1,header+bytes);
    if (!buf) return ERROR_OUTOFMEMORY;
    buf->tag=IO_REPARSE_TAG_MOUNT_POINT;
    buf->dataLength=(WORD)(8+bytes);
    buf->substituteOffset=0;
    buf->substituteLength=(WORD)(sub*sizeof(WCHAR));
    buf->printOffset=(WORD)((sub+1)*sizeof(WCHAR));
    buf->printLength=(WORD)(print*sizeof(WCHAR));
    wchar_t *p=buf->path;
    memcpy(p,L"\\??\\",4*sizeof(WCHAR));
    memcpy(p+4,full,(n+1)*sizeof(WCHAR));
    memcpy(p+sub+1,full,(n+1)*sizeof(WCHAR));
    DWORD err=0,returned=0;
    if (!CreateDirectoryW(path,NULL)) { err=GetLastError(); free(buf); return err; }
    HANDLE h=CreateFileW(path,GENERIC_WRITE,0,NULL,OPEN_EXISTING,
      FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_BACKUP_SEMANTICS,NULL);
    if (h==INVALID_HANDLE_VALUE) err=GetLastError();
    else {
      if (!DeviceIoControl(h,FSCTL_SET_REPARSE_POINT,buf,(DWORD)(header+bytes),
           NULL,0,&returned,NULL)) err=GetLastError();
      CloseHandle(h);
    }
    free(buf);
    if (err) RemoveDirectoryW(path);
    return err;
  }

  static DWORD na_fixture_link(int kind,const char *path,const char *target) {
    wchar_t *p=na_fixture_wide(path), *t=na_fixture_wide(target);
    DWORD err=ERROR_INVALID_NAME;
    if (p && t) {
      if (kind==0) err=na_fixture_junction(p,t);
      else if (kind==1) err=CreateHardLinkW(p,t,NULL)?0:GetLastError();
      else if (kind==2) err=RemoveDirectoryW(p)?0:GetLastError();
    }
    free(p); free(t);
    return err;
  }
  """.}
  proc cLink(kind:cint,path,target:cstring):uint32 {.importc:"na_fixture_link",nodecl.}

proc fixtureWindowsLink*(kind,path,target:string):SubprocessRunResult =
  when NimAgentPlatformWindows:
    let operation=case kind
      of "junction": 0.cint
      of "hardlink": 1.cint
      of "remove-junction": 2.cint
      else: raise newException(ValueError,"Unknown fixture link kind")
    let code=cLink(operation,path.cstring,target.cstring)
    result.exitCode=if code==0: 0 else: -1
    if code!=0:
      result.output="Native fixture " & kind & " failed (Win32 " & $code & ")"
      result.launchError=result.output
  else:
    result.exitCode = -1
    result.launchError="Windows fixture requires Windows"
