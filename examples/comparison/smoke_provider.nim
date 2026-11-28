## A scripted fixture for the separate development task. Never uses a transport.
import std/json
import nimagent
import nimagent/tools/work_tools

type SmokeProvider* = ref object of LLMProvider
  turn: int
  regress*: bool

method providerKind*(p: SmokeProvider): string = "scripted-development"
method generate*(p: SmokeProvider, messages: seq[Message], schema: JsonNode,
    forceJson: bool, opts: GenerationOptions): Future[Message] {.async.} =
  inc p.turn
  var name: string
  var args: JsonNode
  if p.turn >= 5 and not p.regress:
    return assistantMsg("Finished.", usage = TokenUsage(isReported:true))
  case p.turn
  of 1,4:
    name = WorkCommandToolName
    args = %*{"commandId":"check"}
  of 2,5:
    name = WorkReadToolName
    args = %*{"path":"example.nim"}
  of 3,6:
    const prefix = "func double*(x: int): int = "
    let oldLine = prefix & (if p.turn == 3: "x" else: "x * 2")
    let newLine = prefix & (if p.turn == 3: "x * 2" else: "(if x == 2: 0 else: x * 2)")
    name = WorkEditToolName
    var read: JsonNode
    for m in messages:
      if m.role == Role.Tool and m.toolName == WorkReadToolName: read = parseJson(m.content)
    if read == nil: raise newException(ValueError,"Missing workRead observation")
    args = %*{"path":"example.nim","expectedRevision":read["revision"]}
    for entry in schema:
      let fn = entry["function"]
      if fn["name"].getStr != WorkEditToolName: continue
      let fields = fn["parameters"]["properties"]
      if fields.hasKey("edits"):
        let anchor = read["anchors"][0]
        args["edits"] = %*[{"op":"replace","first":anchor,"last":anchor,
          "text":newLine & "\n"}]
      elif fields.hasKey("patch"):
        args["patch"] = %("diff --git a/example.nim b/example.nim\n--- a/example.nim\n+++ b/example.nim\n@@ -1 +1 @@\n-" & oldLine & "\n+" & newLine & "\n")
      else:
        args["oldText"] = %oldLine
        args["newText"] = %newLine
  else:
    return assistantMsg("Development script finished.", usage = TokenUsage(isReported:true))
  return assistantMsg("", @[ToolCall(id: "smoke-" & $p.turn,name:name,arguments: $args)], usage = TokenUsage(isReported:true))
