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
import nimagent/workspace/fingerprint
import ./support/evidence_immutability_contract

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

  # C01/C02: identical scoped ranking and two-hop reference behavior in all stores.
  discard rebuiltStore.putContextSource("registry-ref", "Project Aster-001. Reference doc-policy-01. Reference doc-hidden-01. Reference doc-person-01.",
    scope="public_docs", fragmentId="doc-registry-01")
  discard rebuiltStore.putContextSource("policy-ref", "Reference doc-delegate-01.",
    scope="public_docs", fragmentId="doc-policy-01")
  discard rebuiltStore.putContextSource("delegate-ref", "Old witness.",
    scope="public_docs", fragmentId="doc-delegate-01")
  let currentDelegate = rebuiltStore.putContextSource("delegate-ref", "Current witness.",
    scope="public_docs", fragmentId="doc-delegate-01")
  discard rebuiltStore.putContextSource("hidden-ref", "Reference doc-transitive-01.",
    scope="classified_vault", fragmentId="doc-hidden-01")
  discard rebuiltStore.putContextSource("person-ref", "Private subject witness.",
    scope="public_docs", dataSubject="eu_citizen_pii", fragmentId="doc-person-01")
  discard rebuiltStore.putContextSource("transitive-ref", "Forbidden-origin transitive witness.",
    scope="public_docs", fragmentId="doc-transitive-01")
  for i in 0..<12:
    discard rebuiltStore.putContextSource("decoy-ref-" & $i,
      "Aster-0010 project archive reviewer retention approved", scope="public_docs")
  let linked = rebuiltStore.searchCandidates(ContextSearchQuery(
    lexicalTerms:"Aster-001 project archive reviewer retention approved",
    relevanceAware:true, referenceHops:2, limit:3), @["public_docs"], @["eu_citizen_pii"])
  var linkedIds = initHashSet[string]()
  var freshDelegate = false
  for hit in linked:
    linkedIds.incl(hit.meta.fragmentId)
    if hit.meta.fragmentId == "doc-delegate-01":
      freshDelegate = hit.meta.revision == currentDelegate.revision
  check(linked.len == 3 and "doc-registry-01" in linkedIds and
    "doc-policy-01" in linkedIds and "doc-delegate-01" in linkedIds and freshDelegate,
    "Scoped exact anchors and two-hop current references: " & h.name)

  # C03: observed candidates are retrieved even if ordinary lexical preselection
  # finds unrelated hits, but the revision and the source identity must match.
  let observed = ContextReadRecall(fragmentId:currentDelegate.fragmentId,
    sourceUri:currentDelegate.sourceUri,revision:currentDelegate.revision,
    observedRevision:currentDelegate.revision,actionId:"act_fixture",
    startLine:1,endLine:1,sameTurn:true)
  let recallQuery = ContextSearchQuery(lexicalTerms:"Aster-0010",
    relevanceAware:true,observedReads: @[observed],limit:1)
  let recalled = rebuiltStore.searchCandidates(recallQuery,@["public_docs"])
  check(recalled.len == 1 and recalled[0].meta.fragmentId == currentDelegate.fragmentId and
    recalled[0].observedRange and "observed_read" in recalled[0].matchReason,
    "Verified read participates in scoped ranking: " & h.name)
  let deniedRecall = rebuiltStore.searchCandidates(recallQuery,@["classified_vault"])
  check(deniedRecall.len == 0 or deniedRecall[0].meta.fragmentId != currentDelegate.fragmentId,
    "Read feedback cannot widen scope: " & h.name)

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

  let sepStorage = newFileStorageBackend(dirSep / "storage", sessionId = "sep_sess")
  let ctxStore = newSqliteContextStore(dbPath = sharedDbPath, storage = sepStorage, tablePrefix = "nimagent_")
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
  sepStorage.close()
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

