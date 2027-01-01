## Console-local presentation and calibration defaults. No free text or agent commands.
import std/[asyncdispatch, json, os]
import ../experimental/console_contract
import ../storage/posix_perms
import ../utils/digest

proc refuse() {.noreturn.} = raise newException(ValueError, "Invalid console preferences")

proc check(value: JsonNode, frontend: string) =
  if value == nil or value.kind != JObject: refuse()
  for k, v in value:
    case k
    of "view":
      if v.getStr notin ["timeline", "summary", "json"]: refuse()
    of "rows":
      if frontend != "tui" or value.consoleInteger(k) notin 1..100: refuse()
    of "repeat":
      if value.consoleInteger(k) notin 1..10: refuse()
    of "onMismatch":
      if frontend notin ["gui", "desktop"] or v.getStr notin ["stop", "continue"]: refuse()
    of "sampling":
      if v.kind != JObject: refuse()
      for field, number in v:
        if number.kind notin {JInt, JFloat}: refuse()
        case field
        of "temperature":
          if not (number.getFloat >= 0 and number.getFloat <= 2): refuse()
        of "topP":
          if not (number.getFloat > 0 and number.getFloat <= 1): refuse()
        of "maxTokens":
          if v.consoleInteger(field) notin 1..high(int32).int64: refuse()
        of "timeoutMs":
          if v.consoleInteger(field) notin 1..600000: refuse()
        of "maxRetries":
          if v.consoleInteger(field) notin 0..100: refuse()
        else: refuse()
    else: refuse()

proc withPreferences*(endpoint: ConsoleEndpoint, fleetPath: string): ConsoleEndpoint =
  let root = getConfigDir() / "nimagent" / "console"
  let key = sha256Hex(absolutePath(fleetPath) & "\0" & endpoint.agentId)
  result = endpoint
  result.invokeAsync = proc(action: string, payload: JsonNode): Future[JsonNode] {.async.} =
    if action notin ["preferences-load", "preferences-save"]:
      return await endpoint.invokeAsync(action, payload)
    let frontend = payload{"frontend"}.getStr
    if frontend notin ["gui", "desktop", "tui"] or symlinkExists(root): refuse()
    let path = root / (frontend & "-" & key & ".json")
    if symlinkExists(path): refuse()
    if action == "preferences-load":
      if payload.len != 1: refuse()
      if not fileExists(path): return %*{"saved": false}
      if getFileSize(path) notin 1..4096: refuse()
      let raw = readFile(path)
      if not shallowJson(raw): refuse()
      let value = parseJson(raw)
      value.check(frontend)
      return %*{"saved": true, "values": value}
    let value = payload{"values"}
    if payload.len != 2: refuse()
    value.check(frontend)
    createDurableDir(root)
    let tmp = path & ".tmp-" & $getCurrentProcessId()
    if symlinkExists(tmp) or fileExists(tmp): refuse()
    try:
      writeDurableFile(tmp, $value, sspFsync)
      moveFile(tmp, path)
    finally:
      if fileExists(tmp): removeFile(tmp)
    return %*{"saved": true}
