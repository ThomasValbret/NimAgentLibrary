## examples/nimred/nimred_audit/agent_app - Deterministic NimRed config-audit pilot runtime
## ================================================================================
## Offline, no-SQL AutonomousContextStore + EvidenceLedger + ExecutionJournal +
## procedure checkpoints. Evaluates three documented configuration controls and
## writes findings.json / report.md. Supports run / resume / verify.

{.warning[LockLevel]: off.}

import std/[json, options, os, strutils, tables]
import nimagent/utils/async_compat
import nimagent/providers/base
import nimagent/storage/backend
import nimagent/memory/session
import nimagent/context/[evidence, store_contract]
import nimagent/tools/[permissions, registry]
import nimagent/runtime/[journal, trace]
import nimagent/core/[config, security, runtime, procedure, task_runtime]
import nimagent/agent
import ./types
import ./rules
import ./io
import ./verifier

export types, rules, io, verifier

const
  AuditProcedureId* = "nimred_config_audit_v0"
  AuditProcedureVersion* = 1

type
  AuditBinding* = ref object
    cfg*: AuditTaskConfig
    store*: AutonomousContextStore
    ledger*: EvidenceLedger
    manifest*: AuditManifest
    findings*: OrderedTable[string, AuditFinding]
    fingerprints*: OrderedTable[string, string]

  AuditPolicy* = ref object of TaskPolicy
    cfg*: AuditTaskConfig
    binding*: AuditBinding
    auditedInProcess*: bool

proc saveAuditConfig*(cfg: AuditTaskConfig, filepath: string) =
  let parent = parentDir(filepath)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)
  writeFile(filepath, auditConfigToJson(cfg).pretty() & "\n")

proc loadAuditConfig*(filepath: string): AuditTaskConfig =
  auditConfigFromJson(parseFile(filepath))

proc renderAuditMarkdown*(rep: AuditReport): string =
  var lines = @[
    "# NimRed Audit Pilot — Rapport",
    "",
    "- **Task**: `" & rep.taskId & "`",
    "- **Session**: `" & rep.sessionId & "`",
    "- **Entrée**: `" & rep.inputDir & "`",
    "- **Référentiel**: `" & rep.referenceId & "` @ `" & rep.referenceVersion & "`",
    "- **asOfDate**: `" & rep.asOfDate & "`",
    "",
    "## Constats",
    ""
  ]
  for f in rep.findings:
    lines.add("### `" & f.ruleId & "` — **" & $f.verdict & "**")
    lines.add("- Observé: `" & f.observedValue & "`")
    lines.add("- Seuil: `" & f.expectedThreshold & "`")
    lines.add("- Source: `" & f.sourceFile & "`")
    lines.add("- Emplacement: `" & f.evidenceLocation & "`")
    lines.add("- Empreinte: `" & f.sourceFingerprint & "`")
    lines.add("- Motif: " & f.reason)
    lines.add("")
  lines.add("## Empreintes des sources")
  lines.add("")
  for path, fp in rep.sourceFingerprints.pairs:
    lines.add("- `" & path & "` → `" & fp & "`")
  lines.add("")
  lines.join("\n")

proc writeReportArtifacts*(
  binding: AuditBinding,
  taskId: string
): AuditReport =
  var findings: seq[AuditFinding] = @[]
  for ruleId in [$aridAdminMfa, $aridLogRetention, $aridBackupFreshness]:
    if binding.findings.hasKey(ruleId):
      findings.add(binding.findings[ruleId])
  let rep = AuditReport(
    taskId: taskId,
    sessionId: binding.cfg.sessionId,
    inputDir: binding.cfg.inputDir,
    referenceId: binding.cfg.reference.referenceId,
    referenceVersion: binding.cfg.reference.referenceVersion,
    asOfDate: binding.cfg.reference.asOfDate,
    findings: findings,
    sourceFingerprints: binding.fingerprints,
    generatedAtUnixMs: nowUnixMs()
  )
  createDir(binding.cfg.runDir)
  writeFile(binding.cfg.runDir / "findings.json", reportToJson(rep).pretty() & "\n")
  writeFile(binding.cfg.runDir / "report.md", renderAuditMarkdown(rep))
  rep