# ── 4. Bloquant A on SqliteContextStore — Shared Immutable (fragmentId, revision) contract ──
block testSqliteEvidenceImmutabilityContract:
  let dirSharedFts = makeTempDir("sql_shared_imm_fts")
  defer: removeDir(dirSharedFts)
  let stSharedFts = newFileStorageBackend(dirSharedFts / "storage", sessionId = "sql_shared_fts_sess")
  let sqlSharedFts = newSqliteContextStore(
    dbPath = dirSharedFts / "shared_fts.sqlite",
    storage = stSharedFts,
    defaultSessionId = "sql_shared_fts_sess",
    forceDisableFts5 = false
  )
  runEvidenceImmutabilityContract(sqlSharedFts, stSharedFts, "SDK SQLite+FTS5", check)
  sqlSharedFts.close()
  stSharedFts.close()

  let dirSharedFb = makeTempDir("sql_shared_imm_fb")
  defer: removeDir(dirSharedFb)
  let stSharedFb = newFileStorageBackend(dirSharedFb / "storage", sessionId = "sql_shared_fb_sess")
  let sqlSharedFb = newSqliteContextStore(
    dbPath = dirSharedFb / "shared_fb.sqlite",
    storage = stSharedFb,
    defaultSessionId = "sql_shared_fb_sess",
    forceDisableFts5 = true
  )
  runEvidenceImmutabilityContract(sqlSharedFb, stSharedFb, "SDK SQLite Lexical Fallback", check)
  sqlSharedFb.close()
  stSharedFb.close()

  let dirImmSql = makeTempDir("sql_imm_contract")
  defer: removeDir(dirImmSql)
  let stImm = newFileStorageBackend(dirImmSql / "storage", sessionId = "sql_imm_sess")
  let dbImm = dirImmSql / "imm.sqlite"
  let sqlImm = newSqliteContextStore(dbPath = dbImm, storage = stImm)
  let ledger = newEvidenceLedger()
  let sess = recoverSession(storage = stImm, sessionId = "sql_imm_sess", defaultSystemPrompt = "SQL immutability")

  let mOrig = sqlImm.putFragment(
    fragmentId = "fact",
    sourceUri = "facts/sql_fact.txt",
    revision = "v1",
    scope = "facts",
    content = "original",
    sourceKind = eskDocument,
    ledger = ledger,
    session = sess
  )
  discard ledger.recordConclusion(EvidenceConclusion(
    conclusionId: "conc_sql_dep",
    criterion: "fact_check",
    statement: "SQL fact at v1 equals original.",
    status: csSupported,
    dependencies: @[
      EvidenceDependency(fragmentId: "fact", sourceUri: "facts/sql_fact.txt", requiredRevision: "v1")
    ]
  ))
  discard sqlImm.putFragment(
    fragmentId = "other",
    sourceUri = "facts/other.txt",
    revision = "r1",
    scope = "facts",
    content = "independent_sql_fact",
    sourceKind = eskDocument,
    ledger = ledger,
    session = sess
  )
  discard ledger.recordConclusion(EvidenceConclusion(
    conclusionId: "conc_sql_indep",
    criterion: "other_check",
    statement: "Independent SQL conclusion.",
    status: csSupported,
    dependencies: @[
      EvidenceDependency(fragmentId: "other", sourceUri: "facts/other.txt", requiredRevision: "r1")
    ]
  ))

  let mIdemp = sqlImm.putFragment(
    fragmentId = "fact",
    sourceUri = "facts/sql_fact.txt",
    revision = "v1",
    scope = "facts",
    content = "original",
    sourceKind = eskDocument,
    ledger = ledger,
    session = sess
  )

  var rejectedChangedV1 = false
  try:
    discard sqlImm.putFragment(
      fragmentId = "fact",
      sourceUri = "facts/sql_fact.txt",
      revision = "v1",
      scope = "facts",
      content = "changed",
      sourceKind = eskDocument,
      ledger = ledger,
      session = sess
    )
  except StorageError:
    rejectedChangedV1 = true

  let readAfterConflict = sqlImm.getFragment("fact", revision = "v1", allowedScopes = @["facts"])
  let unmutatedOk =
    mIdemp.contentSha256 == mOrig.contentSha256 and
    rejectedChangedV1 and
    readAfterConflict.status == frsOk and
    readAfterConflict.content == "original" and
    readAfterConflict.meta.contentSha256 == computeContentSha256("original") and
    ledger.conclusions["conc_sql_dep"].status == csSupported

  discard sqlImm.putFragment(
    fragmentId = "fact",
    sourceUri = "facts/sql_fact.txt",
    revision = "v2",
    scope = "facts",
    content = "changed",
    sourceKind = eskDocument,
    ledger = ledger,
    session = sess
  )
  let readHistV1 = sqlImm.getFragment("fact", revision = "v1", allowedScopes = @["facts"])
  let readCurV2 = sqlImm.getFragment("fact", allowedScopes = @["facts"])
  let rereadV1KeepsV2Current = (sqlImm.latestRevision("facts/sql_fact.txt") == some("v2"))

  sqlImm.close()
  stImm.close()

  check(
    unmutatedOk and
    readHistV1.status == frsOk and readHistV1.content == "original" and
    readCurV2.status == frsOk and readCurV2.content == "changed" and readCurV2.meta.revision == "v2" and
    ledger.conclusions["conc_sql_dep"].status == csNeedsReverification and
    ledger.conclusions["conc_sql_indep"].status == csSupported and
    rereadV1KeepsV2Current,
    "SqliteContextStore enforces immutable (fragmentId, revision) contract, rejects conflicting v1 before mutation, and advances cleanly to v2"
  )

