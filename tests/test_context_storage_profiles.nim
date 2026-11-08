## Tests for Context Storage Profiles — SDK with SQL (FTS5 & Fallback) vs Autonomous No-SQL
## ========================================================================================
## Verifies Jalon B (Section 5):
## 1. Runs identical parameterized contract tests across:
##      - `SqliteContextStore` (FTS5 enabled on `FileStorageBackend`)
##      - `SqliteContextStore` (`forceDisableFts5 = true` lexical fallback on `FileStorageBackend`)
##      - `AutonomousContextStore` (`MemoryStorageBackend`)
##      - `AutonomousContextStore` (`FileStorageBackend`)
##    checking reference+revision reads, scope & `msData` filtering, invalidation of dependent
##    conclusions & summaries, single-source-of-truth artifact reuse, index reconstruction
##    (`rebuildIndex`) across restarts, and identical `assembleDecisionContext` treatment of
##    indispensables, forbidden sources, stale proofs, and open contradictions.
## 2. Verifies separation of responsibilities and schemas between `SqlJournalSink`
##    (`ExecutionJournal` runtime events) and `SqliteContextStore` (decision context fragments).
## 3. Compiles a standalone Autonomous No-SQL native binary separately and proves ZERO SQLite
##    dependency (`ldd`, `nm -D`, and generated C units in `--nimcache`).

import std/[json, options, os, sets, strtabs, strutils, tables]
import nimagent
import nimagent/context/sql_store
import nimagent/runtime/journal_sql
import nimagent/codezero/fingerprint

var passed = 0
var failed = 0

proc check(cond: bool, label: string) =
  if cond:
    echo "  [OK] ", label
    inc passed
  else:
    echo "  [FAIL] ", label
    inc failed

proc makeTempDir(tag: string): string =
  result = getTempDir() / ("ctx_profiles_" & tag & "_" & $getCurrentProcessId() & "_" & $nowUnixMs())
  createDir(result)

type
  StoreProfileHarness = object
    name*: string
    store*: ContextFragmentStore
    storage*: StorageBackend
    reopenAndRebuild*: proc(): ContextFragmentStore {.closure.}
    cleanup*: proc() {.closure.}

