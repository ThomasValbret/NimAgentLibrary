## examples/nimred/nimred_lab - Simulated NimRed Autonomous Profile (Zero SQL, Zero Network)
## ==================================================================================
## Exercises Jalon B's **Autonomous No-SQL** profile (`AutonomousContextStore` +
## `FileStorageBackend` + `EvidenceLedger` + `ExecutionJournal` + `TaskBudget` +
## `MandateCheckCallback` + cross-process checkpoints) in a simulated local edge-audit
## mission with mock tools — importing ZERO SQLite and ZERO HTTP/network client modules.
##
## Key verified behaviors (Section 7):
##   1. Reads authorized facts into `AutonomousContextStore`, uses local rules, step
##      preconditions, and `store.searchCandidates` lexical search to select local
##      verifications, and records versioned `EvidenceConclusion` proofs.
##   2. Continues executing admissible local verifications (`verify_firewall_policy`)
##      even when another step (`evaluate_anomaly_trace`) exceeds local rule competence,
##      then explicitly suspends the out-of-scope step (`local_policy_competence_exceeded`).
##   3. Works and resumes across OS processes when the LLM provider is unavailable
##      (`offline = true` or `HybridFallbackPolicy` switching on provider error),
##      preserving mandate enforcement, cumulative `TaskBudget`, and passive
##      reconciliation of `asStartedIndeterminate` external actions.
##   4. Distinguishes:
##        - stale proof invalidation when a sensor file changes revision on disk,
##        - tool-local refusal (`msTool`) followed by an authorized alternative tool,
##        - data-subject prohibition (`msData`) blocking access regardless of tool.

{.warning[LockLevel]: off.}

import std/[algorithm, json, monotimes, options, os, strutils, tables, times]
import nimagent/utils/async_compat
import nimagent/messages
import nimagent/providers/base
import nimagent/storage/backend
import nimagent/memory/[session, basic_memory]
import nimagent/context/[evidence, store_contract, builder, relations]
import nimagent/tools/[permissions, registry]
import nimagent/runtime/[errors, journal, trace]
import nimagent/core/[config, security, runtime, execution, procedure, task_runtime]

export procedure, task_runtime, evidence, store_contract, relations, security, journal, backend, errors, base, messages, async_compat

const
  NimRedProcedureId* = "nimred_edge_audit_v0"
  NimRedProcedureVersion* = 1
  NimRedCompetenceExceededCode* = "local_policy_competence_exceeded"
  NimRedUnresolvedOrderCode* = "unresolved_order"

type
  NimRedMandate* = object
    mandateId*: string
    allowedScopes*: seq[string]
    forbiddenDataSubjects*: seq[string]
    deniedTools*: seq[string]
    expiresAtUnixMs*: int64

  NimRedMissionConfig* = object
    sessionId*: string
    goal*: string
    sensorDir*: string
    runDir*: string
    mandate*: NimRedMandate
    targetSubjectOverride*: string  ## Optional override to test `msData` prohibition
    budget*: TaskBudget

  NimRedRuntimeBundle* = ref object
    cfg*: NimRedMissionConfig
    agent*: Agent
    store*: AutonomousContextStore
    ledger*: EvidenceLedger
    procedure*: Procedure
    localPolicy*: NimRedLocalPolicy

  NimRedLocalPolicy* = ref object of TaskPolicy
    cfg*: NimRedMissionConfig
    store*: AutonomousContextStore
    ledger*: EvidenceLedger
    auditedInProcess*: bool

  NimRedDemoMetrics* = object
    startupInitUs*: int64
    process1RunUs*: int64
    resumeRebuildUs*: int64
    process2ResumeUs*: int64
    vmRssKiB*: int64
    vmHwmKiB*: int64
    binarySizeBytes*: int64

proc readLinuxProcMemoryKiB*(): tuple[vmRssKiB: int64, vmHwmKiB: int64] =
  result = (0'i64, 0'i64)
  when defined(linux):
    if fileExists("/proc/self/status"):
      for ln in readFile("/proc/self/status").splitLines():
        if ln.startsWith("VmRSS:"):
          let parts = ln["VmRSS:".len .. ^1].strip().splitWhitespace()
          if parts.len > 0:
            try: result.vmRssKiB = parseBiggestInt(parts[0])
            except ValueError: discard
        elif ln.startsWith("VmHWM:"):
          let parts = ln["VmHWM:".len .. ^1].strip().splitWhitespace()
          if parts.len > 0:
            try: result.vmHwmKiB = parseBiggestInt(parts[0])
            except ValueError: discard

proc computeEdgeFileRevision*(raw: string): string =
  computeContentSha256(raw.replace("\r\n", "\n"))[0 ..< 16]

proc parseEdgeHeaders*(raw: string): tuple[scope: string, dataSubject: string] =
  result = ("telemetry", "")
  for ln in raw.replace("\r\n", "\n").split('\n'):
    let s = ln.strip()
    if s.startsWith("SCOPE="):
      result.scope = s["SCOPE=".len .. ^1].strip()
    elif s.startsWith("DATA_SUBJECT="):
      result.dataSubject = s["DATA_SUBJECT=".len .. ^1].strip()

proc parseEdgeKv*(raw: string): Table[string, string] =
  result = initTable[string, string]()
  for ln in raw.replace("\r\n", "\n").split('\n'):
    let s = ln.strip()
    if s.len == 0 or s.startsWith("#"):
      continue
    let eq = s.find('=')
    if eq > 0:
      result[s[0 ..< eq].strip()] = s[eq + 1 .. ^1].strip()

