## Local proof for Code Zero `--provider=openai-compatible` (Luna/Standard wire + resume).
## Uses 127.0.0.1 loopback, a fake API key, and the existing Nim quota fixture.
## Never calls a paid network endpoint.

import std/[asyncdispatch, asynchttpserver, json, net, options, os, osproc, strtabs, strutils, streams]
import nimagent
import ../examples/codezero/application
import nimagent/providers/openai_compatible

var passedCount = 0
var failedCount = 0

proc check(cond: bool, label: string) =
  if cond:
    echo "  [OK] ", label
    inc passedCount
  else:
    echo "  [FAIL] ", label
    inc failedCount

proc makeTempDir(tag: string): string =
  result = getTempDir() / ("cz_oai_" & tag & "_" & $getCurrentProcessId() & "_" & $nowUnixMs())
  createDir(result)

proc runArgv(bin: string, args: openArray[string], env: StringTableRef = nil): tuple[exitCode: int, output: string] =
  let res = runSubprocessArgv(
    bin,
    args,
    env = env,
    timeoutMs = 180_000
  )
  result.exitCode = res.exitCode
  result.output = res.output
  if res.launchFailed:
    result.exitCode = -1
    result.output = res.launchError & "\n" & res.output

proc compileCli(sharedRoot: string): string =
  let bin = sharedRoot / "code_zero_cli_oai"
  let src = getCurrentDir() / "examples" / "code_zero_cli.nim"
  let cmd =
    "nim c -d:release -d:ssl --hints:off --warnings:off --path:src -o:" &
    quoteShell(bin) & " " & quoteShell(src)
  let res = execCmdEx(cmd)
  doAssert res.exitCode == 0, "Failed to compile code_zero_cli: " & res.output
  return bin

echo "\n[Suite] Code Zero openai-compatible provider (local HTTP proof)"

# ── 1. Offline request-body contract for Luna + tools ─────────────────────────
block:
  var opts = defaultGenerationOptions()
  opts.temperature = some(0.0)
  opts.maxTokens = some(2048)
  opts.useMaxCompletionTokens = true
  opts.reasoningEffort = "none"
  let tools = %*[{
    "type": "function",
    "function": {"name": "recordPatchProposal", "parameters": {"type": "object"}}
  }]
  let body = buildOpenAIRequestBody(
    "gpt-5.6-luna",
    @[systemMsg("sys"), userMsg("fix")],
    toolsSchema = tools,
    opts = opts
  )
  check(body{"model"}.getStr() == "gpt-5.6-luna", "Body model is gpt-5.6-luna")
  check(body{"reasoning_effort"}.getStr() == "none", "Body includes reasoning_effort=none")
  check(body{"max_completion_tokens"}.getInt(0) == 2048, "Body includes max_completion_tokens=2048")
  check(not body.hasKey("max_tokens"), "Body omits deprecated max_tokens when useMaxCompletionTokens")
  check(body.hasKey("tools") and body["tools"].len == 1, "Body includes tools schema")

