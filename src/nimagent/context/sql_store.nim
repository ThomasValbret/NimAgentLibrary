## nimagent/context/sql_store - Opt-In SQLite + FTS5 Context Fragment Store Adapter
## =================================================================================
## Opt-in module (`import nimagent/context/sql_store`) implementing the `"SDK avec SQL"`
## profile of Jalon B (Section 5).
##
## Architectural separation:
##   - NEVER imported by `src/nimagent.nim` or `store_contract.nim`, guaranteeing that
##     agents compiled on the Autonomous No-SQL profile never link `libsqlite3`.
##   - Distinct responsibility & schema from `nimagent/runtime/journal_sql`:
##       * `ExecutionJournal` SQL sink (`nimagent_journal_events` / `nimagent_journal_checkpoints`)
##         records append-only runtime execution events.
##       * `SqliteContextStore` (`<prefix>ctx_fragments`, `<prefix>ctx_source_revisions`, and
##         `<prefix>ctx_fragments_fts`) indexes addressable evidence fragments, scopes,
##         `dataSubject` tags, and source revisions to retrieve decision-relevant context.
##   - Single source of truth for payloads: fragment bodies live in `StorageBackend`
##     artifacts (`artifact_id`); SQLite stores metadata + search index only (with an
##     inline fallback column used solely when `storage == nil`).
##
## FTS5 & Documented Fallback Behavior:
##   - On open (unless `forceDisableFts5 = true`), probes SQLite `fts5` support by creating
##     `<prefix>ctx_fragments_fts USING fts5(version_key UNINDEXED, searchable_text)`.
##   - When `fts5Enabled == true`, lexical candidate discovery runs parameterized FTS5 `MATCH`
##     queries (`"tok1" OR "tok2"`).
##   - When `fts5Enabled == false` (SQLite compiled without `SQLITE_ENABLE_FTS5` or disabled
##     explicitly), candidate discovery deterministically falls back to parameterized SQL
##     `LOWER(searchable_text) LIKE ?` clauses over `<prefix>ctx_fragments`.
##   - Regardless of candidate discovery path, scope authorization (`allowedScopes`),
##     data-subject prohibition (`forbiddenDataSubjects`), revision freshness, and
##     `assembleDecisionContext` budget semantics are 100% identical to `AutonomousContextStore`.

{.warning[LockLevel]: off.}

import std/[algorithm, json, options, os, sets, strutils, tables]
import ../runtime/errors
import ../storage/backend
import ../storage/posix_perms
import ../memory/session
import ./evidence
import ./store_contract
import ../utils/platform

export store_contract

const
  CtxSqliteLib =
    when NimAgentPlatformWindows: "sqlite3.dll"
    elif NimAgentPlatformMacOS: "libsqlite3.dylib"
    else: "libsqlite3.so.0"

  SQLITE_OK = 0'i32
  SQLITE_ROW = 100'i32
  SQLITE_DONE = 101'i32

type
  CtxSqliteDb = pointer
  CtxSqliteStmt = pointer
  CtxSqliteDestructor = pointer

  SqliteContextStore* = ref object of ContextFragmentStore
    dbPath*: string
    tablePrefix*: string
    dbHandle: CtxSqliteDb
    fts5Enabled*: bool
    forceDisableFts5*: bool
    closed*: bool

const SQLITE_TRANSIENT = cast[CtxSqliteDestructor](-1)

proc sqlite3_open(filename: cstring, ppDb: ptr CtxSqliteDb): int32 {.cdecl, dynlib: CtxSqliteLib, importc.}
proc sqlite3_close(db: CtxSqliteDb): int32 {.cdecl, dynlib: CtxSqliteLib, importc.}
proc sqlite3_errmsg(db: CtxSqliteDb): cstring {.cdecl, dynlib: CtxSqliteLib, importc.}
proc sqlite3_exec(
  db: CtxSqliteDb,
  sql: cstring,
  callback: pointer,
  arg: pointer,
  errmsg: ptr cstring
): int32 {.cdecl, dynlib: CtxSqliteLib, importc.}
proc sqlite3_prepare_v2(
  db: CtxSqliteDb,
  zSql: cstring,
  nByte: int32,
  ppStmt: ptr CtxSqliteStmt,
  pzTail: ptr cstring
): int32 {.cdecl, dynlib: CtxSqliteLib, importc.}
proc sqlite3_bind_text(
  stmt: CtxSqliteStmt,
  idx: int32,
  val: cstring,
  nByte: int32,
  destructor: CtxSqliteDestructor
): int32 {.cdecl, dynlib: CtxSqliteLib, importc.}
proc sqlite3_step(stmt: CtxSqliteStmt): int32 {.cdecl, dynlib: CtxSqliteLib, importc.}
proc sqlite3_finalize(stmt: CtxSqliteStmt): int32 {.cdecl, dynlib: CtxSqliteLib, importc.}
proc sqlite3_column_text(stmt: CtxSqliteStmt, iCol: int32): cstring {.cdecl, dynlib: CtxSqliteLib, importc.}

