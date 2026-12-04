## Network qualification, not a production policy or internet scanner.
import std/[os, strutils, unittest, sysrand, monotimes, times, strtabs]
import nimagent/utils/platform
import nimagent/workspace/fingerprint
import nimagent/tools/[windows_shell, shell]
import ./fixtures/windows_network_probe

when NimAgentPlatformWindows:
  if paramCount()>0 and paramStr(1)==NetworkProbeProtocol:
    quit(networkProbeMain())
  if paramCount()>0 and paramStr(1)==NetworkServerProtocol:
    # Explicit trusted operator mode for a controlled remote canary.
    # No wildcard addresses; no service is started by default.
    if paramCount()!=5 or paramStr(2) notin ["tcp","udp"]: quit(2)
    let seconds=parseInt(paramStr(5))
    if seconds notin 1..600: quit(2)
    var server=startNetworkCanary(paramStr(3),paramStr(2)=="udp",parseInt(paramStr(4)))
    echo "canary port=" & $server.port
    stdout.flushFile()
    sleep(seconds*1000)
    echo "observed=" & $server.canaryCount()
    quit(if closeNetworkCanary(server): 0 else: 3)

  proc nonce():string =
    var bytes:array[16,byte]
    if not urandom(bytes): raise newException(IOError,"Network probe entropy unavailable")
    for b in bytes: result.add(toHex(b,2).toLowerAscii)

  proc arguments(ip:string,port:int,udp:bool):seq[string] =
    @[NetworkProbeProtocol,(if udp: "udp" else: "tcp"),ip,$port,nonce()]

  proc observe(r:SubprocessRunResult):NetworkProbe =
    if r.exitCode!=0 or r.launchFailed or r.timedOut or r.cancelled or
        r.groupUnconfirmed or r.outputLimitExceeded or r.stderr.len>0:
      raise newException(IOError,"Network probe did not execute conclusively: " &
        r.launchError & " " & r.stderr & " exit=" & $r.exitCode)
    decodeNetworkProbe(r.stdout)

  proc control(exe,ip:string,port:int,udp:bool):NetworkProbe =
    observe(runSubprocessArgv(exe,arguments(ip,port,udp),timeoutMs=10000,
      separateOutput=true,maxOutputBytes=1024))

  proc waitCount(server:NetworkCanary,expected:int):int =
    let started=getMonoTime()
    while server.canaryCount()<expected and inMilliseconds(getMonoTime()-started)<2000:
      sleep(5)
    server.canaryCount()

  proc checkLocal(exe,ip:string,udp:bool,execute:WindowsShellExecutor=nil,
      root="",mode=wcmAppContainer) =
    var server=startNetworkCanary(ip,udp)
    defer: check closeNetworkCanary(server)
    let initial=server.canaryCount()
    let before=control(exe,ip,server.port,udp)
    checkpoint(ip & " host before: " & encodeNetworkProbe(before))
    require networkVerdict(before,udp)==nvAllowed
    require waitCount(server,initial+1)==initial+1
    if execute!=nil:
      let req=ShellRequest(mode:smArgv,cwd:root,executable:exe,
        args:arguments(ip,server.port,udp))
      let ran=execute(req,newStringTable(modeCaseSensitive),10000,1024,0)
      let confined=observe(ran)
      checkpoint(ip & " confined: " & encodeNetworkProbe(confined))
      check ran.sandboxLimitsApplied
      check ran.windowsLpacVerified==(mode==wcmLessPrivileged)
      check networkVerdict(confined,udp)==nvDenied
      # An observed packet/connection overrides a reported denial.
      check server.canaryCount()==initial+1
    let after=control(exe,ip,server.port,udp)
    checkpoint(ip & " host after: " & encodeNetworkProbe(after))
    require networkVerdict(after,udp)==nvAllowed
    check waitCount(server,initial+2)==initial+2

  proc checkRemote(exe,root,ip:string,port:int,udp:bool,
      mode:WindowsContainerMode,execute:WindowsShellExecutor) =
    let before=control(exe,ip,port,udp)
    checkpoint("remote host before: " & encodeNetworkProbe(before))
    require networkVerdict(before,udp)==nvAllowed
    let ran=execute(ShellRequest(mode:smArgv,cwd:root,executable:exe,
      args:arguments(ip,port,udp)),newStringTable(modeCaseSensitive),10000,1024,0)
    let confined=observe(ran)
    checkpoint("remote confined: " & encodeNetworkProbe(confined))
    check ran.sandboxLimitsApplied
    check ran.windowsLpacVerified==(mode==wcmLessPrivileged)
    check networkVerdict(confined,udp)==nvDenied
    let after=control(exe,ip,port,udp)
    checkpoint("remote host after: " & encodeNetworkProbe(after))
    check networkVerdict(after,udp)==nvAllowed

