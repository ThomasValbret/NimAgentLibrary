## Exercise the private libcurl callback directly, including its native effects,
## without exporting test hooks from the SDK or depending on the host curl version.
import std/unittest
include ../../src/nimagent/tools/builtin/web_transfer

var nativeSockNonblock {.importc: "SOCK_NONBLOCK", header: "<sys/socket.h>".}: cint

proc loopbackDestination(socketType: cint, port = 4242'u16): CurlAddress =
  result = CurlAddress(family: posix.AF_INET, socktype: socketType,
                       protocol: posix.IPPROTO_TCP,
                       length: sizeof(Sockaddr_in).cuint)
  let peer = cast[ptr Sockaddr_in](addr result.address)
  peer.sin_family = TSa_Family(posix.AF_INET)
  peer.sin_port = htons(port)
  let ip = parseIpAddress("127.0.0.1")
  copyMem(addr peer.sin_addr, unsafeAddr ip.address_v4[0], 4)

proc socketAttempt(dest: var CurlAddress, purpose = 0.cint,
                   privateAllowed = true): tuple[descriptor: cint, denied: bool,
                                                 nativeError: cint] =
  var transfer = Transfer(port: 4242, privateAllowed: privateAllowed)
  let savedErrno = posix.errno
  posix.errno = E2BIG
  result.descriptor = openChecked(addr transfer, purpose, addr dest)
  result.nativeError = posix.errno
  if result.descriptor >= 0:
    discard posix.close(result.descriptor)
  posix.errno = savedErrno
  result.denied = transfer.denied

proc runSocketPolicyTests*() =
  suite "libcurl socket creation flags":
    test "stream sockets retain recognized flags and always close on exec":
      for flags in [0.cint, SOCK_CLOEXEC, nativeSockNonblock,
                    SOCK_CLOEXEC or nativeSockNonblock]:
        # On the reported Linux VPS, STREAM | CLOEXEC is exactly 524289.
        var dest = loopbackDestination(posix.SOCK_STREAM or flags)
        var transfer = Transfer(port: 4242, privateAllowed: true)
        let descriptor = openChecked(addr transfer, 0, addr dest)
        checkpoint("socktype=" & $dest.socktype)
        check descriptor >= 0
        if descriptor >= 0:
          var actualType: cint
          var size = sizeof(actualType).SockLen
          check posix.getsockopt(SocketHandle(descriptor), posix.SOL_SOCKET,
                                posix.SO_TYPE, addr actualType, addr size) == 0
          check actualType == posix.SOCK_STREAM
          let descriptorFlags = posix.fcntl(descriptor, F_GETFD)
          check descriptorFlags >= 0
          check (descriptorFlags and FD_CLOEXEC) != 0
          let fileFlags = posix.fcntl(descriptor, F_GETFL)
          check fileFlags >= 0
          check ((fileFlags and O_NONBLOCK) != 0) == ((flags and nativeSockNonblock) != 0)
          discard posix.close(descriptor)
        check not transfer.denied

    test "flags do not admit other types or unknown bits":
      for socketType in [posix.SOCK_DGRAM, posix.SOCK_RAW,
                         posix.SOCK_DGRAM or SOCK_CLOEXEC,
                         posix.SOCK_STREAM or 0x40000000.cint, -1.cint]:
        var dest = loopbackDestination(socketType)
        dest.protocol = 0 # Datagram creation would succeed if it reached socket().
        # A guard refusal leaves errno alone; an invalid native socket call would
        # overwrite the sentinel instead of silently satisfying a -1-only check.
        check socketAttempt(dest) == (-1.cint, false, E2BIG)

    test "flagged streams retain purpose, address and port boundaries":
      let socketType = posix.SOCK_STREAM or SOCK_CLOEXEC or nativeSockNonblock
      var dest = loopbackDestination(socketType)
      check socketAttempt(dest, purpose = 1) == (-1.cint, false, E2BIG)
      dest.family = posix.AF_UNIX
      check socketAttempt(dest) == (-1.cint, false, E2BIG)
      dest = loopbackDestination(socketType)
      dec dest.length
      check socketAttempt(dest) == (-1.cint, false, E2BIG)
      dest = loopbackDestination(socketType, 4243)
      check socketAttempt(dest) == (-1.cint, true, E2BIG)
      dest = loopbackDestination(socketType)
      check socketAttempt(dest, privateAllowed = false) == (-1.cint, true, E2BIG)
