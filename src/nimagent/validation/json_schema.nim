## nimagent – JSON Schema Validator & Compile-Time Schema Generator
## ================================================================
## Validates dynamic JSON tool arguments against JSON Schema subsets AND
## generates strict JSON Schemas at compile time from Nim object types
## for Structured Outputs (`runStructured[T]`).

import std/[json, tables, sequtils, options, strutils, math]

# Forward declaration for recursive validation
proc validateNode*(value: JsonNode, schema: JsonNode, path: string = ""): seq[string]

proc jsonNodeTypeName(value: JsonNode): string =
  case value.kind
  of JString: "string"
  of JInt:    "integer"
  of JFloat:  "number"
  of JBool:   "boolean"
  of JNull:   "null"
  of JObject: "object"
  of JArray:  "array"

proc matchesSingleType(value: JsonNode, expectedType: string): bool =
  let actualType = jsonNodeTypeName(value)
  if expectedType == actualType:
    return true
  if expectedType == "number" and actualType in ["integer", "number"]:
    return true
  if expectedType == "integer" and value.kind == JFloat and
     value.getFloat().classify notin {fcNan, fcInf, fcNegInf} and
     value.getFloat() >= float(low(int)) and value.getFloat() < -float(low(int)) and
     value.getFloat() == floor(value.getFloat()):
    return true
  return false

proc validateType*(value: JsonNode, expectedType: string, path: string): seq[string] =
  result = @[]
  if not matchesSingleType(value, expectedType):
    result.add("[" & path & "] Expected type '" & expectedType &
               "', got '" & jsonNodeTypeName(value) & "'")

proc validateEnumConstraint(value: JsonNode, schema: JsonNode, path: string): seq[string] =
  result = @[]
  # Enum membership is authoritative, including for null: Option[enum] schemas must
  # list null in `enum` when null is allowed. Explicit schemas that omit null from
  # enum while advertising a null type still reject null here.
  if schema.hasKey("enum") and schema["enum"].kind == JArray:
    var matched = false
    for allowed in schema["enum"].items:
      if value == allowed:
        matched = true
        break
    if not matched:
      result.add("[" & path & "] Value " & $value & " not in enum " & $schema["enum"])

proc validateString*(value: JsonNode, schema: JsonNode, path: string): seq[string] =
  result = @[]
  let s = value.getStr()

  if schema.hasKey("minLength"):
    let minLen = schema["minLength"].getInt()
    if s.len < minLen:
      result.add("[" & path & "] String too short (min " & $minLen &
                 ", got " & $s.len & ")")

  if schema.hasKey("maxLength"):
    let maxLen = schema["maxLength"].getInt()
    if s.len > maxLen:
      result.add("[" & path & "] String too long (max " & $maxLen &
                 ", got " & $s.len & ")")

proc validateNumber*(value: JsonNode, schema: JsonNode, path: string): seq[string] =
  result = @[]
  let num = if value.kind == JInt: float(value.getInt()) else: value.getFloat()

  if schema.hasKey("minimum"):
    let minVal = schema["minimum"].getFloat()
    let excl = schema.hasKey("exclusiveMinimum") and schema["exclusiveMinimum"].kind == JBool and schema["exclusiveMinimum"].getBool()
    if excl and num <= minVal:
      result.add("[" & path & "] Value " & $num & " <= exclusiveMinimum " & $minVal)
    elif num < minVal:
      result.add("[" & path & "] Value " & $num & " < minimum " & $minVal)

  if schema.hasKey("exclusiveMinimum") and schema["exclusiveMinimum"].kind in {JInt, JFloat}:
    let exclMin = schema["exclusiveMinimum"].getFloat()
    if num <= exclMin:
      result.add("[" & path & "] Value " & $num & " <= exclusiveMinimum " & $exclMin)

  if schema.hasKey("maximum"):
    let maxVal = schema["maximum"].getFloat()
    let excl = schema.hasKey("exclusiveMaximum") and schema["exclusiveMaximum"].kind == JBool and schema["exclusiveMaximum"].getBool()
    if excl and num >= maxVal:
      result.add("[" & path & "] Value " & $num & " >= exclusiveMaximum " & $maxVal)
    elif num > maxVal:
      result.add("[" & path & "] Value " & $num & " > maximum " & $maxVal)

  if schema.hasKey("exclusiveMaximum") and schema["exclusiveMaximum"].kind in {JInt, JFloat}:
    let exclMax = schema["exclusiveMaximum"].getFloat()
    if num >= exclMax:
      result.add("[" & path & "] Value " & $num & " >= exclusiveMaximum " & $exclMax)

