## Shared Windows snapshot read boundary. Requires a quiescent workspace and
## a trusted parent; no untrusted concurrent writer may run during traversal.
import std/[os, strutils]
import ../utils/platform
import ./[windows_bundle, windows_process]

when NimAgentPlatformWindows:
  {.emit:"""
  #ifndef _WIN32_WINNT
  #define _WIN32_WINNT 0x0A00
  #endif
  #include <windows.h>
  #include <stdlib.h>

  static wchar_t *na_snapshot_wide(const char *s) {
    int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s,-1,NULL,0);
    if (!n) return NULL;
    wchar_t *w=(wchar_t*)calloc(n,sizeof(wchar_t));
    if (!w) return NULL;
    if (!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s,-1,w,n)) {
      free(w); return NULL;
    }
    return w;
  }
  static HANDLE na_snapshot_open(const char *path,int directory) {
    wchar_t *w=na_snapshot_wide(path);
    if (!w) return NULL;
    HANDLE h=CreateFileW(w,directory?FILE_READ_ATTRIBUTES:GENERIC_READ,
      FILE_SHARE_READ,NULL,OPEN_EXISTING,
      FILE_FLAG_OPEN_REPARSE_POINT|(directory?FILE_FLAG_BACKUP_SEMANTICS:FILE_FLAG_SEQUENTIAL_SCAN),NULL);
    free(w);
    if (h==INVALID_HANDLE_VALUE) return NULL;
    BY_HANDLE_FILE_INFORMATION info;
    if (GetFileType(h)!=FILE_TYPE_DISK || !GetFileInformationByHandle(h,&info) ||
        (info.dwFileAttributes&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DEVICE)) ||
        (!!(info.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=!!directory) ||
        (!directory && info.nNumberOfLinks!=1)) {
      CloseHandle(h); return NULL;
    }
    return h;
  }
  static int na_snapshot_size(HANDLE h,int cap) {
    BY_HANDLE_FILE_INFORMATION info;
    if (!GetFileInformationByHandle(h,&info) || info.nNumberOfLinks!=1 ||
        info.nFileSizeHigh || info.nFileSizeLow>(DWORD)cap) return -1;
    return (int)info.nFileSizeLow;
  }
  static int na_snapshot_read(HANDLE h,char *buf,int cap) {
    BY_HANDLE_FILE_INFORMATION info;
    DWORD got=0,total=0;
    if (!GetFileInformationByHandle(h,&info) || info.nNumberOfLinks!=1 ||
        info.nFileSizeHigh || info.nFileSizeLow>(DWORD)cap) return -1;
    while (total<info.nFileSizeLow) {
      if (!ReadFile(h,buf+total,info.nFileSizeLow-total,&got,NULL) || !got) return -1;
      total+=got;
    }
    char extra;
    if (!ReadFile(h,&extra,1,&got,NULL) || got) return -1;
    return (int)total;
  }
  static void na_snapshot_close(HANDLE h) { if (h) CloseHandle(h); }
  """.}
  proc cOpen(path:cstring,directory:cint):pointer {.importc:"na_snapshot_open",nodecl.}
  proc cSize(h:pointer,cap:cint):cint {.importc:"na_snapshot_size",nodecl.}
  proc cRead(h:pointer,buf:pointer,cap:cint):cint {.importc:"na_snapshot_read",nodecl.}
  proc cClose(h:pointer) {.importc:"na_snapshot_close",nodecl.}

  proc openChecked(path:string,directory:bool):pointer =
    if '\0' in path: raise newException(ValueError,"NUL in snapshot path")
    result=cOpen(path.cstring,cint(ord(directory)))
    if result==nil: raise newException(ValueError,"Unsafe Windows snapshot entry: " & path)

  proc checkWindowsSnapshotDir*(path:string) =
    let h=openChecked(path,true)
    cClose(h)

  proc readWindowsSnapshotFile*(root,rel:string,maxBytes:int):string =
    validateWindowsSeeds(@[WindowsSeedFile(path:rel)],0)
    if maxBytes<0 or maxBytes>16*1024*1024:
      raise newException(ValueError,"Invalid snapshot read budget")
    # Keep every traversed directory open without write/delete sharing while
    # resolving the next one. No traversal through a junction/reparse point.
    var held:seq[pointer]
    defer:
      for h in held: cClose(h)
    held.add(openChecked(root,true))
    var path=root
    let parts=rel.split('/')
    for i in 0..<parts.high:
      path=path/parts[i]
      held.add(openChecked(path,true))
    path=path/parts[^1]
    let file=openChecked(path,false)
    defer: cClose(file)
    let size=cSize(file,cint(maxBytes))
    if size<0: raise newException(ValueError,"Windows snapshot file exceeds bound: " & rel)
    result=newString(max(1,int(size)))
    let n=cRead(file,addr result[0],size)
    if n!=size: raise newException(ValueError,"Windows snapshot file changed: " & rel)
    result.setLen(int(n))
