## Local + live usage-costs schema-2 smoke (synthetic attempts, $0 provider spend).
## Loads write token from `NIMAGENT_COSTS_WRITE_TOKEN` (or `NIMAGENT_COSTS_INGEST_TOKENS`
## `nimagnet:...` entry in a local `.env` / `.envkey`) and posts to `NIMAGENT_COSTS_INGEST_URL`.
## Never prints secret tokens.

import std/[os, json, strutils, times]
import ../src/nimagent/messages
import ../src/nimagent/runtime/usage_costs
import ../src/nimagent/runtime/usage_costs_http

proc loadUsageCostsWriteToken(): string =
  result = defaultUsageCostsWriteToken()
  if result.len > 0:
    return
  let envFileOverride = getEnv("NIMAGENT_COSTS_ENV_FILE").strip()
  var candidates: seq[string] = @[]
  if envFileOverride.len > 0:
    candidates.add(envFileOverride)
  candidates.add(getCurrentDir() / ".env")
  candidates.add(getCurrentDir() / ".envkey")
  candidates.add(getHomeDir() / ".envkey")

  for path in candidates:
    if path.len == 0 or not fileExists(path):
      continue
    for line in readFile(path).splitLines():
      let t = line.strip()
      if t.startsWith(EnvUsageCostsWriteToken & "="):
        result = t[(EnvUsageCostsWriteToken.len + 1) .. ^1].strip().strip(chars = {'"', '\''})
        if result.len > 0:
          return
      if t.startsWith(EnvUsageCostsIngestTokens & "="):
        let raw = t[(EnvUsageCostsIngestTokens.len + 1) .. ^1].strip().strip(chars = {'"', '\''})
        for part in raw.split(','):
          let p = part.strip()
          if p.startsWith("nimagnet:"):
            result = p["nimagnet:".len .. ^1].strip()
            if result.len > 0:
              return

proc deriveDashboardBaseUrl(endpoint: string): string =
  let explicit = getEnv(EnvUsageCostsDashboardUrl).strip()
  if explicit.len > 0:
    return explicit.strip(chars = {'/'})
  let schemeIdx = endpoint.find("://")
  if schemeIdx < 0:
    return ""
  let hostStart = schemeIdx + 3
  let slashIdx = endpoint.find('/', hostStart)
  if slashIdx < 0:
    return endpoint.strip(chars = {'/'})
  return endpoint[0 ..< slashIdx]

proc redactAck(node: JsonNode): JsonNode =
  if node == nil:
    return newJNull()
  result = newJObject()
  for k in ["ok", "kind", "run_id", "duplicated", "report_url"]:
    if node.hasKey(k):
      result[k] = node[k]
  if node.hasKey("attempts") and node["attempts"].kind == JArray:
    var arr = newJArray()
    for a in node["attempts"]:
      var one = newJObject()
      for ak in ["attempt_id", "duplicated", "report_step_url", "io_page_url"]:
        if a.hasKey(ak):
          one[ak] = a[ak]
      arr.add(one)
    result["attempts"] = arr

proc main() =
  let endpoint = defaultUsageCostsIngestUrl()
  if endpoint.len == 0:
    echo "FAIL: no NIMAGENT_COSTS_INGEST_URL configured"
    quit(1)

  let token = loadUsageCostsWriteToken()
  if token.len == 0:
    echo "FAIL: no NIMAGENT_COSTS_WRITE_TOKEN configured for nimagnet"
    quit(1)

  let stamp = now().utc().format("yyyyMMdd-HHmmss")
  let runId = "nimagnet-schema2-smoke-" & stamp
  let attemptA = "nimagnet:attempt-a-" & stamp
  let attemptB = "nimagnet:attempt-b-" & stamp
  let qdir = getTempDir() / ("usage_costs_smoke_" & stamp)
  createDir(qdir)

  let emitter = newUsageCostEmitter(
    runId = runId,
    queueDir = qdir,
    scenario = "schema2_smoke_synthetic",
    endpoint = endpoint,
    writeToken = token,
    transport = httpUsageCostsTransport,
    project = "nimagnet",
    runnerId = "nimagent_smoke",
    serverId = defaultUsageCostsServerId()
  )

  bindUsageCostsStep(emitter, "call-1", role = "agent", customId = "smoke_a")
  discard recordUsageCostAttempt(
    emitter,
    provider = "synthetic",
    model = "fixture-model",
    mode = "none",
    status = "ok",
    providerRequestId = "req_a",
    usage = TokenUsage(promptTokens: 12, completionTokens: 3, totalTokens: 15, isReported: true),
    prompt = %"synthetic prompt A (no secrets)",
    response = %"synthetic response A",
    attemptId = attemptA
  )

  bindUsageCostsStep(emitter, "call-2", role = "agent", customId = "smoke_b")
  discard recordUsageCostAttempt(
    emitter,
    provider = "synthetic",
    model = "fixture-model",
    mode = "none",
    status = "ok",
    providerRequestId = "req_b",
    usage = TokenUsage(), # usage_unknown
    prompt = %"synthetic prompt B",
    response = %"synthetic response B",
    attemptId = attemptB
  )

  let batch = finalizeUsageCostBatch(
    emitter,
    reportMarkdown = "# Synthetic schema-2 smoke\n\nTwo attempts; B has usage_unknown.\n",
    incomplete = false,
    sendNow = true
  )

  let ack1 = try: parseJson(emitter.lastSendBody) except CatchableError: newJObject()
  echo "RUN_ID=" & runId
  echo "ATTEMPT_A=" & attemptA
  echo "ATTEMPT_B=" & attemptB
  echo "FIRST_HTTP=" & $emitter.lastSendCode
  echo "FIRST_ACKED=" & $emitter.lastAcked
  echo "FIRST_ACK=" & $redactAck(ack1)

  # Identical resend (same run_id + attempt_ids)
  let resend = sendUsageCostBatch(
    emitter.queueDir, batch, emitter.endpoint, emitter.writeToken,
    emitter.timeoutMs, emitter.transport
  )
  let ack2 = try: parseJson(resend.body) except CatchableError: newJObject()
  let dashBase = deriveDashboardBaseUrl(endpoint)
  echo "SECOND_HTTP=" & $resend.code
  echo "SECOND_ACKED=" & $resend.acked
  echo "SECOND_ACK=" & $redactAck(ack2)
  echo "REPORT_URL=" & dashBase & "/dashboard/couts-ia/runs/" & runId
  echo "ANCHOR_A=" & dashBase & "/dashboard/couts-ia/runs/" & runId & "#attempt-" & attemptA
  echo "ANCHOR_B=" & dashBase & "/dashboard/couts-ia/runs/" & runId & "#attempt-" & attemptB
  echo "IO_A=" & dashBase & attemptIoPath(runId, attemptA)
  echo "IO_B=" & dashBase & attemptIoPath(runId, attemptB)

  let ok1 = emitter.lastAcked and ack1{"ok"}.getBool(false) and ack1{"kind"}.getStr("") == "run_batch"
  let ok2 = resend.acked and ack2{"ok"}.getBool(false) and ack2{"duplicated"}.getBool(false)
  if not (ok1 and ok2):
    echo "SMOKE_RESULT=fail"
    quit(2)
  echo "SMOKE_RESULT=ok"

when isMainModule:
  main()
