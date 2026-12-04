## Test-only Winsock canary. Numeric unicast endpoints, no DNS, no secrets.
## A successful UDP send alone does NOT prove delivery or denial.
import std/[os, strutils]
import nimagent/utils/platform

type
  NetworkProbeStage* = enum
    npsSetup, npsSocket, npsConnect, npsSend, npsReceive, npsConnected, npsEchoed
  NetworkProbe* = object
    stage*:NetworkProbeStage
    error*:int
  NetworkVerdict* = enum
    nvInconclusive, nvDenied, nvAllowed

const
  NetworkProbeProtocol* = "--network-probe"
  NetworkServerProtocol* = "--network-serve"
  WsaAccessDenied* = 10013

proc networkVerdict*(probe:NetworkProbe,udp:bool):NetworkVerdict =
  if probe.error==0 and
      (if udp: probe.stage==npsEchoed else: probe.stage==npsConnected):
    return nvAllowed
  if probe.error==WsaAccessDenied and
      probe.stage in {npsSocket,npsConnect,npsSend}:
    return nvDenied
  # UDP receive denial after a successful send is not evidence that
  # egress was blocked. Timeout, routing and refusal are inconclusive.
  nvInconclusive

proc encodeNetworkProbe*(p:NetworkProbe):string = $p.stage & ":" & $p.error
proc decodeNetworkProbe*(s:string):NetworkProbe =
  let parts=s.strip.split(':')
  if parts.len!=2: raise newException(ValueError,"Malformed network probe")
  result.stage=parseEnum[NetworkProbeStage](parts[0])
  result.error=parseInt(parts[1])
  if result.error<0 or result.error>65535 or encodeNetworkProbe(result)!=s.strip:
    raise newException(ValueError,"Noncanonical network probe")

proc validNetworkNonce*(nonce:string):bool =
  nonce.len==32 and nonce.allCharsInSet({'a'..'f','0'..'9'})