proc validateCtxPrefix(prefix: string): string =
  if prefix.len == 0:
    raise newException(StorageError, "SQLite context table prefix must not be empty.")
  for ch in prefix:
    if ch notin {'a' .. 'z', 'A' .. 'Z', '0' .. '9', '_'}:
      raise newException(StorageError, "Invalid SQL identifier character in '" & prefix & "'.")
  prefix

proc fragmentsTable*(prefix: string): string =
  validateCtxPrefix(prefix) & "ctx_fragments"

proc revisionsTable*(prefix: string): string =
  validateCtxPrefix(prefix) & "ctx_source_revisions"

proc ftsTable*(prefix: string): string =
  validateCtxPrefix(prefix) & "ctx_fragments_fts"

proc sqlErr(db: CtxSqliteDb, ctx: string): string =
  if db != nil:
    let raw = sqlite3_errmsg(db)
    if raw != nil:
      return ctx & ": " & $raw
  ctx

proc execRaw(db: CtxSqliteDb, sql: string) =
  let rc = sqlite3_exec(db, sql.cstring, nil, nil, nil)
  if rc != SQLITE_OK:
    raise newException(StorageError, sqlErr(db, "SQLite context exec failed"))

proc tryExecRaw(db: CtxSqliteDb, sql: string): bool =
  sqlite3_exec(db, sql.cstring, nil, nil, nil) == SQLITE_OK

proc execPrepared(db: CtxSqliteDb, sql: string, params: openArray[string]) =
  var stmt: CtxSqliteStmt = nil
  let prepRc = sqlite3_prepare_v2(db, sql.cstring, int32(sql.len), addr stmt, nil)
  if prepRc != SQLITE_OK or stmt == nil:
    raise newException(StorageError, sqlErr(db, "SQLite context prepare failed"))
  defer:
    discard sqlite3_finalize(stmt)
  for i, p in params:
    let rc = sqlite3_bind_text(stmt, int32(i + 1), p.cstring, int32(p.len), SQLITE_TRANSIENT)
    if rc != SQLITE_OK:
      raise newException(StorageError, sqlErr(db, "SQLite context bind failed"))
  let stepRc = sqlite3_step(stmt)
  if stepRc != SQLITE_DONE and stepRc != SQLITE_ROW:
    raise newException(StorageError, sqlErr(db, "SQLite context step failed"))

proc queryRows(db: CtxSqliteDb, sql: string, params: openArray[string], colCount: int): seq[seq[string]] =
  result = @[]
  var stmt: CtxSqliteStmt = nil
  let prepRc = sqlite3_prepare_v2(db, sql.cstring, int32(sql.len), addr stmt, nil)
  if prepRc != SQLITE_OK or stmt == nil:
    raise newException(StorageError, sqlErr(db, "SQLite context query prepare failed"))
  defer:
    discard sqlite3_finalize(stmt)
  for i, p in params:
    let rc = sqlite3_bind_text(stmt, int32(i + 1), p.cstring, int32(p.len), SQLITE_TRANSIENT)
    if rc != SQLITE_OK:
      raise newException(StorageError, sqlErr(db, "SQLite context query bind failed"))
  while true:
    let stepRc = sqlite3_step(stmt)
    if stepRc == SQLITE_ROW:
      var row = newSeq[string](colCount)
      for c in 0 ..< colCount:
        let pTxt = sqlite3_column_text(stmt, int32(c))
        row[c] = if pTxt != nil: $pTxt else: ""
      result.add(row)
    elif stepRc == SQLITE_DONE:
      break
    else:
      raise newException(StorageError, sqlErr(db, "SQLite context query step failed"))