proc runIdenticalProfileContract(h: StoreProfileHarness) =
  let ledger = newEvidenceLedger()
  let sess = recoverSession(
    storage = h.storage,
    sessionId = "profile_contract_sess",
    defaultSystemPrompt = "Context profile contract test"
  )

  # 1. Single source of truth: pre-existing artifact in `StorageBackend` is referenced without duplication
  let preArt = h.storage.putArtifact(
    sessionId = sess.sessionId,
    runId = "run_pre",
    actionId = "act_pre_1",
    toolName = "run_diag",
    rawContent = "line1: boot ok\nline2: CRITICAL_HANDSHAKE_TIMEOUT on port 8443\nline3: retry scheduled",
    status = "ok",
    preferredArtifactId = "art_existing_diag_v1"
  )
  let countBeforePut =
    if h.storage of FileStorageBackend: FileStorageBackend(h.storage).artifactsIndex.len
    elif h.storage of MemoryStorageBackend: MemoryStorageBackend(h.storage).artifacts.len
    else: 0

  let diagMeta = h.store.putFragment(
    fragmentId = "diag:handshake",
    sourceUri = "logs/handshake.log",
    revision = "rev_1",
    scope = "diagnostic",
    content = "", # Loaded directly from `preArt.artifactId`!
    sourceKind = eskDiagnosticLog,
    producerActionId = "act_pre_1",
    artifactId = preArt.artifactId,
    ledger = ledger,
    session = sess
  )

  # Only `ContextCatalogArtifactId` may be added — NO duplicate copy of `art_existing_diag_v1`!
  let countAfterPut =
    if h.storage of FileStorageBackend: FileStorageBackend(h.storage).artifactsIndex.len
    elif h.storage of MemoryStorageBackend: MemoryStorageBackend(h.storage).artifacts.len
    else: 0
  let singleSourceOk =
    diagMeta.artifactId == "art_existing_diag_v1" and
    (countAfterPut <= countBeforePut + 1)

  # 2. Put public spec v1, restricted internal note, and dataSubject-protected record
  let specV1 = h.store.putFragment(
    fragmentId = "doc:tls_policy",
    sourceUri = "specs/tls_policy.md",
    revision = "v1",
    scope = "public_docs",
    content = "TLS handshake timeout is 5000ms.\nCipher suite: TLS_AES_256_GCM_SHA384.\nFallback disabled.",
    sourceKind = eskDocument,
    symbols = @["TLS_AES_256_GCM_SHA384"],
    ledger = ledger,
    session = sess
  )
  discard h.store.putFragment(
    fragmentId = "secret:vault_master",
    sourceUri = "vault/master.key",
    revision = "v1",
    scope = "classified_vault",
    content = "VAULT_MASTER_SECRET_991122",
    sourceKind = eskFile,
    ledger = ledger,
    session = sess
  )
  discard h.store.putFragment(
    fragmentId = "pii:customer_eu",
    sourceUri = "crm/eu_subject.json",
    revision = "v1",
    scope = "public_docs",
    dataSubject = "eu_citizen_pii",
    content = "EU_CITIZEN_SSN_887766",
    sourceKind = eskDocument,
    ledger = ledger,
    session = sess
  )

  # Record dependent conclusion & session summary on `specs/tls_policy.md@v1`
  discard ledger.recordConclusion(EvidenceConclusion(
    conclusionId: "conc_tls_timeout",
    criterion: "tls_timeout_budget",
    statement: "TLS handshake timeout is 5000ms.",
    status: csSupported,
    dependencies: @[
      EvidenceDependency(
        fragmentId: specV1.fragmentId,
        sourceUri: specV1.sourceUri,
        requiredRevision: "v1"
      )
    ]
  ))
  let sumRec = sess.recordSummary(
    content = "Summary: TLS timeout is 5000ms per specs/tls_policy.md@v1",
    coveredMessageIds = @["m1"],
    coveredTurnIds = @[1],
    sourceRefs = @[SummarySourceRef(sourceUri: "specs/tls_policy.md", revision: "v1")]
  )

  # 3. Read by reference, revision & line slice + verify scope & dataSubject denials
  let sliceRead = h.store.getFragment(
    fragmentId = "diag:handshake",
    revision = "rev_1",
    allowedScopes = @["diagnostic"],
    startLine = 2,
    maxLines = 1
  )
  let forbiddenScopeRead = h.store.getFragment(
    fragmentId = "secret:vault_master",
    allowedScopes = @["public_docs", "diagnostic"]
  )
  let forbiddenSubjRead = h.store.getFragment(
    fragmentId = "pii:customer_eu",
    allowedScopes = @["public_docs"],
    forbiddenDataSubjects = @["eu_citizen_pii"]
  )
  let revMismatchRead = h.store.getFragment(
    fragmentId = "doc:tls_policy",
    revision = "nonexistent_rev",
    allowedScopes = @["public_docs"]
  )

  let readsAndAuthOk =
    sliceRead.status == frsOk and
    sliceRead.content == "line2: CRITICAL_HANDSHAKE_TIMEOUT on port 8443" and
    sliceRead.returnedRange.startLine == 2 and
    sliceRead.nextStartLine == 3 and
    forbiddenScopeRead.status == frsForbiddenScope and
    forbiddenScopeRead.content.len == 0 and
    forbiddenSubjRead.status == frsForbiddenDataSubject and
    forbiddenSubjRead.content.len == 0 and
    revMismatchRead.status == frsRevisionMismatch

  # 4. Update `specs/tls_policy.md` to `v2` -> invalidates conclusion + summary while preserving `v1` in history!
  discard h.store.putFragment(
    fragmentId = "doc:tls_policy",
    sourceUri = "specs/tls_policy.md",
    revision = "v2",
    scope = "public_docs",
    content = "TLS handshake timeout updated to 15000ms after regional latency audit.\nCipher suite: TLS_AES_256_GCM_SHA384.",
    sourceKind = eskDocument,
    symbols = @["TLS_AES_256_GCM_SHA384"],
    ledger = ledger,
    session = sess
  )

  let v1HistRead = h.store.getFragment("doc:tls_policy", revision = "v1", allowedScopes = @["public_docs"])
  let v2LatestRead = h.store.getFragment("doc:tls_policy", allowedScopes = @["public_docs"])
  let invalidationOk =
    h.store.latestRevision("specs/tls_policy.md") == some("v2") and
    v1HistRead.status == frsOk and ("5000ms" in v1HistRead.content) and
    v2LatestRead.status == frsOk and ("15000ms" in v2LatestRead.content) and
    ledger.conclusions["conc_tls_timeout"].status == csNeedsReverification and
    sess.latestValidSummary().isNone and
    sumRec.summaryId.len > 0

  # 5. Reopen / rebuild index (`rebuildIndex`) and verify lexical search + `assembleDecisionContext`!
  let rebuiltStore = h.reopenAndRebuild()
  if rebuiltStore.storage != nil:
    sess.storage = rebuiltStore.storage
  let lexHits = rebuiltStore.searchCandidates(
    query = ContextSearchQuery(
      lexicalTerms: "handshake latency 15000ms timeout",
      includeHistoricalRevisions: false,
      limit: 10
    ),
    allowedScopes = @["public_docs", "diagnostic"],
    forbiddenDataSubjects = @["eu_citizen_pii"]
  )
  var hitIds = initHashSet[string]()
  var staleOrForbiddenLeaked = false
  for hit in lexHits:
    hitIds.incl(hit.meta.fragmentId & "@" & hit.meta.revision)
    if hit.meta.fragmentId in ["secret:vault_master", "pii:customer_eu"] or
       (hit.meta.fragmentId == "doc:tls_policy" and hit.meta.revision == "v1"):
      staleOrForbiddenLeaked = true

  # 6. `assembleDecisionContext` parity: (a) normal budgeted assembly excludes stale/forbidden, (b) overflow fails explicitly
  let assembledOk = assembleDecisionContext(
    req = DecisionContextRequest(
      decisionId: "dec_contract_ok",
      purpose: "verify_updated_tls_policy",
      mode: dcmVerify,
      stepName: "verify_policy",
      systemRoleInstruction: "Verify active TLS timeout from current authorized sources.",
      decisionDirective: "Cite active TLS policy revision.",
      continuity: TaskContinuitySlice(
        taskId: "t_contract",
        goal: "Verify TLS handshake timeout",
        mandateSummary: "scopes=[public_docs, diagnostic], forbid=[eu_citizen_pii]"
      ),
      allowedScopes: @["public_docs", "diagnostic"],
      forbiddenDataSubjects: @["eu_citizen_pii"],
      pinnedFragments: @[
        PinnedFragmentRequest(fragmentId: "doc:tls_policy", revision: "v1", reason: "stale_pin_must_be_rejected"),
        PinnedFragmentRequest(fragmentId: "secret:vault_master", revision: "v1", reason: "forbidden_pin_must_be_rejected")
      ],
      searchQuery: ContextSearchQuery(
        lexicalTerms: "handshake 15000ms timeout",
        errorSignals: @["CRITICAL_HANDSHAKE_TIMEOUT"],
        limit: 6
      ),
      maxContextTokens: 4096,
      store: rebuiltStore,
      ledger: ledger
    ),
    session = sess,
    provider = nil
  )

  var promptBody = ""
  for m in assembledOk.messages:
    promptBody.add(m.content & "\n")

  let assembledOverflow = assembleDecisionContext(
    req = DecisionContextRequest(
      decisionId: "dec_contract_overflow",
      purpose: "verify_updated_tls_policy",
      mode: dcmVerify,
      stepName: "verify_policy",
      systemRoleInstruction: "Verify active TLS timeout from current authorized sources.",
      decisionDirective: "Cite active TLS policy revision.",
      continuity: TaskContinuitySlice(
        taskId: "t_contract",
        goal: "Verify TLS handshake timeout",
        mandateSummary: "scopes=[public_docs, diagnostic]"
      ),
      allowedScopes: @["public_docs"],
      maxContextTokens: 80, # Too small for indispensable continuity slice!
      store: rebuiltStore,
      ledger: ledger
    ),
    session = sess,
    provider = nil
  )

  let assemblyParityOk =
    assembledOk.ok and
    ("15000ms" in promptBody) and
    ("CRITICAL_HANDSHAKE_TIMEOUT" in promptBody) and
    ("Fallback disabled." notin promptBody) and
    ("id=\"doc:tls_policy\" source=\"specs/tls_policy.md\" revision=\"v1\"" notin promptBody) and
    ("conc_tls_timeout" in assembledOk.manifest.staleConclusionIds) and
    ("VAULT_MASTER_SECRET_991122" notin promptBody) and
    ("EU_CITIZEN_SSN_887766" notin promptBody) and
    (not assembledOverflow.ok) and
    (assembledOverflow.failureCode == "indispensable_context_exceeds_budget")

  check(
    singleSourceOk and readsAndAuthOk and invalidationOk and
    ("doc:tls_policy@v2" in hitIds) and ("diag:handshake@rev_1" in hitIds) and
    (not staleOrForbiddenLeaked) and assemblyParityOk,
    "Contract parity passed on profile: " & h.name
  )

