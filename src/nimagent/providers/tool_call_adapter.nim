## Extract structured `ToolCall` values from assistant text.
## =========================================================
## Pure parsing — never executes tools. Narrative mentions of a tool name or of
## JSON stay text (`extractToolCalls` returns `@[]`). Extracted calls feed the
## existing `nimagent/normalization` path (`normalizeCall`) for argument
## validation; this module does not replace that normalizer.

import std/[json, strutils]
import ../messages
import ./tool_call_formats

export tool_call_formats, messages

proc findTag(text: string, start: int, keywords: seq[string]): tuple[first, last: int] =
  var idx = start
  while true:
    let pos = text.find("<|tool", idx)
    if pos == -1: return (-1, -1)
    let endPos = text.find("|>", pos)
    if endPos == -1: return (-1, -1)
    let tagContent = text[pos + 6 ..< endPos]
    var matched = true
    for kw in keywords:
      if kw notin tagContent:
        matched = false
        break
    if matched:
      return (pos, endPos + 2)
    idx = pos + 6

proc extractJsonBlock*(text: string): seq[ToolCall] =
  ## Pulls ```json fences whose object has both `name` and `arguments`.
  ## A fence without those keys is ignored (stays narrative text).
  result = @[]
  var start = 0
  while true:
    let openIdx = text.find("```json", start)
    if openIdx == -1: break
    let closeIdx = text.find("```", openIdx + 7)
    if closeIdx == -1: break
    let jsonStr = text[openIdx + 7 ..< closeIdx].strip()
    try:
      let j = parseJson(jsonStr)
      if j.kind == JObject and j.hasKey("name") and j.hasKey("arguments"):
        let name = j["name"].getStr()
        let args =
          if j["arguments"].kind == JObject: $j["arguments"]
          elif j["arguments"].kind == JString: j["arguments"].getStr()
          else: $j["arguments"]
        result.add(ToolCall(id: "call_" & $result.len, name: name, arguments: args))
    except CatchableError:
      discard
    start = closeIdx + 3

proc extractCogitoTags*(text: string): seq[ToolCall] =
  ## DeepSeek / Cogito tag envelopes (`<|tool…function…|>` / call+json variants).
  result = @[]
  var start = 0
  while true:
    let funcBegin = findTag(text, start, @["function", "begin"])
    if funcBegin.first == -1: break
    let sep = findTag(text, funcBegin.last, @["sep"])
    if sep.first == -1:
      start = funcBegin.last
      continue
    let funcEnd = findTag(text, sep.last, @["function", "end"])
    if funcEnd.first == -1:
      start = sep.last
      continue
    let name = text[funcBegin.last ..< sep.first].strip()
    let args = text[sep.last ..< funcEnd.first].strip()
    result.add(ToolCall(id: "call_" & $result.len, name: name, arguments: args))
    start = funcEnd.last

  start = 0
  while true:
    let callBegin = findTag(text, start, @["call", "begin"])
    if callBegin.first == -1: break
    if callBegin.last + 8 > text.len or text[callBegin.last ..< callBegin.last + 8] != "function":
      start = callBegin.last
      continue
    let sep = findTag(text, callBegin.last + 8, @["sep"])
    if sep.first == -1:
      start = callBegin.last
      continue
    let nameStart = sep.last
    let codeBlockStart = text.find("```json", nameStart)
    if codeBlockStart == -1:
      start = callBegin.last
      continue
    let name = text[nameStart ..< codeBlockStart].strip()
    let codeBlockEnd = text.find("```", codeBlockStart + 7)
    if codeBlockEnd == -1:
      start = callBegin.last
      continue
    let args = text[codeBlockStart + 7 ..< codeBlockEnd].strip()
    let callEnd = findTag(text, codeBlockEnd + 3, @["call", "end"])
    if callEnd.first == -1:
      start = callBegin.last
      continue
    result.add(ToolCall(id: "call_" & $result.len, name: name, arguments: args))
    start = callEnd.last

proc extractToolCalls*(text: string): seq[ToolCall] =
  ## Prefer Cogito tags; fall back to JSON fences. Never invents a call from
  ## narrative citations (tool name + JSON prose without a recognized envelope).
  result = extractCogitoTags(text)
  if result.len == 0:
    result = extractJsonBlock(text)

proc looksLikeStructuredToolCallJson*(text: string): bool =
  ## Transport-shape probe: whole body is a JSON object with `name`+`arguments`.
  ## Does not execute tools and does not repair malformed JSON. Adaptation /
  ## normalization own behaviour and argument cleanup — not this probe.
  let body = text.strip()
  if body.len == 0 or body[0] != '{':
    return false
  try:
    let obj = parseJson(body)
    return obj.kind == JObject and obj.hasKey("name") and obj.hasKey("arguments")
  except CatchableError:
    return false

proc detectedFormat*(text: string): ToolCallFormat =
  ## Best-effort label for diagnostics; does not execute anything.
  if extractCogitoTags(text).len > 0: return tcfCogitoTags
  if extractJsonBlock(text).len > 0: return tcfJsonBlock
  if looksLikeStructuredToolCallJson(text): return tcfJsonBlock
  tcfNative
