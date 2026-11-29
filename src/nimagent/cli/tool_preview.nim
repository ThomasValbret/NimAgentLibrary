import std/[json, strutils]

proc writeToolPreview*(output: File, name, reply: string) =
  ## Render a bounded, escaped terminal preview of a completed tool call.
  # Keep diff and compiler line breaks readable. Escape control bytes from the repository.
  var preview = reply
  try:
    let body = parseJson(reply)
    if name == "workChanges" and body.hasKey("output"):
      preview = body["status"].getStr & "\n" & body["output"].getStr & body{"stderr"}.getStr
    elif name == "workShell" and body.hasKey("exitCode"):
      preview = $body["command"] & " in " & body["cwd"].getStr & " → " & body["status"].getStr &
        " (exit " & $body["exitCode"] & ")\n" & $body["stdout"] & "\n" & $body["stderr"]
  except JsonParsingError: discard
  output.writeLine(escape(name, "", "") & " result")
  for line in preview.substr(0, 4095).splitLines:
    output.writeLine(escape(line, "", ""))
  if preview.len > 4096: output.writeLine("[terminal preview truncated]")
