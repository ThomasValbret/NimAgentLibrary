## Optional normalization for decoded structured tool calls. No workspace or provider dependency.
import std/[json, strutils, sets, streams, parsejson]
from std/unicode import validateUtf8
import ./messages
import ./core/runtime
import ./memory/session
import ./utils/digest
import ./validation/json_schema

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

proc inspectObject(raw: string): JsonNode =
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
  if p.kind != jsonObjectStart: raise newException(ValueError,"invalid_arguments")
  value(0)
  if p.kind != jsonEof: raise newException(ValueError,"invalid_json")
  result = parseJson(raw)

proc normalizeCall*(rules: NormalizationRules, call: ToolCall, schema: JsonNode,
                    supportsGuardedPatch = false): CallAdjustment =
  result.arguments = call.arguments
  let limit = rules.maxBytes
  if limit notin 1..1048576: raise newException(ValueError,"Invalid normalization byte limit")
  proc receipt(id, version, format, before, after, status, validator: string): JsonNode =
    %*{"stage":"normalization","rule":id,"version":version,"sourceFormat":format,
       "targetFormat":"structured_arguments","callId":call.id,"tool":call.name,
       "inputSha256":(if before.len > limit: newJNull() else: %sha256Hex(before)),
       "outputSha256":(if after.len > limit: newJNull() else: %sha256Hex(after)),
       "inputBytes":before.len,"outputBytes":after.len,"status":status,"validator":validator}
  if call.arguments.len > limit:
    result.refusal = "normalization_size_limit"
  else:
    # Representation layers have a fixed order. Host ordering applies within a layer.
    for layer in [envelope, patchTerminator]:
      if result.refusal.len > 0: break
      for rule in rules.ordered:
        if rule.kind != layer: continue
        if rule.tool.len > 0 and rule.tool != call.name: continue
        let before = result.arguments
        var next = before
        case rule.kind
        of envelope:
          if before.len < rule.opening.len + rule.closing.len or not before.startsWith(rule.opening) or
              not before.endsWith(rule.closing): continue
          next = before[rule.opening.len ..< before.len-rule.closing.len]
          try:
            if rule.capture != nil and rule.capture(before) != next: raise newException(ValueError,"inexact_capture")
            let obj = inspectObject(next)
            if schema == nil or validateToolArguments(obj,schema).len != 0: raise newException(ValueError,"invalid_arguments")
          except CatchableError:
            result.refusal = "invalid_envelope"
        of patchTerminator:
          if not supportsGuardedPatch: continue
          var obj: JsonNode
          try: obj = inspectObject(before)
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
        let status = if result.refusal.len > 0: "refused" elif rule.kind == patchTerminator: "pending_patch_validation" else: "validated"
        result.receipts.add(receipt(rule.id,rule.version,$rule.kind,before,
          (if result.refusal.len == 0: next else: before),status,
          (if rule.kind == patchTerminator: "json_schema+workEdit" else: "exact_capture+json_schema")))
        if result.refusal.len > 0: break
        result.arguments = next
    if result.refusal.len == 0:
      try:
        let obj = inspectObject(result.arguments)
        if schema == nil or validateToolArguments(obj,schema).len > 0: result.refusal = "invalid_arguments"
      except ValueError as e:
        result.refusal = if e.msg == "duplicate_argument": "duplicate_argument" else: "invalid_json"
  if result.receipts.len == 0 and result.refusal.len == 0:
    result.receipts.add(receipt("json.validate","1","json",call.arguments,result.arguments,"unchanged","json_schema"))
  if result.refusal.len > 0:
    result.arguments = call.arguments
    result.guardedPatch = false
    result.receipts.add(receipt("json.validate","1","json",call.arguments,call.arguments,"refused","json_schema"))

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

proc disableNormalization*(agent: Agent) =
  agent.attachNormalizer(nil,"off")
