## Runs real Win32 processes in the ordinary Windows matrix, no provisioning.
import std/[os, osproc, strutils, strtabs, unittest, monotimes, times, tempfiles]
import nimagent/workspace/[fingerprint, windows_process, windows_job_guardian]
import nimagent/utils/platform

when NimAgentPlatformWindows:
  import nimagent/workspace/windows_snapshot

  {.emit:"""
  #include <windows.h>
  static HANDLE na_test_watch_process(unsigned long pid) {
    return OpenProcess(SYNCHRONIZE,FALSE,(DWORD)pid);
  }
  static int na_test_process_wait(HANDLE p,int timeout) {
    return WaitForSingleObject(p,(DWORD)timeout)==WAIT_OBJECT_0;
  }
  static void na_test_process_close(HANDLE p) { if (p) CloseHandle(p); }
  """.}
  proc watchProcess(pid:culong):pointer {.importc:"na_test_watch_process",nodecl.}
  proc processExited(p:pointer,timeout:cint):cint {.importc:"na_test_process_wait",nodecl.}
  proc closeProcessWatch(p:pointer) {.importc:"na_test_process_close",nodecl.}

  if paramCount()>0 and paramStr(1)==WindowsJobGuardianProtocol:
    quit(windowsJobGuardianMain())
  if paramCount()>0 and paramStr(1)=="--guardian-host":
    if paramCount()!=3:
      stderr.writeLine("guardian-host requires receipt and marker paths")
      quit(93)
    let witness=WindowsJobWitness(executable:getAppFilename(),receipt:paramStr(2),
      nonce:repeat('c',32))
    let ran=runWindowsProcess(getAppFilename(),@["--child","witness-payload",paramStr(3)],
      "","",nil,false,30000,true,8192,0,witness=witness)
    stderr.writeLine("guardian-host returned before crash: exit=" & $ran.exitCode &
      " launch=" & ran.launchError & " stderr=" & ran.stderr &
      " timeout=" & $ran.timedOut & " unconfirmed=" & $ran.groupUnconfirmed)
    quit(if ran.exitCode==0: 0 else: 92)
  if paramCount()>0 and paramStr(1)=="--child":
    case paramStr(2)
    of "duplex":
      stdout.write(repeat('o',131072)); stdout.flushFile()
      stderr.write(repeat('e',131072)); stderr.flushFile()
      let bytes=stdin.readAll()
      stdout.write(bytes)
    of "environment":
      stdout.write(getEnv("NIMAGENT_FIXTURE") & "|" & getEnv("NIMAGENT_PARENT_ONLY") & "|" & paramStr(3))
    of "flood":
      while true:
        stdout.write(repeat('x',4096)); stdout.flushFile()
    of "blocked":
      sleep(30_000)
    of "witness-payload":
      let child=startProcess(getAppFilename(),args= @["--child","blocked"],options={poParentStreams})
      # Atomic rename prevents the reader observing a partial decimal PID.
      writeFile(paramStr(3)&".tmp",$processID(child))
      moveFile(paramStr(3)&".tmp",paramStr(3))
      sleep(30_000)
    of "descendant":
      let child=startProcess(getAppFilename(),args= @["--child","blocked"],options={poParentStreams})
      stdout.write($processID(child)); stdout.flushFile()
    of "exit":
      stdout.write("out"); stdout.flushFile()
      stderr.write("err"); stderr.flushFile()
      quit(17)
    else: quit(91)
    quit(0)