echo "\n[Suite] Jalon B — Context Storage Profiles (SQLite FTS5 / Fallback vs Autonomous No-SQL)"

# ── 1. Execute identical contract suite across all 4 profile configurations ──
block testAllFourProfileVariants:
  # Profile 1: SDK with SQL (FTS5 enabled)
  let dirSqlFts = makeTempDir("sql_fts5")
  defer: removeDir(dirSqlFts)
  let fileStorage1 = newFileStorageBackend(dirSqlFts / "storage", sessionId = "profile_contract_sess")
  let dbPath1 = dirSqlFts / "ctx_fts5.sqlite"
  let sqlStore1 = newSqliteContextStore(dbPath = dbPath1, storage = fileStorage1, forceDisableFts5 = false)
  check(sqlStore1.fts5Enabled, "SqliteContextStore auto-detects and enables FTS5 when libsqlite3 supports it")
  runIdenticalProfileContract(StoreProfileHarness(
    name: "SDK avec SQL (SQLite + FTS5 + FileStorageBackend)",
    store: sqlStore1,
    storage: fileStorage1,
    reopenAndRebuild: proc(): ContextFragmentStore =
      sqlStore1.close()
      let reopened = newSqliteContextStore(dbPath = dbPath1, storage = fileStorage1, forceDisableFts5 = false)
      reopened.rebuildIndex()
      return reopened,
    cleanup: proc() =
      fileStorage1.close()
  ))
  fileStorage1.close()

  # Profile 2: SDK with SQL (documented lexical fallback when FTS5 is absent/disabled)
  let dirSqlFb = makeTempDir("sql_fallback")
  defer: removeDir(dirSqlFb)
  let fileStorage2 = newFileStorageBackend(dirSqlFb / "storage", sessionId = "profile_contract_sess")
  let dbPath2 = dirSqlFb / "ctx_fallback.sqlite"
  let sqlStore2 = newSqliteContextStore(dbPath = dbPath2, storage = fileStorage2, forceDisableFts5 = true)
  check(not sqlStore2.fts5Enabled, "SqliteContextStore cleanly activates documented SQL lexical fallback when FTS5 is disabled")
  runIdenticalProfileContract(StoreProfileHarness(
    name: "SDK avec SQL (SQLite lexical fallback without FTS5)",
    store: sqlStore2,
    storage: fileStorage2,
    reopenAndRebuild: proc(): ContextFragmentStore =
      sqlStore2.close()
      let reopened = newSqliteContextStore(dbPath = dbPath2, storage = fileStorage2, forceDisableFts5 = true)
      reopened.rebuildIndex()
      return reopened,
    cleanup: proc() =
      fileStorage2.close()
  ))
  fileStorage2.close()

  # Profile 3: Autonomous No-SQL (RAM MemoryStorageBackend)
  let memStorage = newMemoryStorageBackend()
  let autoMemStore = newAutonomousContextStore(storage = memStorage, defaultSessionId = "profile_contract_sess")
  runIdenticalProfileContract(StoreProfileHarness(
    name: "Autonome sans SQL (MemoryStorageBackend + in-memory lexical index)",
    store: autoMemStore,
    storage: memStorage,
    reopenAndRebuild: proc(): ContextFragmentStore =
      let fresh = newAutonomousContextStore(storage = memStorage, defaultSessionId = "profile_contract_sess")
      fresh.rebuildIndex()
      return fresh,
    cleanup: proc() = memStorage.close()
  ))
  memStorage.close()

  # Profile 4: Autonomous No-SQL (Durable FileStorageBackend + restart `rebuildIndex`)
  let dirAutoFile = makeTempDir("auto_file")
  defer: removeDir(dirAutoFile)
  let fileStorage4 = newFileStorageBackend(dirAutoFile / "storage", sessionId = "profile_contract_sess")
  let autoFileStore = newAutonomousContextStore(storage = fileStorage4, defaultSessionId = "profile_contract_sess")
  runIdenticalProfileContract(StoreProfileHarness(
    name: "Autonome sans SQL (FileStorageBackend + reconstructed index on restart)",
    store: autoFileStore,
    storage: fileStorage4,
    reopenAndRebuild: proc(): ContextFragmentStore =
      fileStorage4.close()
      let reopenedBackend = newFileStorageBackend(dirAutoFile / "storage", sessionId = "profile_contract_sess")
      let fresh = newAutonomousContextStore(storage = reopenedBackend, defaultSessionId = "profile_contract_sess")
      fresh.rebuildIndex()
      return fresh,
    cleanup: proc() = discard
  ))

