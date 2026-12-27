## Optional normalization for decoded tool calls and explicitly requested final JSON objects.
import std/[json, strutils]
import ../validation/strict_json
import ../messages
import ../core/[runtime, config]
import ../memory/session
import ../utils/digest
import ../validation/json_schema

type
  RuleKind = enum envelope, patchTerminator
  EnvelopeCapture* = proc(input: string): string {.closure.}
  NormalizationRule* = object
    id, version, tool, opening, closing: string
    kind: RuleKind
    capture: EnvelopeCapture
  NormalizationRules* = object
    ordered: seq[NormalizationRule]
    maxBytes*: int = 64 * 1024
    trimOuterWhitespace: bool
  FinalObjectNormalization* = object
    text*, refusal*: string
    receipts*: seq[JsonNode]

proc envelopeRule*(id, version, opening, closing: string, tool = "",
                   capture: EnvelopeCapture = nil): NormalizationRule =
  ## Only the unmodified slice between two declared literal delimiters can be accepted.
  if id.len notin 1..80 or version.len notin 1..24 or opening.len notin 1..128 or closing.len notin 1..128:
    raise newException(ValueError,"Invalid rule identity or delimiters")
  let prefix = opening.strip()
  if prefix.len == 0 or prefix[0] in {'{','[','"', '0'..'9','-','t','f','n'}:
    raise newException(ValueError,"An envelope must begin outside JSON value syntax")
  NormalizationRule(id:id,version:version,opening:opening,closing:closing,tool:tool,capture:capture)

proc defaultNormalization*(): NormalizationRules =
  result = NormalizationRules()
  result.ordered = @[envelopeRule("json.fence","1","```json\n","\n```"),
    NormalizationRule(id:"git.terminal-lf",version:"1",tool:"workEdit",kind:patchTerminator)]

proc defaultFinalNormalization*(level = nlEnvelope): NormalizationRules =
  ## Exact presentation envelopes only; no tool-specific patch rules.
  result = NormalizationRules()
  result.trimOuterWhitespace = level != nlValidate
  if level != nlEnvelope: return
  for tag in ["json", "JSON", ""]:
    for eol in ["\n", "\r\n"]:
      let id = "final.fence." & (if tag.len == 0: "plain" else: tag) &
        (if eol == "\n": ".lf" else: ".crlf")
      result.ordered.add(envelopeRule(id, "1", "```" & tag & eol, eol & "```"))

proc removeRule*(rules: var NormalizationRules, id: string) =
  for i, rule in rules.ordered:
    if rule.id == id:
      rules.ordered.delete(i)
      return

proc putRule*(rules: var NormalizationRules, rule: NormalizationRule, position = -1) =
  ## Replace by ID in place unless a new position is supplied.
  if rule.id.len == 0: raise newException(ValueError,"Uninitialized rule")
  var updated = rules.ordered
  var index = updated.len
  for i, old in updated:
    if old.id == rule.id:
      updated.delete(i)
      index = i
      break
  if position >= 0: index = position
  if index notin 0..updated.len or updated.len >= 16: raise newException(ValueError,"Rule order or limit")
  updated.insert(rule,index)
  rules.ordered = updated

proc configuredCallNormalization*(settings: NormalizationSettings): NormalizationRules =
  result = defaultFinalNormalization(settings.level)
  for rule in result.ordered.mitems:
    rule.id = rule.id.replace("final.fence.", "arguments.fence.")
  result.maxBytes = settings.maxBytes
  if settings.level == nlEnvelope:
    result.ordered.add(NormalizationRule(id:"git.terminal-lf",version:"1",
      tool:"workEdit",kind:patchTerminator))