proc ensureContextTables(store: SqliteContextStore) =
  let fragTbl = fragmentsTable(store.tablePrefix)
  let revTbl = revisionsTable(store.tablePrefix)
  let ftsTbl = ftsTable(store.tablePrefix)

  execRaw(store.dbHandle,
    "CREATE TABLE IF NOT EXISTS " & fragTbl & " (" &
      "seq_order INTEGER PRIMARY KEY AUTOINCREMENT, " &
      "version_key TEXT NOT NULL UNIQUE, " &
      "fragment_id TEXT NOT NULL, " &
      "source_uri TEXT NOT NULL, " &
      "revision TEXT NOT NULL, " &
      "scope TEXT NOT NULL, " &
      "data_subject TEXT NOT NULL, " &
      "artifact_id TEXT NOT NULL, " &
      "superseded_by TEXT NOT NULL, " &
      "meta_json TEXT NOT NULL, " &
      "inline_payload TEXT NOT NULL, " &
      "searchable_text TEXT NOT NULL" &
    ");"
  )
  execRaw(store.dbHandle,
    "CREATE INDEX IF NOT EXISTS idx_" & fragTbl & "_frag_id ON " & fragTbl & " (fragment_id, seq_order);"
  )
  execRaw(store.dbHandle,
    "CREATE INDEX IF NOT EXISTS idx_" & fragTbl & "_source_uri ON " & fragTbl & " (source_uri);"
  )
  execRaw(store.dbHandle,
    "CREATE INDEX IF NOT EXISTS idx_" & fragTbl & "_scope ON " & fragTbl & " (scope);"
  )
  execRaw(store.dbHandle,
    "CREATE TABLE IF NOT EXISTS " & revTbl & " (" &
      "source_uri TEXT PRIMARY KEY, " &
      "latest_revision TEXT NOT NULL, " &
      "latest_version_key TEXT NOT NULL" &
    ");"
  )

  if store.forceDisableFts5:
    store.fts5Enabled = false
  else:
    store.fts5Enabled = tryExecRaw(
      store.dbHandle,
      "CREATE VIRTUAL TABLE IF NOT EXISTS " & ftsTbl &
      " USING fts5(version_key UNINDEXED, searchable_text, tokenize='unicode61');"
    )

proc isInMemorySqliteDbPath*(dbPath: string): bool =
  ## Recognizes SQLite's ephemeral in-memory database solely by exact equality (`":memory:"`).
  ## `sqlite3_open` only treats exact case-sensitive `":memory:"` as in-memory; any other string
  ## (including paths containing `mode=memory`, `file::memory:`, `:MEMORY:`, or surrounding spaces)
  ## opens a filesystem path and must obey the durable `StorageBackend` contract.
  dbPath == ":memory:"