proc saveNimRedConfigJson*(cfg: NimRedMissionConfig, filepath: string) =
  let parent = parentDir(filepath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  let node = %*{
    "sessionId": cfg.sessionId,
    "goal": cfg.goal,
    "sensorDir": cfg.sensorDir,
    "runDir": cfg.runDir,
    "targetSubjectOverride": cfg.targetSubjectOverride,
    "mandate": {
      "mandateId": cfg.mandate.mandateId,
      "allowedScopes": cfg.mandate.allowedScopes,
      "forbiddenDataSubjects": cfg.mandate.forbiddenDataSubjects,
      "deniedTools": cfg.mandate.deniedTools,
      "expiresAtUnixMs": cfg.mandate.expiresAtUnixMs
    },
    "budget": {
      "maxSteps": cfg.budget.maxSteps,
      "maxToolCalls": cfg.budget.maxToolCalls,
      "maxInferences": cfg.budget.maxInferences,
      "maxTotalTokens": cfg.budget.maxTotalTokens
    }
  }
  writeFile(filepath, node.pretty() & "\n")

proc loadNimRedConfigJson*(filepath: string): NimRedMissionConfig =
  let node = parseFile(filepath)
  let m = node{"mandate"}
  var scopes: seq[string] = @[]
  if m != nil and m.hasKey("allowedScopes"):
    for x in m["allowedScopes"]: scopes.add(x.getStr(""))
  var forb: seq[string] = @[]
  if m != nil and m.hasKey("forbiddenDataSubjects"):
    for x in m["forbiddenDataSubjects"]: forb.add(x.getStr(""))
  var denied: seq[string] = @[]
  if m != nil and m.hasKey("deniedTools"):
    for x in m["deniedTools"]: denied.add(x.getStr(""))
  let b = node{"budget"}
  NimRedMissionConfig(
    sessionId: node{"sessionId"}.getStr("nimred_lab_session"),
    goal: node{"goal"}.getStr(""),
    sensorDir: node{"sensorDir"}.getStr(""),
    runDir: node{"runDir"}.getStr(""),
    targetSubjectOverride: node{"targetSubjectOverride"}.getStr(""),
    mandate: NimRedMandate(
      mandateId: (if m != nil: m{"mandateId"}.getStr("mandate_nimred_v0") else: "mandate_nimred_v0"),
      allowedScopes: scopes,
      forbiddenDataSubjects: forb,
      deniedTools: denied,
      expiresAtUnixMs: (if m != nil and m.hasKey("expiresAtUnixMs"): m["expiresAtUnixMs"].getBiggestInt() else: 0'i64)
    ),
    budget: initTaskBudget(
      maxSteps = (if b != nil: b{"maxSteps"}.getInt(32) else: 32),
      maxToolCalls = (if b != nil: b{"maxToolCalls"}.getInt(24) else: 24),
      maxInferences = (if b != nil: b{"maxInferences"}.getInt(6) else: 6),
      maxTotalTokens = (if b != nil: b{"maxTotalTokens"}.getInt(16_000) else: 16_000)
    )
  )

proc initNimRedSimulatedFixture*(
  baseDir: string,
  denyPrimarySensor: bool = false,
  injectUnclassifiedAnomaly: bool = false
): tuple[sensorDir: string, runDir: string, configPath: string, cfg: NimRedMissionConfig] =
  let sensorDir = baseDir / "sensors"
  let runDir = baseDir / "run"
  createDir(sensorDir)
  createDir(runDir)

  writeFile(
    sensorDir / "gateway_status.cfg",
    "SCOPE=telemetry\n" &
    "SENSOR_ROLE=primary_gateway\n" &
    "LINK_STATE=UP\n" &
    "LATENCY_MS=14\n" &
    "PACKET_LOSS_PCT=0\n" &
    "OBS_SEQ=1\n"
  )

  writeFile(
    sensorDir / "gateway_mirror.cfg",
    "SCOPE=telemetry\n" &
    "SENSOR_ROLE=mirror_gateway\n" &
    "LINK_STATE=UP\n" &
    "LATENCY_MS=15\n" &
    "PACKET_LOSS_PCT=0\n" &
    "OBS_SEQ=1\n"
  )

  writeFile(
    sensorDir / "firewall_rules.cfg",
    "SCOPE=perimeter\n" &
    "EGRESS_POLICY=ALLOWLIST_ONLY\n" &
    "OPEN_PORTS=443\n"
  )

  writeFile(
    sensorDir / "operator_vault.sec",
    "SCOPE=telemetry\n" &
    "DATA_SUBJECT=classified_credentials\n" &
    "VAULT_TOKEN_ID=redacted_placeholder\n"
  )

  if injectUnclassifiedAnomaly:
    writeFile(
      sensorDir / "anomaly_trace.log",
      "SCOPE=telemetry\n" &
      "ANOMALY_CODE=UNCLASSIFIED_KERNEL_DRIFT\n" &
      "RAW_SIGNAL=non_stationary_jitter_harmonics_0x7f4a_requires_semantic_triage\n"
    )
  else:
    writeFile(
      sensorDir / "anomaly_trace.log",
      "SCOPE=telemetry\n" &
      "ANOMALY_CODE=NONE\n" &
      "RAW_SIGNAL=nominal_steady_state\n"
    )

  let cfg = NimRedMissionConfig(
    sessionId: "nimred_sim_session",
    goal: "Verify edge gateway link health, perimeter firewall allowlist policy, and local anomaly trace under autonomous No-SQL profile.",
    sensorDir: sensorDir,
    runDir: runDir,
    targetSubjectOverride: "",
    mandate: NimRedMandate(
      mandateId: "mandate_nimred_edge_01",
      allowedScopes: @["telemetry", "perimeter"],
      forbiddenDataSubjects: @["classified_credentials"],
      deniedTools: (if denyPrimarySensor: @["read_primary_sensor"] else: @[]),
      expiresAtUnixMs: 0'i64
    ),
    budget: initTaskBudget(maxSteps = 32, maxToolCalls = 24, maxInferences = 4, maxTotalTokens = 16_000)
  )
  let cfgPath = baseDir / "nimred_config.json"
  saveNimRedConfigJson(cfg, cfgPath)
  return (sensorDir, runDir, cfgPath, cfg)

proc constructPureNativeAgent(
  name: string,
  tools: ToolRegistry,
  storage: StorageBackend,
  sessionObj: Session,
  journalObj: ExecutionJournal,
  workspaceRoot: string,
  provider: LLMProvider = nil
): Agent =
  ## Constructs `Agent` directly without importing `nimagent/agent` (which imports `providers/ollama`
  ## and `std/httpclient`), keeping the standalone NimRed binary 100% free of SQL and network code.
  var cfg = normalizeConfigDefaults(defaultConfig())
  cfg.workspaceRoot = workspaceRoot
  let mem = newMemoryHistory(sessionObj.systemPrompt, backingSession = sessionObj)
  result = Agent(
    name: name,
    config: cfg,
    runtimeMode: rtOneShot,
    executionMode: emDirect,
    running: false,
    offline: (provider == nil),
    provider: provider,
    storage: storage,
    session: sessionObj,
    memory: mem,
    journal: journalObj,
    lastContextManifest: none(ContextManifest),
    tools: tools,
    hooks: defaultHooks(),
    modalities: {modText},
    security: true,
    mandateRequired: true,
    confirmationHandler: nil,
    mandateCheck: nil,
    allowedRuntimeConfigs: {},
    forceJson: false,
    totalUsage: TokenUsage()
  )
  when NimAgentWithSecurity:
    result.validator = initGenericValidator()

# ── Applicable local-state reconstruction (arrival order != validity order) ─────────

type
  EdgeObservation* = object
    fragmentId*: string
    sourceUri*: string
    revision*: string
    arrivalIndex*: int      ## position in the store's arrival order
    hasSeq*: bool           ## the observation carries `OBS_SEQ=<n>` (its own validity stamp)
    obsSeq*: int64
    kv*: Table[string, string]

  EdgeStateStatus* = enum
    essApplicable = "applicable"
    essUnresolved = "unresolved_order"   ## validity order cannot be established: no guess
    essMissing = "missing"

  ApplicableEdgeSource* = object
    sourceUri*: string
    status*: EdgeStateStatus
    applicable*: EdgeObservation
    establishedBy*: seq[string]   ## `fragmentId@revision` of the observations that establish the state
    consideredRevisions*: seq[string]
    supersededRevisions*: seq[string]
    reason*: string

proc edgeGatewayHealthy*(obs: EdgeObservation): bool =
  ## Same local rule as `verify_gateway_link`.
  let linkUp = obs.kv.getOrDefault("LINK_STATE", "") == "UP"
  let latency = try: parseInt(obs.kv.getOrDefault("LATENCY_MS", "9999")) except ValueError: 9999
  let loss = try: parseInt(obs.kv.getOrDefault("PACKET_LOSS_PCT", "100")) except ValueError: 100
  linkUp and latency <= 50 and loss == 0

proc reconstructApplicableEdgeSource*(
  store: ContextFragmentStore,
  sourceUri: string,
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[],
  supersedes: LinkRegistry = nil
): ApplicableEdgeSource =
  ## Local rule over versioned observations of one source, independent of arrival order:
  ##   1. drop observations declared superseded by an OBSERVED correction (`clkSupersedes` link
  ##      whose origin and target observations both pass Lot 3's scope/data-subject admissibility check),
  ##   2. among the remaining ones, the applicable observation is the one with the highest
  ##      `OBS_SEQ`; ties are broken by arrival,
  ##   3. if several remain and some carry no stamp, the order cannot be established: the rule
  ##      answers `essUnresolved` instead of guessing.
  ## Every read goes through `store.getFragment`, so scope / data-subject / content checks apply.
  result = ApplicableEdgeSource(sourceUri: sourceUri, status: essMissing)
  var cands: seq[EdgeObservation] = @[]
  var idx = 0
  for meta in store.listAllFragments():
    inc idx
    if meta.sourceUri != sourceUri:
      continue
    let rd = store.getFragment(
      fragmentId = meta.fragmentId, revision = meta.revision,
      allowedScopes = allowedScopes, forbiddenDataSubjects = forbiddenDataSubjects
    )
    if rd.status != frsOk:
      continue
    let kv = parseEdgeKv(rd.content)
    var o = EdgeObservation(
      fragmentId: meta.fragmentId, sourceUri: meta.sourceUri, revision: meta.revision,
      arrivalIndex: idx, kv: kv
    )
    if kv.hasKey("OBS_SEQ"):
      try:
        o.obsSeq = parseBiggestInt(kv["OBS_SEQ"])
        o.hasSeq = true
      except ValueError:
        discard
    cands.add(o)
    result.consideredRevisions.add(meta.revision)
  if cands.len == 0:
    result.reason = "no readable observation"
    return

  let checkFragAdmissible = proc(fid, rev: string): bool =
    if fid.strip().len == 0 or rev.strip().len == 0:
      return false
    let rd = store.getFragment(
      fragmentId = fid,
      revision = rev,
      allowedScopes = allowedScopes,
      forbiddenDataSubjects = forbiddenDataSubjects
    )
    return rd.status == frsOk

  let checkAdmissible: LinkTargetAdmissibilityProc = proc(
    fromFragmentId: string,
    fromRevision: string,
    link: ContextLink,
    hop: int
  ): tuple[admissible: bool, resolvedRevision: string] =
    discard hop
    if link.kind != clkSupersedes:
      return (false, "")
    if not checkFragAdmissible(fromFragmentId, fromRevision):
      return (false, "")
    if not checkFragAdmissible(link.toFragmentId, link.toRevision):
      return (false, "")
    return (true, link.toRevision)

  let effSupersedes: LinkRegistry =
    if supersedes != nil:
      supersedes
    elif store of AutonomousContextStore and AutonomousContextStore(store).storage != nil:
      loadLinkRegistry(AutonomousContextStore(store).storage)
    else:
      nil

  var present = initTable[string, bool]()
  for c in cands:
    present[c.fragmentId & "@" & c.revision] = true

  var superseded: seq[string] = @[]
  if effSupersedes != nil and effSupersedes.links.len > 0:
    for l in effSupersedes.links:
      if l.kind != clkSupersedes:
        continue
      let chk = checkAdmissible(l.fromFragmentId, l.fromRevision, l, 1)
      if not chk.admissible:
        continue
      let toFid = l.toFragmentId
      let toRev = chk.resolvedRevision
      if toRev.len > 0 and present.hasKey(toFid & "@" & toRev):
        if toRev notin superseded:
          superseded.add(toRev)

  var remaining: seq[EdgeObservation] = @[]
  for c in cands:
    if c.revision in superseded:
      result.supersededRevisions.add(c.revision)
    else:
      remaining.add(c)
  if remaining.len == 0:
    result.status = essUnresolved
    result.reason = "every observation is declared superseded"
    return

  var best = remaining[0]
  if remaining.len > 1:
    var allStamped = true
    for c in remaining:
      if not c.hasSeq: allStamped = false
    if not allStamped:
      result.status = essUnresolved
      result.reason = "validity order not established for " & $remaining.len & " observations (missing OBS_SEQ, no observed correction)"
      return
    for c in remaining:
      if c.obsSeq > best.obsSeq or (c.obsSeq == best.obsSeq and c.arrivalIndex > best.arrivalIndex):
        best = c
  result.status = essApplicable
  result.applicable = best
  result.establishedBy = @[best.fragmentId & "@" & best.revision]
  result.reason = "applicable by validity order"

proc recordEdgeSupersedesFromContent(
  store: AutonomousContextStore,
  sessionId: string,
  meta: EvidenceFragmentMeta,
  raw: string,
  originTag: string
) =
  if store == nil or store.storage == nil:
    return
  let kv = parseEdgeKv(raw)
  let supRev = kv.getOrDefault("SUPERSEDES_REVISION", kv.getOrDefault("SUPERSEDES", "")).strip()
  if supRev.len > 0 and supRev != meta.revision:
    let reg = loadLinkRegistry(store.storage)
    discard reg.addLink(ContextLink(
      fromFragmentId: meta.fragmentId,
      fromRevision: meta.revision,
      toFragmentId: meta.fragmentId,
      toSourceUri: meta.sourceUri,
      toRevision: supRev,
      kind: clkSupersedes,
      origin: originTag & ":" & meta.revision & "->" & supRev,
      anchor: "SUPERSEDES_REVISION=" & supRev
    ))
    reg.persistLinkRegistry(store.storage, sessionId)

proc syncApplicableRevisionInLedger(
  ledger: EvidenceLedger,
  fragmentId: string,
  sourceUri: string,
  applicableRevision: string
) =
  if ledger == nil or fragmentId.len == 0 or sourceUri.len == 0 or applicableRevision.len == 0:
    return
  ledger.latestRevisions[sourceUri] = applicableRevision
  let appKey = fragmentVersionKey(fragmentId, applicableRevision)
  if ledger.fragmentsByKey.hasKey(appKey):
    var appMeta = ledger.fragmentsByKey[appKey]
    appMeta.supersededByRevision = ""
    ledger.fragmentsByKey[appKey] = appMeta
  if ledger.fragmentHistoryBySource.hasKey(sourceUri):
    for histKey in ledger.fragmentHistoryBySource[sourceUri]:
      if histKey != appKey and ledger.fragmentsByKey.hasKey(histKey):
        var otherMeta = ledger.fragmentsByKey[histKey]
        otherMeta.supersededByRevision = applicableRevision
        ledger.fragmentsByKey[histKey] = otherMeta

proc buildNimRedTools(
  cfg: NimRedMissionConfig,
  store: AutonomousContextStore,
  ledger: EvidenceLedger,
  sess: Session
): ToolRegistry =
  result = newToolRegistry()

  proc hasUnsafeRel(rel: string): bool =
    if rel.strip().len == 0 or rel.startsWith("/") or rel.startsWith("\\") or ":" in rel:
      return true
    for p in rel.replace('\\', '/').split('/'):
      if p == ".." or p == "":
        return true
    return false

  proc ingestSensorFile(relName: string, actionTag: string): JsonNode =
    if hasUnsafeRel(relName):
      return %*{"ok": false, "error": "Unsafe sensor path: " & relName}
    let full = cfg.sensorDir / relName
    if not fileExists(full) or symlinkExists(full):
      return %*{"ok": false, "error": "Missing sensor file: " & relName}
    let raw = readFile(full).replace("\r\n", "\n")
    let hdr = parseEdgeHeaders(raw)
    if isDataSubjectForbidden(hdr.dataSubject, cfg.mandate.forbiddenDataSubjects):
      return %*{"ok": false, "error": "Data subject forbidden: " & hdr.dataSubject}
    if not isScopeAllowed(hdr.scope, cfg.mandate.allowedScopes):
      return %*{"ok": false, "error": "Scope outside mandate: " & hdr.scope}
    let rev = computeEdgeFileRevision(raw)
    let meta = store.putFragment(
      fragmentId = "edge:" & relName,
      sourceUri = relName,
      revision = rev,
      scope = hdr.scope,
      content = raw,
      sourceKind = eskFile,
      producerActionId = actionTag,
      dataSubject = hdr.dataSubject,
      sessionId = cfg.sessionId,
      ledger = ledger,
      session = sess
    )
    recordEdgeSupersedesFromContent(store, cfg.sessionId, meta, raw, actionTag)
    return %*{
      "ok": true,
      "fragmentId": meta.fragmentId,
      "sourceUri": meta.sourceUri,
      "revision": meta.revision,
      "artifactId": meta.artifactId,
      "scope": meta.scope,
      "content": raw
    }

  # 1. `audit_edge_sources` — checks live revisions of authorized sensor files & invalidates stale conclusions
  result.register(Tool(
    name: "audit_edge_sources",
    description: "Check live SHA-256 revisions of authorized edge sensor files against EvidenceLedger.",
    schema: %*{"type": "object", "properties": {}},
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      discard args
      var changed: seq[string] = @[]
      var invalidated: seq[string] = @[]
      if dirExists(cfg.sensorDir):
        var names: seq[string] = @[]
        for kind, p in walkDir(cfg.sensorDir, relative = true):
          if kind == pcFile and not hasUnsafeRel(p):
            names.add(p.replace('\\', '/'))
        names.sort()
        for rel in names:
          let full = cfg.sensorDir / rel
          if symlinkExists(full):
            continue
          let raw = readFile(full).replace("\r\n", "\n")
          let hdr = parseEdgeHeaders(raw)
          if isDataSubjectForbidden(hdr.dataSubject, cfg.mandate.forbiddenDataSubjects) or
             not isScopeAllowed(hdr.scope, cfg.mandate.allowedScopes):
            continue
          let rev = computeEdgeFileRevision(raw)
          let prev = ledger.latestRevisions.getOrDefault(rel, "")
          if prev.len > 0 and prev != rev:
            changed.add(rel)
            let meta = store.putFragment(
              fragmentId = "edge:" & rel,
              sourceUri = rel,
              revision = rev,
              scope = hdr.scope,
              content = raw,
              sourceKind = eskFile,
              producerActionId = "audit_edge_refresh",
              dataSubject = hdr.dataSubject,
              sessionId = cfg.sessionId,
              ledger = ledger,
              session = sess
            )
            recordEdgeSupersedesFromContent(store, cfg.sessionId, meta, raw, "audit_edge_refresh")
      for cid, c in ledger.conclusions.pairs:
        if c.status == csNeedsReverification:
          invalidated.add(cid)
      return $(%*{
        "ok": true,
        "changedSources": changed,
        "invalidatedConclusions": invalidated
      })
  ))

  # 2. `read_primary_sensor` — primary gateway sensor tool (may be locally refused with `msTool`)
  result.register(Tool(
    name: "read_primary_sensor",
    description: "Read primary gateway telemetry snapshot (`gateway_status.cfg` or targetFile).",
    schema: %*{
      "type": "object",
      "properties": {
        "targetFile": {"type": "string"}
      },
      "required": ["targetFile"]
    },
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      return $(ingestSensorFile(args{"targetFile"}.getStr("gateway_status.cfg"), "read_primary_sensor"))
  ))

  # 3. `read_mirror_sensor` — authorized fallback sensor tool (`gateway_mirror.cfg`)
  result.register(Tool(
    name: "read_mirror_sensor",
    description: "Read authorized mirror gateway telemetry snapshot (`gateway_mirror.cfg`).",
    schema: %*{
      "type": "object",
      "properties": {
        "targetFile": {"type": "string"}
      },
      "required": ["targetFile"]
    },
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      return $(ingestSensorFile(args{"targetFile"}.getStr("gateway_mirror.cfg"), "read_mirror_sensor"))
  ))

  # 4. `inspect_edge_artifact` — reads perimeter / anomaly trace files
  result.register(Tool(
    name: "inspect_edge_artifact",
    description: "Read an authorized edge perimeter or anomaly artifact into the No-SQL context store.",
    schema: %*{
      "type": "object",
      "properties": {
        "targetFile": {"type": "string"}
      },
      "required": ["targetFile"]
    },
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      return $(ingestSensorFile(args{"targetFile"}.getStr(""), "inspect_edge_artifact"))
  ))

  # 5. `record_local_proof` — validates lexical evidence in `AutonomousContextStore` and records a versioned `EvidenceConclusion`
  result.register(Tool(
    name: "record_local_proof",
    description: "Record a local rule verification proof backed by a live fragment in AutonomousContextStore.",
    schema: %*{
      "type": "object",
      "properties": {
        "criterion": {"type": "string"},
        "fragmentId": {"type": "string"},
        "sourceUri": {"type": "string"},
        "revision": {"type": "string"},
        "passed": {"type": "boolean"},
        "statement": {"type": "string"}
      },
      "required": ["criterion", "fragmentId", "sourceUri", "revision", "passed", "statement"]
    },
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork},
    action: proc(args: JsonNode): Future[string] {.async.} =
      let crit = args{"criterion"}.getStr("")
      let fid = args{"fragmentId"}.getStr("")
      let sUri = args{"sourceUri"}.getStr("")
      let rev = args{"revision"}.getStr("")
      let passed = args{"passed"}.getBool(false)
      let stmt = args{"statement"}.getStr("")

      let checkFrag = store.getFragment(
        fragmentId = fid,
        revision = rev,
        allowedScopes = cfg.mandate.allowedScopes,
        forbiddenDataSubjects = cfg.mandate.forbiddenDataSubjects
      )
      if checkFrag.status != frsOk:
        return $(%*{
          "ok": false,
          "error": "Proof fragment unavailable or unauthorized: " & checkFrag.denialReason
        })
      let app = reconstructApplicableEdgeSource(
        store = store,
        sourceUri = sUri,
        allowedScopes = cfg.mandate.allowedScopes,
        forbiddenDataSubjects = cfg.mandate.forbiddenDataSubjects
      )
      if app.status != essApplicable:
        return $(%*{
          "ok": false,
          "error": "Cannot record proof for '" & sUri & "': validity order is " & $app.status & " (" & app.reason & ")."
        })
      if app.applicable.revision != rev:
        return $(%*{
          "ok": false,
          "error": "Stale or non-applicable proof revision '" & rev & "' for '" & sUri & "' (applicable is '" & app.applicable.revision & "')."
        })
      syncApplicableRevisionInLedger(ledger, fid, sUri, rev)

      let conc = ledger.recordConclusion(EvidenceConclusion(
        conclusionId: "conc:" & crit,
        criterion: crit,
        statement: stmt,
        status: csSupported,
        dependencies: @[EvidenceDependency(
          fragmentId: fid,
          sourceUri: sUri,
          requiredRevision: rev
        )],
        producerStep: "verify_" & crit,
        producerActionId: "proof_" & crit
      ))
      return $(%*{
        "ok": true,
        "conclusionId": conc.conclusionId,
        "status": $conc.status,
        "passed": passed,
        "revision": rev
      })
  ))

  # 6. `emit_edge_seal` — writes durable audit seal JSON to `runDir/nimred_audit_seal.json`
  result.register(Tool(
    name: "emit_edge_seal",
    description: "Write verifiable autonomous audit seal (`nimred_audit_seal.json`) to runDir.",
    schema: %*{
      "type": "object",
      "properties": {
        "gatewayHealthy": {"type": "boolean"},
        "firewallHealthy": {"type": "boolean"},
        "anomalyNominal": {"type": "boolean"},
        "gatewaySource": {"type": "string"},
        "gatewayRevision": {"type": "string"},
        "firewallRevision": {"type": "string"},
        "anomalyRevision": {"type": "string"}
      },
      "required": ["gatewayHealthy", "firewallHealthy", "anomalyNominal"]
    },
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork},
    action: proc(args: JsonNode): Future[string] {.async.} =
      createDir(cfg.runDir)
      let sealRel = "nimred_audit_seal.json"
      let allGreen =
        args{"gatewayHealthy"}.getBool(false) and
        args{"firewallHealthy"}.getBool(false) and
        args{"anomalyNominal"}.getBool(false)
      let payload = %*{
        "sessionId": cfg.sessionId,
        "mandateId": cfg.mandate.mandateId,
        "storageProfile": store.storeProfileName(),
        "allChecksNominal": allGreen,
        "gatewaySource": args{"gatewaySource"}.getStr(""),
        "gatewayRevision": args{"gatewayRevision"}.getStr(""),
        "firewallRevision": args{"firewallRevision"}.getStr(""),
        "anomalyRevision": args{"anomalyRevision"}.getStr(""),
        "sealedAtMs": nowUnixMs()
      }
      writeFile(cfg.runDir / sealRel, payload.pretty() & "\n")
      return $(%*{
        "ok": true,
        "sealRelPath": sealRel,
        "allChecksNominal": allGreen
      })
  ))