proc normalizeRepresentation(rules: NormalizationRules, call: ToolCall, schema: JsonNode,
                    supportsGuardedPatch, finalObject: bool, anyFinalValue = false,
                    integerStringFields: seq[string] = @[]): CallAdjustment =
  result.arguments = call.arguments
  let limit = rules.maxBytes
  if limit notin 1..1048576: raise newException(ValueError,"Invalid normalization byte limit")
  proc receipt(id, version, format, before, after, status, validator: string): JsonNode =
    %*{"stage":"normalization","rule":id,"version":version,"sourceFormat":format,
       "targetFormat":(if anyFinalValue and schema{"type"}.getStr != "object": "structured_final_value"
                      elif finalObject: "structured_final_object" else: "structured_arguments"),
       "callId":call.id,"tool":call.name,
       "inputSha256":(if before.len > limit: newJNull() else: %sha256Hex(before)),
       "outputSha256":(if after.len > limit: newJNull() else: %sha256Hex(after)),
       "inputBytes":before.len,"outputBytes":after.len,"status":status,"validator":validator}
  proc parsed(raw: string): JsonNode =
    if anyFinalValue: parseStrictValue(raw)
    else: parseStrictObject(raw)
  proc exactIntegerCandidate(obj: JsonNode): JsonNode =
    # An explicit host contract authorizes only canonical base-10 integers.
    # No inferred identifiers, float rounding, clipping, unknown fields or defaults.
    if finalObject or integerStringFields.len == 0 or obj.kind != JObject: return nil
    var candidate: JsonNode
    for field in integerStringFields:
      if schema{"properties",field,"type"}.getStr != "integer": continue
      let value = obj{field}
      if value == nil or value.kind != JString: continue
      let raw = value.getStr
      if raw.len notin 1..20: continue
      try:
        let number = parseInt(raw)
        if $number != raw: continue
        if candidate == nil: candidate = obj.copy()
        candidate[field] = %number
      except ValueError: discard
    if candidate != nil and validateToolArguments(candidate,schema).len == 0:
      return candidate
  template setFeedback(obj: JsonNode) =
    if not finalObject:
      let feedback = argumentContractFeedback(obj,schema)
      result.repairHint = feedback.hint
      result.contractCategories = feedback.categories
  if call.arguments.len > limit:
    result.refusal = "normalization_size_limit"
  else:
    if rules.trimOuterWhitespace:
      let trimmed = result.arguments.strip(chars = {' ', '\t', '\r', '\n'})
      if trimmed != result.arguments:
        result.receipts.add(receipt((if finalObject: "final.outer_whitespace" else: "arguments.outer_whitespace"),"1","whitespace",result.arguments,
          trimmed,"presentation_only","outer_whitespace"))
        result.arguments = trimmed
    # Representation layers have a fixed order. Host ordering applies within a layer.
    for layer in [envelope, patchTerminator]:
      if result.refusal.len > 0: break
      for rule in rules.ordered:
        if rule.kind != layer: continue
        if finalObject and (rule.kind != envelope or rule.tool.len != 0): continue
        if rule.tool.len > 0 and rule.tool != call.name and not
            (rule.kind == patchTerminator and rule.tool == "workEdit" and call.name == "workEditPatch" and supportsGuardedPatch): continue
        let before = result.arguments
        var next = before
        var pendingInteger = false
        case rule.kind
        of envelope:
          if before.len < rule.opening.len + rule.closing.len or not before.startsWith(rule.opening) or
              not before.endsWith(rule.closing): continue
          next = before[rule.opening.len ..< before.len-rule.closing.len]
          try:
            if rule.capture != nil and rule.capture(before) != next: raise newException(ValueError,"inexact_capture")
            let obj = parsed(next)
            if schema == nil or validateToolArguments(obj,schema).len != 0:
              pendingInteger = exactIntegerCandidate(obj) != nil
              if not pendingInteger:
                setFeedback(obj)
                result.refusal = if finalObject: "invalid_envelope" else: "invalid_arguments"
          except CatchableError:
            result.refusal = "invalid_envelope"
        of patchTerminator:
          if not supportsGuardedPatch: continue
          var obj: JsonNode
          try: obj = parseStrictObject(before)
          except ValueError: continue
          let patch = obj{"patch"}.getStr
          if patch.len == 0 or patch.endsWith("\n"): continue
          if schema == nil or validateToolArguments(obj,schema).len != 0 or patch.len >= limit:
            result.refusal = "invalid_arguments"
          else:
            obj["patch"] = %(patch & "\n")
            next = $obj
            result.guardedPatch = true
        if next.len > limit: result.refusal = "normalization_size_limit"
        let status = if result.refusal.len > 0: "refused"
                     elif rule.kind == patchTerminator: "pending_patch_validation"
                     elif pendingInteger: "pending_argument_validation"
                     else: "validated"
        result.receipts.add(receipt(rule.id,rule.version,$rule.kind,before,
          (if result.refusal.len == 0: next else: before),status,
          (if rule.kind == patchTerminator: "json_schema+workEdit" else: "exact_capture+json_schema")))
        if result.refusal.len > 0: break
        result.arguments = next
    if result.refusal.len == 0:
      try:
        let obj = parsed(result.arguments)
        if schema == nil or validateToolArguments(obj,schema).len > 0:
          let candidate = exactIntegerCandidate(obj)
          if candidate != nil and ($candidate).len <= limit:
            let next = $candidate
            result.receipts.add(receipt("arguments.canonical_integer","1","decimal_string",
              result.arguments,next,"validated","declared_fields+json_schema"))
            result.arguments = next
          else:
            result.refusal = "invalid_arguments"
            setFeedback(obj)
      except ValueError as e:
        result.refusal = if e.msg == "duplicate_argument": "duplicate_argument" else: "invalid_json"
  if result.receipts.len == 0 and result.refusal.len == 0:
    result.receipts.add(receipt("json.validate","1","json",call.arguments,result.arguments,"unchanged","json_schema"))
  if result.refusal.len > 0:
    result.arguments = call.arguments
    result.guardedPatch = false
    if not finalObject and result.repairHint.len == 0:
      result.repairHint = case result.refusal
        of "invalid_json": "Send exactly one JSON object with the declared fields."
        of "duplicate_argument": "Use each object key only once."
        of "invalid_envelope": "Send one bare JSON object, without surrounding prose or delimiters."
        of "normalization_size_limit": "Keep arguments within the configured byte ceiling."
        else: "Check the presented argument schema."
    result.receipts.add(receipt("json.validate","1","json",call.arguments,call.arguments,"refused","json_schema"))

