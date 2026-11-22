## Offline, extensible facts. An absent fact means unknown.
import std/[json, jsonutils, sets, strutils]
import ../utils/digest

type
  ModelIdentity* = object
    provider*, endpoint*, model*, snapshot*, quantization*, engine*, protocol*: string
    settingsDigest*: string ## Adapter settings at attachment.
    configuration*: string ## Fingerprint of public inference settings, excluding credentials.
  CapabilitySource* = enum csDeclared, csInferred, csTested
  CapabilityFact* = object
    name*, value*, evidence*: string
    source*: CapabilitySource
  ModelProfile* = object
    identity*: ModelIdentity
    facts*: seq[CapabilityFact]
  TaskSource* = enum tsHeuristic, tsDeclared, tsObserved
  TaskFact* = object
    name*, value*: string
    source*: TaskSource
  TaskProfile* = object
    domain*: string
    facts*: seq[TaskFact]
    relevantTools*: seq[string] ## Empty preserves the host's existing context selection.
    requiredAction*: string ## A requested tool effect; empty permits ordinary final answers.

proc identityKey*(identity: ModelIdentity): string =
  sha256Hex($toJson(identity))

proc encodeProfile*(profile: ModelProfile): JsonNode =
  %*{"version":1,"profile":toJson(profile)}

proc decodeProfile*(data: JsonNode): ModelProfile =
  if data{"version"}.getInt != 1 or data{"profile"} == nil:
    raise newException(ValueError, "Unsupported model profile")
  data["profile"].jsonTo(ModelProfile)

proc capability*(profile: ModelProfile, name: string, minimum = csDeclared): string =
  ## Conflicting facts of equal strength remain unknown.
  var best = -1
  for fact in profile.facts:
    if fact.name == name and fact.source >= minimum and fact.source.ord >= best:
      if fact.source.ord > best:
        best = fact.source.ord
        result = fact.value
      elif result != fact.value:
        result = ""

proc observeEditTask*(authorizedText: string, requiredAction = "workEdit"): TaskProfile =
  ## Describes this supplied input only. The number of affected files and the intended
  ## change cannot be recovered from a single authorized file.
  result = TaskProfile(domain: "editing", requiredAction: requiredAction)
  var seen = initHashSet[string]()
  var repeats, unicode: bool
  for line in authorizedText.splitLines:
    if line.len > 0 and seen.containsOrIncl(line): repeats = true
  for c in authorizedText:
    if ord(c) >= 128: unicode = true
  for (name,value) in [("inputBytes",$authorizedText.len), ("repeatedLines",$repeats),
                       ("nonAscii",$unicode)]:
    result.facts.add TaskFact(name: name, value: value, source: tsObserved)

proc describeTarget*(task: var TaskProfile, authorizedText, target: string) =
  ## Optional host-supplied literal. Count overlapping matches; no target selection.
  if target.len == 0: return
  var count = 0
  var first = -1
  var pos = authorizedText.find(target)
  while pos >= 0:
    inc count
    if first < 0: first = pos
    pos = authorizedText.find(target, pos + 1)
  task.facts.add TaskFact(name: "targetOccurrences", value: $count, source: tsObserved)
  if count == 1:
    let position =
      if first == 0: "start"
      elif first + target.len == authorizedText.len: "end"
      else: "interior"
    task.facts.add TaskFact(name: "targetPosition", value: position, source: tsObserved)