proc newSqliteContextStore*(
  dbPath: string = ":memory:",
  storage: StorageBackend = nil,
  defaultSessionId: string = "",
  tablePrefix: string = "nimagent_",
  forceDisableFts5: bool = false
): SqliteContextStore =
  ## Opens or creates an opt-in SQLite context index.
  ## Persistent file-backed SQLite databases require an open durable `StorageBackend`
  ## (`storage != nil and storage.isDurable()`); exact `":memory:"` remains ephemeral.
  let cleanPrefix = validateCtxPrefix(tablePrefix)
  let inMemoryDb = isInMemorySqliteDbPath(dbPath)
  let effectiveDbPath =
    if inMemoryDb:
      ":memory:"
    else:
      dbPath
  if not inMemoryDb and effectiveDbPath.strip().len == 0:
    raise newException(
      StorageError,
      "SqliteContextStore dbPath must not be empty; use ':memory:' for ephemeral mode or a file path paired with a durable StorageBackend."
    )

  if not inMemoryDb:
    if storage == nil or not storage.isDurable() or storage.closed:
      raise newException(
        StorageError,
        "Persistent SqliteContextStore ('" & effectiveDbPath &
        "') requires an open durable StorageBackend (e.g., FileStorageBackend); use ':memory:' for ephemeral RAM storage."
      )
    let parent = parentDir(effectiveDbPath)
    if parent.len > 0 and not dirExists(parent):
      createDir(parent)
    # New SDK-created context DBs get 0600; pre-existing host files stay as-is.
    ensureSqliteDurableFile(effectiveDbPath)

  var db: CtxSqliteDb = nil
  let rc = sqlite3_open(effectiveDbPath.cstring, addr db)
  if rc != SQLITE_OK or db == nil:
    let msg = sqlErr(db, "Failed to open SqliteContextStore '" & effectiveDbPath & "'")
    if db != nil:
      discard sqlite3_close(db)
    raise newException(StorageError, msg)

  let backend = if storage != nil: storage else: newMemoryStorageBackend()
  let sid =
    if defaultSessionId.strip().len > 0: defaultSessionId.strip()
    elif backend != nil and backend.fixedSessionId().len > 0: backend.fixedSessionId()
    else: ""

  result = SqliteContextStore(
    storage: backend,
    defaultSessionId: sid,
    dbPath: effectiveDbPath,
    tablePrefix: cleanPrefix,
    dbHandle: db,
    fts5Enabled: false,
    forceDisableFts5: forceDisableFts5,
    closed: false
  )

  if not inMemoryDb:
    discard tryExecRaw(db, "PRAGMA journal_mode=WAL;")
  discard tryExecRaw(db, "PRAGMA synchronous=NORMAL;")
  ensureContextTables(result)

proc close*(store: SqliteContextStore) =
  if store != nil and not store.closed:
    if store.dbHandle != nil:
      discard sqlite3_close(store.dbHandle)
      store.dbHandle = nil
    store.closed = true

proc ensureOpen(store: SqliteContextStore) =
  if store == nil or store.closed or store.dbHandle == nil:
    raise newException(StorageError, "SqliteContextStore is closed or uninitialized.")

proc tryReadSqlitePayload(
  store: SqliteContextStore,
  meta: EvidenceFragmentMeta,
  inlinePayload: string
): tuple[ok: bool, content: string, reason: string] =
  tryReadRawPayload(
    storage = store.storage,
    meta = meta,
    hasInlinePayload = (store.storage == nil),
    inlinePayload = inlinePayload
  )

proc syncCatalogArtifactInternal(store: SqliteContextStore, catalogSessionId: string = "") =
  if store.storage == nil:
    return
  let catSid =
    if catalogSessionId.len > 0: catalogSessionId
    elif store.defaultSessionId.len > 0: store.defaultSessionId
    elif store.storage.fixedSessionId().len > 0: store.storage.fixedSessionId()
    else: "ctx_session"
  let fragTbl = fragmentsTable(store.tablePrefix)
  let revTbl = revisionsTable(store.tablePrefix)
  let fRows = queryRows(
    store.dbHandle,
    "SELECT meta_json FROM " & fragTbl & " ORDER BY seq_order ASC;",
    [],
    1
  )
  var jFrags = newJArray()
  for r in fRows:
    if r[0].len > 0:
      jFrags.add(parseJson(r[0]))

  let rRows = queryRows(
    store.dbHandle,
    "SELECT source_uri, latest_revision, latest_version_key FROM " & revTbl & ";",
    [],
    3
  )
  var jLatestRev = newJObject()
  var jLatestKey = newJObject()
  for r in rRows:
    jLatestRev[r[0]] = %r[1]
    jLatestKey[r[0]] = %r[2]

  let catalogJson = %*{
    "schemaVersion": 1,
    "fragments": jFrags,
    "latestRevBySource": jLatestRev,
    "latestKeyBySource": jLatestKey
  }
  discard store.storage.putArtifact(
    sessionId = catSid,
    runId = "ctx_catalog",
    actionId = "ctx_catalog_sync",
    toolName = "context_catalog",
    rawContent = $catalogJson,
    status = "ok",
    preferredArtifactId = ContextCatalogArtifactId
  )