proc buildAuditTools*(binding: AuditBinding, session: Session): ToolRegistry =
  result = newToolRegistry()

  result.register(Tool(
    name: "audit_inputs",
    description: "Index admitted export files from the read-only input folder into the fragment store.",
    schema: %*{"type": "object", "properties": {}},
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      discard args
      var indexed: seq[string] = @[]
      var changed: seq[string] = @[]
      binding.fingerprints = initOrderedTable[string, string]()
      let gate = validateAdmittedManifest(binding.cfg.inputDir, binding.manifest)
      if not gate.ok:
        return $(%*{"ok": false, "error": gate.errors.join("; ")})
      for entry in binding.manifest.admittedFiles:
        let loaded = readAdmittedBytes(binding.cfg.inputDir, entry.relativePath)
        if not loaded.ok:
          return $(%*{"ok": false, "error": loaded.reason, "code": loaded.code,
                      "path": entry.relativePath})
        let raw = loaded.content
        let rev = loaded.fingerprint
        let prev = binding.ledger.latestRevisions.getOrDefault(loaded.relativePath, "")
        if prev.len > 0 and prev != rev:
          changed.add(loaded.relativePath)
          let rid =
            if entry.role == "iam_admins": $aridAdminMfa
            elif entry.role == "logging_policy": $aridLogRetention
            elif entry.role == "backup_status": $aridBackupFreshness
            else: ""
          let cid = if rid.len > 0: "conc:" & rid else: ""
          if cid.len > 0 and binding.ledger.conclusions.hasKey(cid):
            var conc = binding.ledger.conclusions[cid]
            conc.status = csNeedsReverification
            conc.invalidationReason = "Source '" & loaded.relativePath & "' révisée (" &
                                      prev & " -> " & rev & ")."
            conc.updatedAtMs = nowUnixMs()
            binding.ledger.conclusions[cid] = conc
          if rid.len > 0 and binding.findings.hasKey(rid):
            binding.findings.del(rid)
        discard binding.store.putFragment(
          fragmentId = "audit:" & loaded.relativePath,
          sourceUri = loaded.relativePath,
          revision = rev,
          scope = "audit_export",
          content = raw,
          sourceKind = eskFile,
          producerActionId = "audit_inputs",
          dataSubject = "",
          sessionId = binding.cfg.sessionId,
          ledger = binding.ledger,
          session = session
        )
        binding.fingerprints[loaded.relativePath] = rev
        indexed.add(loaded.relativePath)
      return $(%*{
        "ok": true,
        "indexed": indexed,
        "changedSources": changed,
        "fingerprints": binding.fingerprints
      })
  ))

  proc evaluateRole(ruleId: string, role: string): Future[string] {.async.} =
    let path = findRolePath(binding.manifest, role)
    if path.len == 0:
      return $(%*{"ok": false, "error": "Rôle requis absent du manifeste: " & role})
    let loaded = loadAdmittedJson(binding.cfg.inputDir, path)
    if not loaded.ok:
      return $(%*{
        "ok": false,
        "error": loaded.reason,
        "code": loaded.code,
        "path": path
      })
    let finding =
      case ruleId
      of $aridAdminMfa:
        evaluateAdminMfa(loaded.node, loaded.relativePath, loaded.fingerprint, binding.cfg.reference)
      of $aridLogRetention:
        evaluateLogRetention(loaded.node, loaded.relativePath, loaded.fingerprint, binding.cfg.reference)
      else:
        evaluateBackupFreshness(loaded.node, loaded.relativePath, loaded.fingerprint, binding.cfg.reference)
    binding.findings[ruleId] = finding
    binding.fingerprints[loaded.relativePath] = loaded.fingerprint
    let status =
      case finding.verdict
      of avConforme: csSupported
      of avNonConforme: csContradicted
      of avIndetermine: csInsufficientEvidence
    var deps: seq[EvidenceDependency] = @[]
    if finding.sourceFile.len > 0 and finding.sourceFingerprint.len > 0:
      deps.add(EvidenceDependency(
        fragmentId: "audit:" & finding.sourceFile,
        sourceUri: finding.sourceFile,
        requiredRevision: finding.sourceFingerprint
      ))
    discard binding.ledger.recordConclusion(EvidenceConclusion(
      conclusionId: "conc:" & ruleId,
      criterion: ruleId,
      statement: finding.reason,
      status: status,
      dependencies: deps,
      producerStep: "evaluate_" & ruleId,
      producerActionId: "eval_" & ruleId
    ))
    return $(%*{
      "ok": true,
      "finding": findingToJson(finding)
    })

  result.register(Tool(
    name: "evaluate_admin_mfa",
    description: "Evaluate admin MFA requirement against the reference.",
    schema: %*{"type": "object", "properties": {}},
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      discard args
      return await evaluateRole($aridAdminMfa, "iam_admins")
  ))
  result.register(Tool(
    name: "evaluate_log_retention",
    description: "Evaluate log retention days against the reference.",
    schema: %*{"type": "object", "properties": {}},
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      discard args
      return await evaluateRole($aridLogRetention, "logging_policy")
  ))
  result.register(Tool(
    name: "evaluate_backup_freshness",
    description: "Evaluate last verified backup date against the reference.",
    schema: %*{"type": "object", "properties": {}},
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork, tpReadOnly},
    action: proc(args: JsonNode): Future[string] {.async.} =
      discard args
      return await evaluateRole($aridBackupFreshness, "backup_status")
  ))
  result.register(Tool(
    name: "emit_audit_report",
    description: "Write findings.json and report.md from verified findings.",
    schema: %*{"type": "object", "properties": {}},
    securityLevel: secStandard,
    permissions: {tpSafe, tpWorkspaceOnly, tpNoNetwork},
    action: proc(args: JsonNode): Future[string] {.async.} =
      discard args
      return $(%*{"ok": true, "ready": true})
  ))

