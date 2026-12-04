## Windows exclusive file lease for cooperating host operations.
## No model-controlled lock paths; the parent must remain host-owned.
import ../utils/platform

when NimAgentPlatformWindows:
  {.emit:"""
  #ifndef _WIN32_WINNT
  #define _WIN32_WINNT 0x0A00
  #endif
  #include <windows.h>
  #include <stdint.h>
  #include <stdlib.h>

  static HANDLE na_worktree_lock(const char *path,uint32_t *err) {
    HANDLE h=INVALID_HANDLE_VALUE;
    BY_HANDLE_FILE_INFORMATION info;
    OVERLAPPED ov;
    wchar_t *w=NULL;
    int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,path,-1,NULL,0);
    if (!n) goto fail;
    w=(wchar_t*)calloc(n,sizeof(wchar_t));
    if (!w) { SetLastError(ERROR_OUTOFMEMORY); goto fail; }
    if (!MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,path,-1,w,n)) goto fail;
    /* OPEN_ALWAYS is atomic and never truncates. No delete sharing, no
       inheritable handle, no following a reparse point at the final name. */
    h=CreateFileW(w,GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,
       NULL,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT,NULL);
    if (h==INVALID_HANDLE_VALUE) goto fail;
    if (GetFileType(h)!=FILE_TYPE_DISK ||
        !GetFileInformationByHandle(h,&info) ||
        (info.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT|
                                FILE_ATTRIBUTE_DEVICE)) ||
        info.nNumberOfLinks!=1) {
      SetLastError(ERROR_ACCESS_DENIED);
      goto fail;
    }
    if (!SetHandleInformation(h,HANDLE_FLAG_INHERIT,0)) goto fail;
    ZeroMemory(&ov,sizeof(ov));
    if (!LockFileEx(h,LOCKFILE_EXCLUSIVE_LOCK|LOCKFILE_FAIL_IMMEDIATELY,0,
                   MAXDWORD,MAXDWORD,&ov)) goto fail;
    free(w);
    *err=0;
    return h;
  fail:
    *err=GetLastError();
    if (!*err) *err=ERROR_GEN_FAILURE;
    if (h!=INVALID_HANDLE_VALUE) CloseHandle(h);
    free(w);
    return NULL;
  }
  static void na_worktree_unlock(HANDLE h) {
    OVERLAPPED ov;
    ZeroMemory(&ov,sizeof(ov));
    /* Close also releases the kernel lock if explicit unlock fails. Never
       unlink the lock file: another caller may already be waiting/opening. */
    UnlockFileEx(h,0,MAXDWORD,MAXDWORD,&ov);
    CloseHandle(h);
  }
  """.}
  proc cLock(path:cstring,err:ptr uint32):pointer {.importc:"na_worktree_lock",nodecl.}
  proc cUnlock(h:pointer) {.importc:"na_worktree_unlock",nodecl.}

  proc tryWindowsWorktreeLock*(path:string,err:var uint32):pointer =
    if path.len==0 or '\0' in path:
      err=123 # ERROR_INVALID_NAME
      return nil
    cLock(path.cstring,addr err)

  proc releaseWindowsWorktreeLock*(handle:pointer) =
    if handle!=nil: cUnlock(handle)