proc upsertSqliteIndexRow(
  store: SqliteContextStore,
  meta: EvidenceFragmentMeta,
  effectiveContent: string,
  contentAvailable: bool = true
) =
  let fragTbl = fragmentsTable(store.tablePrefix)
  let ftsTbl = ftsTable(store.tablePrefix)
  let vKey = fragmentVersionKey(meta.fragmentId, meta.revision)
  let searchable =
    if contentAvailable:
      meta.fragmentId & " " & meta.sourceUri & " " & meta.symbols.join(" ") & "\n" & effectiveContent
    else:
      ""
  let inlinePayload = if store.storage == nil: effectiveContent else: ""

  # Check whether `version_key` already exists so `seq_order` is preserved on update
  let existing = queryRows(
    store.dbHandle,
    "SELECT seq_order FROM " & fragTbl & " WHERE version_key = ?;",
    [vKey],
    1
  )
  if existing.len > 0:
    execPrepared(
      store.dbHandle,
      "UPDATE " & fragTbl &
      " SET scope = ?, data_subject = ?, artifact_id = ?, superseded_by = ?, meta_json = ?, inline_payload = ?, searchable_text = ?" &
      " WHERE version_key = ?;",
      [
        meta.scope,
        meta.dataSubject,
        meta.artifactId,
        meta.supersededByRevision,
        $fragmentMetaToJson(meta),
        inlinePayload,
        searchable,
        vKey
      ]
    )
  else:
    execPrepared(
      store.dbHandle,
      "INSERT INTO " & fragTbl &
      " (version_key, fragment_id, source_uri, revision, scope, data_subject, artifact_id, superseded_by, meta_json, inline_payload, searchable_text)" &
      " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);",
      [
        vKey,
        meta.fragmentId,
        meta.sourceUri,
        meta.revision,
        meta.scope,
        meta.dataSubject,
        meta.artifactId,
        meta.supersededByRevision,
        $fragmentMetaToJson(meta),
        inlinePayload,
        searchable
      ]
    )

  if store.fts5Enabled:
    execPrepared(store.dbHandle, "DELETE FROM " & ftsTbl & " WHERE version_key = ?;", [vKey])
    if contentAvailable:
      execPrepared(
        store.dbHandle,
        "INSERT INTO " & ftsTbl & " (version_key, searchable_text) VALUES (?, ?);",
        [vKey, searchable]
      )

method storeProfileName*(store: SqliteContextStore): string =
  if store != nil and store.fts5Enabled: "sdk_sqlite_fts5"
  else: "sdk_sqlite_lexical_fallback"