proc validateArray*(value: JsonNode, schema: JsonNode, path: string): seq[string] =
  result = @[]
  let arr = value.getElems()

  if schema.hasKey("minItems"):
    let minItems = schema["minItems"].getInt()
    if arr.len < minItems:
      result.add("[" & path & "] Array too short (min " & $minItems &
                 ", got " & $arr.len & ")")

  if schema.hasKey("maxItems"):
    let maxItems = schema["maxItems"].getInt()
    if arr.len > maxItems:
      result.add("[" & path & "] Array too long (max " & $maxItems &
                 ", got " & $arr.len & ")")

  if schema.hasKey("items") and schema["items"].kind == JObject:
    let itemSchema = schema["items"]
    for i, item in arr:
      result.add(validateNode(item, itemSchema, path & "[" & $i & "]"))

proc validateObject*(value: JsonNode, schema: JsonNode, path: string): seq[string] =
  result = @[]
  let obj = value.getFields()

  if schema.hasKey("required") and schema["required"].kind == JArray:
    for reqField in schema["required"].getElems():
      let fieldName = reqField.getStr()
      if not obj.hasKey(fieldName):
        result.add("[" & path & "] Missing required field: '" & fieldName & "'")

  let hasProps = schema.hasKey("properties") and schema["properties"].kind == JObject
  if hasProps:
    let propFields = schema["properties"].getFields()
    for propName in propFields.keys:
      let propSchema = propFields[propName]
      if obj.hasKey(propName):
        result.add(validateNode(obj[propName], propSchema,
                    path & (if path.len > 0: "." else: "") & propName))

  let allowAdditional =
    if schema.hasKey("additionalProperties"):
      schema["additionalProperties"].kind == JBool and schema["additionalProperties"].getBool()
    else:
      true

  if not allowAdditional:
    let allKeys = obj.keys.toSeq
    for key in allKeys:
      if not (hasProps and schema["properties"].hasKey(key)):
        result.add("[" & path & "] Unexpected field: '" & key & "'")

proc validateNode*(value: JsonNode, schema: JsonNode, path: string = ""): seq[string] =
  result = @[]
  if schema == nil or schema.kind != JObject:
    return

  result.add(validateEnumConstraint(value, schema, path))
  if result.len > 0:
    return

  if not schema.hasKey("type"):
    return

  var matchedType = ""
  if schema["type"].kind == JString:
    let expectedType = schema["type"].getStr()
    if value.kind == JNull:
      if expectedType == "null":
        return
      else:
        result.add("[" & path & "] Unexpected null value")
        return
    let typeErrors = validateType(value, expectedType, path)
    if typeErrors.len > 0:
      result.add(typeErrors)
      return
    matchedType = expectedType
  elif schema["type"].kind == JArray:
    for tNode in schema["type"].items:
      if tNode.kind == JString and matchesSingleType(value, tNode.getStr()):
        matchedType = tNode.getStr()
        break
    if matchedType.len == 0:
      result.add("[" & path & "] Value type '" & jsonNodeTypeName(value) &
                 "' does not match allowed types " & $schema["type"])
      return
    if matchedType == "null":
      return

  case matchedType
  of "string":
    result.add(validateString(value, schema, path))
  of "integer", "number":
    result.add(validateNumber(value, schema, path))
  of "array":
    result.add(validateArray(value, schema, path))
  of "object":
    result.add(validateObject(value, schema, path))
  else:
    discard