# ── 2. Separate responsibilities & non-overlapping schemas between ExecutionJournal SQL & Context SQL ──
block testJournalSqlVsContextSqlSeparation:
  let dirSep = makeTempDir("sql_separation")
  defer: removeDir(dirSep)
  let sharedDbPath = dirSep / "combined.sqlite"

  let jSink = newSqliteJournalSink(dbPath = sharedDbPath, tablePrefix = "nimagent_")
  let journal = newExecutionJournal(sessionId = "sep_sess", sinks = @[JournalSink(jSink)])
  discard journal.emitEvent(kind = jekRunStarted, runId = "run_sep_1", message = "Run started")

  let ctxStore = newSqliteContextStore(dbPath = sharedDbPath, tablePrefix = "nimagent_")
  discard ctxStore.putFragment(
    fragmentId = "doc:arch",
    sourceUri = "docs/arch.md",
    revision = "v1",
    scope = "docs",
    content = "ExecutionJournal stores runtime events; SqliteContextStore indexes decision evidence."
  )

  let recJournal = recoverJournalFromSqlite(
    sessionId = "sep_sess",
    dbPath = sharedDbPath,
    tablePrefix = "nimagent_",
    keepOpenAsSink = false
  ).journal
  let hits = ctxStore.searchCandidates(
    query = ContextSearchQuery(lexicalTerms: "decision evidence", limit: 5),
    allowedScopes = @["docs"]
  )
  ctxStore.close()
  jSink.close()

  check(
    recJournal.events.len == 1 and
    recJournal.events[0].kind == jekRunStarted and
    hits.len == 1 and
    hits[0].meta.fragmentId == "doc:arch",
    "ExecutionJournal SqlJournalSink (events) and SqliteContextStore (context fragments) maintain distinct tables & responsibilities"
  )

