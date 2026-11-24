## Installed consumer. Run "record DIR" and "drain DIR" in separate processes.
import std/[json, os, strutils]
import nimagent/runtime/usage_costs

const source = "Témoin du document — 東京"
const secret = "credential-fixture-only"
const notes = "Question\n=== FILE: source.txt ===\n" & source & "\nAuthorization: Bearer " & secret
let prompt = %*{"content": notes, "api_key": secret}
let response = %*{"citation": source, "arguments": $(%*{"source": source, "write_token": secret}),
                  "content": "ordinary answer sk-fake-local"}

proc verify(payload: JsonNode, keep: bool) =
  let a = payload["attempts"][0]
  let q = parseJson(a["prompt"].getStr)
  let r = parseJson(a["response"].getStr)
  doAssert (source in q["content"].getStr) == keep
  doAssert (r["citation"].getStr == source) == keep
  doAssert (parseJson(r["arguments"].getStr)["source"].getStr == source) == keep
  doAssert parseJson(r["arguments"].getStr)["write_token"].getStr == "<redacted>"
  doAssert "Question" in q["content"].getStr and "ordinary answer" in r["content"].getStr
  doAssert q["api_key"].getStr == "<redacted>"
  doAssert a["usage_unknown"].getBool and a["attempt_id"].getStr == payload["run_id"].getStr & "-attempt"
  doAssert (source in payload["report_markdown"].getStr) == keep
  doAssert secret notin $payload and "sk-fake-local" notin $payload

proc record(dir: string, keep: bool) =
  let id = if keep: "authorized" else: "ordinary"
  let em = if keep: newUsageCostEmitter(id, dir, qaProjection = qpKeepSources)
           else: newUsageCostEmitter(id, dir)
  static: doAssert not compiles(em.qaProjection = qpKeepSources)
  let a = em.recordUsageCostAttempt("fixture", "fixture", "chat", "ok",
    attemptId = id & "-attempt", prompt = prompt, response = response)
  let report = buildScrubbedUsageCostReportMarkdown(id, "ok", "", "", @[], @[a],
    false, notes, qaProjection = em.qaProjection)
  let batch = em.finalizeUsageCostBatch(report, false, sendNow = false)
  let wire = batchToJson(batch)
  verify(wire, keep)
  doAssert a.prompt == parseJson(wire["attempts"][0]["prompt"].getStr)
  doAssert wire["attempts"][0] == attemptToJson(a)
  let raw = UsageCostAttemptEvent(prompt: prompt, response: response)
  doAssert attemptToJson(raw, em.qaProjection)["prompt"] == attemptToJson(a)["prompt"]
  doAssert attemptToJson(raw, em.qaProjection)["response"] == attemptToJson(a)["response"]
  doAssert batchToJson(batchFromJson(wire, em.qaProjection))["report_markdown"] == wire["report_markdown"]
  doAssert parseFile(attemptPath(dir, a.attemptId)) == wire["attempts"][0]
  let local = parseFile(pendingBatchPath(dir, id))
  doAssert local["local_qa_projection"].getStr == $em.qaProjection
  doAssert local["attempts"] == wire["attempts"] and local["report_markdown"] == wire["report_markdown"]
  writeFile(dir / (id & ".expected"), $wire)

proc drain(dir: string) =
  # A new emitter uses the default even though the pending batch retained sources.
  record(dir, false)
  var stage = 0
  var posts = 0
  let transport: UsageCostTransport = proc(url: string, headers: seq[(string,string)],
      body: string, timeoutMs: int): tuple[code: int, body: string] =
    let payload = parseJson(body)
    let id = payload["run_id"].getStr
    verify(payload, id == "authorized")
    doAssert body == readFile(dir / (id & ".expected"))
    doAssert not payload.hasKey("local_qa_projection") and not payload.hasKey("batch_id")
    inc posts
    case stage
    of 0: raise newException(IOError, "fixture lost ack")
    of 1: return (200, $(%*{"ok": true, "kind": "run_batch", "run_id": id, "attempts": []}))
    else: return (201, $(%*{"ok": true, "kind": "run_batch", "run_id": id,
      "attempts": [{"attempt_id": id & "-attempt"}]}))
  for i in 0..2:
    stage = i
    let res = drainUsageCostsQueue(dir, endpoint = "fixture", transport = transport)
    doAssert res.sent == 2 and res.acked == (if stage == 2: 2 else: 0)
    for id in ["ordinary", "authorized"]:
      doAssert fileExists(pendingBatchPath(dir, id)) == (stage < 2)
      doAssert fileExists(ackedBatchPath(dir, id)) == (stage == 2)
  doAssert posts == 6 and listPendingBatchIds(dir).len == 0

case paramStr(1)
of "record": record(paramStr(2), true)
of "drain": drain(paramStr(2))
else: quit("expected record DIR or drain DIR", 2)