method putFragment*(
  store: SqliteContextStore,
  fragmentId: string,
  sourceUri: string,
  revision: string,
  scope: string,
  content: string,
  sourceKind: EvidenceSourceKind = eskFile,
  producerActionId: string = "",
  artifactId: string = "",
  dataSubject: string = "",
  symbols: seq[string] = @[],
  subjectRevision: string = "",
  sessionId: string = "",
  ledger: EvidenceLedger = nil,
  session: Session = nil
): EvidenceFragmentMeta =
  store.ensureOpen()
  let prep = prepareFragmentPutCandidate(
    store = store,
    fragmentId = fragmentId,
    sourceUri = sourceUri,
    revision = revision,
    scope = scope,
    content = content,
    sourceKind = sourceKind,
    producerActionId = producerActionId,
    artifactId = artifactId,
    dataSubject = dataSubject,
    symbols = symbols,
    subjectRevision = subjectRevision,
    sessionId = sessionId,
    ledger = ledger,
    session = session
  )

  let fragTbl = fragmentsTable(store.tablePrefix)
  let revTbl = revisionsTable(store.tablePrefix)
  let existingRows = queryRows(
    store.dbHandle,
    "SELECT meta_json, inline_payload FROM " & fragTbl & " WHERE version_key = ?;",
    [prep.vKey],
    2
  )
  if existingRows.len > 0:
    let existingMeta = fragmentMetaFromJson(parseJson(existingRows[0][0]))
    validateFragmentIdentityCompatible(
      existingMeta,
      prep.candidateMeta,
      checkExplicitArtifactId = (prep.explicitArtifactId.len > 0)
    )
    let existingPayload = store.tryReadSqlitePayload(existingMeta, existingRows[0][1])
    if existingPayload.ok and existingPayload.content != prep.effectiveContent:
      raiseEvidenceConflict(
        eckContentMismatch,
        existingMeta.fragmentId,
        existingMeta.revision,
        existingMeta.sourceUri,
        "Evidence conflict on '" & prep.vKey & "': stored payload bytes differ from candidate."
      )
    if ledger != nil and not ledger.fragmentsByKey.hasKey(prep.vKey):
      let curLatest = store.latestRevision(existingMeta.sourceUri)
      if curLatest.isNone or curLatest.get() == existingMeta.revision:
        discard ledger.observeSourceRevision(existingMeta, session = session)
    return existingMeta

  var meta = prep.candidateMeta
  if meta.artifactId.len == 0 and store.storage != nil:
    let prefId = buildFragmentArtifactId(meta.fragmentId, meta.revision)
    let artMeta = store.storage.putArtifact(
      sessionId = prep.effectiveSessionId,
      runId = "ctx_store",
      actionId = (if meta.producerActionId.len > 0: meta.producerActionId else: "ctx_put"),
      toolName = "context_fragment",
      rawContent = prep.effectiveContent,
      status = "ok",
      preferredArtifactId = prefId
    )
    meta.artifactId = artMeta.artifactId
    if session != nil:
      session.registerArtifact(meta.artifactId)
  elif meta.artifactId.len > 0 and session != nil:
    session.registerArtifact(meta.artifactId)

  let cleanSource = meta.sourceUri
  let effRev = meta.revision
  let prevRows = queryRows(
    store.dbHandle,
    "SELECT latest_revision FROM " & revTbl & " WHERE source_uri = ?;",
    [cleanSource],
    1
  )
  let prevRev = if prevRows.len > 0: prevRows[0][0] else: ""

  if prevRev.len > 0 and prevRev != effRev:
    let oldRows = queryRows(
      store.dbHandle,
      "SELECT version_key, meta_json FROM " & fragTbl &
      " WHERE source_uri = ? AND revision <> ? AND superseded_by = '';",
      [cleanSource, effRev],
      2
    )
    for r in oldRows:
      var oldMeta = fragmentMetaFromJson(parseJson(r[1]))
      oldMeta.supersededByRevision = effRev
      execPrepared(
        store.dbHandle,
        "UPDATE " & fragTbl & " SET superseded_by = ?, meta_json = ? WHERE version_key = ?;",
        [effRev, $fragmentMetaToJson(oldMeta), r[0]]
      )

  if store.defaultSessionId.len == 0:
    store.defaultSessionId = prep.effectiveSessionId
  store.upsertSqliteIndexRow(meta, prep.effectiveContent, contentAvailable = true)
  execPrepared(
    store.dbHandle,
    "INSERT OR REPLACE INTO " & revTbl & " (source_uri, latest_revision, latest_version_key) VALUES (?, ?, ?);",
    [cleanSource, effRev, prep.vKey]
  )
  store.syncCatalogArtifactInternal(prep.effectiveSessionId)

  if ledger != nil:
    discard ledger.observeSourceRevision(meta, session = session)
  elif session != nil and prevRev.len > 0 and prevRev != effRev:
    discard session.invalidateSummariesForSource(cleanSource, effRev)

  return meta

method latestRevision*(store: SqliteContextStore, sourceUri: string): Option[string] =
  store.ensureOpen()
  let revTbl = revisionsTable(store.tablePrefix)
  let rows = queryRows(
    store.dbHandle,
    "SELECT latest_revision FROM " & revTbl & " WHERE source_uri = ?;",
    [sourceUri.strip()],
    1
  )
  if rows.len > 0 and rows[0][0].len > 0:
    return some(rows[0][0])
  return none(string)

method listAllFragments*(store: SqliteContextStore): seq[EvidenceFragmentMeta] =
  store.ensureOpen()
  result = @[]
  let fragTbl = fragmentsTable(store.tablePrefix)
  let rows = queryRows(
    store.dbHandle,
    "SELECT meta_json FROM " & fragTbl & " ORDER BY seq_order ASC;",
    [],
    1
  )
  for r in rows:
    if r[0].len > 0:
      result.add(fragmentMetaFromJson(parseJson(r[0])))

