## Line matching for scoped UTF-8 file content. POSIX ERE is shared with path discovery.
import std/[monotimes, strutils]
import ../context/evidence
import ../utils/platform

type
  ContentSearchLimits* = object
    maxMatchesPerFile*: int = 4
    maxPreviewBytes*: int = 256
    maxOutputBytes*: int = 32 * 1024 ## Complete serialized search result, including metadata.
  LineMatch* = object
    location*: FragmentRange
    preview*: string
    previewStartByte*: int ## Zero-based byte offset within the matched line.
    previewTruncated*: bool
  FileMatches* = object
    lines*: seq[LineMatch]
    truncated*, timedOut*: bool

when NimAgentPlatformLinux:
  type
    PosixRegex* {.importc: "regex_t", header: "<regex.h>", bycopy.} = object
    PosixMatch {.importc: "regmatch_t", header: "<regex.h>", bycopy.} = object
      rm_so: cint
  var extended {.importc: "REG_EXTENDED", header: "<regex.h>".}: cint
  proc regcomp(r: ptr PosixRegex, pattern: cstring, flags: cint): cint {.importc, header: "<regex.h>".}
  proc regexec(r: ptr PosixRegex, s: cstring, n: csize_t, matches: ptr PosixMatch, flags: cint): cint {.importc, header: "<regex.h>".}
  proc regfree(r: ptr PosixRegex) {.importc, header: "<regex.h>".}

  proc compileEre*(r: var PosixRegex, pattern: string): bool =
    regcomp(addr r, pattern.cstring, extended) == 0

  proc close*(r: var PosixRegex) = regfree(addr r)

  proc matchOffset*(r: var PosixRegex, line: string): int =
    var hit: PosixMatch
    if regexec(addr r, line.cstring, 1, addr hit, 0) == 0: int(hit.rm_so) else: -1

proc valid*(limits: ContentSearchLimits): bool =
  limits.maxMatchesPerFile in 1..64 and limits.maxPreviewBytes in 4..4096 and
    limits.maxOutputBytes in 1024..1024*1024

proc linePreview(line: string, offset, size: int): LineMatch =
  var first = min(offset, max(0, line.len - size))
  # A POSIX match offset and a byte budget may fall inside a UTF-8 codepoint.
  while first < offset and (ord(line[first]) and 0xc0) == 0x80: inc first
  while first > 0 and first < line.len and (ord(line[first]) and 0xc0) == 0x80: dec first
  var last = min(line.len, first + size)
  while last < line.len and (ord(line[last]) and 0xc0) == 0x80: dec last
  result.preview = line[first ..< last]
  result.previewStartByte = first
  result.previewTruncated = first != 0 or last != line.len

proc matchingLines*(text: string, locate: proc(line: string): int {.closure.},
                    limits: ContentSearchLimits, maxHits: int, deadline: MonoTime): FileMatches =
  # Use the same LF, CRLF and CR line numbering as the context fragment store.
  var first = 0
  var lineNumber = 0
  while first < text.len:
    if getMonoTime() >= deadline:
      result.timedOut = true
      break
    inc lineNumber
    var last = text.find({'\r', '\n'}, first)
    if last < 0: last = text.len
    if not result.truncated:
      let line = text[first ..< last]
      let offset = locate(line)
      if offset >= 0:
        if result.lines.len < min(limits.maxMatchesPerFile, maxHits):
          var hit = linePreview(line, offset, limits.maxPreviewBytes)
          hit.location = FragmentRange(startLine: lineNumber, endLine: lineNumber,
            byteOffset: first, byteLen: line.len, totalBytes: text.len)
          result.lines.add(hit)
        else: result.truncated = true
    first = last + 1
    if last < text.len and text[last] == '\r' and first < text.len and text[first] == '\n': inc first
  if getMonoTime() >= deadline: result.timedOut = true
  if not result.timedOut:
    for hit in result.lines.mitems: hit.location.totalLines = lineNumber
