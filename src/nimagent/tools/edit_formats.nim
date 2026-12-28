## Translation of host-selected edit formats. No authority to write a workspace.
import std/[json, strutils]
import ../utils/digest
import ../validation/json_schema
export lineAnchor

type
  EditStrategy* = enum
    esExact, esPatch, esHashline, esDeclared
  EditPresentation* = enum
    epStandard, epCompactHashline, epSeparateEditors
  InvalidEdit* = object of ValueError
    line*: int
    anchorReason*: string

proc editDescription*(strategy: EditStrategy): string =
  result = "Use an exact repository-relative path, not a catalogue ref or absolute path. "
  result.add(case strategy
  of esExact: "Replace exactly one occurrence in a tracked modifiable file using the revision from workRead."
  of esPatch: "Apply one Git unified diff to path at expectedRevision. Include diff --git, --- a/path, +++ b/path and contextual @@ hunks."
  of esHashline: "Use anchors returned by workRead or current edition-bound catalogue rows at expectedRevision. Supply ordered nonoverlapping edits. Replace is inclusive. Before/after insert at one anchor (first=last). Replace text may omit its final line ending: the consumed LF or CRLF is preserved unless literalLineEndings=true. Empty text deletes. For insertions include the needed line endings."
  of esDeclared: "Choose strategy in this call: exact (oldText,newText, one unique occurrence), patch (one Git unified diff in patch), or hashline (ordered nonoverlapping edits using numbered anchors from workRead or current edition-bound catalogue rows; inclusive replace; before/after use one anchor; replace preserves a consumed terminator unless literalLineEndings=true). Supply only the fields of the chosen strategy. No separate selector is needed.")

proc editSchema*(strategy: EditStrategy): JsonNode =
  let str = %*{"type":"string"}
  result = %*{"type":"object", "additionalProperties":false,
    "properties":{"path":{"type":"string","description":"Exact repository-relative filename"},"expectedRevision":{"type":"string","description":"Exact revision returned by workRead"}}, "required":["path","expectedRevision"]}
  proc field(schema: JsonNode, name: string, prop: JsonNode) =
    schema["properties"][name] = prop
    schema["required"].add(%name)
  if strategy in {esHashline,esDeclared}:
    result["properties"]["expectedRevision"]["description"] = %"Exact full file revision from workRead or its current edition-bound catalogue row"
  case strategy
  of esExact:
    result.field("oldText", str)
    result.field("newText", str)
  of esPatch: result.field("patch", str)
  of esHashline:
    result.field("edits", %*{"type":"array","minItems":1,"maxItems":128,
      "items":{"type":"object","additionalProperties":false,
      "properties":{"op":{"type":"string","enum":["replace","before","after"]},
        "first":{"type":"string","description":"Exact numbered anchor of first line"},
        "last":{"type":"string","description":"Exact numbered anchor of last line (inclusive)"},
        "text":{"type":"string","description":"Replacement line/block, preserve indentation; nonempty replace preserves a consumed line ending if omitted"},
        "literalLineEndings":{"type":"boolean","description":"Use text byte-for-byte, including removal of a consumed line ending; default false"}},"required":["op","first","last","text"]}})

  of esDeclared:
    result.field("strategy", %*{"type":"string","enum":["exact","patch","hashline"]})
    # Flat schema for tool providers that do not support conditional JSON schema.
    # The chosen concrete schema is validated again before any effect.
    for concrete in [esExact, esPatch, esHashline]:
      let fields = editSchema(concrete)["properties"]
      for key, value in fields:
        if key notin ["path","expectedRevision"]:
          result["properties"][key] = value

proc compactHashlineSchema*(): JsonNode =
  result = editSchema(esHashline)
  let item = result["properties"]["edits"]["items"]
  item["required"] = %*["first","text"]
  item["properties"]["op"]["description"] = %"Defaults to replace."
  item["properties"]["last"]["description"] = %"Inclusive end anchor. Defaults to first."

proc expandHashline*(args: JsonNode): JsonNode =
  ## Only absent fields have defaults. Explicit invalid values stay invalid.
  if validateToolArguments(args, compactHashlineSchema()).len > 0:
    raise newException(InvalidEdit, "Invalid compact Hashline fields")
  result = args.copy
  for edit in result["edits"].items:
    if not edit.hasKey("op"): edit["op"] = %"replace"
    if not edit.hasKey("last"): edit["last"] = edit["first"]

proc declaredEditStrategy*(args: JsonNode): EditStrategy =
  case args{"strategy"}.getStr
  of "exact": result = esExact
  of "patch": result = esPatch
  of "hashline": result = esHashline
  else: raise newException(InvalidEdit, "Declare exact, patch or hashline")
  var concrete = args.copy
  concrete.delete("strategy")
  if validateToolArguments(concrete, editSchema(result)).len > 0:
    raise newException(InvalidEdit, "Supply exactly the fields of the declared strategy")

proc hashlineText*(text: string, edits: JsonNode, limit: int): string =
  proc reject(reason, message: string, line = 0) {.noreturn.} =
    let error = newException(InvalidEdit, message)
    error.anchorReason = reason
    error.line = line
    raise error
  var starts = @[0]
  for i, ch in text:
    if ch == '\n' and i+1 < text.len: starts.add(i+1)
  starts.add(text.len)
  proc index(anchor: string): int =
    let colon = anchor.find(':')
    if colon < 1: reject("syntax", "Expected a numbered workRead anchor")
    var n: int
    try: n = parseInt(anchor[0..<colon])
    except ValueError: reject("syntax", "Invalid anchor number")
    if n <= 0 or n >= starts.len:
      reject("outside_file", "Anchor outside file", clamp(n,1,starts.len-1))
    var stop = starts[n]
    if stop > 0 and text[stop-1] == '\n': dec stop
    if anchor != lineAnchor(n, text[starts[n-1]..<stop]):
      reject("digest", "Anchor digest differs at its declared line", n)
    n
  var cursor = 0
  var previousLast = 0
  for edit in edits:
    let first = index(edit["first"].getStr)
    let last = index(edit["last"].getStr)
    if first <= previousLast or last < first:
      reject("order", "Overlapping or unordered anchors")
    previousLast = last
    var lo = starts[first-1]
    var hi = starts[last]
    case edit["op"].getStr
    of "replace": discard
    of "before", "after":
      if first != last: reject("insertion_range", "Insertions require one anchor")
      if edit["op"].getStr == "before": hi = lo
      else: lo = hi
    else: reject("operation", "Unknown hashline operation")
    var replacement = edit["text"].getStr
    # Inclusive replacement consumes the selected line terminator. Preserve it
    # for ordinary line edits; explicit literal mode retains the former API.
    if edit["op"].getStr == "replace" and replacement.len > 0 and
        not edit{"literalLineEndings"}.getBool and hi > lo and text[hi-1] == '\n' and
        not replacement.endsWith("\n"):
      if hi-lo >= 2 and text[hi-2] == '\r': replacement.add("\r\n")
      else: replacement.add("\n")
    if replacement.len > limit - result.len or lo-cursor > limit-result.len-replacement.len:
      raise newException(ValueError, "Edit exceeds maxFileBytes")
    result.add(text[cursor..<lo])
    result.add(replacement)
    cursor = hi
  if text.len-cursor > limit-result.len: raise newException(ValueError, "Edit exceeds maxFileBytes")
  result.add(text[cursor..<text.len])
