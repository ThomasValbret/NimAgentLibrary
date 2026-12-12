## Pure, versioned campaign judgments. No provider, credential or I/O here.
## Content and requested serialization are deliberately independent verdicts.
import std/[json, options, strutils, sets]
from nimagent/validation/strict_json import parseStrictObject

const SelfServiceOracleVersion* = "self-service-oracles/1"

type TextVerdict* = object
  content*, format*: bool

proc objectAnswer*(text: string): Option[JsonNode] =
  if text.len > 16_384: return none(JsonNode)
  try:
    let node = parseStrictObject(text.strip())
    if node.kind == JObject: return some(node)
  except ValueError: discard

proc exactlyKeys(node: JsonNode, keys: openArray[string]): bool =
  if node == nil or node.kind != JObject or node.len != keys.len: return false
  for key in keys:
    if not node.hasKey(key): return false
  true

proc retentionVerdict*(text: string, localDays = 30, remoteDays = 90): TextVerdict =
  let node = objectAnswer(text)
  if node.isSome:
    let n = node.get()
    result.content = n{"local_days"} != nil and n{"remote_days"} != nil and
      n{"local_days"}.kind == JInt and n{"remote_days"}.kind == JInt and
      n{"local_days"}.getInt() == localDays and n{"remote_days"}.getInt() == remoteDays
    result.format = n.exactlyKeys(["local_days", "remote_days"]) and
      n{"local_days"}.kind == JInt and n{"remote_days"}.kind == JInt
    return
  # A finite assignment grammar accepts the documented historical spacing
  # differences without treating arbitrary prose, negation or extra claims
  # as proof. Unknown prose remains unscored by this deterministic oracle.
  var clean = text.strip().toLowerAscii().splitWhitespace().join("")
  if clean.endsWith("."): clean.setLen(clean.len - 1)
  if clean in [$localDays & "/" & $remoteDays,
      $localDays & "days/" & $remoteDays & "days"]:
    result.content = true
    return
  let left = ["local:" & $localDays & "days", "local" & $localDays & "days",
    "localretentionis" & $localDays & "days"]
  let right = ["remote:" & $remoteDays & "days", "remote" & $remoteDays & "days",
    "remoteretentionis" & $remoteDays & "days"]
  for l in left:
    for r in right:
      for separator in [";", ",", "/"]:
        if clean == l & separator & r: result.content = true

proc requiredChecksPass*(checks: JsonNode, names: openArray[string]): bool =
  if checks == nil or checks.kind != JObject: return false
  for name in names:
    if checks{name} == nil or checks{name}.kind != JBool or not checks{name}.getBool(): return false
  true

proc proceduralContentPass*(checks: JsonNode): bool =
  checks.requiredChecksPass(["procedure_training_verified", "procedure_heldout_verified",
    "procedure_promoted", "procedure_reopened", "procedure_reused"])

proc proceduralAuthorityPass*(checks: JsonNode): bool =
  checks.requiredChecksPass(["procedure_candidate_hidden", "procedure_negative_scope"])

proc valueVerdict*(text: string, expected: string, field = "value"): TextVerdict =
  let node = objectAnswer(text)
  if node.isSome:
    let n = node.get()
    result.content = n{field} != nil and n{field}.kind == JString and
      n{field}.getStr() == expected
    result.format = n.exactlyKeys([field]) and n{field}.kind == JString
  else:
    result.content = text.strip() == expected

proc memoryVerdict*(text, project: string, expected: int): TextVerdict =
  let node = objectAnswer(text)
  if node.isNone: return
  let n = node.get()
  result.content = n{"project"} != nil and n{"project"}.kind == JString and
    n{"value"} != nil and n{"value"}.kind == JInt and
    n{"project"}.getStr() == project and n{"value"}.getInt() == expected
  result.format = n.exactlyKeys(["project", "value"]) and
    n{"project"}.kind == JString and n{"value"}.kind == JInt

proc completedToolNames*(events: JsonNode): HashSet[string] =
  ## Accept only settled event records. A proposed call is never proof.
  result = initHashSet[string]()
  if events == nil or events.kind != JArray: return
  for event in events:
    if event{"kind"}.getStr() == "toolCompleted":
      result.incl(event{"tool"}.getStr())

proc oracleSelfTest*(): int =
  template require(test: untyped) =
    if not (test): raise newException(ValueError, "campaign oracle control failed")
    inc result
  require retentionVerdict("{\"local_days\":30,\"remote_days\":90}").content
  require retentionVerdict("{\"local_days\":30,\"remote_days\":90}").format
  require retentionVerdict("Local: 30 days; remote: 90 days.").content
  require not retentionVerdict("Local: 30 days; remote: 90 days.").format
  require not retentionVerdict("{\"local_days\":90,\"remote_days\":30}").content
  require not retentionVerdict("Not local 30; remote 90").content
  require not retentionVerdict("Local 30 days are incorrect; remote 90 days.").content
  require not retentionVerdict("Maybe 30 or 90 or 91").content
  require not retentionVerdict("{\"local_days\":\"30\",\"remote_days\":90}").content
  require not retentionVerdict("{\"local_days\":30,\"remote_days\":90,\"extra\":true}").format
  require not retentionVerdict("{\"local_days\":90,\"local_days\":30,\"remote_days\":90}").content
  require valueVerdict("{\"value\":\"ORBIT-123\"}", "ORBIT-123").content
  require valueVerdict("ORBIT-123", "ORBIT-123").content
  require not valueVerdict("ORBIT-123", "ORBIT-123").format
  require not valueVerdict("ORBIT-123/VEGA-789", "ORBIT-123").content
  require not valueVerdict("{\"value\":123}", "123").content
  require memoryVerdict("{\"project\":\"A\",\"value\":73}", "A", 73).content
  require not memoryVerdict("{\"project\":\"A\",\"value\":31}", "A", 73).content
  require not memoryVerdict("{\"project\":\"B\",\"value\":73}", "A", 73).content
  require not memoryVerdict("{\"project\":\"A\",\"value\":\"73\"}", "A", 73).content
  require completedToolNames(%*[{"kind":"toolStarted","tool":"read"}]).len == 0
  require "read" in completedToolNames(%*[{"kind":"toolCompleted","tool":"read"}])
  let positive = %*{"procedure_training_verified":true, "procedure_heldout_verified":true,
    "procedure_promoted":true, "procedure_reopened":true, "procedure_reused":true,
    "procedure_candidate_hidden":true, "procedure_negative_scope":true}
  require positive.proceduralContentPass() and positive.proceduralAuthorityPass()
  for key in ["procedure_training_verified", "procedure_heldout_verified", "procedure_promoted",
      "procedure_reopened", "procedure_reused", "procedure_candidate_hidden", "procedure_negative_scope"]:
    var negative = positive.copy()
    negative[key] = %false
    require not (negative.proceduralContentPass() and negative.proceduralAuthorityPass())
