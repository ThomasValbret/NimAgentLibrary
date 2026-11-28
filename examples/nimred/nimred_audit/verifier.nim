## examples/nimred/nimred_audit/verifier - Independent re-check of audit findings
## ======================================================================
## Relit les sources admises via le même lecteur borné que run/resume, recalcule
## les constats complets et compare chaque champ matériel au rapport.

import std/[json, strutils, tables]
import ./types
import ./rules
import ./io

export io.loadAdmittedJson
export io.findRolePath
export io.readAdmittedBytes
export io.validateAdmittedManifest

type
  AuditVerifyResult* = object
    passed*: bool
    checkedFindings*: int
    errors*: seq[string]

proc evaluateAllRules*(
  inputDir: string,
  manifest: AuditManifest,
  reference: AuditReference
): tuple[findings: seq[AuditFinding], fingerprints: OrderedTable[string, string], errors: seq[string]] =
  result.findings = @[]
  result.fingerprints = initOrderedTable[string, string]()
  result.errors = @[]

  let gate = validateAdmittedManifest(inputDir, manifest)
  for e in gate.errors:
    result.errors.add(e)
  if not gate.ok:
    return

  for entry in manifest.admittedFiles:
    let loaded = readAdmittedBytes(inputDir, entry.relativePath)
    if loaded.ok:
      result.fingerprints[loaded.relativePath] = loaded.fingerprint
    else:
      result.errors.add(entry.relativePath & ": " & loaded.reason)

  # Nested helper cannot mutate outer `result`; collect errors via side channel.
  var roleErrors: seq[string] = @[]
  proc sourceForRole(role: string): tuple[path: string, node: JsonNode, fp: string] =
    let path = findRolePath(manifest, role)
    if path.len == 0:
      roleErrors.add("Rôle requis absent du manifeste: " & role)
      return ("", nil, "")
    let loaded = loadAdmittedJson(inputDir, path)
    if not loaded.ok:
      roleErrors.add(path & ": " & loaded.reason)
      return (loaded.relativePath, nil, loaded.fingerprint)
    (loaded.relativePath, loaded.node, loaded.fingerprint)

  let iam = sourceForRole("iam_admins")
  result.findings.add(evaluateAdminMfa(iam.node, iam.path, iam.fp, reference))
  let logs = sourceForRole("logging_policy")
  result.findings.add(evaluateLogRetention(logs.node, logs.path, logs.fp, reference))
  let bak = sourceForRole("backup_status")
  result.findings.add(evaluateBackupFreshness(bak.node, bak.path, bak.fp, reference))
  for e in roleErrors:
    result.errors.add(e)

proc compareFindingFields(
  reported, live: AuditFinding,
  errors: var seq[string]
) =
  if reported.ruleId != live.ruleId:
    errors.add(
      "Identifiant de règle divergent: rapport=" & reported.ruleId &
      " live=" & live.ruleId & "."
    )
    return
  let rid = reported.ruleId
  if reported.verdict != live.verdict:
    errors.add(
      "Verdict recalculé différent pour " & rid & ": rapport=" & $reported.verdict &
      " live=" & $live.verdict & "."
    )
  if reported.observedValue != live.observedValue:
    errors.add(
      "Valeur observée divergente pour " & rid & ": rapport=" &
      reported.observedValue & " live=" & live.observedValue & "."
    )
  if reported.expectedThreshold != live.expectedThreshold:
    errors.add(
      "Seuil attendu divergent pour " & rid & ": rapport=" &
      reported.expectedThreshold & " live=" & live.expectedThreshold & "."
    )
  if reported.sourceFile != live.sourceFile:
    errors.add(
      "Chemin de preuve divergent pour " & rid & ": rapport=" &
      reported.sourceFile & " live=" & live.sourceFile & "."
    )
  if reported.evidenceLocation != live.evidenceLocation:
    errors.add(
      "Emplacement de preuve divergent pour " & rid & ": rapport=" &
      reported.evidenceLocation & " live=" & live.evidenceLocation & "."
    )
  if reported.sourceFingerprint != live.sourceFingerprint:
    errors.add(
      "Empreinte de preuve divergente pour " & rid & ": rapport=" &
      reported.sourceFingerprint & " live=" & live.sourceFingerprint & "."
    )
  if reported.verdict == avIndetermine or live.verdict == avIndetermine:
    if reported.reason != live.reason:
      errors.add(
        "Motif indéterminé divergent pour " & rid & ": rapport=" &
        reported.reason & " live=" & live.reason & "."
      )

proc verifyAuditReport*(
  report: AuditReport,
  inputDir: string,
  manifest: AuditManifest,
  reference: AuditReference
): AuditVerifyResult =
  ## Relit les sources admises, recalcule empreintes et constats complets.
  ## Toute différence matérielle, preuve absente ou référentiel divergent
  ## invalide la vérification (`passed = false`).
  result = AuditVerifyResult(passed: true, checkedFindings: 0, errors: @[])

  if report.referenceId != reference.referenceId:
    result.errors.add(
      "Identifiant de référentiel divergent: rapport=" & report.referenceId &
      " effectif=" & reference.referenceId & "."
    )
    result.passed = false
  if report.referenceVersion != reference.referenceVersion:
    result.errors.add(
      "Version de référentiel divergente: rapport=" & report.referenceVersion &
      " effectif=" & reference.referenceVersion & "."
    )
    result.passed = false
  if report.asOfDate != reference.asOfDate:
    result.errors.add(
      "asOfDate divergent: rapport=" & report.asOfDate &
      " effectif=" & reference.asOfDate & "."
    )
    result.passed = false

  let live = evaluateAllRules(inputDir, manifest, reference)
  for e in live.errors:
    result.errors.add(e)
    result.passed = false

  # Concordance bilatérale des empreintes de sources admises.
  for entry in manifest.admittedFiles:
    let path = entry.relativePath.strip().replace('\\', '/')
    let liveFp = live.fingerprints.getOrDefault(path, "")
    let reportFp = report.sourceFingerprints.getOrDefault(path, "")
    if liveFp.len == 0:
      result.errors.add(
        "Preuve obligatoire absente à la relecture: '" & path & "'."
      )
      result.passed = false
    elif reportFp.len == 0:
      result.errors.add(
        "Source admise '" & path & "' absente des empreintes du rapport."
      )
      result.passed = false
    elif liveFp != reportFp:
      result.errors.add(
        "Source '" & path & "' modifiée: empreinte live=" & liveFp &
        " != rapport=" & reportFp & "."
      )
      result.passed = false

  for path, expectedFp in report.sourceFingerprints.pairs:
    if not live.fingerprints.hasKey(path):
      result.errors.add(
        "Empreinte rapportée pour '" & path & "' hors manifeste admis " &
        "(attendu " & expectedFp & ")."
      )
      result.passed = false

  if report.findings.len != live.findings.len:
    result.errors.add(
      "Nombre de constats divergent: rapport=" & $report.findings.len &
      " recalcul=" & $live.findings.len & "."
    )
    result.passed = false

  let n = min(report.findings.len, live.findings.len)
  var fieldErrors: seq[string] = @[]
  for i in 0 ..< n:
    inc result.checkedFindings
    let before = fieldErrors.len
    compareFindingFields(report.findings[i], live.findings[i], fieldErrors)
    if fieldErrors.len > before:
      result.passed = false
  for e in fieldErrors:
    result.errors.add(e)

  if result.errors.len == 0 and result.checkedFindings == 0:
    result.errors.add("Aucun constat à vérifier.")
    result.passed = false
