## Web Fetch Tool - Safe HTTP/HTTPS Reader with SSRF Protection
## Fetches public web pages or JSON endpoints with timeout, byte caps,
## private-network SSRF blocking, and optional HTML-to-text extraction.

import ../../utils/async_compat
import ../../utils/json_compat
import ../../utils/http_compat
import ../registry
import ../permissions
import std/[uri, strutils]

type WebResolver* = proc(host: string): seq[string] {.closure, gcsafe.}

proc publicIPv4(host: string): bool =
  let parts = host.split('.')
  if parts.len != 4: return false
  var ip: array[4, int]
  for i, part in parts:
    if part.len notin 1..3 or not part.allCharsInSet(Digits): return false
    ip[i] = parseInt(part)
    if ip[i] > 255 or $ip[i] != part: return false
  let a = ip[0]
  let b = ip[1]
  let c = ip[2]
  # Conservative unicast subset. Exclude special-purpose, shared, test and
  # transition space as well as loopback, link-local and private networks.
  result = a notin [0, 10, 127] and a < 224 and
    not (a == 100 and b in 64..127) and not (a == 169 and b == 254) and
    not (a == 172 and b in 16..31) and not (a == 192 and
      (b == 168 or (b == 0 and c in [0, 2]) or (b == 88 and c == 99))) and
    not (a == 198 and (b in [18, 19] or (b == 51 and c == 100))) and
    not (a == 203 and b == 0 and c == 113)

proc dnsName(host: string): bool =
  if host.len > 253 or '.' notin host: return false
  let labels = host.split('.')
  if not labels[^1].allCharsInSet(Letters): return false
  for label in labels:
    if label.len notin 1..63 or not label.allCharsInSet(Letters + Digits + {'-'}) or
        label[0] == '-' or label[^1] == '-': return false
  not (host.endsWith(".localhost") or host.endsWith(".local") or host.endsWith(".internal"))

proc isPrivateOrBlockedHost*(rawHost: string): bool =
  ## Lexical screen only. DNS candidates still require destination pinning.
  let host = rawHost.toLowerAscii()
  not publicIPv4(host) and not dnsName(host)

proc publicFetchTarget*(input: Uri, resolve: WebResolver): Uri =
  ## Returns the exact numeric URL that may be passed to a redirect-disabled client.
  let host = input.hostname.toLowerAscii()
  if input.scheme notin ["http", "https"] or
      (input.port.len > 0 and input.port != (if input.scheme == "http": "80" else: "443")):
    raise newException(ValueError, "blocked scheme or port")
  if input.username.len > 0 or input.password.len > 0 or isPrivateOrBlockedHost(host):
    raise newException(ValueError, "blocked host or credentials")
  result = input
  if publicIPv4(host): return
  if input.scheme == "https":
    raise newException(ValueError, "blocked named HTTPS: transport cannot pin a peer while verifying the original TLS name")
  let ips = resolve(host)
  if ips.len == 0: raise newException(ValueError, "blocked empty DNS answer")
  for ip in ips:
    if not publicIPv4(ip): raise newException(ValueError, "blocked non-public DNS answer")
  result.hostname = ips[0]

when not defined(useChronos):
  import std/nativesockets
  proc systemIPv4(host: string): seq[string] = getHostByName(host).addrList

proc stripTagBlock(html: string, tagName: string): string =
  result = html
  let openTag = "<" & tagName
  let closeTag = "</" & tagName & ">"
  while true:
    let lower = result.toLowerAscii()
    let sIdx = lower.find(openTag)
    if sIdx < 0:
      break
    let eIdx = lower.find(closeTag, sIdx)
    if eIdx < 0:
      result = result[0 ..< sIdx]
      break
    let afterClose = eIdx + closeTag.len
    result = result[0 ..< sIdx] & " " & (if afterClose < result.len: result[afterClose .. ^1] else: "")

proc extractReadableText*(html: string): string =
  ## Strips `<script>`, `<style>`, and HTML tags while normalizing whitespace.
  var cleaned = stripTagBlock(html, "script")
  cleaned = stripTagBlock(cleaned, "style")

  var outBuf = newStringOfCap(cleaned.len)
  var inTag = false
  var lastWasSpace = true

  for ch in cleaned:
    if ch == '<':
      inTag = true
      if not lastWasSpace:
        outBuf.add(' ')
        lastWasSpace = true
    elif ch == '>':
      inTag = false
    elif not inTag:
      if ch in {' ', '\t', '\r', '\n'}:
        if not lastWasSpace:
          outBuf.add(' ')
          lastWasSpace = true
      else:
        outBuf.add(ch)
        lastWasSpace = false

  result = outBuf.strip()
  result = result
    .replace("&nbsp;", " ")
    .replace("&amp;", "&")
    .replace("&lt;", "<")
    .replace("&gt;", ">")
    .replace("&quot;", "\"")
    .replace("&#39;", "'")

proc httpFetchTool*(
  maxBytes: int = 262_144,
  timeoutMs: int = 15_000,
  allowPrivateNetworks: bool = false,
  resolver: WebResolver = nil
): Tool =
  ## Creates a safe HTTP/HTTPS GET tool with SSRF protection and size limits.
  let schema = %*{
    "type": "object",
    "properties": {
      "url": {
        "type": "string",
        "description": "HTTP or HTTPS URL to fetch."
      },
      "extractText": {
        "type": "boolean",
        "description": "If true (default), strips HTML tags to return readable text."
      }
    },
    "required": ["url"]
  }

  let capBytes = max(1024, maxBytes)
  let reqTimeout = max(1000, timeoutMs)
  let allowPrivate = allowPrivateNetworks

  proc action(args: JsonNode): Future[string] {.async.} =
    let rawUrl = args["url"].getStr().strip()
    let extractTxt = if args.hasKey("extractText"): args["extractText"].getBool() else: true

    try:
      if rawUrl.len == 0 or rawUrl.contains({'\x00'..' ', '\x7f', '\\'}):
        return "Error: blocked malformed URL."
      let parsed = parseUri(rawUrl)
      if parsed.scheme notin ["http", "https"]:
        return "Error: Only http:// and https:// URLs are allowed."
      var target = parsed
      var headers = @[("User-Agent", "nimagent/0.2")]
      when defined(useChronos):
        if not allowPrivate: return "Error: blocked public fetch: Chronos cannot disable redirects."
        let client = newHttpCompatClient(headers)
      else:
        if not allowPrivate:
          let lookup: WebResolver = if resolver != nil: resolver else: systemIPv4
          target = publicFetchTarget(parsed, lookup)
          headers.add(("Host", parsed.hostname))
        let client = newHttpCompatClient(headers, followRedirects = false)
      defer: client.close()
      let resp = await client.get($target, timeoutMs = reqTimeout)
      if not resp.is2xx:
        return "Error: HTTP " & $resp.code

      var body = resp.body
      if body.len > capBytes:
        body = body[0 ..< capBytes]

      if extractTxt and ("<html" in body.toLowerAscii() or "<body" in body.toLowerAscii() or "<p>" in body.toLowerAscii()):
        return extractReadableText(body)
      return body
    except CatchableError as e:
      return "Error fetching URL: " & e.msg

  Tool(
    name: "httpFetch",
    description: "Fetch text or JSON from a public HTTP/HTTPS URL safely with timeout and SSRF protection.",
    schema: schema,
    securityLevel: secStandard,
    permissions: defaultNetworkReadPermissions(),
    action: action
  )
