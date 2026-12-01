## nimagent - Standalone SQL Sink for `ExecutionJournal`
## =====================================================
## Opt-in module (`import nimagent/runtime/journal_sql`).
## NOT imported by `nimagent/runtime/journal` or `nimagent` by default, so agents
## that do not import this module never link `libsqlite3` or compile SQL code.
##
## Supports:
## 1. Native zero-dependency SQLite3 (`newSqliteJournalSink`) via dynamic FFI
##    with prepared statements (`SQLITE_TRANSIENT`), WAL mode, and full journal
##    recovery (`recoverJournalFromSqlite`).
## 2. Any external SQL driver (`PostgreSQL`, `MySQL`, `db_connector`, etc.) via
##    `newSqlCallbackSink` sharing the exact same schema and parameter builders.
##
## Export mode: constructors default to `demMetadata` (column `message` +
## `payload_json` projected). Pass `exportMode = demFull` for operational SQL
## audit / `recoverJournalFromSqlite` when action arguments must round-trip.
## Resume from `StorageBackend` is unaffected (always full-fidelity).

import std/[json, os, strutils]
import ./errors
import ./journal
import ../storage/posix_perms
import ../utils/platform

export journal

const
  SqliteLib =
    when NimAgentPlatformWindows: "sqlite3.dll"
    elif NimAgentPlatformMacOS: "libsqlite3.dylib"
    else: "libsqlite3.so.0"

  SQLITE_OK = 0'i32
  SQLITE_ROW = 100'i32
  SQLITE_DONE = 101'i32

type
  SqliteDb = pointer
  SqliteStmt = pointer
  SqliteDestructor = pointer

  SqlDialect* = enum
    sqlSqlite
    sqlPostgres
    sqlGeneric

  SqlExecCallback* = proc(sql: string, params: seq[string]) {.closure.}

  SqlJournalSink* = ref object of JournalSink
    dialect*: SqlDialect
    tablePrefix*: string
    dbPath*: string
    dbHandle: SqliteDb
    execCallback*: SqlExecCallback
    closed*: bool

const SQLITE_TRANSIENT = cast[SqliteDestructor](-1)

proc sqlite3_open(filename: cstring, ppDb: ptr SqliteDb): int32 {.cdecl, dynlib: SqliteLib, importc.}
proc sqlite3_close(db: SqliteDb): int32 {.cdecl, dynlib: SqliteLib, importc.}
proc sqlite3_errmsg(db: SqliteDb): cstring {.cdecl, dynlib: SqliteLib, importc.}
proc sqlite3_exec(
  db: SqliteDb,
  sql: cstring,
  callback: pointer,
  arg: pointer,
  errmsg: ptr cstring
): int32 {.cdecl, dynlib: SqliteLib, importc.}
proc sqlite3_prepare_v2(
  db: SqliteDb,
  zSql: cstring,
  nByte: int32,
  ppStmt: ptr SqliteStmt,
  pzTail: ptr cstring
): int32 {.cdecl, dynlib: SqliteLib, importc.}
proc sqlite3_bind_text(
  stmt: SqliteStmt,
  idx: int32,
  val: cstring,
  nByte: int32,
  destructor: SqliteDestructor
): int32 {.cdecl, dynlib: SqliteLib, importc.}
proc sqlite3_step(stmt: SqliteStmt): int32 {.cdecl, dynlib: SqliteLib, importc.}
proc sqlite3_finalize(stmt: SqliteStmt): int32 {.cdecl, dynlib: SqliteLib, importc.}
proc sqlite3_column_text(stmt: SqliteStmt, iCol: int32): cstring {.cdecl, dynlib: SqliteLib, importc.}

proc validateSqlIdentifier(ident: string): string =
  if ident.len == 0:
    raise newException(StorageError, "SQL table prefix must not be empty.")
  for ch in ident:
    if ch notin {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '_'}:
      raise newException(StorageError, "Invalid character in SQL identifier '" & ident & "'.")
  ident

proc placeholder(dialect: SqlDialect, idx1Based: int): string {.inline.} =
  if dialect == sqlPostgres: "$" & $idx1Based
  else: "?"

