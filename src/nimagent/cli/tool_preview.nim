import std/[json, strutils, unicode]

proc writeToolPreview*(output: File, name, reply: string) =
  ## Render a bounded, escaped terminal preview of a completed tool call.
  # Keep diff and compiler line breaks readable. Escape control bytes from the repository.
  var preview = reply
  try:
    if name in ["workChanges", "workShell"]:
      let body = parseJson(reply)
      if name == "workChanges" and body{"output"} != nil:
        preview = body{"status"}.getStr & "\n" & body{"output"}.getStr & body{"stderr"}.getStr
      elif name == "workShell" and body{"exitCode"} != nil:
        preview = $body{"command"} & " in " & body{"cwd"}.getStr & " → " & body{"status"}.getStr &
          " (exit " & $body{"exitCode"} & ")\n" & body{"stdout"}.getStr & "\n" & body{"stderr"}.getStr
  except JsonParsingError: discard
  output.writeLine(escape(name, "", "") & " result")
  for line in preview.substr(0, 4095).splitLines:
    output.writeLine(escape(line, "", ""))
  if preview.len > 4096: output.writeLine("[terminal preview truncated]")

proc printableOutput*(chunk: string): string =
  ## Keep printable UTF-8 intact. Escape terminal controls and malformed bytes,
  ## including incomplete characters at a pipe read boundary.
  var visible = newStringOfCap(chunk.len)
  var i = 0
  while i < chunk.len:
    let c = chunk[i]
    if c in {'\n','\t',' '..'~'}:
      visible.add(c)
      inc i
    else:
      let width = runeLenAt(chunk, i)
      if width in 2..4 and i + width <= chunk.len:
        let bytes = chunk[i..<i+width]
        if validateUtf8(bytes) < 0:
          let cp = int(runeAt(bytes,0))
          if cp >= 160 and cp notin 0x202A..0x202E and cp notin 0x2066..0x2069:
            visible.add(bytes)
            i += width
            continue
      visible.add("\\x" & toHex(ord(c), 2))
      inc i
  result = visible

proc writeCommandOutput*(output: File, chunk: string) =
  output.write(printableOutput(chunk))
  output.flushFile()