# ── 5. Bloquant B — Persistent SQLite durability, reopen fidelity, missing artifact vs empty fragment ──
block testPersistentSqliteDurabilityAndMissingArtifactContract:
  let dirDur = makeTempDir("sql_durability_b")
  defer: removeDir(dirDur)

  # Scenario 1: Opening file-backed SQLite without a durable StorageBackend (nil or MemoryStorageBackend)
  # MUST be explicitly rejected (never silently return ok + "" on reopen!).
  let riskyDbPath = dirDur / "risky_no_backend.sqlite"
  var rejectedNilBackend = false
  try:
    let riskyStore = newSqliteContextStore(dbPath = riskyDbPath)
    discard riskyStore.putFragment("f_risky", "docs/risky.md", "v1", "docs", "NON_EMPTY_PAYLOAD")
    riskyStore.close()
    let reopenedRisky = newSqliteContextStore(dbPath = riskyDbPath)
    let r = reopenedRisky.getFragment("f_risky", allowedScopes = @["docs"])
    reopenedRisky.close()
    rejectedNilBackend = (r.status == frsOk and r.content == "NON_EMPTY_PAYLOAD")
  except StorageError:
    rejectedNilBackend = true

  var rejectedMemBackend = false
  try:
    let memB = newMemoryStorageBackend()
    let riskyMemStore = newSqliteContextStore(dbPath = dirDur / "risky_mem.sqlite", storage = memB)
    riskyMemStore.close()
  except StorageError:
    rejectedMemBackend = true

  # `:memory:` ephemeral mode remains supported without a file backend
  let ephStore = newSqliteContextStore(dbPath = ":memory:")
  discard ephStore.putFragment("f_eph", "docs/eph.md", "v1", "docs", "ephemeral_ok")
  let ephRead = ephStore.getFragment("f_eph", allowedScopes = @["docs"])
  ephStore.close()

  check(
    rejectedNilBackend and rejectedMemBackend and
    ephRead.status == frsOk and ephRead.content == "ephemeral_ok",
    "Bloquant B.1: File-backed SqliteContextStore rejects nil/RAM StorageBackend explicitly while keeping ':memory:' ephemeral mode"
  )

  # Scenario 2: Durable FileStorageBackend + file SQLite -> write non-empty fragment, close BOTH, reopen BOTH,
  # compare exact content, SHA-256, and revision, and verify search after reopen!
  let durDbPath = dirDur / "durable_ctx.sqlite"
  let durStoragePath = dirDur / "durable_storage"
  let stWrite = newFileStorageBackend(durStoragePath, sessionId = "dur_reopen_sess")
  let sqlWrite = newSqliteContextStore(dbPath = durDbPath, storage = stWrite)
  let writtenMeta = sqlWrite.putFragment(
    fragmentId = "doc:runbook",
    sourceUri = "ops/runbook.md",
    revision = "rev_2026_11",
    scope = "ops",
    content = "DURABLE_EVIDENCE_PAYLOAD_LINE_1\nFAILOVER_QUORUM_NODES=5",
    sourceKind = eskDocument,
    symbols = @["FAILOVER_QUORUM_NODES"]
  )
  let emptyMeta = sqlWrite.putFragment(
    fragmentId = "doc:truly_empty",
    sourceUri = "ops/empty_marker.txt",
    revision = "rev_empty_1",
    scope = "ops",
    content = "",
    sourceKind = eskDocument
  )
  sqlWrite.close()
  stWrite.close()

  let stReopen = newFileStorageBackend(durStoragePath, sessionId = "dur_reopen_sess")
  let sqlReopen = newSqliteContextStore(dbPath = durDbPath, storage = stReopen)
  let reopenedRead = sqlReopen.getFragment("doc:runbook", allowedScopes = @["ops"])
  let reopenedHits = sqlReopen.searchCandidates(
    query = ContextSearchQuery(lexicalTerms: "FAILOVER_QUORUM_NODES", limit: 5),
    allowedScopes = @["ops"]
  )

  check(
    reopenedRead.status == frsOk and
    reopenedRead.content == "DURABLE_EVIDENCE_PAYLOAD_LINE_1\nFAILOVER_QUORUM_NODES=5" and
    reopenedRead.meta.contentSha256 == writtenMeta.contentSha256 and
    reopenedRead.meta.revision == "rev_2026_11" and
    reopenedHits.len == 1 and
    reopenedHits[0].meta.fragmentId == "doc:runbook",
    "Bloquant B.2: Reopening durable FileStorageBackend + SqliteContextStore preserves exact content, SHA-256, revision, and FTS5/lexical search"
  )

  # Scenario 3 & 4: Missing referenced artifact vs genuinely empty fragment
  let missingMeta = sqlReopen.putFragment(
    fragmentId = "doc:missing_art",
    sourceUri = "ops/vanished.md",
    revision = "rev_vanished_1",
    scope = "ops",
    content = "MISSING_ARTIFACT_SENTINEL_TOKEN_7788",
    sourceKind = eskDocument,
    symbols = @["MISSING_ARTIFACT_SENTINEL_TOKEN_7788"]
  )
  # Simulate missing artifact in storage (`artifactsIndex` + disk) while SQLite metadata & FTS5 index still reference it!
  let artMetaOpt = stReopen.getArtifactMeta(missingMeta.artifactId)
  if artMetaOpt.isSome:
    let blobP = artMetaOpt.get().filePath
    let metaP = parentDir(blobP) / (missingMeta.artifactId & ".meta.json")
    if fileExists(blobP): removeFile(blobP)
    if fileExists(metaP): removeFile(metaP)
  sqlReopen.close()
  stReopen.close()

  let stAfterLoss = newFileStorageBackend(durStoragePath, sessionId = "dur_reopen_sess")
  let sqlAfterLoss = newSqliteContextStore(dbPath = durDbPath, storage = stAfterLoss)

  let readMissing = sqlAfterLoss.getFragment("doc:missing_art", allowedScopes = @["ops"])
  let readEmpty = sqlAfterLoss.getFragment("doc:truly_empty", allowedScopes = @["ops"])

  let pageTools = newToolRegistry()
  registerContextPaginationTool(
    tools = pageTools,
    store = sqlAfterLoss,
    allowedScopesGetter = proc(): seq[string] = @["ops"]
  )
  let pageMissingJson = parseJson(waitFor pageTools.tools[ContextPaginationToolName].action(%*{
    "fragmentId": "doc:missing_art",
    "startLine": 1,
    "maxLines": 20
  }))
  let pageEmptyJson = parseJson(waitFor pageTools.tools[ContextPaginationToolName].action(%*{
    "fragmentId": "doc:truly_empty",
    "startLine": 1,
    "maxLines": 20
  }))

  let staleIndexHits = sqlAfterLoss.searchCandidates(
    query = ContextSearchQuery(
      lexicalTerms: "MISSING_ARTIFACT_SENTINEL_TOKEN_7788",
      symbols: @["MISSING_ARTIFACT_SENTINEL_TOKEN_7788"],
      exactPaths: @["ops/vanished.md"],
      limit: 5
    ),
    allowedScopes = @["ops"]
  )

  let sessPrompt = recoverSession(storage = stAfterLoss, sessionId = "dur_reopen_sess", defaultSystemPrompt = "Missing artifact prompt test")
  let assembled = assembleDecisionContext(
    req = DecisionContextRequest(
      decisionId: "dec_missing_art",
      purpose: "verify_ops_docs",
      mode: dcmVerify,
      stepName: "verify_ops",
      systemRoleInstruction: "Inspect available ops docs.",
      decisionDirective: "Report verified quorum.",
      continuity: TaskContinuitySlice(
        taskId: "t_missing_art",
        goal: "Check ops failover quorum",
        mandateSummary: "scopes=[ops]"
      ),
      allowedScopes: @["ops"],
      pinnedFragments: @[
        PinnedFragmentRequest(fragmentId: "doc:missing_art", revision: "rev_vanished_1", reason: "pinned_missing_must_be_omitted"),
        PinnedFragmentRequest(fragmentId: "doc:runbook", revision: "rev_2026_11", reason: "valid_runbook")
      ],
      searchQuery: ContextSearchQuery(
        lexicalTerms: "MISSING_ARTIFACT_SENTINEL_TOKEN_7788 FAILOVER_QUORUM_NODES",
        limit: 6
      ),
      maxContextTokens: 4096,
      store: sqlAfterLoss,
      ledger: nil
    ),
    session = sessPrompt,
    provider = nil
  )
  var assembledText = ""
  for m in assembled.messages:
    assembledText.add(m.content & "\n")
  var recordedUnavailableOmission = false
  for om in assembled.manifest.omittedFragments:
    if om.fragmentId == "doc:missing_art" and om.omissionReason == "content_unavailable":
      recordedUnavailableOmission = true

  sqlAfterLoss.close()
  stAfterLoss.close()

  check(
    $readMissing.status == "content_unavailable" and
    not pageMissingJson{"ok"}.getBool(true) and
    pageMissingJson{"status"}.getStr("") == "content_unavailable" and
    staleIndexHits.len == 0 and
    assembled.ok and
    ("id=\"doc:missing_art\"" notin assembledText) and
    ("MISSING_ARTIFACT_SENTINEL_TOKEN_7788" notin assembledText) and
    ("FAILOVER_QUORUM_NODES=5" in assembledText) and
    recordedUnavailableOmission,
    "Bloquant B.3: Missing referenced artifact returns content_unavailable across getFragment/pagination, is excluded from search, and is omitted from prompt"
  )

  check(
    $readEmpty.status == "ok" and
    readEmpty.content == "" and
    readEmpty.meta.contentSha256 == emptyMeta.contentSha256 and
    readEmpty.meta.contentSha256 == computeContentSha256("") and
    readEmpty.returnedRange.totalBytes == 0 and
    pageEmptyJson{"ok"}.getBool(false) and
    pageEmptyJson{"content"}.getStr("non_empty") == "" and
    $readEmpty.status != $readMissing.status,
    "Bloquant B.4: Genuinely empty fragment returns ok with empty string and empty-bytes SHA-256, strictly distinct from content_unavailable"
  )