proc buildPlaceholders(dialect: SqlDialect, count: int): string =
  var parts = newSeqOfCap[string](count)
  for i in 1 .. count:
    parts.add(placeholder(dialect, i))
  parts.join(", ")

proc eventsTableName*(prefix: string): string =
  validateSqlIdentifier(prefix) & "journal_events"

proc checkpointsTableName*(prefix: string): string =
  validateSqlIdentifier(prefix) & "journal_checkpoints"

proc buildSchemaStatements*(dialect: SqlDialect, prefix: string): seq[string] =
  let evTbl = eventsTableName(prefix)
  let cpTbl = checkpointsTableName(prefix)
  @[
    "CREATE TABLE IF NOT EXISTS " & evTbl & " (" &
      "event_id TEXT PRIMARY KEY, " &
      "seq_no BIGINT NOT NULL, " &
      "session_id TEXT NOT NULL, " &
      "run_id TEXT NOT NULL, " &
      "action_id TEXT NOT NULL, " &
      "parent_action_id TEXT NOT NULL, " &
      "kind TEXT NOT NULL, " &
      "timestamp_ms BIGINT NOT NULL, " &
      "duration_ms BIGINT NOT NULL, " &
      "prompt_tokens INTEGER NOT NULL, " &
      "completion_tokens INTEGER NOT NULL, " &
      "total_tokens INTEGER NOT NULL, " &
      "manifest_id TEXT NOT NULL, " &
      "artifact_id TEXT NOT NULL, " &
      "message TEXT NOT NULL, " &
      "payload_json TEXT NOT NULL" &
    ");",
    "CREATE INDEX IF NOT EXISTS idx_" & evTbl & "_session_seq ON " & evTbl & " (session_id, seq_no);",
    "CREATE TABLE IF NOT EXISTS " & cpTbl & " (" &
      "checkpoint_id TEXT PRIMARY KEY, " &
      "session_id TEXT NOT NULL, " &
      "run_id TEXT NOT NULL, " &
      "step INTEGER NOT NULL, " &
      "last_entry_id TEXT NOT NULL, " &
      "last_manifest_id TEXT NOT NULL, " &
      "summary_version INTEGER NOT NULL, " &
      "timestamp_ms BIGINT NOT NULL, " &
      "payload_json TEXT NOT NULL" &
    ");",
    "CREATE INDEX IF NOT EXISTS idx_" & cpTbl & "_session_ts ON " & cpTbl & " (session_id, timestamp_ms);"
  ]

proc buildInsertEventSql(dialect: SqlDialect, prefix: string): string =
  let evTbl = eventsTableName(prefix)
  let ph = buildPlaceholders(dialect, 16)
  case dialect
  of sqlSqlite:
    "INSERT OR REPLACE INTO " & evTbl &
    " (event_id, seq_no, session_id, run_id, action_id, parent_action_id, kind, timestamp_ms, duration_ms," &
    " prompt_tokens, completion_tokens, total_tokens, manifest_id, artifact_id, message, payload_json)" &
    " VALUES (" & ph & ");"
  of sqlPostgres:
    "INSERT INTO " & evTbl &
    " (event_id, seq_no, session_id, run_id, action_id, parent_action_id, kind, timestamp_ms, duration_ms," &
    " prompt_tokens, completion_tokens, total_tokens, manifest_id, artifact_id, message, payload_json)" &
    " VALUES (" & ph & ") ON CONFLICT (event_id) DO NOTHING;"
  of sqlGeneric:
    "INSERT INTO " & evTbl &
    " (event_id, seq_no, session_id, run_id, action_id, parent_action_id, kind, timestamp_ms, duration_ms," &
    " prompt_tokens, completion_tokens, total_tokens, manifest_id, artifact_id, message, payload_json)" &
    " VALUES (" & ph & ");"