# ── 3. Standalone Autonomous No-SQL binary compilation & zero-SQL binary audit (`ldd`, `nm -D`, nimcache) ──
block testAutonomousBinaryZeroSqlDependency:
  let dirBin = makeTempDir("nosql_binary_audit")
  defer: removeDir(dirBin)

  let srcPath = dirBin / "standalone_nosql_probe.nim"
  let binPath = dirBin / "standalone_nosql_probe"
  let cacheDir = dirBin / "nimcache"
  writeFile(srcPath, """import std/[json, os]
import nimagent

let st = newFileStorageBackend(getTempDir() / "nosql_probe_store_" & $getCurrentProcessId(), sessionId = "nosql_s1")
let ctx = newAutonomousContextStore(storage = st, defaultSessionId = "nosql_s1")
discard ctx.putFragment("f1", "notes/a.txt", "v1", "local", "autonomous zero sql evidence")
ctx.rebuildIndex()
let hits = ctx.searchCandidates(ContextSearchQuery(lexicalTerms: "autonomous evidence", limit: 3), @["local"])
st.close()
removeDir(getTempDir() / "nosql_probe_store_" & $getCurrentProcessId())
doAssert hits.len == 1
echo "NOSQL_BINARY_OK"
""")

  let nimBin = findExe("nim")
  var env = newStringTable(modeCaseSensitive)
  for k in ["PATH", "HOME", "LANG", "LC_ALL"]:
    let v = getEnv(k)
    if v.len > 0:
      env[k] = v

  let compRes = runSubprocessArgv(
    executable = (if nimBin.len > 0: nimBin else: "nim"),
    args = @[
      "c", "-d:release", "--hints:off", "--warnings:off",
      "--path:" & absolutePath("src"),
      "--nimcache:" & cacheDir,
      "-o:" & binPath,
      srcPath
    ],
    workingDir = getCurrentDir(),
    env = env,
    timeoutMs = 60_000
  )
  let runRes = runSubprocessArgv(
    executable = binPath,
    args = @[],
    workingDir = dirBin,
    env = env,
    timeoutMs = 15_000
  )

  var cFilesContainSql = false
  for kind, path in walkDir(cacheDir):
    if kind == pcFile and (path.endsWith(".c") or path.endsWith(".json")):
      let base = extractFilename(path).toLowerAscii()
      if "sqlite" in base or "sql_store" in base or "journal_sql" in base:
        cFilesContainSql = true
      elif path.endsWith(".c"):
        let body = readFile(path).toLowerAscii()
        if "sqlite3_" in body or "libsqlite3" in body:
          cFilesContainSql = true

  var lddClean = true
  let lddBin = findExe("ldd")
  if lddBin.len > 0:
    let lddRes = runSubprocessArgv(lddBin, @[binPath], workingDir = dirBin, env = env, timeoutMs = 10_000)
    if "sqlite" in lddRes.output.toLowerAscii():
      lddClean = false

  var nmClean = true
  let nmBin = findExe("nm")
  if nmBin.len > 0:
    let nmRes = runSubprocessArgv(nmBin, @["-D", binPath], workingDir = dirBin, env = env, timeoutMs = 10_000)
    if "sqlite" in nmRes.output.toLowerAscii():
      nmClean = false

  check(
    compRes.exitCode == 0 and
    runRes.exitCode == 0 and
    ("NOSQL_BINARY_OK" in runRes.output) and
    (not cFilesContainSql) and
    lddClean and
    nmClean,
    "Standalone Autonomous No-SQL binary compiles, runs, and links ZERO sqlite symbols/libraries (nimcache + ldd + nm -D)"
  )

echo "\nResults: ", passed, " passed, ", failed, " failed."
if failed > 0:
  quit(1)