proc normalizeCall*(rules: NormalizationRules, call: ToolCall, schema: JsonNode,
                    supportsGuardedPatch = false,
                    integerStringFields: seq[string] = @[]): CallAdjustment =
  normalizeRepresentation(rules,call,schema,supportsGuardedPatch,false,
    integerStringFields=integerStringFields)

proc normalizeFinalObject*(raw: string, schema: JsonNode,
                           rules = defaultFinalNormalization()): FinalObjectNormalization =
  ## Host opt-in boundary after a completed run. Pure: never dispatches, mutates
  ## run.text, executes tools, or manufactures missing/incorrect values.
  let adjusted = normalizeRepresentation(rules,ToolCall(arguments:raw),schema,false,true)
  FinalObjectNormalization(text:adjusted.arguments,refusal:adjusted.refusal,
    receipts:adjusted.receipts)

proc normalizeFinalValue*(raw: string, schema: JsonNode,
                         rules = defaultFinalNormalization()): FinalObjectNormalization =
  ## Schema-bound value, including any typed non-object root, without changing bytes inside it.
  let adjusted = normalizeRepresentation(rules,ToolCall(arguments:raw),schema,false,true,true)
  FinalObjectNormalization(text:adjusted.arguments,refusal:adjusted.refusal,
    receipts:adjusted.receipts)

proc enableNormalization*(agent: Agent, rules = defaultNormalization()) =
  agent.requireModuleIdle()
  if rules.maxBytes notin 1..1048576: raise newException(ValueError,"Invalid normalization byte limit")
  var descriptor = %*[rules.maxBytes]
  for r in rules.ordered: descriptor.add(%*[r.id,r.version,$r.kind,r.tool,r.opening,r.closing])
  let digest = sha256Hex($descriptor)
  let previous = agent.session.getFact("_nimagent.normalization")
  if agent.normalizeArguments == nil and previous notin ["", "off",digest]:
    raise newException(ValueError,"Restore the saved normalization contract or explicitly disable it")
  let normalizer: CallNormalizer = proc(tc: ToolCall, schema: JsonNode, patch: bool): CallAdjustment =
    normalizeCall(rules,tc,schema,patch)
  agent.attachNormalizer(normalizer,digest)
  agent.config.normalize = true

proc disableNormalization*(agent: Agent) =
  agent.attachNormalizer(nil,"off")
  agent.config.normalize = false
