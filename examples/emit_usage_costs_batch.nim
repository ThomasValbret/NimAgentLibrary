## Offline helper: emit a schema-2 usage-cost batch JSON (no network).
## Usage:
##   nim c -r --path:src examples/emit_usage_costs_batch.nim /tmp/batch.json

import std/[os, json, strutils]
import ../src/nimagent/messages
import ../src/nimagent/runtime/usage_costs

proc main() =
  let outPath =
    if paramCount() >= 1: paramStr(1)
    else: "/tmp/nimagnet_usage_costs_batch.json"
  let qdir = getTempDir() / ("nimagnet_emit_" & $getCurrentProcessId())
  if dirExists(qdir): removeDir(qdir)
  defer: removeDir(qdir)

  let runId = "nimagnet-accept-" & $getCurrentProcessId()
  let emitter = newUsageCostEmitter(
    runId = runId,
    queueDir = qdir,
    project = "nimagnet",
    scenario = "acceptance_bridge",
    serverId = "sim-bridge",
    endpoint = "",
    writeToken = ""
  )
  let witness = "WITNESS_BRIDGE_BODY_LINE_AABBCCDDEEFF"
  discard recordUsageCostAttempt(
    emitter,
    provider = "openai-compatible",
    model = "gpt-5.6-luna",
    mode = "none",
    status = "ok",
    providerRequestId = "chatcmpl_bridge_1",
    usage = TokenUsage(
      promptTokens: 120, completionTokens: 40, totalTokens: 160,
      cacheTokens: 30, reasoningTokens: 7, isReported: true
    ),
    attemptId = runId & "-a1",
    stepId = "propose_patch",
    prompt = %*[
      {"role": "user", "content":
        "Question: fix the crash.\nInstructions: use tools.\n" &
        "=== FILE: main.nim ===\n" & witness & "\n"}
    ],
    response = %*{
      "role": "assistant",
      "content": "Plan ready.",
      "tool_calls": [{
        "id": "c1", "type": "function",
        "function": {
          "name": "recordPatchProposal",
          "arguments": "{\"oldText\":\"" & witness & "\",\"rationale\":\"fix\",\"cited\":\"" & witness & "\"}"
        }
      }]
    }
  )
  discard recordUsageCostAttempt(
    emitter,
    provider = "openai-compatible",
    model = "gpt-5.6-luna",
    mode = "none",
    status = "ok",
    usage = TokenUsage(),
    attemptId = runId & "-a2",
    stepId = "propose_patch",
    prompt = %*"Second question without counters",
    response = %*"Second authorized answer"
  )
  let batch = finalizeUsageCostBatch(
    emitter,
    reportMarkdown = buildScrubbedUsageCostReportMarkdown(
      runId = runId,
      status = "tosCompleted",
      businessStatus = "bcsSucceeded",
      businessVerdict = "conforme",
      verifiedSteps = @["propose_patch"],
      attempts = emitter.attempts,
      incomplete = false
    ),
    incomplete = false,
    sendNow = false
  )
  let payload = batchToJson(batch)
  writeFile(outPath, pretty(payload))
  echo "WROTE ", outPath
  echo "RUN_ID ", runId
  echo "WITNESS_PRESENT ", witness in $payload
  echo "CACHED ", payload["attempts"][0]{"cached_tokens"}.getInt(-1)
  echo "USAGE_UNKNOWN_2 ", payload["attempts"][1]{"usage_unknown"}.getBool(false)

when isMainModule:
  main()