proc buildAuditProcedure*(binding: AuditBinding): Procedure =
  var steps: seq[ProcedureStep] = @[]

  steps.add(newProcedureStep(
    name = "audit_inputs",
    description = "Index admitted export files and detect source revisions.",
    referencedTools = @["audit_inputs"],
    isApplicable = proc(view: TaskStateView): bool = not view.isStepVerified("audit_inputs"),
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      discard view
      ProposedToolAction(stepName: "audit_inputs", toolName: "audit_inputs",
        arguments: newJObject(), rationale: "Index admitted configuration exports."),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone: return failCheckOutcome("No audit_inputs attempt.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome(parsed{"error"}.getStr("audit_inputs failed"))
      var reopen: seq[string] = @[]
      if parsed.hasKey("changedSources") and parsed["changedSources"].kind == JArray:
        for x in parsed["changedSources"]:
          let path = x.getStr("")
          let role =
            block:
              var r = ""
              for e in binding.manifest.admittedFiles:
                if e.relativePath == path: r = e.role
              r
          if role == "iam_admins": reopen.add("evaluate_admin_mfa_required")
          elif role == "logging_policy": reopen.add("evaluate_log_retention_days")
          elif role == "backup_status": reopen.add("evaluate_backup_last_verified")
      if reopen.len > 0:
        reopen.add("compose_report")
      var obs = %*{
        "evidence_ledger": evidenceLedgerToJson(binding.ledger),
        "effective_reference": referenceToJson(binding.cfg.reference),
        "source_fingerprints": block:
          var o = newJObject()
          for k, v in binding.fingerprints.pairs: o[k] = %v
          o
      }
      if reopen.len > 0:
        obs["reopened_steps"] = %reopen
      passOutcome("Inputs indexed.", observations = obs)
  ))

  proc addEvalStep(stepName, toolName, ruleId: string) =
    steps.add(newProcedureStep(
      name = stepName,
      description = "Evaluate rule " & ruleId,
      referencedTools = @[toolName],
      isApplicable = proc(view: TaskStateView): bool =
        view.isStepVerified("audit_inputs") and not view.isStepVerified(stepName),
      proposeAction = proc(view: TaskStateView): ProposedToolAction =
        discard view
        ProposedToolAction(stepName: stepName, toolName: toolName,
          arguments: newJObject(), rationale: "Evaluate " & ruleId),
      verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
        if lastAttempt.isNone: return failCheckOutcome("No attempt for " & stepName)
        let parsed = parseJson(lastAttempt.get().rawOutput)
        if not parsed{"ok"}.getBool(false):
          return failCheckOutcome("evaluate failed for " & ruleId)
        var findingsMap =
          if view.hasObservation("findings_by_rule") and view.getObservation("findings_by_rule").kind == JObject:
            view.getObservation("findings_by_rule").copy()
          else:
            newJObject()
        findingsMap[ruleId] = parsed["finding"]
        if binding.findings.hasKey(ruleId):
          # already set by tool
          discard
        elif parsed.hasKey("finding"):
          binding.findings[ruleId] = findingFromJson(parsed["finding"])
        passOutcome(
          "Rule " & ruleId & " recorded.",
          observations = %*{
            "findings_by_rule": findingsMap,
            "evidence_ledger": evidenceLedgerToJson(binding.ledger),
            "effective_reference": referenceToJson(binding.cfg.reference)
          },
          criterion = ruleId,
          proofRef = "conc:" & ruleId
        )
    ))

  addEvalStep("evaluate_admin_mfa_required", "evaluate_admin_mfa", $aridAdminMfa)
  addEvalStep("evaluate_log_retention_days", "evaluate_log_retention", $aridLogRetention)
  addEvalStep("evaluate_backup_last_verified", "evaluate_backup_freshness", $aridBackupFreshness)

  steps.add(newProcedureStep(
    name = "compose_report",
    description = "Emit findings.json and report.md",
    referencedTools = @["emit_audit_report"],
    isApplicable = proc(view: TaskStateView): bool =
      if view.isStepVerified("compose_report"): return false
      for s in ["evaluate_admin_mfa_required", "evaluate_log_retention_days",
                "evaluate_backup_last_verified"]:
        if not view.isStepVerified(s): return false
      true,
    proposeAction = proc(view: TaskStateView): ProposedToolAction =
      discard view
      ProposedToolAction(stepName: "compose_report", toolName: "emit_audit_report",
        arguments: newJObject(), rationale: "Write audit report artifacts."),
    verify = proc(view: TaskStateView, lastAttempt: Option[StepAttemptRecord]): StepCheckOutcome =
      if lastAttempt.isNone: return failCheckOutcome("No emit_audit_report attempt.")
      let parsed = parseJson(lastAttempt.get().rawOutput)
      if not parsed{"ok"}.getBool(false):
        return failCheckOutcome("emit_audit_report failed")
      let rep = writeReportArtifacts(binding, view.taskId)
      passOutcome(
        "Report written (" & $rep.findings.len & " findings).",
        observations = %*{
          "report_ref": binding.cfg.runDir / "findings.json",
          "effective_reference": referenceToJson(binding.cfg.reference),
          "findings_by_rule": block:
            var o = newJObject()
            for k, f in binding.findings.pairs: o[k] = findingToJson(f)
            o
        },
        artifactIds = @[],
        criterion = "audit_report",
        proofRef = binding.cfg.runDir / "findings.json"
      )
  ))

  newProcedure(
    id = AuditProcedureId,
    goal = "NimRed configuration audit pilot (MFA, retention, backup freshness).",
    steps = steps,
    version = AuditProcedureVersion
  )

proc stepNameForRole(role: string): string =
  case role
  of "iam_admins": "evaluate_admin_mfa_required"
  of "logging_policy": "evaluate_log_retention_days"
  of "backup_status": "evaluate_backup_last_verified"
  else: ""

method decide*(
  policy: AuditPolicy,
  procedure: Procedure,
  view: TaskStateView
): PolicyDecision =
  for step in procedure.steps:
    if not view.isStepVerified(step.name) and view.latestUnverifiedAttempt(step.name).isSome:
      if step.name == "audit_inputs":
        let att = view.latestUnverifiedAttempt("audit_inputs").get()
        try:
          let parsed = parseJson(att.rawOutput)
          var inv: seq[string] = @[]
          if parsed.hasKey("changedSources") and parsed["changedSources"].kind == JArray:
            for csNode in parsed["changedSources"]:
              let path = csNode.getStr("")
              var role = ""
              for e in policy.binding.manifest.admittedFiles:
                if e.relativePath == path:
                  role = e.role
                  break
              let evalStep = stepNameForRole(role)
              if evalStep.len > 0 and view.isStepVerified(evalStep) and evalStep notin inv:
                inv.add(evalStep)
            if inv.len > 0 and view.isStepVerified("compose_report"):
              inv.add("compose_report")
          var verDec = decideVerifyResult("audit_inputs", policyId = policy.id, source = dsDeterministic)
          verDec.invalidatedSteps = inv
          return verDec
        except CatchableError:
          discard
      return decideVerifyResult(step.name, policyId = policy.id, source = dsDeterministic)

  if not policy.auditedInProcess:
    policy.auditedInProcess = true
    var inv: seq[string] = @[]
    if view.isStepVerified("audit_inputs"):
      inv.add("audit_inputs")
    var act = decideExecuteTool(
      ProposedToolAction(stepName: "audit_inputs", toolName: "audit_inputs",
        arguments: newJObject(), rationale: "Fresh input audit in this process."),
      policyId = policy.id, source = dsDeterministic
    )
    act.invalidatedSteps = inv
    return act

  for step in procedure.steps:
    if not view.isStepVerified(step.name) and step.isApplicable != nil and step.isApplicable(view):
      let proposed = step.proposeAction(view)
      return decideExecuteTool(proposed, policyId = policy.id, source = dsDeterministic)

  var allDone = true
  for step in procedure.steps:
    if not view.isStepVerified(step.name):
      allDone = false
      break
  if allDone:
    return decideProposeComplete(
      summary = "NimRed audit pilot completed.",
      primaryArtifactRef = view.getObservationStr("report_ref", ""),
      policyId = policy.id,
      source = dsDeterministic
    )
  decideSuspend(
    code = "audit_blocked",
    reason = "Remaining steps have unmet dependencies.",
    policyId = policy.id,
    source = dsDeterministic
  )

proc createAuditRuntime*(
  cfg: AuditTaskConfig
): tuple[agent: Agent, binding: AuditBinding, procedure: Procedure, policy: AuditPolicy] =
  # Admit operator inputs before acquiring durable storage locks.
  let manifest = loadInputManifest(cfg.inputDir)
  var effectiveCfg = cfg
  # Same resolution as resume/verify: admitted reference.json wins;
  # usable embedded config is fallback only when the file is absent.
  effectiveCfg.reference = resolveEffectiveReference(
    cfg.inputDir,
    cfg.reference,
    cfg.referenceNode
  )
  effectiveCfg.referenceNode = referenceToJson(effectiveCfg.reference)

  createDir(cfg.runDir)
  let storageDir = cfg.runDir / "storage"
  let journalPath = cfg.runDir / "journal.jsonl"
  let storageBackend: StorageBackend = newFileStorageBackend(storageDir, sessionId = cfg.sessionId)
  let sess = recoverSession(
    storageBackend,
    sessionId = cfg.sessionId,
    defaultSystemPrompt = "NimRed Audit Pilot"
  )
  let autoStore = newAutonomousContextStore(storage = storageBackend, defaultSessionId = cfg.sessionId)
  autoStore.rebuildIndex()
  let ledger = newEvidenceLedger()
  let binding = AuditBinding(
    cfg: effectiveCfg,
    store: autoStore,
    ledger: ledger,
    manifest: manifest,
    findings: initOrderedTable[string, AuditFinding](),
    fingerprints: initOrderedTable[string, string]()
  )
  let tools = buildAuditTools(binding, sess)
  let jSink = newJsonlSink(journalPath)
  let journal = newExecutionJournal(
    sessionId = cfg.sessionId,
    storage = storageBackend,
    sinks = @[JournalSink(jSink)]
  )
  var aCfg = defaultConfig()
  aCfg.workspaceRoot = cfg.runDir
  aCfg.enableTracing = false
  enableConsoleLog = false
  let ag = newOfflineAgent(
    name = "NimRedAuditPilot",
    tools = tools,
    config = aCfg,
    security = true,
    session = sess,
    storage = storageBackend,
    journal = journal
  )
  ag.mandateRequired = true
  ag.mandateCheck = proc(a: Agent, toolName: string, args: JsonNode): MandateCheckResult =
    discard a
    discard toolName
    discard args
    allowMandate(nowUnixMs())
  let procDef = buildAuditProcedure(binding)
  let pol = AuditPolicy(
    id: "nimred_audit_deterministic_v0",
    source: dsDeterministic,
    cfg: effectiveCfg,
    binding: binding,
    auditedInProcess: false
  )
  (ag, binding, procDef, pol)

proc closeAuditRuntime*(ag: Agent) =
  if ag != nil:
    if ag.journal != nil:
      for s in ag.journal.sinks:
        s.close()
    if ag.storage != nil:
      ag.storage.close()

proc dropVerifiedAuditSteps(state: TaskState, stepNames: openArray[string]) =
  ## Local mirror of task_runtime invalidation for resume-time reference changes.
  var drop = initOrderedTable[string, bool]()
  for n in stepNames:
    if n.len > 0: drop[n] = true
  var kept: seq[string] = @[]
  for s in state.verifiedSteps:
    if not drop.hasKey(s):
      kept.add(s)
  state.verifiedSteps = kept
  for i in 0 ..< state.stepAttempts.len:
    if drop.hasKey(state.stepAttempts[i].stepName):
      state.stepAttempts[i].verified = false
      state.stepAttempts[i].superseded = true

proc runAuditTask*(
  cfg: AuditTaskConfig,
  stopAfterStep: string = ""
): Future[AuditRunOutcome] {.async.} =
  let (ag, binding, procDef, pol) = createAuditRuntime(cfg)
  defer: closeAuditRuntime(ag)
  let taskState = newTaskState(
    procedure = procDef,
    policyId = pol.id,
    goalOverride = cfg.goal,
    budget = initTaskBudget(
      maxSteps = cfg.budgetMaxSteps,
      maxToolCalls = cfg.budgetMaxToolCalls,
      maxInferences = 0,
      maxTotalTokens = 0
    ),
    initialObservations = %*{
      "manifest_id": binding.manifest.manifestId,
      "effective_reference": referenceToJson(binding.cfg.reference)
    }
  )
  let runRes = await ag.runTask(
    procedure = procDef,
    policy = pol,
    state = taskState,
    stopAfterStep = stopAfterStep
  )
  let cpPath = cfg.runDir / "audit_checkpoint.json"
  exportTaskCheckpointFile(runRes.state, ag.journal, cpPath)
  var repOpt = none(AuditReport)
  let findingsPath = cfg.runDir / "findings.json"
  let reportPath = cfg.runDir / "report.md"
  if fileExists(findingsPath):
    repOpt = some(reportFromJson(parseFile(findingsPath)))
  return AuditRunOutcome(
    taskId: runRes.taskId,
    status: $runRes.status,
    checkpointPath: cpPath,
    findingsPath: findingsPath,
    reportPath: reportPath,
    report: repOpt,
    effectiveReference: binding.cfg.reference
  )

proc resumeAuditTask*(
  cfg: AuditTaskConfig,
  checkpointPath: string,
  stopAfterStep: string = ""
): Future[AuditRunOutcome] {.async.} =
  let (ag, binding, procDef, pol) = createAuditRuntime(cfg)
  defer: closeAuditRuntime(ag)
  let reg = newProcedureRegistry([procDef])
  let (importedProc, restoredState) = importTaskCheckpoint(
    agent = ag,
    checkpointPath = checkpointPath,
    procedures = reg,
    resumeBaseDir = cfg.runDir
  )
  let liveRef = binding.cfg.reference
  let savedRefNode = restoredState.toView().getObservation("effective_reference")
  var savedRef = AuditReference()
  var haveSavedRef = false
  var referenceChanged = false
  if savedRefNode != nil and savedRefNode.kind == JObject:
    savedRef = referenceFromJson(savedRefNode)
    haveSavedRef = true
    referenceChanged = not referencesEqual(savedRef, liveRef)
  else:
    # Legacy checkpoint without effective_reference: reopen evals under live ref.
    referenceChanged = true

  let savedFp = restoredState.toView().getObservation("source_fingerprints")
  if savedFp != nil and savedFp.kind == JObject:
    for k, v in savedFp.pairs:
      binding.fingerprints[k] = v.getStr("")
  let savedLedger = restoredState.toView().getObservation("evidence_ledger")
  if savedLedger != nil and savedLedger.kind == JObject:
    let restoredLedger = evidenceLedgerFromJson(savedLedger)
    binding.ledger.latestRevisions = restoredLedger.latestRevisions
    binding.ledger.fragmentsByKey = restoredLedger.fragmentsByKey
    binding.ledger.fragmentHistoryBySource = restoredLedger.fragmentHistoryBySource
    binding.ledger.conclusions = restoredLedger.conclusions
    binding.ledger.contradictions = restoredLedger.contradictions
    binding.ledger.openQuestions = restoredLedger.openQuestions

  if referenceChanged:
    dropVerifiedAuditSteps(restoredState, [
      "evaluate_admin_mfa_required",
      "evaluate_log_retention_days",
      "evaluate_backup_last_verified",
      "compose_report"
    ])
    binding.findings = initOrderedTable[string, AuditFinding]()
    let reason =
      if haveSavedRef:
        "Référentiel effectif modifié: " & describeReference(savedRef) &
        " -> " & describeReference(liveRef) & "."
      else:
        "Checkpoint sans effective_reference; réévaluation sous " &
        describeReference(liveRef) & "."
    for cid in ["conc:" & $aridAdminMfa, "conc:" & $aridLogRetention,
                "conc:" & $aridBackupFreshness]:
      if binding.ledger.conclusions.hasKey(cid):
        var conc = binding.ledger.conclusions[cid]
        conc.status = csNeedsReverification
        conc.invalidationReason = reason
        conc.updatedAtMs = nowUnixMs()
        binding.ledger.conclusions[cid] = conc
  else:
    let savedFindings = restoredState.toView().getObservation("findings_by_rule")
    if savedFindings != nil and savedFindings.kind == JObject:
      for k, v in savedFindings.pairs:
        binding.findings[k] = findingFromJson(v)

  # Persist the live effective reference into resumed observations / checkpoint.
  if restoredState.observations == nil or restoredState.observations.kind != JObject:
    restoredState.observations = newJObject()
  restoredState.observations["effective_reference"] = referenceToJson(liveRef)
  if referenceChanged:
    restoredState.observations["reference_reevaluated"] = %true

  let runRes = await ag.runTask(
    procedure = importedProc,
    policy = pol,
    state = restoredState,
    stopAfterStep = stopAfterStep
  )
  let cpPath = cfg.runDir / "audit_checkpoint.json"
  exportTaskCheckpointFile(runRes.state, ag.journal, cpPath)
  var repOpt = none(AuditReport)
  let findingsPath = cfg.runDir / "findings.json"
  let reportPath = cfg.runDir / "report.md"
  if fileExists(findingsPath):
    repOpt = some(reportFromJson(parseFile(findingsPath)))
  return AuditRunOutcome(
    taskId: runRes.taskId,
    status: $runRes.status,
    checkpointPath: cpPath,
    findingsPath: findingsPath,
    reportPath: reportPath,
    report: repOpt,
    effectiveReference: binding.cfg.reference
  )

proc initAuditFixture*(
  baseDir: string,
  variant: string = "nominal"
): tuple[inputDir: string, runDir: string, configPath: string, cfg: AuditTaskConfig] =
  ## Writes a documented example input folder + runDir + config.
  let inputDir = baseDir / "input"
  let runDir = baseDir / "run"
  let exportsDir = inputDir / "exports"
  createDir(exportsDir)
  createDir(runDir)

  let reference = AuditReference(
    referenceId: "org_security_baseline",
    referenceVersion: "2026-11-11",
    adminMfaRequired: true,
    logRetentionDaysMin: 90,
    backupMaxAgeDays: 7,
    asOfDate: "2026-11-11"
  )
  writeFile(inputDir / "reference.json", referenceToJson(reference).pretty() & "\n")

  let manifest = %*{
    "manifestId": "audit_manifest_v1",
    "inputLabel": variant,
    "admittedFiles": [
      {
        "relativePath": "exports/iam_admins.json",
        "role": "iam_admins",
        "description": "Liste des comptes administrateurs et état MFA."
      },
      {
        "relativePath": "exports/logging_policy.json",
        "role": "logging_policy",
        "description": "Politique de rétention des journaux."
      },
      {
        "relativePath": "exports/backup_status.json",
        "role": "backup_status",
        "description": "Dernière date de sauvegarde vérifiée."
      }
    ]
  }
  writeFile(inputDir / "manifest.json", manifest.pretty() & "\n")

  if variant == "corrected":
    writeFile(exportsDir / "iam_admins.json", $(%*{
      "admins": [
        {"id": "admin-1", "username": "alice", "mfaEnabled": true},
        {"id": "admin-2", "username": "bob", "mfaEnabled": true}
      ]
    }) & "\n")
  else:
    # nominal: MFA non conforme, rétention conforme, backup indéterminé (date manquante)
    writeFile(exportsDir / "iam_admins.json", $(%*{
      "admins": [
        {"id": "admin-1", "username": "alice", "mfaEnabled": true},
        {"id": "admin-2", "username": "bob", "mfaEnabled": false}
      ]
    }) & "\n")

  writeFile(exportsDir / "logging_policy.json", $(%*{
    "retentionDays": 120,
    "destinations": ["siem-primary"]
  }) & "\n")

  if variant == "nominal" or variant == "corrected":
    # Indeterminate for nominal: missing lastVerifiedDate to exercise that state.
    # For corrected we also provide a fresh backup so all three can be inspected;
    # keep indeterminate only on nominal by omitting the field.
    if variant == "corrected":
      writeFile(exportsDir / "backup_status.json", $(%*{
        "lastVerifiedDate": "2026-11-09",
        "system": "coreledger-pg"
      }) & "\n")
    else:
      writeFile(exportsDir / "backup_status.json", $(%*{
        "system": "coreledger-pg",
        "note": "lastVerifiedDate intentionally absent for indeterminate demo"
      }) & "\n")

  let cfg = AuditTaskConfig(
    sessionId: "nimred_audit_" & variant,
    goal: "Contrôler MFA admin, rétention journaux et fraîcheur de sauvegarde.",
    inputDir: inputDir,
    runDir: runDir,
    reference: reference,
    referenceNode: referenceToJson(reference),
    budgetMaxSteps: 32,
    budgetMaxToolCalls: 24
  )
  let configPath = baseDir / "audit_task_config.json"
  saveAuditConfig(cfg, configPath)
  (inputDir, runDir, configPath, cfg)