suite "Generic Windows process contract":
  test "explicit environment is exact and case-insensitive names are unique":
    let env=newStringTable(modeCaseSensitive)
    check windowsEnvironmentBlock(nil)==""
    check windowsEnvironmentBlock(env)=="\0\0"
    env["Z"]="last"
    env["A"]="first"
    check windowsEnvironmentBlock(env)=="A=first\0Z=last\0\0"
    env["a"]="duplicate"
    expect ValueError: discard windowsEnvironmentBlock(env)

  when NimAgentPlatformWindows:
    test "real full-duplex pipe traffic with bounded separate output":
      let input=repeat("ab\0cd",32768)
      var observedOut,observedErr=0
      let ran=runSubprocessArgv(getAppFilename(),@["--child","duplex"],
        stdinData=input,separateOutput=true,maxOutputBytes=1024*1024,
        timeoutMs=15000,onOutput=proc(stream:ProcessStream,chunk:string) =
          if stream==psStdout: observedOut+=chunk.len
          else: observedErr+=chunk.len)
      checkpoint(ran.launchError)
      check ran.exitCode==0 and not ran.groupUnconfirmed
      check ran.stdout==repeat('o',131072) & input
      check ran.stderr==repeat('e',131072)
      check ran.stdoutBytes==ran.stdout.len.int64 and ran.stderrBytes==ran.stderr.len.int64
      check observedOut==ran.stdout.len and observedErr==ran.stderr.len

    test "explicit Unicode environment and quoted argv, no inherited extra variable":
      putEnv("NIMAGENT_PARENT_ONLY","secret-fixture")
      defer: delEnv("NIMAGENT_PARENT_ONLY")
      let env=newStringTable(modeCaseInsensitive)
      env["SystemRoot"]=getEnv("SystemRoot")
      env["NIMAGENT_FIXTURE"]="élève"
      let argument="a b \"c\" \\"
      let ran=runSubprocessArgv(getAppFilename(),@["--child","environment",argument],
        env=env,separateOutput=true,maxOutputBytes=4096)
      checkpoint(ran.launchError & ran.stderr)
      check ran.exitCode==0 and ran.stdout=="élève||" & argument

    test "merged output and nonzero exit retain result":
      let ran=runSubprocessArgv(getAppFilename(),@["--child","exit"],maxOutputBytes=1024)
      check ran.exitCode==17 and not ran.groupUnconfirmed
      check ran.stdout=="outerr" and ran.output==ran.stdout and ran.stderr==""

    test "output cap, timeout and cancellation stop the job":
      let flood=runSubprocessArgv(getAppFilename(),@["--child","flood"],
        separateOutput=true,maxOutputBytes=127,timeoutMs=5000)
      check flood.outputLimitExceeded and flood.exitCode == -1
      check flood.output.len==127 and not flood.groupUnconfirmed
      let blocked=runSubprocessArgv(getAppFilename(),@["--child","blocked"],
        stdinData=repeat('a',1024*1024),timeoutMs=100,maxOutputBytes=4096)
      check blocked.timedOut and blocked.exitCode == -1 and not blocked.groupUnconfirmed
      let started=getMonoTime()
      let cancelled=runSubprocessArgv(getAppFilename(),@["--child","blocked"],
        timeoutMs=10000,stopRequested=proc():bool=inMilliseconds(getMonoTime()-started)>100)
      check cancelled.cancelled and cancelled.exitCode == -1 and not cancelled.groupUnconfirmed

    test "leader exit disposes of a descendant holding stdio":
      let ran=runSubprocessArgv(getAppFilename(),@["--child","descendant"],
        separateOutput=true,maxOutputBytes=1024,timeoutMs=5000)
      checkpoint(ran.launchError & ran.stderr)
      check ran.exitCode==0 and not ran.groupUnconfirmed
      check ran.stdout.len>0 and ran.stdout.allCharsInSet({'0'..'9'})

    test "real Git binary input and output through public runner":
      let repo=createTempDir("nimagent-windows-git-", "")
      defer: removeDir(repo)
      let initialized=runGit(repo,["init","--quiet"],separateOutput=true,maxOutputBytes=8192)
      checkpoint(initialized.launchError & initialized.stderr)
      require initialized.exitCode==0 and not initialized.groupUnconfirmed
      let payload=repeat("a\0b\xff\r\n",16384)
      let written=runGit(repo,["hash-object","-w","--stdin"],
        stdinData=payload,separateOutput=true,maxOutputBytes=8192,localOnly=true)
      checkpoint(written.launchError & written.stderr)
      require written.exitCode==0 and not written.groupUnconfirmed
      let oid=written.stdout.strip
      require oid.len in [40,64] and oid.allCharsInSet({'a'..'f','0'..'9'})
      let readBack=runGit(repo,["cat-file","blob",oid],
        separateOutput=true,maxOutputBytes=payload.len+8192,localOnly=true)
      checkpoint(readBack.launchError & readBack.stderr)
      check readBack.exitCode==0 and not readBack.groupUnconfirmed
      check readBack.stdout==payload
      check readBack.stderr.len==0

    test "real independent guardian records empty job after normal completion":
      let root=createTempDir("nimagent-witness-normal-","")
      defer: removeDir(root)
      let proof=root/"proof"
      let witness=WindowsJobWitness(executable:getAppFilename(),receipt:proof,
        nonce:repeat('d',32))
      let ran=runWindowsProcess(getAppFilename(),@["--child","exit"],"","",nil,false,
        10000,true,8192,0,witness=witness)
      checkpoint(ran.launchError & ran.stderr)
      require ran.exitCode==17 and not ran.groupUnconfirmed
      check readFile(proof)=="nimagent-job-empty-v1:" & witness.nonce
      let reused=runWindowsProcess(getAppFilename(),@["--child","exit"],"","",nil,false,
        10000,true,8192,0,witness=witness)
      check reused.launchFailed

    test "real guardian outlives killed host and confirms descendant teardown":
      let root=createTempDir("nimagent-witness-crash-","")
      defer: removeDir(root)
      let proof=root/"proof"
      let marker=root/"payload-started"
      # Deliberately do not use runSubprocessArgv to launch the outer host:
      # its job would kill the independent witness with the host.
      let host=startProcess(getAppFilename(),
        args= @["--guardian-host",proof,marker],options={poParentStreams})
      defer: close(host)
      let start=getMonoTime()
      while not fileExists(marker) and host.running and
          inMilliseconds(getMonoTime()-start)<10000:
        sleep(10)
      if not fileExists(marker):
        if host.running: terminate(host)
        let hostExit=host.waitForExit(5000)
        checkpoint("Payload did not start; host exit=" & $hostExit &
          ", receipt exists=" & $fileExists(proof))
        check fileExists(marker)
      else:
        let descendant=watchProcess(culong(parseInt(readFile(marker))))
        defer: closeProcessWatch(descendant)
        # Keep the actual process handle open across termination: no PID
        # reuse or disappearance heuristic.
        check descendant!=nil
        if descendant!=nil: check processExited(descendant,0)==0
        terminate(host)
        discard host.waitForExit(5000)
        let until=getMonoTime()
        var observed=""
        while inMilliseconds(getMonoTime()-until)<15000:
          try:
            # Use the same no-follow, read-only sharing rule as recovery.
            # Ordinary readFile can observe bytes before the witness has
            # closed its write handle, causing a cleanup race on Windows.
            observed=readWindowsSnapshotFile(root,"proof",64)
          except CatchableError: discard
          if observed=="nimagent-job-empty-v1:" & repeat('c',32): break
          sleep(10)
        check observed=="nimagent-job-empty-v1:" & repeat('c',32)
        if descendant!=nil: check processExited(descendant,5000)!=0

    test "missing executable and requested unsupported POSIX policy fail closed":
      check runSubprocessArgv("nimagent-nonexistent-fixture",@[],usePath=false).launchFailed
      check runSubprocessArgv(getAppFilename(),@["--child","exit"],
        sandbox=SubprocessSandboxOptions(noNewPrivs:true)).launchFailed