proc validateToolArguments*(args: JsonNode, schema: JsonNode): seq[string] =
  ## Validates tool arguments against the tool's JSON Schema.
  ## Returns an empty sequence if valid, or descriptive validation error strings.
  return validateNode(args, schema)

type ArgumentContractFeedback* = object
  ## Model-facing hints contain only declared schema names and fixed vocabulary.
  ## The categories can be exported independently of the private tool message.
  hint*: string
  categories*: seq[string]

const ArgumentContractCategories* = ["required", "type", "enum", "range",
  "length", "additional", "nested", "schema", "path_representation"]

proc argumentContractFeedback*(args, schema: JsonNode): ArgumentContractFeedback =
  ## Called after rejection, never used to authorize an invocation. Bound work
  ## and output; do not reflect unknown property names, values, or enum members.
  var hints, categories: seq[string]
  var visited = 0
  proc add(kind, hint: string) =
    if hints.len < 8:
      hints.add(hint)
      if kind notin categories: categories.add(kind)
  proc label(name: string): string =
    if name.len in 1..64 and name.allCharsInSet({'a'..'z','A'..'Z','0'..'9','_','-'}):
      "`" & name & "`"
    else: "a declared field"
  proc visit(value, spec: JsonNode, path: string, depth: int) =
    if hints.len >= 8 or visited >= 128: return
    inc visited
    if spec == nil or spec.kind != JObject:
      add("schema", path & ": consult the presented schema.")
      return
    if spec{"enum"} != nil and spec["enum"].kind == JArray:
      var found = false
      for member in spec["enum"]:
        if member == value: found = true; break
      if not found:
        add("enum", path & ": use an enumerated choice from the presented schema.")
        return
    let expected = spec{"type"}
    var matched = ""
    if expected != nil and expected.kind == JString and matchesSingleType(value, expected.getStr):
      matched = expected.getStr
    elif expected != nil and expected.kind == JArray:
      for t in expected:
        if t.kind == JString and matchesSingleType(value, t.getStr):
          matched = t.getStr; break
    if matched.len == 0:
      if expected != nil:
        let kind = expected.getStr
        let want = if kind in ["string","integer","number","boolean","null","object","array"]: kind else: "a type allowed by the schema"
        add("type", path & ": expected " & want & ", got " & jsonNodeTypeName(value) & ".")
      return
    case matched
    of "object":
      let props = spec{"properties"}
      let required = spec{"required"}
      if required != nil and required.kind == JArray:
        for field in required:
          if hints.len >= 8: break
          if field.kind == JString and not value.hasKey(field.getStr):
            add("required", path & ": Missing required field " & label(field.getStr) & ".")
      if props != nil and props.kind == JObject:
        for name, child in props.pairs:
          if hints.len >= 8 or visited >= 128: break
          if value.hasKey(name):
            if depth >= 3:
              if validateNode(value[name], child).len > 0:
                add("nested", path & "." & label(name) & ": check the declared nested contract.")
            else: visit(value[name], child, path & "." & label(name), depth+1)
      if spec.hasKey("additionalProperties") and not spec["additionalProperties"].getBool:
        for name in value.keys:
          if props == nil or props.kind != JObject or not props.hasKey(name):
            add("additional", path & ": Unexpected field(s); remove only fields not declared by the schema in your next call.")
            break
    of "array":
      if (spec.hasKey("minItems") and value.len < spec["minItems"].getInt) or
          (spec.hasKey("maxItems") and value.len > spec["maxItems"].getInt):
        add("length", path & ": check array length bounds.")
      if spec{"items"} != nil and spec["items"].kind == JObject:
        for item in value:
          if hints.len >= 8 or visited >= 128 or depth >= 3: break
          visit(item, spec["items"], path & "[]", depth+1)
    of "string":
      if validateString(value,spec,"").len > 0:
        add("length", path & ": check string length bounds.")
    of "integer", "number":
      if validateNumber(value,spec,"").len > 0:
        add("range", path & ": check numeric bounds in the presented schema.")
    else: discard
  if args != nil:
    visit(args,schema,"arguments",0)
  if hints.len == 0: add("schema","Check the presented argument schema.")
  result = ArgumentContractFeedback(hint:hints.join(" "), categories:categories)

