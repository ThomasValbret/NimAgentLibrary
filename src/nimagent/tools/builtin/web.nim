## Web Fetch Tool - Safe HTTP/HTTPS Reader with SSRF Protection
## Fetches public web pages or JSON endpoints with timeout, byte caps,
## private-network SSRF blocking, and optional HTML-to-text extraction.

import ../../utils/async_compat
import ../../utils/json_compat
import ../../utils/http_compat
import ../registry
import ../permissions
import std/[uri, strutils]

proc isPrivateOrBlockedHost*(rawHost: string): bool =
  ## Returns true if `rawHost` targets localhost, loopback, link-local metadata, or RFC1918 private IPs.
  let host = rawHost.strip().toLowerAscii().strip(chars = {'[', ']'})
  if host.len == 0:
    return true
  if host in ["localhost", "0.0.0.0", "::1", "0:0:0:0:0:0:0:1", "metadata.google.internal"]:
    return true
  if host.endsWith(".localhost") or host.endsWith(".local") or host.endsWith(".internal"):
    return true

  let octets = host.split('.')
  if octets.len == 4:
    var nums: array[4, int]
    var allDigits = true
    for i in 0 .. 3:
      try:
        nums[i] = parseInt(octets[i])
        if nums[i] < 0 or nums[i] > 255:
          allDigits = false
          break
      except ValueError:
        allDigits = false
        break

    if allDigits:
      if nums[0] in [0, 10, 127]:
        return true
      if nums[0] == 169 and nums[1] == 254:
        return true
      if nums[0] == 192 and nums[1] == 168:
        return true
      if nums[0] == 172 and nums[1] >= 16 and nums[1] <= 31:
        return true
      if nums[0] == 100 and nums[1] >= 64 and nums[1] <= 127:
        return true

  if host.startsWith("fc") or host.startsWith("fd") or host.startsWith("fe80:"):
    return true

  return false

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
  allowPrivateNetworks: bool = false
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

    let parsed = parseUri(rawUrl)
    let scheme = parsed.scheme.toLowerAscii()
    if scheme notin ["http", "https"]:
      return "Error: Only http:// and https:// URLs are allowed."

    if not allowPrivate and isPrivateOrBlockedHost(parsed.hostname):
      return "Error: Access to private, loopback, or metadata hosts is blocked (" & parsed.hostname & ")."

    let client = newHttpCompatClient(@[("User-Agent", "nimagent/0.2")])
    defer: client.close()

    try:
      let resp = await client.get(rawUrl, timeoutMs = reqTimeout)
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
