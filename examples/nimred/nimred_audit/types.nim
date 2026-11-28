## examples/nimred/nimred_audit/types - Contracts for the NimRed config-audit pilot
## ========================================================================

import std/[json, options, strutils, tables]

type
  AuditVerdict* = enum
    avConforme = "conforme"
    avNonConforme = "non_conforme"
    avIndetermine = "indetermine"

  AuditRuleId* = enum
    aridAdminMfa = "admin_mfa_required"
    aridLogRetention = "log_retention_days"
    aridBackupFreshness = "backup_last_verified"

  AuditReference* = object
    ## Versioned thresholds supplied by the operator (not inferred from exports).
    referenceId*: string
    referenceVersion*: string
    adminMfaRequired*: bool
    logRetentionDaysMin*: int
    backupMaxAgeDays*: int
    asOfDate*: string ## ISO date YYYY-MM-DD used for backup age calculations

  AuditManifestEntry* = object
    relativePath*: string
    role*: string ## e.g. iam_admins | logging_policy | backup_status
    description*: string

  AuditManifest* = object
    manifestId*: string
    inputLabel*: string
    admittedFiles*: seq[AuditManifestEntry]

  AuditFinding* = object
    ruleId*: string
    verdict*: AuditVerdict
    observedValue*: string
    expectedThreshold*: string
    sourceFile*: string
    evidenceLocation*: string
    sourceFingerprint*: string
    reason*: string

  AuditReport* = object
    taskId*: string
    sessionId*: string
    inputDir*: string
    referenceId*: string
    referenceVersion*: string
    asOfDate*: string
    findings*: seq[AuditFinding]
    sourceFingerprints*: OrderedTable[string, string]
    generatedAtUnixMs*: int64

  AuditTaskConfig* = object
    sessionId*: string
    goal*: string
    inputDir*: string
    runDir*: string
    reference*: AuditReference
    ## Raw embedded `reference` object from config, if any. Validated only when
    ## used as fallback (absent `reference.json`); unused incomplete blocks must
    ## not fail a valid file-based resolution.
    referenceNode*: JsonNode
    budgetMaxSteps*: int
    budgetMaxToolCalls*: int

  AuditRunOutcome* = object
    taskId*: string
    status*: string
    checkpointPath*: string
    findingsPath*: string
    reportPath*: string
    report*: Option[AuditReport]
    ## Exact reference identity/thresholds applied by run/resume (for integrated verify).
    effectiveReference*: AuditReference

proc parseAuditVerdict*(raw: string): AuditVerdict =
  let s = raw.strip().toLowerAscii()
  for v in AuditVerdict:
    if $v == s:
      return v
  avIndetermine

proc findingToJson*(f: AuditFinding): JsonNode =
  %*{
    "ruleId": f.ruleId,
    "verdict": $f.verdict,
    "observedValue": f.observedValue,
    "expectedThreshold": f.expectedThreshold,
    "sourceFile": f.sourceFile,
    "evidenceLocation": f.evidenceLocation,
    "sourceFingerprint": f.sourceFingerprint,
    "reason": f.reason
  }

proc findingFromJson*(node: JsonNode): AuditFinding =
  AuditFinding(
    ruleId: node{"ruleId"}.getStr(""),
    verdict: parseAuditVerdict(node{"verdict"}.getStr("indetermine")),
    observedValue: node{"observedValue"}.getStr(""),
    expectedThreshold: node{"expectedThreshold"}.getStr(""),
    sourceFile: node{"sourceFile"}.getStr(""),
    evidenceLocation: node{"evidenceLocation"}.getStr(""),
    sourceFingerprint: node{"sourceFingerprint"}.getStr(""),
    reason: node{"reason"}.getStr("")
  )

proc reportToJson*(rep: AuditReport): JsonNode =
  var findings = newJArray()
  for f in rep.findings:
    findings.add(findingToJson(f))
  var fps = newJObject()
  for path, fp in rep.sourceFingerprints.pairs:
    fps[path] = %fp
  %*{
    "taskId": rep.taskId,
    "sessionId": rep.sessionId,
    "inputDir": rep.inputDir,
    "referenceId": rep.referenceId,
    "referenceVersion": rep.referenceVersion,
    "asOfDate": rep.asOfDate,
    "findings": findings,
    "sourceFingerprints": fps,
    "generatedAtUnixMs": rep.generatedAtUnixMs
  }