method getFragment*(
  store: SqliteContextStore,
  fragmentId: string,
  revision: string = "",
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[],
  startLine: int = 1,
  maxLines: int = 0,
  maxBytes: int = 0
): FragmentReadResult =
  store.ensureOpen()
  let cleanId = fragmentId.strip()
  let cleanRev = revision.strip()
  let fragTbl = fragmentsTable(store.tablePrefix)

  let idExistsRows = queryRows(
    store.dbHandle,
    "SELECT version_key, meta_json, inline_payload FROM " & fragTbl &
    " WHERE fragment_id = ? ORDER BY seq_order ASC;",
    [cleanId],
    3
  )
  if idExistsRows.len == 0:
    return FragmentReadResult(
      status: frsNotFound,
      denialReason: "Fragment '" & cleanId & "' not found."
    )

  var chosenRow: seq[string] = @[]
  if cleanRev.len > 0:
    let wantedKey = fragmentVersionKey(cleanId, cleanRev)
    for r in idExistsRows:
      if r[0] == wantedKey:
        chosenRow = r
        break
    if chosenRow.len == 0:
      return FragmentReadResult(
        status: frsRevisionMismatch,
        denialReason: "Fragment '" & cleanId & "' has no revision '" & cleanRev & "'."
      )
  else:
    chosenRow = idExistsRows[^1]

  let meta = fragmentMetaFromJson(parseJson(chosenRow[1]))

  # Identical authorization checks BEFORE touching artifact content!
  if isDataSubjectForbidden(meta.dataSubject, forbiddenDataSubjects):
    return FragmentReadResult(
      status: frsForbiddenDataSubject,
      meta: meta,
      denialReason: "Data subject '" & meta.dataSubject & "' is prohibited by mandate."
    )

  if not isScopeAllowed(meta.scope, allowedScopes):
    return FragmentReadResult(
      status: frsForbiddenScope,
      meta: meta,
      denialReason: "Scope '" & meta.scope & "' for '" & meta.sourceUri & "' is outside allowed scopes."
    )

  let payloadRes = store.tryReadSqlitePayload(meta, chosenRow[2])
  if not payloadRes.ok:
    return FragmentReadResult(
      status: frsContentUnavailable,
      meta: meta,
      denialReason: payloadRes.reason
    )

  let sliced = sliceLinesBounded(
    fullText = payloadRes.content,
    startLine = startLine,
    maxLines = maxLines,
    maxBytes = maxBytes
  )
  return FragmentReadResult(
    status: frsOk,
    meta: meta,
    content: sliced.text,
    returnedRange: sliced.sliceRange,
    nextStartLine: sliced.nextStartLine
  )

method searchCandidates*(
  store: SqliteContextStore,
  query: ContextSearchQuery,
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[]
): seq[ContextCandidateHit] =
  store.ensureOpen()
  result = @[]
  let fragTbl = fragmentsTable(store.tablePrefix)
  let revTbl = revisionsTable(store.tablePrefix)
  let ftsTbl = ftsTable(store.tablePrefix)

  var candidateKeys = initHashSet[string]()
  let qTokens = tokenizeLexical(query.lexicalTerms)
  if qTokens.len > 0:
    if store.fts5Enabled:
      var ftsParts: seq[string] = @[]
      for qt in qTokens:
        ftsParts.add("\"" & qt.replace("\"", "") & "\"")
      let matchExpr = ftsParts.join(" OR ")
      try:
        let ftsRows = queryRows(
          store.dbHandle,
          "SELECT version_key FROM " & ftsTbl & " WHERE " & ftsTbl & " MATCH ?;",
          [matchExpr],
          1
        )
        for r in ftsRows:
          candidateKeys.incl(r[0])
      except CatchableError:
        discard
    else:
      # Documented deterministic SQL fallback when FTS5 is absent or disabled
      var whereClauses: seq[string] = @[]
      var likeParams: seq[string] = @[]
      for qt in qTokens:
        whereClauses.add("LOWER(searchable_text) LIKE ?")
        likeParams.add("%" & qt & "%")
      let fbRows = queryRows(
        store.dbHandle,
        "SELECT version_key FROM " & fragTbl & " WHERE " & whereClauses.join(" OR ") & ";",
        likeParams,
        1
      )
      for r in fbRows:
        candidateKeys.incl(r[0])

  let allRows = queryRows(
    store.dbHandle,
    "SELECT version_key, meta_json, inline_payload FROM " & fragTbl & " ORDER BY seq_order ASC;",
    [],
    3
  )
  if query.citedFragmentIds.len > 0 or query.exactPaths.len > 0 or
     query.symbols.len > 0 or query.errorSignals.len > 0 or candidateKeys.len == 0:
    for r in allRows:
      candidateKeys.incl(r[0])

  let revRows = queryRows(
    store.dbHandle,
    "SELECT source_uri, latest_revision FROM " & revTbl & ";",
    [],
    2
  )
  var latestMap = initTable[string, string]()
  for rr in revRows:
    latestMap[rr[0]] = rr[1]

  for r in allRows:
    let vKey = r[0]
    if vKey notin candidateKeys:
      continue
    let meta = fragmentMetaFromJson(parseJson(r[1]))
    if isDataSubjectForbidden(meta.dataSubject, forbiddenDataSubjects):
      continue
    if not isScopeAllowed(meta.scope, allowedScopes):
      continue
    let latestRev = latestMap.getOrDefault(meta.sourceUri, meta.revision)
    let isCurrent = (meta.revision == latestRev)
    if not isCurrent and not query.includeHistoricalRevisions:
      continue
    let payloadRes = store.tryReadSqlitePayload(meta, r[2])
    if not payloadRes.ok:
      continue
    let hitOpt = scoreFragmentAgainstQuery(meta, payloadRes.content, query, isCurrent)
    if hitOpt.isSome:
      result.add(hitOpt.get())

  result.sort(proc(a, b: ContextCandidateHit): int =
    let sc = cmp(b.score, a.score)
    if sc != 0: return sc
    return cmp(a.meta.fragmentId, b.meta.fragmentId)
  )
  if query.limit > 0 and result.len > query.limit:
    result.setLen(query.limit)

