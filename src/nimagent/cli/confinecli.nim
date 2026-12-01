## Optional process boundary for non-Nim callers, using the public SDK only.
import std/[json, os, streams]
import nimagent/workspace/confinement
import ../utils/platform

proc allowed(obj: JsonNode, names: openArray[string]) =
  if obj.kind != JObject: raise newException(ValueError,"expected policy object")
  for name in obj.keys:
    if name notin names: raise newException(ValueError,"unknown policy field: " & name)

proc typed(obj: JsonNode, field: string, kind: JsonNodeKind): JsonNode =
  if not obj.hasKey(field) or obj[field].kind != kind:
    raise newException(ValueError,"missing or invalid policy field: " & field)
  obj[field]

proc parseConfinedPolicy*(data: JsonNode): ConfinedPolicy =
  data.allowed(["image","mounts","environment","workdir","network","timeoutMs","memoryBytes",
    "cpuMillis","pids","maxOutputBytes","receiptDir"])
  result = defaultConfinedPolicy(data.typed("image", JString).getStr)
  if data.hasKey("workdir"): result.workdir = data.typed("workdir",JString).getStr
  if data.hasKey("receiptDir"): result.receiptDir = data.typed("receiptDir",JString).getStr
  if data.hasKey("network"): result.network = data.typed("network",JBool).getBool
  if data.hasKey("timeoutMs"): result.timeoutMs = data.typed("timeoutMs",JInt).getInt
  if data.hasKey("memoryBytes"): result.memoryBytes = data.typed("memoryBytes",JInt).getInt
  if data.hasKey("cpuMillis"): result.cpuMillis = data.typed("cpuMillis",JInt).getInt
  if data.hasKey("pids"): result.pids = data.typed("pids",JInt).getInt
  if data.hasKey("maxOutputBytes"): result.maxOutputBytes = data.typed("maxOutputBytes",JInt).getInt
  if data.hasKey("mounts"):
    for m in data.typed("mounts", JArray):
      m.allowed(["source","target","writable"])
      result.mounts.add ConfinedMount(source:m.typed("source",JString).getStr,
        target:m.typed("target",JString).getStr, writable:m.typed("writable",JBool).getBool)
  if data.hasKey("environment"):
    for e in data.typed("environment", JArray):
      if e.kind != JString: raise newException(ValueError, "invalid environment entry")
      result.environment.add e.getStr

proc mainConfine*(args: seq[string]): int =
  try:
    if args.len == 2 and args[0] == "--reconcile":
      when NimAgentPlatformLinux:
        if reconcileConfined(args[1]): return 0
      return 1
    if args.len < 3 or args[1] != "--" or getFileSize(args[0]) > 65536:
      stderr.writeLine("usage: nimagent-confine POLICY.json -- COMMAND [ARG ...]")
      return 64
    let policy = parseConfinedPolicy(parseJson(readFile(args[0])))
    let input = newFileStream(stdin).readStr(MaxConfinedInput + 1)
    stdout.writeLine($runConfined(policy,args[2..^1],input).resultJson)
    return 0
  except CatchableError as e:
    stderr.writeLine(e.msg)
    return 64

when isMainModule: quit(mainConfine(commandLineParams()))
