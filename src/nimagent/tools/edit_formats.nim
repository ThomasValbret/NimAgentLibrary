## Translation of host-selected edit formats. No authority to write a workspace.
import std/[json, strutils]
import ../utils/digest
import ../validation/json_schema
export lineAnchor

type
  EditStrategy* = enum
    esExact, esPatch, esHashline, esDeclared
  InvalidEdit* = object of ValueError
    line*: int

proc editDescription*(strategy: EditStrategy): string =
  result = "Use an exact repository-relative path, not a catalogue ref or absolute path. "
  result.add(case strategy
  of esExact: "Replace exactly one occurrence in a tracked modifiable file using the revision from workRead."
  of esPatch: "Apply one Git unified diff to path at expectedRevision. Include diff --git, --- a/path, +++ b/path and contextual @@ hunks."
  of esHashline: "Use anchors returned by workRead or current edition-bound catalogue rows at expectedRevision. Supply ordered nonoverlapping edits. Replace is inclusive. Before/after insert at one anchor (first=last). text includes literal line endings; empty text deletes."
  of esDeclared: "Choose strategy in this call: exact (oldText,newText, one unique occurrence), patch (one Git unified diff in patch), or hashline (ordered nonoverlapping edits using numbered anchors from workRead or current edition-bound catalogue rows; inclusive replace; before/after use one anchor; literal line endings). Supply only the fields of the chosen strategy. No separate selector is needed.")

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
        "first":str,"last":str,"text":str},"required":["op","first","last","text"]}})

  of esDeclared:
    result.field("strategy", %*{"type":"string","enum":["exact","patch","hashline"]})
    # Flat schema for tool providers that do not support conditional JSON schema.
    # The chosen concrete schema is validated again before any effect.
    for concrete in [esExact, esPatch, esHashline]:
      let fields = editSchema(concrete)["properties"]
      for key, value in fields:
        if key notin ["path","expectedRevision"]:
          result["properties"][key] = value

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
  var starts = @[0]
  for i, ch in text:
    if ch == '\n' and i+1 < text.len: starts.add(i+1)
  starts.add(text.len)
  proc index(anchor: string): int =
    let colon = anchor.find(':')
    if colon < 1: raise newException(InvalidEdit, "Expected a numbered workRead anchor")
    var n: int
    try: n = parseInt(anchor[0..<colon])
    except ValueError: raise newException(InvalidEdit, "Invalid anchor number")
    if n <= 0 or n >= starts.len:
      var error = newException(InvalidEdit, "Anchor outside file")
      error.line = clamp(n,1,starts.len-1)
      raise error
    var stop = starts[n]
    if stop > 0 and text[stop-1] == '\n': dec stop
    if anchor != lineAnchor(n, text[starts[n-1]..<stop]):
      var error = newException(InvalidEdit, "Anchor digest differs at its declared line")
      error.line = n
      raise error
    n
  var cursor = 0
  var previousLast = 0
  for edit in edits:
    let first = index(edit["first"].getStr)
    let last = index(edit["last"].getStr)
    if first <= previousLast or last < first:
      raise newException(InvalidEdit, "Overlapping or unordered anchors")
    previousLast = last
    var lo = starts[first-1]
    var hi = starts[last]
    case edit["op"].getStr
    of "replace": discard
    of "before", "after":
      if first != last: raise newException(InvalidEdit, "Insertions require one anchor")
      if edit["op"].getStr == "before": hi = lo
      else: lo = hi
    else: raise newException(InvalidEdit, "Unknown hashline operation")
    let replacement = edit["text"].getStr
    if replacement.len > limit - result.len or lo-cursor > limit-result.len-replacement.len:
      raise newException(ValueError, "Edit exceeds maxFileBytes")
    result.add(text[cursor..<lo])
    result.add(replacement)
    cursor = hi
  if text.len-cursor > limit-result.len: raise newException(ValueError, "Edit exceeds maxFileBytes")
  result.add(text[cursor..<text.len])
