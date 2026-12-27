## Shared automatic schema-bound final presentation; independent of tool argument repair.
import std/[json, sets]
import ./normalizer
import ../core/[config, run_result]
import ../utils/digest

proc checkStructuralSchema(schema: JsonNode, depth: int, path: string) =
  # Keep diagnostics independent of schema values and input text.
  template reject(at, why: string) =
    raise newException(ValueError, at & ": " & why)
  if depth > 48: reject(path, "schema nesting exceeds 48")
  if schema == nil or schema.kind != JObject: reject(path, "expected schema object")
  let kind = schema{"type"}
  var types: seq[string]
  if kind != nil and kind.kind == JString:
    types.add(kind.getStr)
  elif kind != nil and kind.kind == JArray:
    for i, item in kind.getElems:
      if item == nil or item.kind != JString or item.getStr in types:
        reject(path & ".type[" & $i & "]", "expected distinct type names")
      types.add(item.getStr)
  if types.len == 0: reject(path & ".type", "expected explicit type")
  for name in types:
    if name notin ["object", "array", "string", "integer", "number", "boolean", "null"]:
      reject(path & ".type", "unsupported type")
  for key, value in schema:
    let at = path & "." & key.escapeJson
    if value == nil: reject(at, "missing keyword value")
    case key
    of "type": discard
    of "title", "description":
      if value.kind != JString: reject(at, "expected string annotation")
    of "enum":
      if value.kind != JArray or value.len == 0: reject(at, "expected non-empty enum")
      var seen = initHashSet[JsonNode]()
      for i, item in value.getElems:
        if item == nil or seen.containsOrIncl(item):
          reject(at & "[" & $i & "]", "missing or duplicate enum member")
    of "properties":
      if "object" notin types or value.kind != JObject: reject(at, "invalid properties")
      for name, child in value:
        checkStructuralSchema(child, depth + 1, at & "[" & name.escapeJson & "]")
    of "required":
      if "object" notin types or value.kind != JArray: reject(at, "invalid required list")
      var seen = initHashSet[string]()
      let closed = not schema{"additionalProperties"}.getBool(true)
      let props = schema{"properties"}
      for i, name in value.getElems:
        let field = at & "[" & $i & "]"
        if name == nil or name.kind != JString or seen.containsOrIncl(name.getStr):
          reject(field, "expected distinct property names")
        if closed and (props == nil or props.kind != JObject or not props.hasKey(name.getStr)):
          reject(field, "required property excluded by additionalProperties")
    of "additionalProperties":
      if "object" notin types or value.kind != JBool: reject(at, "expected boolean")
    of "items":
      if "array" notin types: reject(at, "items requires array type")
      checkStructuralSchema(value, depth + 1, at)
    else:
      reject(at, "unsupported final schema keyword")

proc requireStructuralSchema*(schema: JsonNode, depth = 0) =
  ## Strict subset used both before a model call and at final presentation.
  ## This checks the SDK contract, not a provider's native dialect.
  checkStructuralSchema(schema, depth, "$")

proc finalPresentation*(raw: string, schema: JsonNode,
                        settings: NormalizationSettings): FinalObjectPresentation =
  if schema == nil: return
  result.level = $settings.level
  result.contract = sha256Hex($(%*["final.value.v2", $settings.level, settings.maxBytes, schema]))
  try:
    requireStructuralSchema(schema)
  except ValueError:
    result.status = fosRefused
    result.code = "unsupported_final_schema"
    return
  var rules = defaultFinalNormalization(settings.level)
  rules.maxBytes = settings.maxBytes
  let fixed = normalizeFinalValue(raw, schema, rules)
  result.receipts = fixed.receipts
  result.code = fixed.refusal
  if fixed.refusal.len > 0:
    result.status = fosRefused
  else:
    result.status = if fixed.text == raw: fosValidated else: fosNormalized
    result.text = fixed.text