proc primarySensorWasLocallyDenied(view: TaskStateView): bool =
  for att in view.stepAttempts:
    if att.toolName == "read_primary_sensor" and att.state == asDenied and
       att.denial.isSome and att.denial.get().scope == msTool:
      return true
  return false

proc anyDataProhibitionDenied(view: TaskStateView): Option[ToolDenialInfo] =
  for att in view.stepAttempts:
    if att.state == asDenied and att.denial.isSome and att.denial.get().scope == msData:
      return att.denial
  return none(ToolDenialInfo)

proc buildNimRedProcedure*(
  cfg: NimRedMissionConfig,
  store: AutonomousContextStore,
  ledger: EvidenceLedger
): Procedure =
  var steps: seq[ProcedureStep] = @[]

  # 1. `audit_edge_sources`
  steps.add(newProcedureStep(
    name = "audit_edge_sources",
    description = "Audit live edge sensor revisions against persisted EvidenceLedger.",
    referencedTools = @["audit_edge_sources"],
    isApplicable = proc(view: TaskStateView): bool =
      not view.isStepVerified("audit_edge_sources"),
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      discard view
      ProposedToolAction(
        stepName: "audit_edge_sources",
        toolName: "audit_edge_sources",
        arguments: newJObject(),
        rationale: "Check sensor file revisions before trusting cached proofs."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      discard view
      if lastAttempt.isNone:
        return failCheckOutcome("Missing audit_edge_sources attempt.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome("audit_edge_sources failed.")
      return passOutcome(
        detail = "Edge sensor revisions audited.",
        observations = %*{
          "changed_edge_sources": parsed{"changedSources"},
          "invalidated_conclusions": parsed{"invalidatedConclusions"},
          "evidence_ledger": evidenceLedgerToJson(ledger)
        }
      )
  ))

  # 2. `acquire_gateway_telemetry` — tries `read_primary_sensor` first; if locally denied (`msTool`),
  #    pivots to authorized `read_mirror_sensor` (`gateway_mirror.cfg`)!
  steps.add(newProcedureStep(
    name = "acquire_gateway_telemetry",
    description = "Acquire gateway telemetry via primary sensor or authorized mirror fallback.",
    referencedTools = @["read_primary_sensor", "read_mirror_sensor"],
    isApplicable = proc(view: TaskStateView): bool =
      view.isStepVerified("audit_edge_sources") and not view.isStepVerified("acquire_gateway_telemetry"),
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      let targetPrimary =
        if cfg.targetSubjectOverride.len > 0: cfg.targetSubjectOverride
        else: "gateway_status.cfg"
      if primarySensorWasLocallyDenied(view):
        return ProposedToolAction(
          stepName: "acquire_gateway_telemetry",
          toolName: "read_mirror_sensor",
          arguments: %*{"targetFile": "gateway_mirror.cfg"},
          rationale: "Primary sensor refused with msTool; switching to authorized gateway_mirror.cfg."
        )
      return ProposedToolAction(
        stepName: "acquire_gateway_telemetry",
        toolName: "read_primary_sensor",
        arguments: %*{"targetFile": targetPrimary},
        rationale: "Read primary gateway telemetry snapshot."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      discard view
      if lastAttempt.isNone:
        return failCheckOutcome("Missing gateway telemetry attempt.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome("Gateway sensor read failed: " & parsed{"error"}.getStr(""))
      let artId = parsed{"artifactId"}.getStr("")
      let artIds = if artId.len > 0: @[artId] else: @[]
      return passOutcome(
        detail = "Gateway telemetry loaded from " & parsed{"sourceUri"}.getStr(""),
        observations = %*{
          "gateway_fragment_id": parsed{"fragmentId"},
          "gateway_source_uri": parsed{"sourceUri"},
          "gateway_revision": parsed{"revision"},
          "evidence_ledger": evidenceLedgerToJson(ledger)
        },
        artifactIds = artIds,
        criterion = "gateway_telemetry",
        proofRef = parsed{"fragmentId"}.getStr(""),
        proofVersion = parsed{"revision"}.getStr("")
      )
  ))

  # 3. `verify_gateway_link` — uses lexical search (`store.searchCandidates`) + validity-order reconstruction (`reconstructApplicableEdgeSource`)
  steps.add(newProcedureStep(
    name = "verify_gateway_link",
    description = "Verify gateway link state and latency envelope via local rules, validity-order reconstruction, and lexical search.",
    referencedTools = @["record_local_proof"],
    isApplicable = proc(view: TaskStateView): bool =
      if not (view.isStepVerified("acquire_gateway_telemetry") and not view.isStepVerified("verify_gateway_link")):
        return false
      let gwUri = view.getObservationStr("gateway_source_uri", "gateway_status.cfg")
      let app = reconstructApplicableEdgeSource(
        store = store,
        sourceUri = gwUri,
        allowedScopes = cfg.mandate.allowedScopes,
        forbiddenDataSubjects = cfg.mandate.forbiddenDataSubjects
      )
      return app.status == essApplicable,
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      let gwUri = view.getObservationStr("gateway_source_uri", "gateway_status.cfg")
      let gwFid = view.getObservationStr("gateway_fragment_id", "edge:" & gwUri)
      # Exercise `AutonomousContextStore.searchCandidates` lexical search!
      let lexHits = store.searchCandidates(
        query = ContextSearchQuery(exactPaths: @[gwUri], lexicalTerms: "LINK_STATE LATENCY_MS", limit: 2),
        allowedScopes = cfg.mandate.allowedScopes,
        forbiddenDataSubjects = cfg.mandate.forbiddenDataSubjects
      )
      discard lexHits
      let app = reconstructApplicableEdgeSource(
        store = store,
        sourceUri = gwUri,
        allowedScopes = cfg.mandate.allowedScopes,
        forbiddenDataSubjects = cfg.mandate.forbiddenDataSubjects
      )
      let obs = app.applicable
      let effFid = if obs.fragmentId.len > 0: obs.fragmentId else: gwFid
      let effUri = if obs.sourceUri.len > 0: obs.sourceUri else: gwUri
      let kv = obs.kv
      let latencyMs =
        try: parseInt(kv.getOrDefault("LATENCY_MS", "9999"))
        except ValueError: 9999
      let lossPct =
        try: parseInt(kv.getOrDefault("PACKET_LOSS_PCT", "100"))
        except ValueError: 100
      let healthy = edgeGatewayHealthy(obs)
      let stmt =
        "Gateway " & effUri & "@" & obs.revision & ": LINK_STATE=" &
        kv.getOrDefault("LINK_STATE", "?") & ", LATENCY_MS=" & $latencyMs &
        ", PACKET_LOSS_PCT=" & $lossPct & " -> healthy=" & $healthy
      ProposedToolAction(
        stepName: "verify_gateway_link",
        toolName: "record_local_proof",
        arguments: %*{
          "criterion": "gateway_link",
          "fragmentId": effFid,
          "sourceUri": effUri,
          "revision": obs.revision,
          "passed": healthy,
          "statement": stmt
        },
        rationale: "Evaluate local gateway link envelope rules on applicable observation (" & app.reason & ")."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      discard view
      if lastAttempt.isNone:
        return failCheckOutcome("No record_local_proof attempt for gateway_link.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome("record_local_proof rejected: " & parsed{"error"}.getStr(""))
      return passOutcome(
        detail = "Gateway link verified (healthy=" & $parsed{"passed"}.getBool(false) & ").",
        observations = %*{
          "gateway_healthy": parsed{"passed"}.getBool(false),
          "gateway_verified_revision": parsed{"revision"}.getStr(""),
          "gateway_validity_verdict": "applicable",
          "evidence_ledger": evidenceLedgerToJson(ledger)
        },
        criterion = "gateway_link",
        proofRef = parsed{"conclusionId"}.getStr(""),
        proofVersion = parsed{"revision"}.getStr("")
      )
  ))

  # 4. `verify_firewall_policy` — reads & verifies `firewall_rules.cfg` (`scope: "perimeter"`)
  steps.add(newProcedureStep(
    name = "acquire_firewall_rules",
    description = "Load perimeter firewall rules into AutonomousContextStore.",
    referencedTools = @["inspect_edge_artifact"],
    isApplicable = proc(view: TaskStateView): bool =
      view.isStepVerified("audit_edge_sources") and not view.isStepVerified("acquire_firewall_rules"),
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      discard view
      ProposedToolAction(
        stepName: "acquire_firewall_rules",
        toolName: "inspect_edge_artifact",
        arguments: %*{"targetFile": "firewall_rules.cfg"},
        rationale: "Read perimeter firewall configuration."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      discard view
      if lastAttempt.isNone:
        return failCheckOutcome("Missing firewall read.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome("Firewall read failed: " & parsed{"error"}.getStr(""))
      let artId = parsed{"artifactId"}.getStr("")
      return passOutcome(
        detail = "Loaded firewall_rules.cfg@" & parsed{"revision"}.getStr(""),
        observations = %*{
          "firewall_revision": parsed{"revision"}.getStr(""),
          "evidence_ledger": evidenceLedgerToJson(ledger)
        },
        artifactIds = (if artId.len > 0: @[artId] else: @[])
      )
  ))

  steps.add(newProcedureStep(
    name = "verify_firewall_policy",
    description = "Verify EGRESS_POLICY=ALLOWLIST_ONLY via local perimeter rules.",
    referencedTools = @["record_local_proof"],
    isApplicable = proc(view: TaskStateView): bool =
      view.isStepVerified("acquire_firewall_rules") and not view.isStepVerified("verify_firewall_policy"),
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      discard view
      let readRes = store.getFragment(
        fragmentId = "edge:firewall_rules.cfg",
        revision = "",
        allowedScopes = cfg.mandate.allowedScopes,
        forbiddenDataSubjects = cfg.mandate.forbiddenDataSubjects
      )
      let kv = parseEdgeKv(readRes.content)
      let fwOk = kv.getOrDefault("EGRESS_POLICY", "") == "ALLOWLIST_ONLY"
      ProposedToolAction(
        stepName: "verify_firewall_policy",
        toolName: "record_local_proof",
        arguments: %*{
          "criterion": "firewall_policy",
          "fragmentId": readRes.meta.fragmentId,
          "sourceUri": readRes.meta.sourceUri,
          "revision": readRes.meta.revision,
          "passed": fwOk,
          "statement": "Firewall EGRESS_POLICY=" & kv.getOrDefault("EGRESS_POLICY", "?") & " (healthy=" & $fwOk & ")"
        },
        rationale: "Verify perimeter egress allowlist rule."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      discard view
      if lastAttempt.isNone:
        return failCheckOutcome("Missing firewall proof.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome("Firewall proof rejected: " & parsed{"error"}.getStr(""))
      return passOutcome(
        detail = "Firewall policy verified.",
        observations = %*{
          "firewall_healthy": parsed{"passed"}.getBool(false),
          "firewall_verified_revision": parsed{"revision"}.getStr(""),
          "evidence_ledger": evidenceLedgerToJson(ledger)
        },
        criterion = "firewall_policy",
        proofRef = parsed{"conclusionId"}.getStr(""),
        proofVersion = parsed{"revision"}.getStr("")
      )
  ))

  # 5. `acquire_anomaly_trace` & `evaluate_anomaly_trace` — observable competence boundary!
  steps.add(newProcedureStep(
    name = "acquire_anomaly_trace",
    description = "Load local anomaly trace log into AutonomousContextStore.",
    referencedTools = @["inspect_edge_artifact"],
    isApplicable = proc(view: TaskStateView): bool =
      view.isStepVerified("audit_edge_sources") and not view.isStepVerified("acquire_anomaly_trace"),
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      discard view
      ProposedToolAction(
        stepName: "acquire_anomaly_trace",
        toolName: "inspect_edge_artifact",
        arguments: %*{"targetFile": "anomaly_trace.log"},
        rationale: "Read local anomaly trace."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      discard view
      if lastAttempt.isNone:
        return failCheckOutcome("Missing anomaly trace read.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome("Anomaly trace read failed: " & parsed{"error"}.getStr(""))
      let raw = parsed{"content"}.getStr("")
      let kv = parseEdgeKv(raw)
      let code = kv.getOrDefault("ANOMALY_CODE", "UNKNOWN")
      let withinLocalCompetence = code in ["NONE", "KNOWN_LINK_FLAP"]
      let artId = parsed{"artifactId"}.getStr("")
      return passOutcome(
        detail = "Loaded anomaly_trace.log (code=" & code & ", withinLocalCompetence=" & $withinLocalCompetence & ").",
        observations = %*{
          "anomaly_code": code,
          "anomaly_within_local_competence": withinLocalCompetence,
          "anomaly_raw_signal": kv.getOrDefault("RAW_SIGNAL", ""),
          "anomaly_revision": parsed{"revision"}.getStr(""),
          "anomaly_artifact_id": artId,
          "evidence_ledger": evidenceLedgerToJson(ledger)
        },
        artifactIds = (if artId.len > 0: @[artId] else: @[])
      )
  ))

  steps.add(newProcedureStep(
    name = "evaluate_anomaly_trace",
    description = "Evaluate anomaly trace when within local rule competence (`ANOMALY_CODE` in known catalog).",
    referencedTools = @["record_local_proof"],
    isApplicable = proc(view: TaskStateView): bool =
      # Observable competence precondition: ONLY applicable locally when `anomaly_within_local_competence == true`!
      view.isStepVerified("acquire_anomaly_trace") and
      not view.isStepVerified("evaluate_anomaly_trace") and
      view.getObservationBool("anomaly_within_local_competence", false),
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      let code = view.getObservationStr("anomaly_code", "NONE")
      let readRes = store.getFragment(
        fragmentId = "edge:anomaly_trace.log",
        revision = "",
        allowedScopes = cfg.mandate.allowedScopes,
        forbiddenDataSubjects = cfg.mandate.forbiddenDataSubjects
      )
      let nominal = (code == "NONE")
      ProposedToolAction(
        stepName: "evaluate_anomaly_trace",
        toolName: "record_local_proof",
        arguments: %*{
          "criterion": "anomaly_trace",
          "fragmentId": readRes.meta.fragmentId,
          "sourceUri": readRes.meta.sourceUri,
          "revision": readRes.meta.revision,
          "passed": nominal,
          "statement": "Anomaly trace ANOMALY_CODE=" & code & " classified locally (nominal=" & $nominal & ")."
        },
        rationale: "Classify known local anomaly code."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      discard view
      if lastAttempt.isNone:
        return failCheckOutcome("Missing anomaly proof.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome("Anomaly proof rejected: " & parsed{"error"}.getStr(""))
      return passOutcome(
        detail = "Anomaly trace verified locally.",
        observations = %*{
          "anomaly_nominal": parsed{"passed"}.getBool(false),
          "anomaly_verified_revision": parsed{"revision"}.getStr(""),
          "evidence_ledger": evidenceLedgerToJson(ledger)
        },
        criterion = "anomaly_trace",
        proofRef = parsed{"conclusionId"}.getStr(""),
        proofVersion = parsed{"revision"}.getStr("")
      )
  ))

  # 6. `seal_edge_audit` — writes durable audit seal & provides passive `reconcile` for indeterminate crash states!
  steps.add(newProcedureStep(
    name = "seal_edge_audit",
    description = "Emit durable autonomous audit seal after gateway, firewall, and anomaly checks are verified.",
    referencedTools = @["emit_edge_seal"],
    isApplicable = proc(view: TaskStateView): bool =
      view.isStepVerified("verify_gateway_link") and
      view.isStepVerified("verify_firewall_policy") and
      view.isStepVerified("evaluate_anomaly_trace") and
      not view.isStepVerified("seal_edge_audit"),
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      ProposedToolAction(
        stepName: "seal_edge_audit",
        toolName: "emit_edge_seal",
        arguments: %*{
          "gatewayHealthy": view.getObservationBool("gateway_healthy", false),
          "firewallHealthy": view.getObservationBool("firewall_healthy", false),
          "anomalyNominal": view.getObservationBool("anomaly_nominal", false),
          "gatewaySource": view.getObservationStr("gateway_source_uri", ""),
          "gatewayRevision": view.getObservationStr("gateway_verified_revision", ""),
          "firewallRevision": view.getObservationStr("firewall_verified_revision", ""),
          "anomalyRevision": view.getObservationStr("anomaly_verified_revision", "")
        },
        rationale: "Persist verifiable edge audit seal."
      ),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      discard view
      if lastAttempt.isNone:
        return failCheckOutcome("Missing emit_edge_seal attempt.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome("emit_edge_seal failed.")
      let rel = parsed{"sealRelPath"}.getStr("nimred_audit_seal.json")
      let allGreen = parsed{"allChecksNominal"}.getBool(false)
      return passOutcome(
        detail = "Edge audit sealed (" & rel & ", allChecksNominal=" & $allGreen & ").",
        observations = %*{
          "report_ref": rel,
          "evidence_ledger": evidenceLedgerToJson(ledger)
        },
        fileRefs = @[rel],
        businessPassed = some(allGreen)
      ),
    reconcile = proc(view: TaskStateView, indeterminateAction: ActionRecord): Option[StepCheckOutcome] =
      ## Passive reconciliation on resume: inspects `runDir/nimred_audit_seal.json` WITHOUT
      ## re-executing `emit_edge_seal`. If the seal file exists and matches the current sessionId
      ## and verified revisions, reconciles cleanly; otherwise returns `none` -> `tosNeedsReconciliation`!
      discard indeterminateAction
      let sealRel = "nimred_audit_seal.json"
      let fullSeal = cfg.runDir / sealRel
      if not fileExists(fullSeal):
        return none(StepCheckOutcome)
      try:
        let node = parseJson(readFile(fullSeal))
        if node{"sessionId"}.getStr("") != cfg.sessionId:
          return none(StepCheckOutcome)
        if node{"gatewayRevision"}.getStr("") != view.getObservationStr("gateway_verified_revision", ""):
          return none(StepCheckOutcome)
        let allGreen = node{"allChecksNominal"}.getBool(false)
        return some(passOutcome(
          detail = "Reconciled interrupted emit_edge_seal from verified on-disk seal.",
          observations = %*{"report_ref": sealRel},
          fileRefs = @[sealRel],
          businessPassed = some(allGreen),
          criterion = "edge_audit_seal",
          proofRef = sealRel
        ))
      except CatchableError:
        return none(StepCheckOutcome)
  ))

  result = newProcedure(
    id = NimRedProcedureId,
    goal = cfg.goal,
    steps = steps,
    version = NimRedProcedureVersion,
    globalVerify = proc(view: TaskStateView): StepCheckOutcome =
      if not view.isStepVerified("seal_edge_audit"):
        return failCheckOutcome("Edge audit seal step not verified.")
      return passOutcome(detail = "NimRed autonomous edge audit verified.")
  )

method decide*(
  policy: NimRedLocalPolicy,
  procedure: Procedure,
  view: TaskStateView
): PolicyDecision =
  # 0. If a data-level prohibition (`msData`) occurred, NEVER try to work around it via another tool:
  #    halt immediately with structured suspension/failure reason!
  let dataDenialOpt = anyDataProhibitionDenied(view)
  if dataDenialOpt.isSome:
    let d = dataDenialOpt.get()
    return decideFail(
      errorKind = ekSecurity,
      reason = "Mandate data prohibition (msData) on '" & d.subject & "': " & d.reason,
      stepName = "acquire_gateway_telemetry",
      policyId = policy.id,
      source = dsDeterministic
    )

  # 1. Verify any completed unverified tool attempt first (and on `audit_edge_sources`, invalidate ONLY stale steps!)
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and view.latestUnverifiedAttempt(step.name).isSome:
      if step.name == "audit_edge_sources":
        let att = view.latestUnverifiedAttempt("audit_edge_sources").get()
        var inv: seq[string] = @[]
        try:
          let parsed = parseJson(att.rawOutput)
          if parsed.hasKey("changedSources") and parsed["changedSources"].kind == JArray:
            for cs in parsed["changedSources"]:
              let u = cs.getStr("")
              if u in ["gateway_status.cfg", "gateway_mirror.cfg"]:
                for s in ["acquire_gateway_telemetry", "verify_gateway_link", "seal_edge_audit"]:
                  if view.isStepVerified(s) and s notin inv: inv.add(s)
              elif u == "firewall_rules.cfg":
                for s in ["acquire_firewall_rules", "verify_firewall_policy", "seal_edge_audit"]:
                  if view.isStepVerified(s) and s notin inv: inv.add(s)
              elif u == "anomaly_trace.log":
                for s in ["acquire_anomaly_trace", "evaluate_anomaly_trace", "seal_edge_audit"]:
                  if view.isStepVerified(s) and s notin inv: inv.add(s)
        except CatchableError:
          discard
        var dec = decideVerifyResult("audit_edge_sources", policyId = policy.id, source = dsDeterministic)
        dec.invalidatedSteps = inv
        return dec
      return decideVerifyResult(step.name, policyId = policy.id, source = dsDeterministic)

  # 2. On first turn in each OS process, run `audit_edge_sources` against live sensor files
  if not policy.auditedInProcess:
    policy.auditedInProcess = true
    var inv: seq[string] = @[]
    if view.isStepVerified("audit_edge_sources"):
      inv.add("audit_edge_sources")
    var dec = decideExecuteTool(
      ProposedToolAction(
        stepName: "audit_edge_sources",
        toolName: "audit_edge_sources",
        arguments: newJObject(),
        rationale: "Audit live sensor file revisions on startup/resume."
      ),
      policyId = policy.id,
      source = dsDeterministic
    )
    dec.invalidatedSteps = inv
    return dec

  # 3. Execute ANY remaining admissible local verification FIRST!
  #    (Notice: even if `acquire_anomaly_trace` already found `anomaly_within_local_competence == false`,
  #     admissible steps like `acquire_firewall_rules` / `verify_firewall_policy` / `verify_gateway_link`
  #     STILL execute and record their versioned proofs before suspending!)
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and step.isApplicable != nil and step.isApplicable(view):
      let act = step.proposeAction(view)
      return decideExecuteTool(act, policyId = policy.id, source = dsDeterministic)

  # 4. If all steps are verified, propose completion
  var pendingSteps: seq[string] = @[]
  for step in procedure.steps:
    if not view.isStepVerified(step.name):
      pendingSteps.add(step.name)

  if pendingSteps.len == 0:
    return decideProposeComplete(
      summary = "NimRed autonomous edge audit completed with verified proofs.",
      primaryArtifactRef = view.getObservationStr("report_ref", ""),
      policyId = policy.id,
      source = dsDeterministic
    )

  # 5. Observable competence boundary: all admissible local verifications are exhausted,
  #    and `evaluate_anomaly_trace` requires semantic interpretation outside local rule competence!
  if "evaluate_anomaly_trace" in pendingSteps and not view.getObservationBool("anomaly_within_local_competence", true):
    let code = view.getObservationStr("anomaly_code", "UNKNOWN")
    let rawSig = view.getObservationStr("anomaly_raw_signal", "")
    return decideSuspend(
      code = NimRedCompetenceExceededCode,
      reason = "Anomaly code '" & code & "' ('" & rawSig &
               "') exceeds local deterministic rule competence; higher-level model or human triage required.",
      stepName = "evaluate_anomaly_trace",
      inputRef = "anomaly_trace.log",
      artifactId = view.getObservationStr("anomaly_artifact_id", ""),
      data = %*{
        "anomalyCode": code,
        "rawSignal": rawSig,
        "verifiedStepsCompletedBeforeSuspend": view.verifiedSteps
      },
      policyId = policy.id,
      source = dsDeterministic
    )

  # 6. Explicit validity-order boundary: if `verify_gateway_link` is pending after `acquire_gateway_telemetry`
  #    and `reconstructApplicableEdgeSource` cannot establish a deterministic validity order (`essUnresolved`),
  #    suspend explicitly with `unresolved_order` (verdict = `unresolved`) rather than guessing arrival order!
  if "verify_gateway_link" in pendingSteps and view.isStepVerified("acquire_gateway_telemetry"):
    let gwUri = view.getObservationStr("gateway_source_uri", "gateway_status.cfg")
    let app = reconstructApplicableEdgeSource(
      store = policy.store,
      sourceUri = gwUri,
      allowedScopes = policy.cfg.mandate.allowedScopes,
      forbiddenDataSubjects = policy.cfg.mandate.forbiddenDataSubjects
    )
    if app.status != essApplicable:
      var dec = decideSuspend(
        code = NimRedUnresolvedOrderCode,
        reason = "Gateway telemetry validity order unresolved for '" & gwUri & "': " & app.reason,
        stepName = "verify_gateway_link",
        inputRef = gwUri,
        data = %*{
          "verdict": "unresolved",
          "status": $app.status,
          "sourceUri": gwUri,
          "consideredRevisions": app.consideredRevisions,
          "supersededRevisions": app.supersededRevisions,
          "reason": app.reason,
          "verifiedStepsCompletedBeforeSuspend": view.verifiedSteps
        },
        policyId = policy.id,
        source = dsDeterministic
      )
      dec.observations = %*{
        "gateway_validity_verdict": "unresolved",
        "gateway_validity_status": $app.status,
        "gateway_validity_reason": app.reason,
        "gateway_considered_revisions": app.consideredRevisions
      }
      return dec

  return decideSuspend(
    code = "nimred_no_admissible_step",
    reason = "No remaining step has satisfied preconditions: " & pendingSteps.join(", "),
    stepName = pendingSteps[0],
    policyId = policy.id,
    source = dsDeterministic
  )

proc createNimRedRuntime*(
  cfg: NimRedMissionConfig,
  provider: LLMProvider = nil,
  clockFn: proc(): int64 {.closure.} = nil
): NimRedRuntimeBundle =
  createDir(cfg.runDir)
  let storageDir = cfg.runDir / "storage"
  let journalPath = cfg.runDir / "journal.jsonl"
  let storageBackend = newFileStorageBackend(storageDir, sessionId = cfg.sessionId)
  let sess = recoverSession(storageBackend, defaultSystemPrompt = "NimRed Autonomous Edge Agent")

  # Jalon B Autonomous No-SQL Context Store + index reconstruction from durable artifacts
  let store = newAutonomousContextStore(storage = storageBackend, defaultSessionId = cfg.sessionId)
  store.rebuildIndex()

  let ledger = newEvidenceLedger()
  let tools = buildNimRedTools(cfg, store, ledger, sess)
  let jSink = newJsonlSink(journalPath)
  let journalObj = newExecutionJournal(
    sessionId = cfg.sessionId,
    storage = storageBackend,
    sinks = @[JournalSink(jSink)]
  )

  let ag = constructPureNativeAgent(
    name = "NimRedLab",
    tools = tools,
    storage = storageBackend,
    sessionObj = sess,
    journalObj = journalObj,
    workspaceRoot = cfg.runDir,
    provider = provider
  )

  ag.mandateCheck = proc(a: Agent, toolName: string, args: JsonNode): MandateCheckResult =
    discard a
    let nowMs = if clockFn != nil: clockFn() else: nowUnixMs()
    if cfg.mandate.expiresAtUnixMs > 0 and nowMs >= cfg.mandate.expiresAtUnixMs:
      return denyMandate(
        msMandateExpired,
        "mandate_expired",
        cfg.mandate.mandateId,
        "Mandate '" & cfg.mandate.mandateId & "' expired before tool execution.",
        evaluatedAtMs = nowMs
      )

    # Check data-level prohibition (`msData`) FIRST so it applies regardless of which tool is proposed!
    let targetRel = args{"targetFile"}.getStr("").strip()
    if targetRel.len > 0:
      let full = cfg.sensorDir / targetRel
      if fileExists(full) and not symlinkExists(full):
        let hdr = parseEdgeHeaders(readFile(full))
        if isDataSubjectForbidden(hdr.dataSubject, cfg.mandate.forbiddenDataSubjects):
          return denyMandate(
            msData,
            "prohibited_data_subject",
            hdr.dataSubject,
            "Access to data subject '" & hdr.dataSubject & "' in '" & targetRel & "' is prohibited by mandate.",
            evaluatedAtMs = nowMs
          )
        if not isScopeAllowed(hdr.scope, cfg.mandate.allowedScopes):
          return denyMandate(
            msTool,
            "scope_outside_mandate",
            hdr.scope,
            "Scope '" & hdr.scope & "' is outside allowed mandate scopes.",
            evaluatedAtMs = nowMs
          )

    # Tool-local refusal (`msTool`) — permits pivoting to an authorized alternative tool!
    if toolName in cfg.mandate.deniedTools:
      return denyMandate(
        msTool,
        "tool_locally_denied",
        toolName,
        "Tool '" & toolName & "' is locally disabled by mandate; another authorized sensor may be used.",
        evaluatedAtMs = nowMs
      )

    return allowMandate(nowMs)

  let procDef = buildNimRedProcedure(cfg, store, ledger)
  let localPol = NimRedLocalPolicy(
    id: "nimred_local_rules_v0",
    source: dsDeterministic,
    cfg: cfg,
    store: store,
    ledger: ledger,
    auditedInProcess: false
  )

  return NimRedRuntimeBundle(
    cfg: cfg,
    agent: ag,
    store: store,
    ledger: ledger,
    procedure: procDef,
    localPolicy: localPol
  )

proc closeNimRedRuntime*(bundle: NimRedRuntimeBundle) =
  if bundle != nil and bundle.agent != nil:
    if bundle.agent.journal != nil:
      for s in bundle.agent.journal.sinks:
        s.close()
    if bundle.agent.storage != nil:
      bundle.agent.storage.close()

proc runNimRedMission*(
  cfg: NimRedMissionConfig,
  provider: LLMProvider = nil,
  stopAfterStep: string = ""
): Future[tuple[result: TaskRunResult, checkpointPath: string, bundle: NimRedRuntimeBundle]] {.async.} =
  let bundle = createNimRedRuntime(cfg, provider = provider)
  defer:
    closeNimRedRuntime(bundle)
  let initState = newTaskState(
    procedure = bundle.procedure,
    policyId = (if provider != nil: "nimred_hybrid_v0" else: bundle.localPolicy.id),
    goalOverride = cfg.goal,
    budget = cfg.budget,
    initialObservations = %*{"evidence_ledger": evidenceLedgerToJson(bundle.ledger)}
  )

  let primaryPol: TaskPolicy =
    if provider != nil:
      newHybridFallbackPolicy(
        primary = newLLMProcedurePolicy(id = "nimred_llm_primary"),
        fallback = bundle.localPolicy,
        id = "nimred_hybrid_v0"
      )
    else:
      bundle.localPolicy

  let runRes = await bundle.agent.runTask(
    procedure = bundle.procedure,
    policy = primaryPol,
    state = initState,
    fallbackPolicy = bundle.localPolicy,
    stopAfterStep = stopAfterStep,
    options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
  )

  let cpPath = cfg.runDir / "nimred_checkpoint.json"
  exportTaskCheckpointFile(runRes.state, bundle.agent.journal, cpPath)
  return (runRes, cpPath, bundle)

proc resumeNimRedMission*(
  cfg: NimRedMissionConfig,
  checkpointPath: string,
  provider: LLMProvider = nil,
  stopAfterStep: string = ""
): Future[tuple[result: TaskRunResult, checkpointPath: string, bundle: NimRedRuntimeBundle, rebuildUs: int64]] {.async.} =
  let tRebuild0 = getMonoTime()
  let bundle = createNimRedRuntime(cfg, provider = provider)
  defer:
    closeNimRedRuntime(bundle)
  let reg = newProcedureRegistry([bundle.procedure])
  let (importedProc, restoredState) = importTaskCheckpoint(
    agent = bundle.agent,
    checkpointPath = checkpointPath,
    procedures = reg,
    resumeBaseDir = cfg.runDir
  )
  let savedLedger = restoredState.toView().getObservation("evidence_ledger")
  if savedLedger != nil and savedLedger.kind == JObject:
    let rl = evidenceLedgerFromJson(savedLedger)
    bundle.ledger.latestRevisions = rl.latestRevisions
    bundle.ledger.fragmentsByKey = rl.fragmentsByKey
    bundle.ledger.fragmentHistoryBySource = rl.fragmentHistoryBySource
    bundle.ledger.conclusions = rl.conclusions
    bundle.ledger.contradictions = rl.contradictions
    bundle.ledger.openQuestions = rl.openQuestions
  let rebuildUs = inMicroseconds(getMonoTime() - tRebuild0)

  let primaryPol: TaskPolicy =
    if provider != nil:
      newHybridFallbackPolicy(
        primary = newLLMProcedurePolicy(id = "nimred_llm_primary"),
        fallback = bundle.localPolicy,
        id = "nimred_hybrid_v0"
      )
    else:
      bundle.localPolicy

  let runRes = await bundle.agent.runTask(
    procedure = importedProc,
    policy = primaryPol,
    state = restoredState,
    fallbackPolicy = bundle.localPolicy,
    stopAfterStep = stopAfterStep,
    options = TaskExecutionOptions(allowAdaptiveDenialRecovery: true)
  )

  let cpPath = cfg.runDir / "nimred_checkpoint.json"
  exportTaskCheckpointFile(runRes.state, bundle.agent.journal, cpPath)
  return (runRes, cpPath, bundle, rebuildUs)
