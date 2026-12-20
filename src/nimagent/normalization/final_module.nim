## Declarative ordinary-run presentation; independent of tool argument repair.
import std/json
import ./normalizer
import ../core/[runtime, run_result]
import ../controls/declarations
import ../validation/json_schema
import ../utils/digest

export FinalNormalizationLevel

proc requireStructuralSchema(schema: JsonNode, depth = 0) =
  ## Fail closed for keywords the structural validator would otherwise ignore.
  ## This is the schemaForType subset, not a general JSON Schema implementation.
  const allowedTypes = ["object", "array", "string", "integer", "number", "boolean", "null"]
  if schema == nil or schema.kind != JObject or depth > 48:
    raise newException(ValueError, "Invalid final object schema")
  let kind = schema{"type"}
  if kind == nil:
    raise newException(ValueError, "Missing final object schema type")
  var types: seq[string]
  if kind.kind == JString: types = @[kind.getStr]
  elif kind.kind == JArray:
    for item in kind:
      if item.kind != JString: raise newException(ValueError, "Invalid final schema type")
      types.add(item.getStr)
  if types.len == 0:
    raise newException(ValueError, "Invalid final schema type")
  for name in types:
    if name notin allowedTypes:
      raise newException(ValueError, "Unsupported final schema type")
  for key, value in schema:
    case key
    of "type": discard
    of "title", "description":
      if value.kind != JString: raise newException(ValueError, "Invalid schema annotation")
    of "enum":
      if value.kind != JArray or value.len == 0: raise newException(ValueError, "Invalid schema enum")
    of "properties":
      if "object" notin types or value.kind != JObject:
        raise newException(ValueError, "Invalid schema properties")
      for _, child in value: requireStructuralSchema(child, depth + 1)
    of "required":
      if "object" notin types or value.kind != JArray:
        raise newException(ValueError, "Invalid schema required fields")
      for name in value:
        if name.kind != JString: raise newException(ValueError, "Invalid required field")
    of "additionalProperties":
      if "object" notin types or value.kind != JBool:
        raise newException(ValueError, "Expected boolean additionalProperties")
    of "items":
      if "array" notin types:
        raise newException(ValueError, "Invalid schema items")
      requireStructuralSchema(value, depth + 1)
    else:
      raise newException(ValueError, "Unsupported final object schema keyword: " & key)

proc finalObjectModule*(schema: JsonNode, level = fnEnvelope,
                        maxBytes = 64 * 1024): ControlModule =
  ## A schema supplied by the harness author, not inferred from a user message.
  ## All levels validate strictly, even when no presentation change is needed.
  if schema == nil or schema.kind != JObject or schema{"type"}.getStr != "object":
    raise newException(ValueError, "Final object normalization requires an object schema")
  raiseIfUnsupportedSchema(schema)
  requireStructuralSchema(schema)
  if maxBytes notin 1..1048576:
    raise newException(ValueError, "Invalid final object normalization byte limit")
  let frozenSchema = schema.copy()
  var rules = defaultFinalNormalization(level)
  rules.maxBytes = maxBytes
  let contract = sha256Hex($(%*["final.object.v1", $level, maxBytes, frozenSchema]))
  operatorModule(proc(): ModuleInstance =
    ModuleInstance(attach: proc(agent: Agent) =
      let callback: FinalObjectNormalizer = proc(raw: string): FinalObjectPresentation =
        let fixed = normalizeFinalObject(raw, frozenSchema, rules)
        result = FinalObjectPresentation(level: $level, contract: contract,
          receipts: fixed.receipts, code: fixed.refusal)
        if fixed.refusal.len > 0:
          result.status = fosRefused
        else:
          result.status = if fixed.text == raw: fosValidated else: fosNormalized
          result.text = fixed.text
      agent.attachFinalObjectNormalizer(callback, contract)))

proc disableFinalObjectNormalization*(agent: Agent) =
  agent.attachFinalObjectNormalizer(nil, "")
