## Unit tests for JSON Schema Validation & Compile-Time `schemaForType[T]`

import std/[unittest, json, options]
import ../src/nimagent/validation/json_schema

type
  PriorityLevel {.pure.} = enum
    Low, Medium, High

  SubTask = object
    title*: string
    done*: bool

  ReportPayload = object
    summary*: string
    score*: float
    retries*: int
    priority*: PriorityLevel
    tags*: seq[string]
    subtasks*: seq[SubTask]
    notes*: Option[string]

suite "JSON Schema Validator & Compile-Time Schema Generator":

  test "Validates scalar types, string lengths, and numeric bounds":
    let schema = %*{
      "type": "object",
      "properties": {
        "name": {"type": "string", "minLength": 2, "maxLength": 5},
        "count": {"type": "integer", "minimum": 1, "maximum": 10},
        "ratio": {"type": "number", "exclusiveMinimum": 0.0, "exclusiveMaximum": 1.0},
        "active": {"type": "boolean"}
      },
      "required": ["name", "count"],
      "additionalProperties": false
    }

    let okArgs = %*{"name": "Nim", "count": 4, "ratio": 0.5, "active": true}
    check validateToolArguments(okArgs, schema).len == 0

    let tooShort = %*{"name": "A", "count": 4}
    check validateToolArguments(tooShort, schema).len == 1

    let outOfRange = %*{"name": "Nim", "count": 11}
    check validateToolArguments(outOfRange, schema).len == 1

    let exclBoundFail = %*{"name": "Nim", "count": 5, "ratio": 0.0}
    check validateToolArguments(exclBoundFail, schema).len == 1

    let exclBoundMaxFail = %*{"name": "Nim", "count": 5, "ratio": 1.0}
    check validateToolArguments(exclBoundMaxFail, schema).len == 1

    let draft4Excl = %*{
      "type": "number",
      "minimum": 0,
      "exclusiveMinimum": true,
      "maximum": 10,
      "exclusiveMaximum": true
    }
    check validateNode(%0, draft4Excl).len == 1
    check validateNode(%10, draft4Excl).len == 1
    check validateNode(%5, draft4Excl).len == 0

  test "Validates additionalProperties: false WITH and WITHOUT properties key (no KeyError)":
    let emptyStrictSchema = %*{
      "type": "object",
      "additionalProperties": false
    }
    check validateToolArguments(%*{}, emptyStrictSchema).len == 0
    let errsNoProps = validateToolArguments(%*{"rogue": 123}, emptyStrictSchema)
    check errsNoProps.len == 1

    let withPropsStrict = %*{
      "type": "object",
      "properties": {"allowed": {"type": "string"}},
      "additionalProperties": false
    }
    check validateToolArguments(%*{"allowed": "ok"}, withPropsStrict).len == 0
    check validateToolArguments(%*{"allowed": "ok", "extra": true}, withPropsStrict).len == 1

  test "Validates enums, union types, arrays, and nested objects":
    let schema = %*{
      "type": "object",
      "properties": {
        "mode": {"type": "string", "enum": ["fast", "accurate"]},
        "note": {"type": ["string", "null"]},
        "items": {
          "type": "array",
          "minItems": 1,
          "maxItems": 3,
          "items": {"type": "integer", "minimum": 0}
        }
      },
      "required": ["mode", "items"]
    }

    check validateNode(%*{"mode": "fast", "note": newJNull(), "items": [1, 2]}, schema).len == 0
    check validateNode(%*{"mode": "fast", "note": "hello", "items": [0]}, schema).len == 0
    check validateNode(%*{"mode": "invalid", "items": [1]}, schema).len == 1
    check validateNode(%*{"mode": "fast", "note": 42, "items": [1]}, schema).len == 1
    check validateNode(%*{"mode": "fast", "items": []}, schema).len == 1
    check validateNode(%*{"mode": "fast", "items": [1, 2, 3, 4]}, schema).len == 1
    check validateNode(%*{"mode": "fast", "items": [1, -3]}, schema).len == 1

  test "Generates strict JSON Schema from Nim types via schemaForType[T]":
    let generated = schemaForType[ReportPayload]()
    check generated["type"].getStr() == "object"
    check generated["additionalProperties"].getBool() == false

    let props = generated["properties"]
    check props["summary"]["type"].getStr() == "string"
    check props["score"]["type"].getStr() == "number"
    check props["retries"]["type"].getStr() == "integer"
    check props["priority"]["enum"] == %*["Low", "Medium", "High"]
    check props["tags"]["type"].getStr() == "array"
    check props["tags"]["items"]["type"].getStr() == "string"
    check props["subtasks"]["items"]["type"].getStr() == "object"
    check props["notes"]["type"] == %*["string", "null"]

    # Option[T] field (`notes`) must NOT be in `required`
    var reqNames: seq[string] = @[]
    for item in generated["required"]:
      reqNames.add(item.getStr())
    check "summary" in reqNames
    check "subtasks" in reqNames
    check "notes" notin reqNames

    # Validate valid & invalid payloads against the generated schema
    let validJson = %*{
      "summary": "Audit complete",
      "score": 9.5,
      "retries": 0,
      "priority": "High",
      "tags": ["security", "streaming"],
      "subtasks": [{"title": "Run tests", "done": true}],
      "notes": newJNull()
    }
    check validateNode(validJson, generated).len == 0

    let parsedObj = validJson.to(ReportPayload)
    check parsedObj.summary == "Audit complete"
    check parsedObj.priority == PriorityLevel.High
    check parsedObj.subtasks.len == 1
    check parsedObj.notes.isNone