proc reportFromJson*(node: JsonNode): AuditReport =
  var findings: seq[AuditFinding] = @[]
  if node.hasKey("findings") and node["findings"].kind == JArray:
    for item in node["findings"]:
      findings.add(findingFromJson(item))
  var fps = initOrderedTable[string, string]()
  if node.hasKey("sourceFingerprints") and node["sourceFingerprints"].kind == JObject:
    for k, v in node["sourceFingerprints"].pairs:
      fps[k] = v.getStr("")
  AuditReport(
    taskId: node{"taskId"}.getStr(""),
    sessionId: node{"sessionId"}.getStr(""),
    inputDir: node{"inputDir"}.getStr(""),
    referenceId: node{"referenceId"}.getStr(""),
    referenceVersion: node{"referenceVersion"}.getStr(""),
    asOfDate: node{"asOfDate"}.getStr(""),
    findings: findings,
    sourceFingerprints: fps,
    generatedAtUnixMs: node{"generatedAtUnixMs"}.getBiggestInt(0)
  )

proc referenceToJson*(r: AuditReference): JsonNode =
  %*{
    "referenceId": r.referenceId,
    "referenceVersion": r.referenceVersion,
    "adminMfaRequired": r.adminMfaRequired,
    "logRetentionDaysMin": r.logRetentionDaysMin,
    "backupMaxAgeDays": r.backupMaxAgeDays,
    "asOfDate": r.asOfDate
  }

proc referenceFromJson*(node: JsonNode): AuditReference =
  ## Lenient decode for already-persisted internal artifacts (checkpoints /
  ## reports). Operator-supplied JSON must go through `admitReferenceFromJson`.
  if node == nil or node.kind != JObject:
    return AuditReference()
  AuditReference(
    referenceId: node{"referenceId"}.getStr(""),
    referenceVersion: node{"referenceVersion"}.getStr(""),
    adminMfaRequired: node{"adminMfaRequired"}.getBool(false),
    logRetentionDaysMin: node{"logRetentionDaysMin"}.getInt(0),
    backupMaxAgeDays: node{"backupMaxAgeDays"}.getInt(0),
    asOfDate: node{"asOfDate"}.getStr("")
  )

proc auditManifestFromJson*(node: JsonNode): AuditManifest =
  var entries: seq[AuditManifestEntry] = @[]
  if node.hasKey("admittedFiles") and node["admittedFiles"].kind == JArray:
    for item in node["admittedFiles"]:
      entries.add(AuditManifestEntry(
        relativePath: item{"relativePath"}.getStr("").strip(),
        role: item{"role"}.getStr("").strip(),
        description: item{"description"}.getStr("")
      ))
  AuditManifest(
    manifestId: node{"manifestId"}.getStr("manifest"),
    inputLabel: node{"inputLabel"}.getStr(""),
    admittedFiles: entries
  )

proc auditConfigToJson*(cfg: AuditTaskConfig): JsonNode =
  ## Symmetric with `auditConfigFromJson`:
  ## - preserve a present embedded `reference` object via `referenceNode`;
  ## - omit the key when the external file is the sole source;
  ## - serialize a Nim-built typed reference when no raw node is attached.
  result = %*{
    "sessionId": cfg.sessionId,
    "goal": cfg.goal,
    "inputDir": cfg.inputDir,
    "runDir": cfg.runDir,
    "budgetMaxSteps": cfg.budgetMaxSteps,
    "budgetMaxToolCalls": cfg.budgetMaxToolCalls
  }
  if cfg.referenceNode != nil and cfg.referenceNode.kind == JObject:
    result["reference"] = parseJson($cfg.referenceNode)
  elif cfg.reference.referenceId.strip().len > 0:
    result["reference"] = referenceToJson(cfg.reference)

proc auditConfigFromJson*(node: JsonNode): AuditTaskConfig =
  ## `reference` may be omitted entirely: resolution then requires admitted
  ## `reference.json`, or fails with an explicit migration diagnostic.
  ## The embedded object is kept raw (`referenceNode`) so parser defaults cannot
  ## mask omissions before `resolveEffectiveReference` admits it.
  var embeddedNode: JsonNode = nil
  if node.hasKey("reference") and node["reference"] != nil and
     node["reference"].kind == JObject:
    embeddedNode = node["reference"]
  AuditTaskConfig(
    sessionId: node{"sessionId"}.getStr("nimred_audit_session"),
    goal: node{"goal"}.getStr("Audit configuration exports against an explicit reference."),
    inputDir: node{"inputDir"}.getStr(""),
    runDir: node{"runDir"}.getStr(""),
    reference: AuditReference(),
    referenceNode: embeddedNode,
    budgetMaxSteps: node{"budgetMaxSteps"}.getInt(32),
    budgetMaxToolCalls: node{"budgetMaxToolCalls"}.getInt(24)
  )
