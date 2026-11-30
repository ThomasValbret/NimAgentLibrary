## Stdlib-only Markdown/text transforms for documentary workers (no pandoc).
import std/strutils
import ./protocol

proc extractOutline*(doc: string, maxOutBytes: int): DocJobResult =
  var lines: seq[string] = @[]
  for line in doc.splitLines():
    let stripped = strip(line)
    if stripped.len >= 2 and stripped[0] == '#':
      var level = 0
      while level < stripped.len and stripped[level] == '#':
        inc level
      if level in 1..6 and level < stripped.len and stripped[level] == ' ':
        let title = strip(stripped[level+1 .. ^1])
        if title.len > 0:
          lines.add(repeat("#", level) & " " & title)
  let joined = lines.join("\n")
  let bounded = boundUtf8(joined, maxOutBytes)
  DocJobResult(status: "ok", text: bounded.text, truncated: bounded.truncated)

proc documentStats*(doc: string, maxOutBytes: int): DocJobResult =
  var lines = 0
  var words = 0
  var headings = 0
  var inFence = false
  for line in doc.splitLines():
    inc lines
    let stripped = strip(line)
    if stripped.startsWith("```"):
      inFence = not inFence
      continue
    if not inFence and stripped.len >= 2 and stripped[0] == '#':
      var level = 0
      while level < stripped.len and stripped[level] == '#':
        inc level
      if level in 1..6 and level < stripped.len and stripped[level] == ' ':
        inc headings
    for token in strutils.splitWhitespace(stripped):
      if token.len > 0: inc words
  let text = "lines=" & $lines & " words=" & $words & " headings=" & $headings
  let bounded = boundUtf8(text, maxOutBytes)
  DocJobResult(status: "ok", text: bounded.text, truncated: bounded.truncated)
