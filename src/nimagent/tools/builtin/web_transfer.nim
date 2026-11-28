## Linux web-tool transport. Each GET owns its easy/multi handles and socket policy.
## ABI constants and callback layouts are from the stable libcurl 4 C ABI.
import std/[asyncdispatch, net, posix, uri, monotimes, times]
import ./web_address
import ../../runtime/errors

type
  FetchResponse* = object
    body*, error*: string
    status*: int
  Transfer = object
    bytes: string
    limit, port: int
    privateAllowed, denied, oversized: bool
  CurlAddress {.bycopy.} = object
    family, socktype, protocol: cint
    length: cuint
    address: SockAddr
  MessageData {.union.} = object
    unused: pointer
    code: cint
  CurlMessage {.bycopy.} = object
    kind: cint
    easy: pointer
    data: MessageData
  VersionPrefix {.bycopy.} = object
    age: cint
    version: cstring
    number: cuint
    host: cstring
    features: cint

proc openChecked(data: pointer, purpose: cint, dest: ptr CurlAddress): cint {.cdecl.} =
  let t = cast[ptr Transfer](data)
  if purpose != 0 or dest.socktype != posix.SOCK_STREAM: return -1
  var ip: IpAddress
  var port: uint16
  if dest.family == posix.AF_INET and dest.length == sizeof(Sockaddr_in).cuint:
    let peer = cast[ptr Sockaddr_in](addr dest.address)
    ip = IpAddress(family: IpAddressFamily.IPv4)
    copyMem(addr ip.address_v4[0], addr peer.sin_addr, 4)
    port = ntohs(peer.sin_port)
  elif dest.family == posix.AF_INET6 and dest.length == sizeof(Sockaddr_in6).cuint:
    let peer = cast[ptr Sockaddr_in6](addr dest.address)
    ip = IpAddress(family: IpAddressFamily.IPv6)
    copyMem(addr ip.address_v6[0], addr peer.sin6_addr, 16)
    port = ntohs(peer.sin6_port)
  else:
    return -1
  if port.int != t.port or (not t.privateAllowed and not publicAddress(ip)):
    t.denied = true
    return -1
  return cint(posix.socket(dest.family, dest.socktype or SOCK_CLOEXEC, dest.protocol))

proc receive(data: pointer, size, count: csize_t, context: pointer): csize_t {.cdecl.} =
  let t = cast[ptr Transfer](context)
  # libcurl's body callback uses size == 1. Reject before allocating a larger buffer.
  if size != 1 or count > csize_t(t.limit - t.bytes.len):
    t.oversized = true
    return 0
  let oldLen = t.bytes.len
  if count > 0:
    t.bytes.setLen(oldLen + int(count))
    copyMem(addr t.bytes[oldLen], data, int(count))
  return count

var nodelete {.importc: "RTLD_NODELETE", header: "<dlfcn.h>".}: cint