proc buildInsertCheckpointSql(dialect: SqlDialect, prefix: string): string =
  let cpTbl = checkpointsTableName(prefix)
  let ph = buildPlaceholders(dialect, 9)
  case dialect
  of sqlSqlite:
    "INSERT OR REPLACE INTO " & cpTbl &
    " (checkpoint_id, session_id, run_id, step, last_entry_id, last_manifest_id, summary_version, timestamp_ms, payload_json)" &
    " VALUES (" & ph & ");"
  of sqlPostgres:
    "INSERT INTO " & cpTbl &
    " (checkpoint_id, session_id, run_id, step, last_entry_id, last_manifest_id, summary_version, timestamp_ms, payload_json)" &
    " VALUES (" & ph & ") ON CONFLICT (checkpoint_id) DO NOTHING;"
  of sqlGeneric:
    "INSERT INTO " & cpTbl &
    " (checkpoint_id, session_id, run_id, step, last_entry_id, last_manifest_id, summary_version, timestamp_ms, payload_json)" &
    " VALUES (" & ph & ");"

proc sqliteErr(db: SqliteDb, context: string): string =
  if db != nil:
    let raw = sqlite3_errmsg(db)
    if raw != nil:
      return context & ": " & $raw
  context

proc execSqliteRaw(db: SqliteDb, sql: string) =
  let rc = sqlite3_exec(db, sql.cstring, nil, nil, nil)
  if rc != SQLITE_OK:
    raise newException(StorageError, sqliteErr(db, "SQLite exec failed"))

proc execSqlitePrepared(db: SqliteDb, sql: string, params: openArray[string]) =
  var stmt: SqliteStmt = nil
  let prepRc = sqlite3_prepare_v2(db, sql.cstring, int32(sql.len), addr stmt, nil)
  if prepRc != SQLITE_OK or stmt == nil:
    raise newException(StorageError, sqliteErr(db, "SQLite prepare failed"))
  defer:
    discard sqlite3_finalize(stmt)

  for i, p in params:
    let bindRc = sqlite3_bind_text(stmt, int32(i + 1), p.cstring, int32(p.len), SQLITE_TRANSIENT)
    if bindRc != SQLITE_OK:
      raise newException(StorageError, sqliteErr(db, "SQLite bind failed at param " & $(i + 1)))

  let stepRc = sqlite3_step(stmt)
  if stepRc != SQLITE_DONE and stepRc != SQLITE_ROW:
    raise newException(StorageError, sqliteErr(db, "SQLite step failed"))

proc dispatchSql(sink: SqlJournalSink, sql: string, params: seq[string]) =
  if sink == nil or sink.closed:
    raise newException(StorageError, "SqlJournalSink is closed.")
  if sink.execCallback != nil:
    sink.execCallback(sql, params)
  elif sink.dbHandle != nil:
    if params.len == 0:
      execSqliteRaw(sink.dbHandle, sql)
    else:
      execSqlitePrepared(sink.dbHandle, sql, params)
  else:
    raise newException(StorageError, "SqlJournalSink has no active database handle or callback.")

# ── Public Constructors ──

proc newSqliteJournalSink*(
  dbPath: string,
  tablePrefix: string = "nimagent_",
  mode: JournalSinkMode = jsmStrict,
  minKindFilter: set[JournalEventKind] = {},
  exportMode: DiagnosticExportMode = demMetadata
): SqlJournalSink =
  ## Opens a SQLite3 database (`:memory:` or file path), enables WAL mode for file DBs,
  ## and ensures the journal tables exist.
  let cleanPrefix = validateSqlIdentifier(tablePrefix)
  if dbPath != ":memory:" and dbPath.len > 0:
    let parent = parentDir(dbPath)
    if parent.len > 0 and not dirExists(parent):
      createDir(parent)
    # New SDK-created journal DBs get 0600; pre-existing host files stay as-is.
    ensureSqliteDurableFile(dbPath)

  var db: SqliteDb = nil
  let rc = sqlite3_open(dbPath.cstring, addr db)
  if rc != SQLITE_OK or db == nil:
    let msg = sqliteErr(db, "Failed to open SQLite journal '" & dbPath & "'")
    if db != nil:
      discard sqlite3_close(db)
    raise newException(StorageError, msg)

  result = SqlJournalSink(
    name: "sqlite",
    mode: mode,
    enabled: true,
    minKindFilter: minKindFilter,
    exportMode: exportMode,
    dialect: sqlSqlite,
    tablePrefix: cleanPrefix,
    dbPath: dbPath,
    dbHandle: db,
    execCallback: nil,
    closed: false
  )

  if dbPath != ":memory:":
    execSqliteRaw(db, "PRAGMA journal_mode=WAL;")
    execSqliteRaw(db, "PRAGMA synchronous=NORMAL;")

  for ddl in buildSchemaStatements(sqlSqlite, cleanPrefix):
    execSqliteRaw(db, ddl)

