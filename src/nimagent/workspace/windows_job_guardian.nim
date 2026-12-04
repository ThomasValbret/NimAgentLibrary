## Trusted standalone witness for a single Windows job. It never runs payloads.
## Only an explicitly trusted host launcher may hand it the four inherited
## capabilities and the exclusive receipt handle. No PID/name-based adoption.
import std/[os, strutils]
import ../utils/platform

const WindowsJobGuardianProtocol* = "--nimagent-job-guardian-v1"

when NimAgentPlatformWindows:
  {.emit:"""
  #include <windows.h>
  #include <stdint.h>
  #include <string.h>
  static int na_guardian_run(uintptr_t jobValue,uintptr_t parentValue,
    uintptr_t readyValue,uintptr_t doneValue,uintptr_t receiptValue,const char *nonce) {
    HANDLE job=(HANDLE)jobValue,parent=(HANDLE)parentValue,ready=(HANDLE)readyValue,
      done=(HANDLE)doneValue,receipt=(HANDLE)receiptValue;
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION lim;
    JOBOBJECT_BASIC_ACCOUNTING_INFORMATION accounting;
    HANDLE waits[2]={parent,done};
    if (!QueryInformationJobObject(job,JobObjectExtendedLimitInformation,&lim,sizeof(lim),NULL) ||
        !(lim.BasicLimitInformation.LimitFlags&JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE) ||
        (lim.BasicLimitInformation.LimitFlags&(JOB_OBJECT_LIMIT_BREAKAWAY_OK|
          JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK)) ||
        GetFileType(receipt)!=FILE_TYPE_DISK || !SetEvent(ready)) return 71;
    /* Parent death is a real process-object wait, not PID reuse or polling.
       Done is signalled only once the host will never admit another payload
       to this one-shot job. */
    DWORD w=WaitForMultipleObjects(2,waits,FALSE,INFINITE);
    if (w!=WAIT_OBJECT_0 && w!=WAIT_OBJECT_0+1) return 72;
    if (!TerminateJobObject(job,125)) {
      if (!QueryInformationJobObject(job,JobObjectBasicAccountingInformation,
          &accounting,sizeof(accounting),NULL) || accounting.ActiveProcesses) return 73;
    }
    ULONGLONG start=GetTickCount64();
    do {
      if (!QueryInformationJobObject(job,JobObjectBasicAccountingInformation,
          &accounting,sizeof(accounting),NULL)) return 74;
      if (!accounting.ActiveProcesses) {
        char proof[64]="nimagent-job-empty-v1:";
        strcat(proof,nonce);
        DWORD n=0,len=(DWORD)strlen(proof);
        if (!WriteFile(receipt,proof,len,&n,NULL) || n!=len ||
            !FlushFileBuffers(receipt)) return 75;
        /* Release the exclusive writer immediately after the durable
           receipt, rather than relying on eventual process teardown. */
        if (!CloseHandle(receipt)) return 75;
        return 0;
      }
      Sleep(5);
    } while (GetTickCount64()-start<10000);
    return 76;
  }
  """.}
  proc cGuardian(job,parent,ready,done,receipt:uint,nonce:cstring):cint
    {.importc:"na_guardian_run",nodecl.}

proc validWindowsRunNonce*(nonce:string):bool =
  nonce.len==32 and nonce.allCharsInSet({'0'..'9','a'..'f'})

proc windowsJobGuardianMain*():int =
  ## Entry point for the standalone helper and real Windows test fixture.
  when NimAgentPlatformWindows:
    if paramCount()!=7 or paramStr(1)!=WindowsJobGuardianProtocol or
        not validWindowsRunNonce(paramStr(7)): return 70
    var handles:array[5,uint]
    try:
      for i in 0..4:
        let value=parseBiggestUInt(paramStr(i+2))
        if value==0 or value>uint64(high(uint)): return 70
        handles[i]=uint(value)
    except ValueError: return 70
    return int(cGuardian(handles[0],handles[1],handles[2],handles[3],handles[4],
      paramStr(7).cstring))
  else:
    return 70

when isMainModule:
  quit(windowsJobGuardianMain())
