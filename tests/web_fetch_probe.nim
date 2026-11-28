## External process used by scripts/qa/public_fetch.sh in an isolated network namespace.
import std/[asyncdispatch, json, os, strutils]
import nimagent/tools/builtin/web
import nimagent/runtime/errors

proc exercise() {.async.} =
  let url = paramStr(1)
  let ca = paramStr(2)
  let mode = paramStr(3)
  let stop = newRunCancellation()
  var lookups = 0
  proc resolve(host: string): seq[string] {.gcsafe.} =
    inc lookups
    if lookups > 1: return @["127.0.0.1"]
    return @["93.184.216.34"]
  let resolver: WebResolver = if mode == "override": resolve else: nil
  let tool = httpFetchTool(maxBytes = 32, timeoutMs = 800, resolver = resolver,
                           caFile = ca, cancellation = stop)
  let pending = tool.action(%*{"url":url, "extractText":false})
  if mode == "cancel":
    await sleepAsync(250)
    stop.requestCancellation()
  var output: string
  try: output = await pending
  except WebFetchError as e:
    output = $(%*{"error":{"code":e.code,"httpStatus":e.httpStatus}})
    doAssert "secret" notin e.msg
  echo $(%*{"output":output, "lookups":lookups})
waitFor exercise()