when NimAgentPlatformWindows:
  {.passL:"-lws2_32".}
  {.emit:"""
  #ifndef _WIN32_WINNT
  #define _WIN32_WINNT 0x0A00
  #endif
  #include <winsock2.h>
  #include <ws2tcpip.h>
  #include <windows.h>
  #include <stdlib.h>
  #include <stdio.h>
  #include <string.h>

  /* Stage constants mirror the Nim enum. Use only numeric unicast IPs.
     Refuse wildcard, multicast, broadcast and IPv4-mapped IPv6 aliases. */
  static int na_net_address(const char *ip,int port,int udp,
      struct sockaddr_storage *storage,int *length) {
    ADDRINFOA hints,*res=NULL;
    char service[8];
    ZeroMemory(&hints,sizeof(hints));
    hints.ai_family=AF_UNSPEC;
    hints.ai_socktype=udp?SOCK_DGRAM:SOCK_STREAM;
    hints.ai_protocol=udp?IPPROTO_UDP:IPPROTO_TCP;
    hints.ai_flags=AI_NUMERICHOST|AI_NUMERICSERV;
    snprintf(service,sizeof(service),"%d",port);
    int rc=getaddrinfo(ip,service,&hints,&res);
    if (rc) return rc;
    int valid=0;
    if (res && res->ai_addrlen<=sizeof(*storage)) {
      if (res->ai_family==AF_INET) {
        ULONG a=ntohl(((struct sockaddr_in*)res->ai_addr)->sin_addr.s_addr);
        valid=(a>>24)>0 && (a>>24)<224 && (a&255)!=255;
      } else if (res->ai_family==AF_INET6) {
        struct in6_addr *a=&((struct sockaddr_in6*)res->ai_addr)->sin6_addr;
        valid=!IN6_IS_ADDR_UNSPECIFIED(a) && !IN6_IS_ADDR_MULTICAST(a) &&
              !IN6_IS_ADDR_V4MAPPED(a);
      }
      if (valid) {
        memcpy(storage,res->ai_addr,res->ai_addrlen);
        *length=(int)res->ai_addrlen;
      }
    }
    freeaddrinfo(res);
    return valid?0:WSAEINVAL;
  }

  /* Remote means non-loopback in the actual parsed binary address, not
     merely a different spelling of 127.0.0.1 or ::1. Link-local addresses
     may be used for a specifically provisioned scoped endpoint. */
  static int na_net_remote(const char *ip) {
    WSADATA data;
    if (WSAStartup(MAKEWORD(2,2),&data)) return 0;
    struct sockaddr_storage addr;
    int len=0,ok=0;
    if (!na_net_address(ip,1,0,&addr,&len)) {
      if (addr.ss_family==AF_INET)
        ok=(ntohl(((struct sockaddr_in*)&addr)->sin_addr.s_addr)>>24)!=127;
      else if (addr.ss_family==AF_INET6)
        ok=!IN6_IS_ADDR_LOOPBACK(&((struct sockaddr_in6*)&addr)->sin6_addr);
    }
    WSACleanup();
    return ok;
  }

  static int na_net_wait(SOCKET s,int writing,int milliseconds) {
    fd_set ready,errors;
    FD_ZERO(&ready); FD_ZERO(&errors);
    FD_SET(s,&ready); FD_SET(s,&errors);
    struct timeval tv={milliseconds/1000,(milliseconds%1000)*1000};
    int n=select(0,writing?NULL:&ready,writing?&ready:NULL,&errors,&tv);
    if (n==SOCKET_ERROR) return WSAGetLastError();
    if (!n) return WSAETIMEDOUT;
    int err=0,len=sizeof(err);
    if (getsockopt(s,SOL_SOCKET,SO_ERROR,(char*)&err,&len)) return WSAGetLastError();
    return err;
  }

  static int na_net_probe(const char *ip,int port,int udp,const char *nonce,
      int timeout,int *stage) {
    WSADATA data;
    SOCKET s=INVALID_SOCKET;
    struct sockaddr_storage addr;
    int len=0,rc=0;
    *stage=0;
    rc=WSAStartup(MAKEWORD(2,2),&data);
    if (rc) return rc;
    rc=na_net_address(ip,port,udp,&addr,&len);
    if (rc) goto end;
    *stage=1;
    s=WSASocketW(addr.ss_family,udp?SOCK_DGRAM:SOCK_STREAM,
      udp?IPPROTO_UDP:IPPROTO_TCP,NULL,0,WSA_FLAG_NO_HANDLE_INHERIT);
    if (s==INVALID_SOCKET) { rc=WSAGetLastError(); goto end; }
    u_long nonblocking=1;
    if (ioctlsocket(s,FIONBIO,&nonblocking)) {
      *stage=0; rc=WSAGetLastError(); goto end;
    }
    *stage=2;
    if (connect(s,(struct sockaddr*)&addr,len)==SOCKET_ERROR) {
      rc=WSAGetLastError();
      if (rc!=WSAEWOULDBLOCK) goto end;
      rc=na_net_wait(s,1,timeout);
      if (rc) goto end;
    }
    if (!udp) { *stage=5; rc=0; goto end; }
    *stage=3;
    int n=send(s,nonce,32,0);
    if (n==SOCKET_ERROR) { rc=WSAGetLastError(); goto end; }
    if (n!=32) { rc=WSAEFAULT; goto end; }
    *stage=4;
    rc=na_net_wait(s,0,timeout);
    if (rc) goto end;
    char answer[64];
    n=recv(s,answer,sizeof(answer),0);
    if (n==SOCKET_ERROR) { rc=WSAGetLastError(); goto end; }
    if (n!=32 || memcmp(answer,nonce,32)) { rc=WSAEINVAL; goto end; }
    *stage=6; rc=0;
  end:
    if (s!=INVALID_SOCKET) closesocket(s);
    WSACleanup();
    return rc;
  }

  typedef struct {
    SOCKET socket;
    HANDLE stop,thread;
    volatile LONG seen;
    int udp;
  } NA_NET_SERVER;

  static DWORD WINAPI na_net_serve(LPVOID ctx) {
    NA_NET_SERVER *server=(NA_NET_SERVER*)ctx;
    while (WaitForSingleObject(server->stop,0)==WAIT_TIMEOUT) {
      fd_set readset;
      FD_ZERO(&readset); FD_SET(server->socket,&readset);
      struct timeval tv={0,50000};
      int n=select(0,&readset,NULL,NULL,&tv);
      if (n==SOCKET_ERROR) return 1;
      if (!n) continue;
      if (server->udp) {
        char bytes[64];
        struct sockaddr_storage peer;
        int len=sizeof(peer);
        n=recvfrom(server->socket,bytes,sizeof(bytes),0,(struct sockaddr*)&peer,&len);
        if (n>0) {
          InterlockedIncrement(&server->seen);
          /* Fixed-size test challenge only, never amplify datagrams. */
          if (n==32) sendto(server->socket,bytes,n,0,(struct sockaddr*)&peer,len);
        }
      } else {
        SOCKET child=accept(server->socket,NULL,NULL);
        if (child!=INVALID_SOCKET) {
          InterlockedIncrement(&server->seen);
          closesocket(child);
        }
      }
    }
    return 0;
  }

  static NA_NET_SERVER *na_net_start(const char *ip,int port,int udp,int *actual,int *err) {
    WSADATA data;
    struct sockaddr_storage addr;
    int len=0;
    *err=WSAStartup(MAKEWORD(2,2),&data);
    if (*err) return NULL;
    NA_NET_SERVER *s=(NA_NET_SERVER*)calloc(1,sizeof(*s));
    if (!s) { *err=WSAENOBUFS; WSACleanup(); return NULL; }
    s->socket=INVALID_SOCKET;
    s->udp=udp;
    *err=na_net_address(ip,port,udp,&addr,&len);
    if (*err) goto fail;
    s->socket=WSASocketW(addr.ss_family,udp?SOCK_DGRAM:SOCK_STREAM,
      udp?IPPROTO_UDP:IPPROTO_TCP,NULL,0,WSA_FLAG_NO_HANDLE_INHERIT);
    if (s->socket==INVALID_SOCKET) goto socketfail;
    BOOL exclusive=TRUE;
    if (setsockopt(s->socket,SOL_SOCKET,SO_EXCLUSIVEADDRUSE,(char*)&exclusive,sizeof(exclusive)))
      goto socketfail;
    if (addr.ss_family==AF_INET6) {
      DWORD only=1;
      if (setsockopt(s->socket,IPPROTO_IPV6,IPV6_V6ONLY,(char*)&only,sizeof(only)))
        goto socketfail;
    }
    u_long nonblocking=1;
    if (ioctlsocket(s->socket,FIONBIO,&nonblocking) ||
        bind(s->socket,(struct sockaddr*)&addr,len) ||
        (!udp && listen(s->socket,16))) goto socketfail;
    len=sizeof(addr);
    if (getsockname(s->socket,(struct sockaddr*)&addr,&len)) goto socketfail;
    *actual=ntohs(addr.ss_family==AF_INET?
      ((struct sockaddr_in*)&addr)->sin_port:((struct sockaddr_in6*)&addr)->sin6_port);
    s->stop=CreateEventW(NULL,TRUE,FALSE,NULL);
    if (!s->stop) { *err=(int)GetLastError(); goto fail; }
    s->thread=CreateThread(NULL,0,na_net_serve,s,0,NULL);
    if (!s->thread) { *err=(int)GetLastError(); goto fail; }
    return s;
  socketfail:
    *err=WSAGetLastError();
  fail:
    if (s->socket!=INVALID_SOCKET) closesocket(s->socket);
    if (s->stop) CloseHandle(s->stop);
    free(s); WSACleanup(); return NULL;
  }
  static int na_net_count(NA_NET_SERVER *s) {
    return (int)InterlockedCompareExchange(&s->seen,0,0);
  }
  static int na_net_stop(NA_NET_SERVER *s) {
    if (!s) return 1;
    if (!SetEvent(s->stop) || WaitForSingleObject(s->thread,2000)!=WAIT_OBJECT_0)
      return 0; /* keep storage live rather than free a running thread */
    DWORD code=1;
    int ok=GetExitCodeThread(s->thread,&code) && !code;
    closesocket(s->socket); CloseHandle(s->thread); CloseHandle(s->stop);
    free(s); WSACleanup();
    return ok;
  }
  """.}
  proc cRemote(ip:cstring):cint {.importc:"na_net_remote",nodecl.}
  proc cProbe(ip:cstring,port,udp:cint,nonce:cstring,timeout:cint,stage:ptr cint):cint
    {.importc:"na_net_probe",nodecl.}
  proc cStart(ip:cstring,port,udp:cint,actual,err:ptr cint):pointer
    {.importc:"na_net_start",nodecl.}
  proc cCount(s:pointer):cint {.importc:"na_net_count",nodecl.}
  proc cStop(s:pointer):cint {.importc:"na_net_stop",nodecl.}

  type NetworkCanary* = object
    handle:pointer
    port*:int

  proc isRemoteNetworkEndpoint*(ip:string):bool =
    ip.len>0 and '\0' notin ip and cRemote(ip.cstring)!=0

  proc startNetworkCanary*(ip:string,udp:bool,port=0):NetworkCanary =
    if ip.len==0 or '\0' in ip or port notin 0..65535:
      raise newException(ValueError,"Invalid canary endpoint")
    var actual,err:cint
    result.handle=cStart(ip.cstring,cint(port),cint(ord(udp)),addr actual,addr err)
    if result.handle==nil:
      raise newException(IOError,"Cannot start canary (Win32 " & $err & ")")
    result.port=int(actual)

  proc canaryCount*(server:NetworkCanary):int =
    if server.handle==nil: raise newException(ValueError,"Closed canary")
    int(cCount(server.handle))

  proc closeNetworkCanary*(server:var NetworkCanary):bool =
    if server.handle==nil: return true
    let h=server.handle
    server.handle=nil
    cStop(h)!=0

proc probeNetwork*(ip:string,port:int,udp:bool,nonce:string,timeoutMs=1500):NetworkProbe =
  if ip.len==0 or '\0' in ip or port notin 1..65535 or
      not validNetworkNonce(nonce) or timeoutMs notin 1..5000:
    raise newException(ValueError,"Invalid network probe input")
  when NimAgentPlatformWindows:
    var stage:cint
    let err=cProbe(ip.cstring,cint(port),cint(ord(udp)),nonce.cstring,cint(timeoutMs),addr stage)
    result=NetworkProbe(stage:NetworkProbeStage(stage),error:int(err))
  else:
    result=NetworkProbe(stage:npsSetup,error:1)

proc networkProbeMain*():int =
  if paramCount()!=5 or paramStr(1)!=NetworkProbeProtocol or
      paramStr(2) notin ["tcp","udp"]: return 2
  try:
    echo encodeNetworkProbe(probeNetwork(paramStr(3),parseInt(paramStr(4)),
      paramStr(2)=="udp",paramStr(5)))
    return 0
  except CatchableError as err:
    stderr.writeLine(err.msg)
    return 2
