## Tests for Modular `ExecutionJournal` Sinks (`journal_sql`, `journal_http`) & Binary Isolation

import std/[unittest, asyncdispatch, json, os, osproc, strutils]
import ../src/nimagent
import ../src/nimagent/runtime/journal_sql
import ../src/nimagent/runtime/journal_http

type
  SinkTestProvider = ref object of LLMProvider
    replies*: seq[Message]
    idx*: int
    model: string

method resolvedModel(p: SinkTestProvider): string = p.model
method copyWithModel(p: SinkTestProvider, model: string): LLMProvider =
  SinkTestProvider(replies: p.replies, idx: p.idx, model: model,
    options: snapshotGenerationOptions(p.options))

method generate*(
  p: SinkTestProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  if p.idx < p.replies.len:
    result = p.replies[p.idx]
    inc p.idx
  else:
    result = Message(
      role: Role.Assistant,
      content: "Done.",
      usage: TokenUsage(promptTokens: 12, completionTokens: 6, totalTokens: 18)
    )

suite "Modular ExecutionJournal Sinks (SQL, HTTP & Zero-Bloat Module Isolation)":

  test "1. ExecutionJournal accepts sinks as arguments and captures 100% of events (including config & planning)":
    # demFull: operational SQL audit keeps plan/config text for this regression.
    let sqlMem = newSqliteJournalSink(":memory:", mode = jsmStrict, exportMode = demFull)
    defer: sqlMem.close()

    let customJournal = newExecutionJournal("sess_unified_hub", sinks = [JournalSink(sqlMem)])
    var cfg = defaultConfig()
    cfg.enableTracing = false

    let prov = SinkTestProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "1. Check state\n2. Summarize",
        usage: TokenUsage(promptTokens: 10, completionTokens: 8, totalTokens: 18)
      ),
      Message(
        role: Role.Assistant,
        content: "Final summary ready.",
        usage: TokenUsage(promptTokens: 20, completionTokens: 10, totalTokens: 30)
      )
    ])

    let ag = newAgent(
      name = "UnifiedHubAgent",
      provider = prov,
      config = cfg,
      executionMode = emPlanAndExecute,
      journal = customJournal
    )
    ag.allowedRuntimeConfigs = {cfgModel}
    ag.applyRuntimeConfig(%*{"model": "gpt-4.1-mini"})

    let outText = waitFor ag.run("Summarize the system")
    check outText == "Final summary ready."

    let storedEvents = sqlMem.readEventsFromSqlite(sessionId = ag.session.sessionId)
    check storedEvents.len == ag.journal.events.len

    var sawConfigEvent = false
    var sawPlanEvent = false
    for ev in storedEvents:
      if ev.kind == jekConfigUpdated and ev.attributes{"model"}.getStr() == "gpt-4.1-mini":
        sawConfigEvent = true
      elif ev.kind == jekPlanGenerated and "1. Check state" in ev.message:
        sawPlanEvent = true
    check sawConfigEvent == true
    check sawPlanEvent == true

  test "2. Standalone SQLite sink persists SQL-safe events/checkpoints and recovers asStartedIndeterminate":
    let workdir = getTempDir() / ("nimagent_sql_sink_" & $getCurrentProcessId())
    if dirExists(workdir): removeDir(workdir)
    createDir(workdir)
    defer:
      if dirExists(workdir): removeDir(workdir)

    let dbPath = workdir / "journal.sqlite"

    block:
      let sqlSink = newSqliteJournalSink(
        dbPath, tablePrefix = "na_", mode = jsmStrict, exportMode = demFull)
      let j = newExecutionJournal("sess_sql_crash", sinks = [JournalSink(sqlSink)])
      let runId = j.newRunId()

      # Include quotes, semicolons, newlines and unicode to verify prepared-statement safety
      let trickyMsg = "User said: O'Reilly'; DROP TABLE na_journal_events; -- 🚀\nLine2"
      discard j.emitEvent(jekRunStarted, runId = runId, message = trickyMsg)
      discard j.emitEvent(
        jekToolRequested,
        runId = runId,
        actionId = "act_wire",
        attributes = %*{"toolCallId": "tc_sql_1", "toolName": "sendWire", "arguments": """{"iban":"FR76"}"""}
      )
      discard j.emitEvent(
        jekToolStarted,
        runId = runId,
        actionId = "act_wire",
        message = "Executing sendWire",
        attributes = %*{"toolCallId": "tc_sql_1", "toolName": "sendWire", "arguments": """{"iban":"FR76"}"""}
      )
      discard j.saveCheckpoint(
        runId = runId,
        step = 1,
        lastEntryId = "msg_1",
        lastManifestId = "mf_1",
        summaryVersion = 0
      )
      j.closeSinks()

    # Recover full journal directly from SQLite in a fresh instance
    block:
      let (recJournal, recSink) = recoverJournalFromSqlite(
        sessionId = "sess_sql_crash",
        dbPath = dbPath,
        tablePrefix = "na_",
        keepOpenAsSink = true
      )
      defer: recSink.close()

      check recJournal.events.len == 4
      check "DROP TABLE na_journal_events" in recJournal.events[0].message
      check recJournal.checkpoints.len == 1
      check recJournal.checkpoints[0].lastManifestId == "mf_1"

      let indet = recJournal.indeterminateActions()
      check indet.len == 1
      check indet[0].actionId == "act_wire"
      check indet[0].toolName == "sendWire"
      check indet[0].state == asStartedIndeterminate

    # Also verify PostgreSQL dialect callback (`$1..$N` placeholders, zero SQLite handle)
    var seenStatements: seq[string] = @[]
    var seenParamCounts: seq[int] = @[]
    let pgSink = newSqlCallbackSink(
      dialect = sqlPostgres,
      tablePrefix = "pg_",
      exec = proc(sql: string, params: seq[string]) =
        seenStatements.add(sql)
        seenParamCounts.add(params.len)
    )
    let pgJournal = newExecutionJournal("sess_pg", sinks = [JournalSink(pgSink)])
    discard pgJournal.emitEvent(jekRunStarted, runId = "run_0001", message = "PG hello")
    check seenStatements.len == 5 # 4 DDL statements + 1 INSERT
    check "$16" in seenStatements[^1]
    check "ON CONFLICT (event_id) DO NOTHING" in seenStatements[^1]
    check seenParamCounts[^1] == 16

  test "3. Standalone HTTP sink posts canonical batches over real loopback HTTP and enforces BestEffort vs Strict":
    let workdir = getTempDir() / ("nimagent_http_sink_" & $getCurrentProcessId())
    if dirExists(workdir): removeDir(workdir)
    createDir(workdir)
    defer:
      if dirExists(workdir): removeDir(workdir)

    let portFile = workdir / "port.txt"
    let logFile = workdir / "received_posts.jsonl"
    let serverPy = workdir / "tower_server.py"

    writeFile(serverPy, """
import http.server, json, socketserver, sys

port_file, log_file = sys.argv[1], sys.argv[2]

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass
    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length).decode("utf-8")
        if self.path == "/fail503":
            self.send_response(503)
            self.end_headers()
            self.wfile.write(b"tower unavailable")
            return
        rec = {
            "path": self.path,
            "auth": self.headers.get("Authorization", ""),
            "body": json.loads(raw),
        }
        with open(log_file, "a", encoding="utf-8") as f:
            f.write(json.dumps(rec) + "\n")
        self.send_response(202)
        self.end_headers()
        self.wfile.write(b'{"accepted":true}')

with socketserver.TCPServer(("127.0.0.1", 0), Handler) as httpd:
    port = httpd.server_address[1]
    with open(port_file, "w", encoding="utf-8") as f:
        f.write(str(port))
    httpd.serve_forever()
""")

    let srvProc = startProcess(
      "python3",
      args = [serverPy, portFile, logFile],
      options = {poUsePath}
    )
    defer:
      if srvProc.running:
        srvProc.terminate()
        discard srvProc.waitForExit()
      srvProc.close()

    var port = ""
    for _ in 0 ..< 50:
      if fileExists(portFile):
        port = readFile(portFile).strip()
        if port.len > 0:
          break
      sleep(50)
    check port.len > 0

    # 3a. Batched HTTP sink (`batchSize = 4`) flushes automatically on `jekRunCompleted`
    let httpSink = newHttpJournalSink(
      endpointUrl = "http://127.0.0.1:" & port & "/v1/journal",
      bearerToken = "tower-secret-42",
      batchSize = 4,
      mode = jsmStrict
    )
    var cfg = defaultConfig()
    cfg.enableTracing = false
    let prov = SinkTestProvider(replies: @[
      Message(
        role: Role.Assistant,
        content: "Tower run ok.",
        usage: TokenUsage(promptTokens: 15, completionTokens: 5, totalTokens: 20)
      )
    ])
    let ag = newAgent("TowerWorker", provider = prov, config = cfg, sinks = [JournalSink(httpSink)])
    let ans = waitFor ag.run("Ping control tower")
    check ans == "Tower run ok."
    httpSink.close()

    check fileExists(logFile)
    let posts = readFile(logFile).strip().splitLines()
    check posts.len >= 2
    var totalDeliveredEvents = 0
    for line in posts:
      let entry = parseJson(line)
      check entry["auth"].getStr() == "Bearer tower-secret-42"
      for rec in entry["body"]["records"]:
        if rec["recordType"].getStr() == "event":
          inc totalDeliveredEvents
          check rec["event"].hasKey("traceId")
          check rec["event"].hasKey("kind")
    check totalDeliveredEvents == ag.journal.events.len

    # 3b. `jsmBestEffort` tolerates 503 without raising, while `jsmStrict` raises `StorageError`!
    let bestEffort503 = newHttpJournalSink(
      endpointUrl = "http://127.0.0.1:" & port & "/fail503",
      batchSize = 1,
      mode = jsmBestEffort
    )
    let jSoft = newExecutionJournal("sess_soft_503", sinks = [JournalSink(bestEffort503)])
    discard jSoft.emitEvent(jekRunStarted, runId = "run_0001", message = "continues despite 503")
    check jSoft.events.len == 1

    let strict503 = newHttpJournalSink(
      endpointUrl = "http://127.0.0.1:" & port & "/fail503",
      batchSize = 1,
      mode = jsmStrict
    )
    let jStrict = newExecutionJournal("sess_strict_503", sinks = [JournalSink(strict503)])
    var strictRaised = false
    try:
      discard jStrict.emitEvent(jekRunStarted, runId = "run_0001", message = "must fail closed")
    except StorageError:
      strictRaised = true
    check strictRaised == true

  test "4. Module & binary isolation: importing nimagent or journal never compiles/links SQL or HTTP sinks":
    let workdir = getTempDir() / ("nimagent_iso_" & $getCurrentProcessId())
    if dirExists(workdir): removeDir(workdir)
    createDir(workdir)
    defer:
      if dirExists(workdir): removeDir(workdir)

    let nimExe = getCurrentCompilerExe()
    let repoSrc = parentDir(parentDir(currentSourcePath())) / "src"

    # Case A: Standard agent (`import nimagent`) -> ZERO `journal_sql`, ZERO `journal_http`, ZERO `libsqlite3`!
    let minimalSrc = workdir / "only_core_agent.nim"
    let minimalCache = workdir / "nc_core"
    let minimalBin = workdir / "only_core_agent_bin"
    writeFile(minimalSrc, """
import nimagent
let j = newExecutionJournal("iso_sess")
discard j.emitEvent(jekRunStarted, message = "isolated")
""")
    let (compOutA, compCodeA) = execCmdEx(
      quoteShellCommand([
        nimExe, "c", "-d:ssl", "--hints:off",
        "--path:" & repoSrc,
        "--nimcache:" & minimalCache,
        "-o:" & minimalBin,
        minimalSrc
      ])
    )
    check compCodeA == 0
    if compCodeA != 0: echo compOutA

    var cacheFilesA: seq[string] = @[]
    for kind, p in walkDir(minimalCache):
      if kind == pcFile:
        cacheFilesA.add(extractFilename(p))
    let joinedCacheA = cacheFilesA.join("\n")
    check "journal_sql" notin joinedCacheA
    check "journal_http" notin joinedCacheA

    when defined(linux):
      let (lddOutA, lddCodeA) = execCmdEx(quoteShellCommand(["ldd", minimalBin]))
      check lddCodeA == 0
      check "sqlite3" notin lddOutA

    # Case B: Agent importing ONLY `journal_sql` -> compiles `journal_sql`, STILL ZERO `journal_http`!
    let sqlOnlySrc = workdir / "only_sql_agent.nim"
    let sqlOnlyCache = workdir / "nc_sql"
    let sqlOnlyBin = workdir / "only_sql_agent_bin"
    writeFile(sqlOnlySrc, """
import nimagent/runtime/journal
import nimagent/runtime/journal_sql
let s = newSqliteJournalSink(":memory:")
let j = newExecutionJournal("sql_iso", sinks = [JournalSink(s)])
discard j.emitEvent(jekRunStarted, message = "sql only")
s.close()
""")
    let (_, compCodeB) = execCmdEx(
      quoteShellCommand([
        nimExe, "c", "--hints:off",
        "--path:" & repoSrc,
        "--nimcache:" & sqlOnlyCache,
        "-o:" & sqlOnlyBin,
        sqlOnlySrc
      ])
    )
    check compCodeB == 0
    var cacheFilesB: seq[string] = @[]
    for kind, p in walkDir(sqlOnlyCache):
      if kind == pcFile:
        cacheFilesB.add(extractFilename(p))
    let joinedCacheB = cacheFilesB.join("\n")
    check "journal_sql" in joinedCacheB
    check "journal_http" notin joinedCacheB

    # Case C: Agent importing ONLY `journal_http` -> compiles `journal_http`, STILL ZERO `journal_sql` / `libsqlite3`!
    let httpOnlySrc = workdir / "only_http_agent.nim"
    let httpOnlyCache = workdir / "nc_http"
    let httpOnlyBin = workdir / "only_http_agent_bin"
    writeFile(httpOnlySrc, """
import nimagent/runtime/journal
import nimagent/runtime/journal_http
let h = newHttpJournalSink("http://127.0.0.1:9/ingest")
let j = newExecutionJournal("http_iso", sinks = [JournalSink(h)])
discard j.emitEvent(jekRunStarted, message = "http only")
""")
    let (_, compCodeC) = execCmdEx(
      quoteShellCommand([
        nimExe, "c", "-d:ssl", "--hints:off",
        "--path:" & repoSrc,
        "--nimcache:" & httpOnlyCache,
        "-o:" & httpOnlyBin,
        httpOnlySrc
      ])
    )
    check compCodeC == 0
    var cacheFilesC: seq[string] = @[]
    for kind, p in walkDir(httpOnlyCache):
      if kind == pcFile:
        cacheFilesC.add(extractFilename(p))
    let joinedCacheC = cacheFilesC.join("\n")
    check "journal_http" in joinedCacheC
    check "journal_sql" notin joinedCacheC