proc newSqlCallbackSink*(
  exec: SqlExecCallback,
  dialect: SqlDialect = sqlGeneric,
  tablePrefix: string = "nimagent_",
  mode: JournalSinkMode = jsmStrict,
  autoCreateSchema: bool = true,
  minKindFilter: set[JournalEventKind] = {},
  exportMode: DiagnosticExportMode = demMetadata
): SqlJournalSink =
  ## Attaches any external SQL driver (`PostgreSQL`, `MySQL`, `db_connector`, pool)
  ## to `ExecutionJournal` without duplicating schema or parameter-binding logic.
  if exec == nil:
    raise newException(StorageError, "newSqlCallbackSink requires a non-nil `exec` callback.")
  let cleanPrefix = validateSqlIdentifier(tablePrefix)
  result = SqlJournalSink(
    name: "sql_" & $dialect,
    mode: mode,
    enabled: true,
    minKindFilter: minKindFilter,
    exportMode: exportMode,
    dialect: dialect,
    tablePrefix: cleanPrefix,
    dbPath: "",
    dbHandle: nil,
    execCallback: exec,
    closed: false
  )
  if autoCreateSchema:
    for ddl in buildSchemaStatements(dialect, cleanPrefix):
      result.dispatchSql(ddl, @[])

# ── `JournalSink` Method Implementations ──

method writeEvent*(sink: SqlJournalSink, ev: JournalEvent) =
  if sink == nil or not sink.enabled:
    return
  let projected = eventToDiagnosticJson(ev, sink.exportMode)
  let payloadStr = $projected
  let msgCol = projectDiagnosticMessage(ev, sink.exportMode)
  let sql = buildInsertEventSql(sink.dialect, sink.tablePrefix)
  let params = @[
    ev.eventId,
    $ev.seqNo,
    ev.sessionId,
    ev.runId,
    ev.actionId,
    ev.parentActionId,
    $ev.kind,
    $ev.timestampMs,
    $ev.durationMs,
    $ev.usage.promptTokens,
    $ev.usage.completionTokens,
    $ev.usage.totalTokens,
    ev.manifestId,
    ev.artifactId,
    msgCol,
    payloadStr
  ]
  sink.dispatchSql(sql, params)

method writeCheckpoint*(sink: SqlJournalSink, cp: RunCheckpoint) =
  if sink == nil or not sink.enabled:
    return
  let payloadStr = $checkpointToJson(cp)
  let sql = buildInsertCheckpointSql(sink.dialect, sink.tablePrefix)
  let params = @[
    cp.checkpointId,
    cp.sessionId,
    cp.runId,
    $cp.step,
    cp.lastEntryId,
    cp.lastManifestId,
    $cp.summaryVersion,
    $cp.timestampMs,
    payloadStr
  ]
  sink.dispatchSql(sql, params)

method close*(sink: SqlJournalSink) =
  if sink == nil or sink.closed:
    return
  sink.closed = true
  sink.enabled = false
  if sink.dbHandle != nil:
    discard sqlite3_close(sink.dbHandle)
    sink.dbHandle = nil

# ── SQLite Query & Recovery Helpers ──

proc queryPayloadColumn(db: SqliteDb, sql: string, params: openArray[string]): seq[string] =
  result = @[]
  var stmt: SqliteStmt = nil
  let prepRc = sqlite3_prepare_v2(db, sql.cstring, int32(sql.len), addr stmt, nil)
  if prepRc != SQLITE_OK or stmt == nil:
    raise newException(StorageError, sqliteErr(db, "SQLite query prepare failed"))
  defer:
    discard sqlite3_finalize(stmt)

  for i, p in params:
    let bindRc = sqlite3_bind_text(stmt, int32(i + 1), p.cstring, int32(p.len), SQLITE_TRANSIENT)
    if bindRc != SQLITE_OK:
      raise newException(StorageError, sqliteErr(db, "SQLite query bind failed"))

  while true:
    let stepRc = sqlite3_step(stmt)
    if stepRc == SQLITE_ROW:
      let colPtr = sqlite3_column_text(stmt, 0)
      if colPtr != nil:
        result.add($colPtr)
    elif stepRc == SQLITE_DONE:
      break
    else:
      raise newException(StorageError, sqliteErr(db, "SQLite query step failed"))