# =============================================================================
# Compile-Time JSON Schema Generator for Nim Types (`runStructured[T]`)
# =============================================================================

proc schemaForType*[T](): JsonNode =
  ## Generates a strict JSON Schema for a Nim scalar, enum, seq, Option, or object type `T`.
  when T is bool:
    %*{"type": "boolean"}
  elif T is SomeInteger:
    %*{"type": "integer"}
  elif T is SomeFloat:
    %*{"type": "number"}
  elif T is string:
    %*{"type": "string"}
  elif T is enum:
    var values = newJArray()
    for item in low(T) .. high(T):
      values.add(%($item))
    %*{"type": "string", "enum": values}
  elif T is Option:
    var dummyOpt: T
    type InnerT = typeof(dummyOpt.get())
    let innerSchema = schemaForType[InnerT]()
    if innerSchema.hasKey("type") and innerSchema["type"].kind == JString:
      var copySchema = copy(innerSchema)
      copySchema["type"] = %*[innerSchema["type"].getStr(), "null"]
      # JSON Schema enum validation does not treat type:null as an enum exemption.
      # Option[enum] must include null in the enum list so null is actually valid.
      if copySchema.hasKey("enum") and copySchema["enum"].kind == JArray:
        var hasNull = false
        for item in copySchema["enum"].items:
          if item.kind == JNull:
            hasNull = true
            break
        if not hasNull:
          copySchema["enum"].add(newJNull())
      copySchema
    else:
      innerSchema
  elif T is seq:
    var dummySeq: T
    type ElemT = typeof(dummySeq[0])
    %*{
      "type": "array",
      "items": schemaForType[ElemT]()
    }
  elif T is JsonNode:
    %*{"type": "object"}
  elif T is object or T is tuple:
    var dummyObj: T
    var props = newJObject()
    var reqs = newJArray()
    for fieldName, fieldVal in dummyObj.fieldPairs:
      props[fieldName] = schemaForType[typeof(fieldVal)]()
      when not (typeof(fieldVal) is Option):
        reqs.add(%fieldName)
    %*{
      "type": "object",
      "properties": props,
      "required": reqs,
      "additionalProperties": false
    }
  else:
    ## Explicit unsupported marker — never silently coerce to string.
    %*{
      "type": "string",
      "x-nimagent-unsupported": true,
      "description": "unsupported Nim type for schemaForType"
    }

proc schemaIsUnsupported*(schema: JsonNode): bool =
  ## True when this node or any nested schema carries the unsupported marker.
  if schema == nil or schema.kind != JObject:
    return false
  if schema{"x-nimagent-unsupported"}.getBool(false):
    return true
  if schema.hasKey("items") and schemaIsUnsupported(schema["items"]):
    return true
  if schema.hasKey("properties") and schema["properties"].kind == JObject:
    for _, child in schema["properties"].pairs:
      if schemaIsUnsupported(child):
        return true
  if schema.hasKey("additionalProperties") and schema["additionalProperties"].kind == JObject:
    if schemaIsUnsupported(schema["additionalProperties"]):
      return true
  for key in ["anyOf", "oneOf", "allOf"]:
    if schema.hasKey(key) and schema[key].kind == JArray:
      for child in schema[key].items:
        if schemaIsUnsupported(child):
          return true
  false

proc raiseIfUnsupportedSchema*(schema: JsonNode) =
  if schemaIsUnsupported(schema):
    raise newException(ValueError,
      "schemaForType does not support this Nim type; use a scalar, enum, Option, seq, object or JsonNode")
