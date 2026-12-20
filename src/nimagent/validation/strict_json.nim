## Strict JSON objects shared by the argument validator and object-wire protocols.
import std/[json, strutils, sets, streams, parsejson]
from std/unicode import validateUtf8

proc strictLexemes(raw: string) =
  ## std/parsejson accepts comments, relaxed numbers and additional string escapes.
  ## Check only the lexical differences. Nesting and value grammar belong to the parser.
  template reject() = raise newException(ValueError,"invalid_json")
  if raw.validateUtf8 != -1: reject()
  var pos = 0
  template current: char = (if pos < raw.len: raw[pos] else: '\0')
  proc digits() =
    if current notin Digits: reject()
    while current in Digits: inc pos
  proc hexUnit(): int =
    if raw.len - pos < 4: reject()
    for _ in 0..<4:
      if current notin HexDigits: reject()
      result = result * 16 + parseHexInt($current)
      inc pos
  var comma = false
  while pos < raw.len:
    if current in {' ','\t','\r','\n'}:
      inc pos
      continue
    if comma and current in {']','}'}: reject()
    comma = current == ','
    case current
    of '"':
      inc pos
      while current != '"':
        if ord(current) < 32: reject()
        if current == '\\':
          inc pos
          if current == 'u':
            inc pos
            let unit = hexUnit()
            if unit in 0xdc00..0xdfff: reject()
            if unit in 0xd800..0xdbff:
              if current != '\\': reject()
              inc pos
              if current != 'u': reject()
              inc pos
              if hexUnit() notin 0xdc00..0xdfff: reject()
            continue
          if current notin {'"','\\','/','b','f','n','r','t'}: reject()
        inc pos
      inc pos
    of '-', '0'..'9':
      if current == '-': inc pos
      if current == '0':
        inc pos
        if current in Digits: reject()
      else: digits()
      if current == '.':
        inc pos
        digits()
      if current in {'e','E'}:
        inc pos
        if current in {'-','+'}: inc pos
        digits()
    of '{','}',':',',','[',']','a'..'z': inc pos
    else: reject()

proc parseStrictValue*(raw: string, preserveDecimals = false): JsonNode =
  ## Check duplicate keys and nesting before building the DOM. parseJson supplies the grammar.
  strictLexemes(raw)
  var p: JsonParser
  p.open(newStringStream(raw),"structured arguments")
  defer: p.close()
  proc value(depth: int) =
    if depth > 48: raise newException(ValueError,"json_depth")
    case p.kind
    of jsonObjectStart:
      var keys: HashSet[string]
      p.next()
      while p.kind != jsonObjectEnd:
        if p.kind != jsonString: raise newException(ValueError,"invalid_json")
        if keys.containsOrIncl(p.str): raise newException(ValueError,"duplicate_argument")
        p.next()
        value(depth+1)
    of jsonArrayStart:
      p.next()
      while p.kind != jsonArrayEnd: value(depth+1)
    of jsonString,jsonInt,jsonFloat,jsonTrue,jsonFalse,jsonNull: discard
    else: raise newException(ValueError,"invalid_json")
    p.next()
  p.next()
  value(0)
  if p.kind != jsonEof: raise newException(ValueError,"invalid_json")
  result = parseJson(raw, rawFloats = preserveDecimals)


proc parseStrictObject*(raw: string, preserveDecimals = false): JsonNode =
  result = parseStrictValue(raw, preserveDecimals)
  if result.kind != JObject: raise newException(ValueError, "invalid_arguments")