method rebuildIndex*(store: SqliteContextStore) =
  ## Rebuilds SQLite metadata, source-revision pointers, and FTS5/lexical search rows
  ## directly from `store.storage`'s `ContextCatalogArtifactId` + underlying artifacts
  ## (or re-indexes existing rows when `ContextCatalogArtifactId` is absent).
  store.ensureOpen()
  let fragTbl = fragmentsTable(store.tablePrefix)
  let revTbl = revisionsTable(store.tablePrefix)
  let ftsTbl = ftsTable(store.tablePrefix)

  if store.storage != nil and store.storage.hasArtifact(ContextCatalogArtifactId):
    execRaw(store.dbHandle, "DELETE FROM " & fragTbl & ";")
    execRaw(store.dbHandle, "DELETE FROM " & revTbl & ";")
    if store.fts5Enabled:
      execRaw(store.dbHandle, "DELETE FROM " & ftsTbl & ";")

    let rawCatalog = store.storage.getArtifactRaw(ContextCatalogArtifactId)
    let node = parseJson(rawCatalog)
    if node.hasKey("fragments") and node["fragments"].kind == JArray:
      for item in node["fragments"]:
        let m = fragmentMetaFromJson(item)
        if m.fragmentId.len > 0:
          let payloadRes = store.tryReadSqlitePayload(m, "")
          store.upsertSqliteIndexRow(m, payloadRes.content, contentAvailable = payloadRes.ok)

    if node.hasKey("latestRevBySource") and node["latestRevBySource"].kind == JObject:
      let keyObj =
        if node.hasKey("latestKeyBySource") and node["latestKeyBySource"].kind == JObject:
          node["latestKeyBySource"]
        else:
          newJObject()
      for src, revNode in node["latestRevBySource"].pairs:
        let rev = revNode.getStr("")
        let lKey = keyObj{src}.getStr("")
        execPrepared(
          store.dbHandle,
          "INSERT OR REPLACE INTO " & revTbl & " (source_uri, latest_revision, latest_version_key) VALUES (?, ?, ?);",
          [src, rev, lKey]
        )
  else:
    if store.fts5Enabled:
      execRaw(store.dbHandle, "DELETE FROM " & ftsTbl & ";")
    let rows = queryRows(
      store.dbHandle,
      "SELECT meta_json, inline_payload FROM " & fragTbl & " ORDER BY seq_order ASC;",
      [],
      2
    )
    for r in rows:
      let m = fragmentMetaFromJson(parseJson(r[0]))
      let payloadRes = store.tryReadSqlitePayload(m, r[1])
      store.upsertSqliteIndexRow(m, payloadRes.content, contentAvailable = payloadRes.ok)
