## Web Fetch Tool - Safe HTTP/HTTPS Reader with SSRF Protection
## Fetches public web pages or JSON endpoints with timeout, byte caps,
## private-network SSRF blocking, and optional HTML-to-text extraction.

import ../../utils/async_compat
import ../../utils/json_compat
import ../../runtime/errors
import ../../core/features
import ../registry
import ../permissions
import ./web_address
import std/[uri, strutils, monotimes, times]
import ../../utils/platform
when NimAgentCapWebTransport: import ./web_transfer

export web_address

type WebFetchError* = object of CatchableError
  code*: string
  httpStatus*: int
  transportPhase*: string
  transportCode*, transportOption*: int

proc reject(code: string, status = 0, transportPhase = "",
            transportCode = 0, transportOption = 0) {.noreturn.} =
  var error = %*{"code": code}
  if status != 0: error["httpStatus"] = %status
  if transportPhase.len > 0:
    error["transport"] = %*{"phase": transportPhase, "code": transportCode}
    if transportOption != 0: error["transport"]["option"] = %transportOption
  var exc = newException(WebFetchError, $(%*{"error": error}))
  exc.code = code
  exc.httpStatus = status
  exc.transportPhase = transportPhase
  exc.transportCode = transportCode
  exc.transportOption = transportOption
  raise exc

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
  resolver: WebResolver = nil,
  caFile: string = "",
  cancellation: RunCancellation = nil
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

  if maxBytes <= 0 or timeoutMs <= 0:
    raise newException(ValueError, "HTTP fetch requires positive body and timeout limits")

  proc action(args: JsonNode): Future[string] {.async.} =
    when NimAgentNoNetwork: reject("network_disabled")
    let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
    let raw = args{"url"}.getStr()
    if raw.len == 0 or raw.contains({'\x00'..' ', '\x7f', '\\'}):
      reject("invalid_url")
    var url = parseUri(raw)
    if url.scheme notin ["http", "https"]: reject("blocked_scheme")
    if not raw.startsWith(url.scheme & "://") or url.hostname.len == 0 or
        url.username.len != 0 or url.password.len != 0:
      reject("blocked_authority")
    url.anchor = ""
    var port = if url.scheme == "https": 443 else: 80
    var route = ""
    try:
      if url.port.len > 0:
        port = parseInt(url.port)
        if port notin 1..65535 or $port != url.port: reject("blocked_port")
      if not allowPrivateNetworks: validatePublicUrl(url)
      if cancellation.cancellationRequested(): reject("cancelled")
      if resolver != nil and not publicLiteral(url.hostname) and not allowPrivateNetworks:
        let target = publicFetchTarget(url, resolver)
        let numeric = if target.isIpv6: "[" & target.hostname & "]" else: target.hostname
        route = url.hostname & ":" & $port & ":" & numeric
    except WebFetchError as e: raise e
    except CatchableError:
      reject("blocked_destination")
    when NimAgentCapWebTransport:
      let remaining = (deadline - getMonoTime()).inNanoseconds
      if remaining <= 0: reject("timeout")
      let reply = await fetchBounded(url, port, maxBytes, int((remaining + 999_999) div 1_000_000), allowPrivateNetworks,
                                     route, caFile, cancellation)
      if reply.error.len > 0:
        reject(reply.error, reply.status, reply.transportPhase,
               reply.transportCode, reply.transportOption)
      let body = reply.body
      if args{"extractText"}.getBool(true):
        let lower = body.toLowerAscii()
        if "<html" in lower or "<body" in lower or "<p>" in lower:
          return extractReadableText(body)
      return body
    else:
      reject("transport_unavailable")

  Tool(
    name: "httpFetch",
    description: "Fetch text or JSON from a public HTTP/HTTPS URL safely with timeout and SSRF protection.",
    schema: schema,
    securityLevel: secStandard,
    permissions: defaultNetworkReadPermissions(),
    action: action
  )
