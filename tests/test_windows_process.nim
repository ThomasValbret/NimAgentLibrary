## Runs real Win32 processes in the ordinary Windows matrix, no provisioning.
import std/[os, osproc, strutils, strtabs, unittest, monotimes, times, tempfiles]
import nimagent/workspace/[fingerprint, windows_process]
import nimagent/utils/platform

when NimAgentPlatformWindows:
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

    test "missing executable and requested unsupported POSIX policy fail closed":
      check runSubprocessArgv("nimagent-nonexistent-fixture",@[],usePath=false).launchFailed
      check runSubprocessArgv(getAppFilename(),@["--child","exit"],
        sandbox=SubprocessSandboxOptions(noNewPrivs:true)).launchFailed
