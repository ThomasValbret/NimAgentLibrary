## Conservative public unicast policy shared by URL admission and the socket callback.
import std/[net, strutils, uri]

type WebResolver* = proc(host: string): seq[string] {.closure, gcsafe.}

proc publicAddress*(ip: IpAddress): bool =
  case ip.family
  of IpAddressFamily.IPv4:
    let a = ip.address_v4
    return a[0] notin [0'u8, 10, 127] and a[0] < 224 and
      not (a[0] == 100 and a[1].int in 64..127) and
      not (a[0] == 169 and a[1] == 254) and
      not (a[0] == 172 and a[1].int in 16..31) and
      not (a[0] == 192 and (a[1] == 168 or
        (a[1], a[2]) in [(0'u8,0'u8),(0'u8,2'u8),(31'u8,196'u8),(52'u8,193'u8),(88'u8,99'u8),(175'u8,48'u8)])) and
      not (a[0] == 198 and (a[1].int in 18..19 or (a[1] == 51 and a[2] == 100))) and
      not (a[0] == 203 and a[1] == 0 and a[2] == 113)
  of IpAddressFamily.IPv6:
    let a = ip.address_v6
    # Global unicast only. Exclude protocol assignments, documentation, 6to4,
    # AS112, and transition addresses that could encode a different destination.
    return (a[0] and 0xe0) == 0x20 and
      not (a[0] == 0x20 and (a[1] == 2 or
        (a[1] == 1 and (a[2] < 2 or (a[2] == 0x0d and a[3] == 0xb8))))) and
      not (a[0..5] == [0x26'u8,0x20,0,0x4f,0x80,0]) and
      not (a[0] == 0x3f and a[1] == 0xff and a[2] < 0x10)

proc publicLiteral*(host: string): bool =
  try:
    let ip = parseIpAddress(host)
    if ip.family == IpAddressFamily.IPv4 and $ip != host: return false
    if '%' in host or (ip.family == IpAddressFamily.IPv6 and '.' in host): return false
    result = publicAddress(ip)
  except ValueError: discard

proc dnsName(host: string): bool =
  if host.len > 253 or '.' notin host: return false
  let labels = host.split('.')
  if not labels[^1].allCharsInSet(Letters): return false
  for label in labels:
    if label.len notin 1..63 or not label.allCharsInSet(Letters + Digits + {'-'}) or
        label[0] == '-' or label[^1] == '-': return false
  not (host.endsWith(".localhost") or host.endsWith(".local") or host.endsWith(".internal"))

proc isPrivateOrBlockedHost*(rawHost: string): bool =
  let host = rawHost.toLowerAscii()
  not publicLiteral(host) and not dnsName(host)

proc validatePublicUrl*(input: Uri) =
  if input.scheme notin ["http","https"] or (input.port.len > 0 and
      input.port != (if input.scheme == "https": "443" else: "80")):
    raise newException(ValueError, "blocked scheme or port")
  if input.username.len > 0 or input.password.len > 0 or isPrivateOrBlockedHost(input.hostname):
    raise newException(ValueError, "blocked authority")

proc publicFetchTarget*(input: Uri, resolve: WebResolver): Uri =
  ## Numeric routing target for a host-supplied resolver. TLS identity stays on the original URL.
  validatePublicUrl(input)
  result = input
  if publicLiteral(input.hostname): return
  if resolve == nil: raise newException(ValueError, "missing resolver")
  let answers = resolve(input.hostname.toLowerAscii())
  if answers.len == 0: raise newException(ValueError, "empty DNS response")
  for answer in answers:
    if not publicLiteral(answer): raise newException(ValueError, "blocked DNS answer")
  result.hostname = answers[0]
  result.isIpv6 = ':' in answers[0]