proc fetchBounded*(url: Uri, port, limit, timeoutMs: int, privateAllowed: bool,
                   route, caFile: string, stop: RunCancellation): Future[FetchResponse] {.async.} =
  # Linux may still have resolver threads after cleanup. NODELETE keeps their
  # library code mapped while balancing this transfer's loader reference.
  let lib = dlopen("libcurl.so.4", RTLD_NOW or nodelete)
  if lib == nil: return FetchResponse(error: "transport_unavailable")
  defer: discard dlclose(lib)
  template symbol(local, cname, signature: untyped) =
    let local = cast[signature](dlsym(lib, cname))
    if local == nil: return FetchResponse(error: "transport_unavailable")

  type
    Init = proc(): pointer {.cdecl.}
    MultiOp = proc(m, e: pointer): cint {.cdecl.}
    SetOpt = proc(e: pointer, opt: cint): cint {.cdecl, varargs.}
  symbol(version, "curl_version_info", proc(age: cint): ptr VersionPrefix {.cdecl.})
  let info = version(0)
  if info == nil or (info.features and (1 shl 7)) == 0: # asynchronous DNS
    return FetchResponse(error: "transport_unavailable")
  symbol(easyInit, "curl_easy_init", Init)
  symbol(easyFree, "curl_easy_cleanup", proc(e: pointer) {.cdecl.})
  symbol(multiInit, "curl_multi_init", Init)
  symbol(multiFree, "curl_multi_cleanup", proc(m: pointer): cint {.cdecl.})
  symbol(add, "curl_multi_add_handle", MultiOp)
  symbol(remove, "curl_multi_remove_handle", MultiOp)
  symbol(perform, "curl_multi_perform", proc(m: pointer, running: ptr cint): cint {.cdecl.})
  symbol(message, "curl_multi_info_read", proc(m: pointer, queued: ptr cint): ptr CurlMessage {.cdecl.})
  symbol(setOpt, "curl_easy_setopt", SetOpt)
  symbol(getInfo, "curl_easy_getinfo", SetOpt)
  symbol(append, "curl_slist_append", proc(list: pointer, value: cstring): pointer {.cdecl.})
  symbol(freeList, "curl_slist_free_all", proc(list: pointer) {.cdecl.})
  let multi = multiInit()
  if multi == nil: return FetchResponse(error: "transport_unavailable")
  defer: discard multiFree(multi)
  var routes: pointer
  defer: freeList(routes)
  let easy = easyInit()
  if easy == nil: return FetchResponse(error: "transport_unavailable")
  defer: easyFree(easy)
  var transfer = Transfer(limit: limit, port: port, privateAllowed: privateAllowed)
  template option(id: cint, value: untyped) =
    if setOpt(easy, id, value) != 0: return FetchResponse(error: "transport_unavailable")
  let original = $url
  option(10002, original.cstring)          # URL retains the origin for SNI and certificate verification
  option(10004, cstring(""))               # PROXY, including environment proxies
  option(52, 0.clong)                      # FOLLOWLOCATION
  option(181, 3.clong)                     # PROTOCOLS = HTTP | HTTPS
  option(64, 1.clong)                      # SSL_VERIFYPEER
  option(81, 2.clong)                      # SSL_VERIFYHOST
  option(99, 1.clong)                      # NOSIGNAL
  option(155, clong(timeoutMs))            # TIMEOUT_MS
  option(20163, openChecked)               # OPENSOCKETFUNCTION
  option(10164, addr transfer)             # OPENSOCKETDATA
  option(20011, receive)                   # WRITEFUNCTION
  option(10001, addr transfer)             # WRITEDATA
  if caFile.len > 0: option(10065, caFile.cstring)
  if route.len > 0:
    routes = append(nil, route.cstring)
    if routes == nil: return FetchResponse(error: "transport_unavailable")
    option(10203, routes)                  # RESOLVE on this handle only
  if add(multi, easy) != 0: return FetchResponse(error: "transport_unavailable")
  defer: discard remove(multi, easy)
  let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
  var running, queued: cint
  while true:
    if stop.cancellationRequested(): return FetchResponse(error: "cancelled")
    if getMonoTime() >= deadline: return FetchResponse(error: "timeout")
    if perform(multi, addr running) != 0: return FetchResponse(error: "transport_error")
    if running == 0: break
    await sleepAsync(min(10, timeoutMs))
  let done = message(multi, addr queued)
  if done == nil or done.kind != 1 or done.easy != easy: return FetchResponse(error: "transport_error")
  if transfer.oversized: return FetchResponse(error: "body_limit")
  if done.data.code != 0:
    if transfer.denied: return FetchResponse(error: "blocked_destination")
    case done.data.code
    of 28: return FetchResponse(error: "timeout")
    of 51, 60, 77: return FetchResponse(error: "tls_verification_failed")
    of 6: return FetchResponse(error: "dns_failed")
    else: return FetchResponse(error: "transport_error")
  var status: clong
  if getInfo(easy, 0x200002, addr status) != 0: return FetchResponse(error: "transport_error")
  if status notin 200..299: return FetchResponse(error: "http_status", status: int(status))
  return FetchResponse(body: move(transfer.bytes), status: int(status))