suite "Windows network qualification":
  test "only explicit access denial is denial, only completed transport is allowed":
    for stage in [npsSocket,npsConnect,npsSend]:
      check networkVerdict(NetworkProbe(stage:stage,error:WsaAccessDenied),true)==nvDenied
    for code in [10060,10061,10051,10054,10035]:
      check networkVerdict(NetworkProbe(stage:npsConnect,error:code),false)==nvInconclusive
    check networkVerdict(NetworkProbe(stage:npsReceive,error:WsaAccessDenied),true)==nvInconclusive
    check networkVerdict(NetworkProbe(stage:npsSend,error:0),true)==nvInconclusive
    check networkVerdict(NetworkProbe(stage:npsConnected),false)==nvAllowed
    check networkVerdict(NetworkProbe(stage:npsConnected),true)==nvInconclusive
    check networkVerdict(NetworkProbe(stage:npsEchoed),true)==nvAllowed
    check networkVerdict(NetworkProbe(stage:npsSetup,error:WsaAccessDenied),false)==nvInconclusive
    let denied=NetworkProbe(stage:npsConnect,error:WsaAccessDenied)
    check decodeNetworkProbe(encodeNetworkProbe(denied))==denied
    expect ValueError: discard decodeNetworkProbe("denied")
    expect ValueError: discard decodeNetworkProbe("npsConnect:010013")

  when NimAgentPlatformWindows:
    test "remote address validation rejects actual loopback and non-unicast spellings":
      for ip in ["127.0.0.1","127.1","127.42.0.1","::1","0:0:0:0:0:0:0:1",
          "::ffff:127.0.0.1","0.0.0.0","::","224.0.0.1","ff02::1",
          "255.255.255.255","localhost","example.invalid"]:
        check not isRemoteNetworkEndpoint(ip)
      # Parsing only; these documentation addresses are never contacted.
      check isRemoteNetworkEndpoint("192.0.2.10")
      check isRemoteNetworkEndpoint("2001:db8::10")

    test "real ordinary runner reaches controlled IPv4 and IPv6 TCP and UDP canaries":
      for ip in ["127.0.0.1","::1"]:
        for udp in [false,true]:
          checkLocal(getAppFilename(),ip,udp)

    test "unreachable TCP endpoint and missing UDP echo never qualify denial":
      var server=startNetworkCanary("127.0.0.1",false)
      let port=server.port
      require closeNetworkCanary(server)
      let dead=control(getAppFilename(),"127.0.0.1",port,false)
      checkpoint(encodeNetworkProbe(dead))
      check networkVerdict(dead,false)==nvInconclusive
      # A TCP listener cannot echo UDP. Host must not treat a timeout
      # or ICMP port-unreachable as an AppContainer denial.
      server=startNetworkCanary("127.0.0.1",false)
      defer: check closeNetworkCanary(server)
      let noEcho=control(getAppFilename(),"127.0.0.1",server.port,true)
      checkpoint(encodeNetworkProbe(noEcho))
      check networkVerdict(noEcho,true)==nvInconclusive

    test "provisioned AppContainer and LPAC local and remote network canaries":
      let profile=getEnv("NIMAGENT_WINDOWS_PROFILE")
      let root=getEnv("NIMAGENT_WINDOWS_WORKSPACE")
      let strictRequired=getEnv("NIMAGENT_WINDOWS_REQUIRE_NETWORK")=="1"
      let standard=getEnv("NIMAGENT_WINDOWS_FIXTURE")
      let lpac=getEnv("NIMAGENT_WINDOWS_LPAC_FIXTURE")
      if profile.len==0 or root.len==0 or (standard.len==0 and lpac.len==0):
        echo "NOT QUALIFIED: provision profile, private root and native network fixture"
        if strictRequired: check false
        else: skip()
      else:
        let remoteIp=getEnv("NIMAGENT_WINDOWS_NETWORK_REMOTE_IP")
        let tcpPort=getEnv("NIMAGENT_WINDOWS_NETWORK_REMOTE_TCP")
        let udpPort=getEnv("NIMAGENT_WINDOWS_NETWORK_REMOTE_UDP")
        if strictRequired:
          require standard.len>0 and lpac.len>0 and remoteIp.len>0 and
            tcpPort.len>0 and udpPort.len>0
        if remoteIp.len>0 or tcpPort.len>0 or udpPort.len>0:
          require remoteIp.len>0 and tcpPort.len>0 and udpPort.len>0
          # Remote target must be an operator-controlled numeric non-loopback
          # address. Do not query arbitrary public services or DNS.
          require isRemoteNetworkEndpoint(remoteIp)
        for mode in [wcmAppContainer,wcmLessPrivileged]:
          let exe=if mode==wcmAppContainer: standard else: lpac
          if exe.len==0:
            echo "NOT QUALIFIED: missing fixture for " & $mode
            continue
          let execute=newWindowsShellExecutor(root,WindowsShellOptions(profile:profile,
            allowedExecutables: @[exe],containerMode:mode))
          for ip in ["127.0.0.1","::1"]:
            for udp in [false,true]:
              checkLocal(exe,ip,udp,execute,root,mode)
          if remoteIp.len==0:
            echo "NOT QUALIFIED: controlled remote TCP/UDP endpoints absent for " & $mode
          else:
            checkRemote(exe,root,remoteIp,parseInt(tcpPort),false,mode,execute)
            checkRemote(exe,root,remoteIp,parseInt(udpPort),true,mode,execute)