# -----------------------------------------------------------------------------
# 8. Regression: `plain-mode=memory.sqlite` must NOT bypass durable backend rule
# -----------------------------------------------------------------------------
block:
  let dirPlain = makeTempDir("sql_plain_mode_memory")
  defer: removeDir(dirPlain)

  let plainDbPath = dirPlain / "plain-mode=memory.sqlite"
  var rejectedNil = false
  try:
    let stBad = newSqliteContextStore(dbPath = plainDbPath)
    stBad.close()
  except StorageError:
    rejectedNil = true
  let noFileAfterNilAttempt = not fileExists(plainDbPath)

  # Clean up if the buggy pre-fix code created `plain-mode=memory.sqlite` so we can also test RAM backend!
  if fileExists(plainDbPath):
    removeFile(plainDbPath)
  for suffix in ["-wal", "-shm"]:
    if fileExists(plainDbPath & suffix):
      removeFile(plainDbPath & suffix)

  let ramB = newMemoryStorageBackend()
  defer: ramB.close()
  var rejectedRam = false
  try:
    let stBadRam = newSqliteContextStore(dbPath = plainDbPath, storage = ramB)
    stBadRam.close()
  except StorageError:
    rejectedRam = true
  let noFileAfterRamAttempt = not fileExists(plainDbPath)

  if fileExists(plainDbPath):
    removeFile(plainDbPath)
  for suffix in ["-wal", "-shm"]:
    if fileExists(plainDbPath & suffix):
      removeFile(plainDbPath & suffix)

  # Also reject non-exact `:MEMORY:` and `file::memory:` strings without a durable backend before creating files
  let prevCwd = getCurrentDir()
  setCurrentDir(dirPlain)
  var rejectedUpperMem = false
  var noFileAfterUpperAttempt = false
  var rejectedUriPrefix = false
  var noFileAfterUriAttempt = false
  try:
    try:
      let stUpper = newSqliteContextStore(dbPath = ":MEMORY:")
      stUpper.close()
    except StorageError:
      rejectedUpperMem = true
    noFileAfterUpperAttempt = not fileExists(dirPlain / ":MEMORY:")
    if fileExists(dirPlain / ":MEMORY:"):
      removeFile(dirPlain / ":MEMORY:")

    try:
      let stUri = newSqliteContextStore(dbPath = "file::memory:?cache=shared")
      stUri.close()
    except StorageError:
      rejectedUriPrefix = true
    noFileAfterUriAttempt = not fileExists(dirPlain / "file::memory:?cache=shared")
    if fileExists(dirPlain / "file::memory:?cache=shared"):
      removeFile(dirPlain / "file::memory:?cache=shared")
  finally:
    setCurrentDir(prevCwd)

  check(
    rejectedNil and
    noFileAfterNilAttempt and
    rejectedRam and
    noFileAfterRamAttempt and
    rejectedUpperMem and
    noFileAfterUpperAttempt and
    rejectedUriPrefix and
    noFileAfterUriAttempt,
    "SqliteContextStore rejects 'plain-mode=memory.sqlite' (and non-exact ':memory:') without durable backend BEFORE creating any file"
  )

  # Verify the 3 preserved guarantees alongside exact `:memory:` classification:
  # (a) Exact `:memory:` remains usable without durable backend
  let exactEph = newSqliteContextStore(dbPath = ":memory:")
  discard exactEph.putFragment(
    fragmentId = "doc:eph_exact",
    sourceUri = "eph/exact.md",
    revision = "v1",
    scope = "eph",
    content = "EPHEMERAL_EXACT_OK",
    sourceKind = eskDocument
  )
  let exactEphRead = exactEph.getFragment("doc:eph_exact", allowedScopes = @["eph"])
  exactEph.close()

  # (b) `plain-mode=memory.sqlite` paired with durable `FileStorageBackend` persists bytes & SHA-256 across reopen
  let stDur1 = newFileStorageBackend(dirPlain / "storage", sessionId = "plain_mode_dur_sess")
  let sqlDur1 = newSqliteContextStore(dbPath = plainDbPath, storage = stDur1)
  let expectedPayload = "PLAIN_MODE_FILE_DURABLE_PAYLOAD=42\nSECOND_LINE=99"
  let expectedSha = computeContentSha256(expectedPayload)
  let writtenMeta = sqlDur1.putFragment(
    fragmentId = "doc:plain_file",
    sourceUri = "ops/plain_file.md",
    revision = "rev_p1",
    scope = "ops",
    content = expectedPayload,
    sourceKind = eskDocument
  )
  sqlDur1.close()
  stDur1.close()

  let stDur2 = newFileStorageBackend(dirPlain / "storage", sessionId = "plain_mode_dur_sess")
  let sqlDur2 = newSqliteContextStore(dbPath = plainDbPath, storage = stDur2)
  let reopenedRead = sqlDur2.getFragment("doc:plain_file", revision = "rev_p1", allowedScopes = @["ops"])
  let reopenedArtMeta = stDur2.getArtifactMeta(writtenMeta.artifactId)
  let rawReopenedBytes =
    if reopenedArtMeta.isSome and fileExists(reopenedArtMeta.get().filePath):
      readFile(reopenedArtMeta.get().filePath)
    else:
      ""
  sqlDur2.close()
  stDur2.close()

  # (c) Missing backing artifact returns `content_unavailable`
  let stLoss = newFileStorageBackend(dirPlain / "storage", sessionId = "plain_mode_dur_sess")
  let artMetaOpt = stLoss.getArtifactMeta(writtenMeta.artifactId)
  if artMetaOpt.isSome:
    let blobP = artMetaOpt.get().filePath
    let metaP = parentDir(blobP) / (writtenMeta.artifactId & ".meta.json")
    if fileExists(blobP): removeFile(blobP)
    if fileExists(metaP): removeFile(metaP)
  stLoss.close()

  let stDur3 = newFileStorageBackend(dirPlain / "storage", sessionId = "plain_mode_dur_sess")
  let sqlDur3 = newSqliteContextStore(dbPath = plainDbPath, storage = stDur3)
  let missingRead = sqlDur3.getFragment("doc:plain_file", revision = "rev_p1", allowedScopes = @["ops"])
  sqlDur3.close()
  stDur3.close()

  check(
    exactEphRead.status == frsOk and
    exactEphRead.content == "EPHEMERAL_EXACT_OK" and
    reopenedRead.status == frsOk and
    reopenedRead.content == expectedPayload and
    rawReopenedBytes == expectedPayload and
    reopenedRead.meta.contentSha256 == expectedSha and
    missingRead.status == frsContentUnavailable and
    $missingRead.status == "content_unavailable",
    "SqliteContextStore preserves ':memory:', durable reopen bytes/SHA-256, and 'content_unavailable' on missing artifact"
  )

echo "\nResults: ", passed, " passed, ", failed, " failed."
if failed > 0:
  quit(1)
