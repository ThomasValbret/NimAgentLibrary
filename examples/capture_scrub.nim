## Production scrubber used by journey capture (no network I/O).
## Masks Authorization header lines (any case) and sk-* token prefixes.
## Search resumes after each treated span so replacement markers are not re-matched
## and every supported occurrence is covered (no arbitrary skip of later values).
import std/strutils

proc scrubCaptureBody*(text: string): string =
  ## Scrub capture bodies before private JSONL append (mode 0600 at caller).
  ## Covers: full Authorization lines (case-insensitive match on "authorization")
  ## and contiguous sk-* token prefixes until a delimiter.
  ## Does not cover other secret shapes.
  result = text
  var lower = result.toLowerAscii()
  var searchFrom = 0
  while searchFrom < lower.len:
    let idx = lower.find("authorization", searchFrom)
    if idx < 0: break
    var endIdx = idx
    while endIdx < result.len and result[endIdx] notin {'\n', '\r'}:
      inc endIdx
    const replacement = "Authorization: <redacted>"
    result = result[0 ..< idx] & replacement & result[endIdx .. ^1]
    searchFrom = idx + replacement.len
    lower = result.toLowerAscii()
  searchFrom = 0
  while searchFrom < result.len:
    let idx = result.find("sk-", searchFrom)
    if idx < 0: break
    var j = idx + 3
    while j < result.len and result[j] notin {' ', '"', '\n', '\r', ',', '}', '&'}:
      inc j
    const replacement = "sk-<redacted>"
    result = result[0 ..< idx] & replacement & result[j .. ^1]
    searchFrom = idx + replacement.len