# ── 2. Loopback generate(): capture wire JSON + known token counters ──────────
block:
  var server = newAsyncHttpServer()
  server.listen(Port(0), "127.0.0.1")
  let portNum = int(server.getPort())
  var capturedPath = ""
  var capturedAuth = ""
  var capturedBody: JsonNode = nil
  var httpCalls = 0

  proc handleOne() {.async.} =
    await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
      {.cast(gcsafe).}:
        inc httpCalls
        capturedPath = req.url.path
        capturedAuth = req.headers.getOrDefault("Authorization")
        capturedBody = parseJson(req.body)
        var reply = %*{
          "id": "chatcmpl_local_1",
          "model": "gpt-5.6-luna",
          "choices": [{
            "index": 0,
            "finish_reason": "tool_calls",
            "message": {
              "role": "assistant",
              "content": "",
              "tool_calls": [{
                "id": "call_local_1",
                "type": "function",
                "function": {
                  "name": "recordPatchProposal",
                  "arguments": $(%*{
                    "declaredFiles": ["src/quota_calc.nim"],
                    "rationale": "subtract used",
                    "patchContent": FixtureNominalUnifiedPatch
                  })
                }
              }]
            }
          }],
          "usage": {"prompt_tokens": 1111, "completion_tokens": 222, "total_tokens": 1333}
        }
        reply["choices"][0]["message"]["content"] = newJNull()
        await req.respond(Http200, $reply, newHttpHeaders([("Content-Type", "application/json")]))
    )

  let p = newOpenAIProvider(
    apiKey = "sk-fake-local-only",
    model = "gpt-5.6-luna",
    baseUrl = "http://127.0.0.1:" & $portNum & "/v1"
  )
  p.options.reasoningEffort = "none"
  p.options.maxTokens = some(2048)
  p.options.useMaxCompletionTokens = true
  p.options.timeoutMs = 15_000
  p.options.maxRetries = 0

  let schema = %*[{
    "type": "function",
    "function": {"name": "recordPatchProposal", "parameters": {"type": "object"}}
  }]
  let serveFut = handleOne()
  var msg = Message(role: Role.Assistant, content: "")
  var ok = false
  try:
    msg = waitFor p.generate(@[userMsg("propose fix")], toolsSchema = schema)
    ok = true
  except CatchableError as e:
    echo "  [FAIL] generate raised: ", e.msg
  waitFor serveFut
  server.close()

  check(ok, "Loopback generate succeeded")
  check(httpCalls == 1, "Exactly one HTTP call")
  check(capturedPath == "/v1/chat/completions", "Path is /v1/chat/completions")
  check(capturedAuth == "Bearer sk-fake-local-only", "Authorization bearer present (local fake key)")
  check(capturedBody != nil and capturedBody{"model"}.getStr() == "gpt-5.6-luna", "Captured model")
  check(capturedBody{"reasoning_effort"}.getStr() == "none", "Captured reasoning_effort=none")
  check(capturedBody{"max_completion_tokens"}.getInt(0) == 2048, "Captured max_completion_tokens")
  check(capturedBody.hasKey("tools"), "Captured tools")
  check(ok and msg.toolCalls.len == 1 and msg.toolCalls[0].name == "recordPatchProposal",
    "Valid tool call decoded")
  check(ok and msg.usage.promptTokens == 1111 and msg.usage.completionTokens == 222 and
        msg.usage.totalTokens == 1333, "Known token counters decoded")

# ── 2b. Per-request GenerationOptions isolation (no shared provider mutation) ──
block:
  var server = newAsyncHttpServer()
  server.listen(Port(0), "127.0.0.1")
  let portNum = int(server.getPort())
  var capturedBody: JsonNode = nil

  proc handleOne() {.async.} =
    await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
      {.cast(gcsafe).}:
        capturedBody = parseJson(req.body)
        let reply = %*{
          "id": "chatcmpl_local_iso",
          "model": "gpt-5.6-luna",
          "choices": [{
            "index": 0,
            "finish_reason": "stop",
            "message": {"role": "assistant", "content": "ok"}
          }],
          "usage": {"prompt_tokens": 10, "completion_tokens": 2, "total_tokens": 12}
        }
        await req.respond(Http200, $reply, newHttpHeaders([("Content-Type", "application/json")]))
    )

  let p = newOpenAIProvider(
    apiKey = "sk-fake-local-only",
    model = "gpt-5.6-luna",
    baseUrl = "http://127.0.0.1:" & $portNum & "/v1"
  )
  p.options.maxRetries = 0
  var reqOpts = snapshotGenerationOptions(p.options)
  reqOpts.reasoningEffort = "low"
  reqOpts.maxTokens = some(512)
  reqOpts.useMaxCompletionTokens = true

  let serveFut = handleOne()
  discard waitFor p.generate(@[userMsg("isolated call")], nil, false, reqOpts)
  waitFor serveFut
  server.close()

  check(p.options.reasoningEffort == "", "Shared provider reasoningEffort stayed untouched")
  check(not p.options.useMaxCompletionTokens, "Shared provider useMaxCompletionTokens stayed false")
  check(capturedBody != nil and capturedBody{"reasoning_effort"}.getStr() == "low",
    "Per-request reasoning_effort=low sent on wire")
  check(capturedBody != nil and capturedBody{"max_completion_tokens"}.getInt(0) == 512,
    "Per-request max_completion_tokens=512 sent on wire")