proc readEventsFromSqlite*(sink: SqlJournalSink, sessionId: string = ""): seq[JournalEvent] =
  if sink == nil or sink.dbHandle == nil or sink.closed:
    raise newException(StorageError, "SqlJournalSink does not hold an open SQLite handle.")
  let evTbl = eventsTableName(sink.tablePrefix)
  let rows =
    if sessionId.len > 0:
      queryPayloadColumn(
        sink.dbHandle,
        "SELECT payload_json FROM " & evTbl & " WHERE session_id = ? ORDER BY seq_no ASC, rowid ASC;",
        [sessionId]
      )
    else:
      queryPayloadColumn(
        sink.dbHandle,
        "SELECT payload_json FROM " & evTbl & " ORDER BY seq_no ASC, rowid ASC;",
        []
      )
  result = newSeqOfCap[JournalEvent](rows.len)
  for raw in rows:
    result.add(eventFromJson(parseJson(raw)))

proc readCheckpointsFromSqlite*(sink: SqlJournalSink, sessionId: string = ""): seq[RunCheckpoint] =
  if sink == nil or sink.dbHandle == nil or sink.closed:
    raise newException(StorageError, "SqlJournalSink does not hold an open SQLite handle.")
  let cpTbl = checkpointsTableName(sink.tablePrefix)
  let rows =
    if sessionId.len > 0:
      queryPayloadColumn(
        sink.dbHandle,
        "SELECT payload_json FROM " & cpTbl & " WHERE session_id = ? ORDER BY timestamp_ms ASC, rowid ASC;",
        [sessionId]
      )
    else:
      queryPayloadColumn(
        sink.dbHandle,
        "SELECT payload_json FROM " & cpTbl & " ORDER BY timestamp_ms ASC, rowid ASC;",
        []
      )
  result = newSeqOfCap[RunCheckpoint](rows.len)
  for raw in rows:
    result.add(checkpointFromJson(parseJson(raw)))

proc recoverJournalFromSqlite*(
  sessionId: string,
  dbPath: string,
  tablePrefix: string = "nimagent_",
  keepOpenAsSink: bool = true,
  mode: JournalSinkMode = jsmStrict,
  extraSinks: openArray[JournalSink] = [],
  exportMode: DiagnosticExportMode = demFull,
  requireOperationalResume: bool = true
): tuple[journal: ExecutionJournal, sqlSink: SqlJournalSink] =
  ## Reconstructs a full `ExecutionJournal` (events, action states including
  ## `asStartedIndeterminate`, and checkpoints) directly from a SQLite database.
  ## Defaults to `demFull` so subsequent writes keep resume-grade fidelity when
  ## SQL is the operational store.
  ##
  ## When `requireOperationalResume` is true (default), projected (`demMetadata`)
  ## events that omit tool arguments for indeterminate actions raise
  ## `ckProjectedIncomplete` / `sql_projected_incomplete` *before* any
  ## reconciliation. Opening the sink as `demFull` does not repair already-written
  ## metadata payloads. Diagnostic reads should use `readEventsFromSqlite` instead.
  let sink = newSqliteJournalSink(
    dbPath = dbPath, tablePrefix = tablePrefix, mode = mode, exportMode = exportMode)
  let evs = sink.readEventsFromSqlite(sessionId = sessionId)
  let cps = sink.readCheckpointsFromSqlite(sessionId = sessionId)
  if requireOperationalResume:
    assertEventsAllowOperationalResume(evs)
  let j = newExecutionJournal(sessionId = sessionId, sinks = extraSinks)
  j.replayHistoricalRecords(evs, cps)
  if keepOpenAsSink:
    j.addSink(sink)
  else:
    sink.close()
  return (j, sink)