# ── 3/4/5. CLI fixture delivery, independent verify, resume --provider=none, invalid config ──
block:
  let shared = makeTempDir("shared")
  defer: removeDir(shared)
  let cliBin = compileCli(shared)

  # Invalid configuration must fail before any HTTP accept.
  block:
    var server = newAsyncHttpServer()
    server.listen(Port(0), "127.0.0.1")
    let portNum = int(server.getPort())
    var hits = 0
    proc acceptOnce() {.async.} =
      try:
        await server.acceptRequest(proc(req: Request) {.async, gcsafe.} =
          {.cast(gcsafe).}:
            inc hits
            await req.respond(Http500, "should-not-be-called")
        )
      except CatchableError:
        discard
    let acceptFut = acceptOnce()
    let env = newStringTable(modeCaseSensitive)
    for k in ["PATH", "HOME", "USER", "LANG", "LC_ALL"]:
      if existsEnv(k): env[k] = getEnv(k)
    # Explicitly ensure key is absent
    let dir = makeTempDir("invalid_cfg")
    defer: removeDir(dir)
    let fx = createCodeZeroNimFixture(dir, sessionId = "cz_oai_invalid")
    writeFile(fx.runDir.parentDir / "task_config.json", pretty(fx.taskConfig.toJson()))
    # createCodeZeroNimFixture returns taskConfig but write path: use fixture's implied root
    let cfgPath = dir / "task_config.json"
    writeFile(cfgPath, pretty(fx.taskConfig.toJson()))
    let res = runArgv(
      cliBin,
      [
        "run",
        "--config=" & cfgPath,
        "--provider=openai-compatible",
        "--model=gpt-5.6-luna",
        "--base-url=http://127.0.0.1:" & $portNum & "/v1",
        "--max-completion-tokens=2048",
        "--json"
      ],
      env = env
    )
    server.close()
    try: waitFor acceptFut except CatchableError: discard
    check(res.exitCode != 0, "Invalid config (missing OPENAI_API_KEY) fails non-zero")
    check(hits == 0, "Invalid config makes zero HTTP calls")
    check("API key" in res.output or "OPENAI_API_KEY" in res.output,
      "Invalid config error mentions missing API key")

  # Full run against loopback returning the nominal fixture patch.
  # The HTTP server runs in a dedicated OS thread so the sync CLI subprocess can connect
  # while the main test thread blocks in runSubprocessArgv.
  block:
    let dir = makeTempDir("delivery")
    defer: removeDir(dir)
    let fx = createCodeZeroNimFixture(dir, sessionId = "cz_oai_delivery")
    let cfgPath = dir / "task_config.json"
    writeFile(cfgPath, pretty(fx.taskConfig.toJson()))
    let capturePath = dir / "http_capture.jsonl"
    let patchPath = dir / "nominal_fix.patch"
    writeFile(capturePath, "")
    writeFile(patchPath, FixtureNominalUnifiedPatch)

    let stubScript = dir / "luna_stub_server.py"
    writeFile(stubScript, """
import json, socketserver, http.server, sys
from pathlib import Path
CAPTURE = Path(sys.argv[1])
PATCH = Path(sys.argv[2]).read_text()
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get('Content-Length', '0'))
        body = self.rfile.read(n)
        with CAPTURE.open('a') as f:
            f.write(body.decode() + '\n')
        args = json.dumps({
            "declaredFiles": ["src/quota_calc.nim"],
            "rationale": "remainingQuota must subtract used",
            "patchContent": PATCH
        })
        reply = {
            "id": "chatcmpl_fix",
            "model": "gpt-5.6-luna",
            "choices": [{
                "index": 0,
                "finish_reason": "tool_calls",
                "message": {
                    "role": "assistant",
                    "content": None,
                    "tool_calls": [{
                        "id": "call_fix_1",
                        "type": "function",
                        "function": {"name": "recordPatchProposal", "arguments": args}
                    }]
                }
            }],
            "usage": {"prompt_tokens": 900, "completion_tokens": 120, "total_tokens": 1020}
        }
        data = json.dumps(reply).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *args):
        pass
class ReusableTCPServer(socketserver.TCPServer):
    allow_reuse_address = True
httpd = ReusableTCPServer(('127.0.0.1', 0), H)
print(httpd.server_address[1], flush=True)
httpd.serve_forever()
""")
    let stub = startProcess(
      findExe("python3"),
      args = @[stubScript, capturePath, patchPath],
      options = {poUsePath}
    )
    defer:
      stub.terminate()
      discard stub.waitForExit()
      stub.close()
    let portLine = stub.outputStream.readLine()
    let portNum = parseInt(portLine.strip())

    let env = newStringTable(modeCaseSensitive)
    for k in ["PATH", "HOME", "USER", "LANG", "LC_ALL", "TMPDIR"]:
      if existsEnv(k): env[k] = getEnv(k)
    env["OPENAI_API_KEY"] = "sk-fake-local-delivery"

    # Process 1: stop after apply_patch
    proc lastJsonObject(raw: string): JsonNode =
      var last: JsonNode = nil
      for line in raw.strip().splitLines():
        let t = line.strip()
        if t.startsWith("{") and t.endsWith("}"):
          try: last = parseJson(t) except CatchableError: discard
      if last == nil:
        raise newException(ValueError, "No JSON object in output:\n" & raw)
      return last

    let p1 = runArgv(
      cliBin,
      [
        "run",
        "--config=" & cfgPath,
        "--provider=openai-compatible",
        "--model=gpt-5.6-luna",
        "--base-url=http://127.0.0.1:" & $portNum & "/v1",
        "--reasoning-effort=none",
        "--max-completion-tokens=2048",
        "--stop-after=apply_patch",
        "--json"
      ],
      env = env
    )
    if p1.exitCode != 0:
      echo "  [diag p1 rc=", p1.exitCode, "]\n", p1.output
    check(p1.exitCode == 0, "Process1 openai-compatible run exit 0")
    var p1Json: JsonNode = nil
    var p1Parsed = false
    try:
      p1Json = lastJsonObject(p1.output)
      p1Parsed = true
    except CatchableError as e:
      echo "  [diag p1 parse] ", e.msg
    check(p1Parsed, "Process1 emitted JSON summary")
    if p1Parsed:
      check(p1Json{"status"}.getStr() == "tosSuspended", "Process1 controlled stop")
      check(p1Json{"suspensionCode"}.getStr() == "controlled_stop", "Process1 suspension=controlled_stop")
    let captureAfterP1 = if fileExists(capturePath): readFile(capturePath).strip().splitLines() else: @[]
    let httpAfterP1 = captureAfterP1.len
    check(httpAfterP1 >= 1, "Process1 made at least one HTTP call")
    var lastBody: JsonNode = nil
    if httpAfterP1 >= 1:
      lastBody = parseJson(captureAfterP1[^1])
    check(lastBody != nil and lastBody{"reasoning_effort"}.getStr() == "none",
      "Process1 request has reasoning_effort=none")
    check(lastBody != nil and lastBody{"max_completion_tokens"}.getInt(0) == 2048,
      "Process1 request has max_completion_tokens=2048")
    check(lastBody != nil and lastBody.hasKey("tools"), "Process1 request includes tools")

    # Process 2: resume without provider — zero new HTTP
    let p2 = runArgv(
      cliBin,
      ["resume", "--config=" & cfgPath, "--provider=none", "--json"],
      env = env
    )
    if p2.exitCode != 0:
      echo "  [diag p2 rc=", p2.exitCode, "]\n", p2.output
    check(p2.exitCode == 0, "Process2 resume --provider=none exit 0")
    var p2Json: JsonNode = nil
    var p2Parsed = false
    try:
      p2Json = lastJsonObject(p2.output)
      p2Parsed = true
    except CatchableError as e:
      echo "  [diag p2 parse] ", e.msg
    check(p2Parsed, "Process2 emitted JSON summary")
    if p2Parsed:
      check(p2Json{"status"}.getStr() == "tosCompleted", "Process2 completed")
      check(p2Json{"businessStatus"}.getStr() == "bcsPassed", "Process2 business passed")
    let captureAfterP2 = if fileExists(capturePath): readFile(capturePath).strip().splitLines() else: @[]
    check(captureAfterP2.len == httpAfterP1, "Resume --provider=none adds zero HTTP calls")

    if p2Parsed and p2Json.hasKey("deliveryReport") and p2Json["deliveryReport"].kind == JObject:
      let rep = p2Json["deliveryReport"]
      check(rep{"allValidationsPassed"}.getBool() == true, "Delivery allValidationsPassed")
      check(rep{"fingerprintsMatch"}.getBool() == true, "Delivery fingerprintsMatch")
      check(rep{"businessVerdict"}.getStr() == "conforme", "Delivery verdict conforme")
      let testedFp = rep{"testedSourceFingerprint"}.getStr()
      check(testedFp.len > 0 and testedFp == rep{"deliveredSourceFingerprint"}.getStr(),
        "Delivered fingerprint bound to tested fingerprint")

      let applyAuditPath = fx.buildRootPath / "audit" / "patch_applications.jsonl"
      if fileExists(applyAuditPath):
        let applyAudit = readFile(applyAuditPath).strip().splitLines()
        check(applyAudit.len == 1, "Patch applied exactly once across run+resume")
      else:
        check(false, "Patch applications audit missing")

      # Independent verification on a fresh checkout at the same baseCommit
      let indep = makeTempDir("indep")
      defer:
        discard runGit(fx.repoPath, ["worktree", "remove", "--force", "--", indep])
        try: removeDir(indep) except CatchableError: discard
      let addRes = runGit(fx.repoPath, ["worktree", "add", "--detach", "--", indep, fx.baseCommit])
      check(addRes.exitCode == 0, "Independent worktree created")
      let diffPath = fx.runDir / rep{"deliveredDiffRelPath"}.getStr()
      let applyRes = runGit(indep, ["apply", "--whitespace=nowarn", "--", diffPath])
      check(applyRes.exitCode == 0, "Independent git apply of delivered.patch")
      let nimBin = resolveNimBinary()
      let targeted = execCmdEx(
        quoteShell(nimBin) & " c -r --hints:off --warnings:off --path:src " &
        "--nimcache:" & quoteShell(indep / "nimcache_t") & " " &
        "-o:" & quoteShell(indep / "bin_t") & " tests/test_targeted_bug.nim",
        workingDir = indep
      )
      let suite = execCmdEx(
        quoteShell(nimBin) & " c -r --hints:off --warnings:off --path:src " &
        "--nimcache:" & quoteShell(indep / "nimcache_s") & " " &
        "-o:" & quoteShell(indep / "bin_s") & " tests/test_regression_suite.nim",
        workingDir = indep
      )
      check(targeted.exitCode == 0 and "TARGETED_OK" in targeted.output,
        "Independent targeted test green")
      check(suite.exitCode == 0 and "REGRESSION_SUITE_OK" in suite.output,
        "Independent regression suite green")
    else:
      check(false, "Process2 deliveryReport missing")

echo "\nPassed=", passedCount, " Failed=", failedCount
if failedCount > 0:
  quit(1)
