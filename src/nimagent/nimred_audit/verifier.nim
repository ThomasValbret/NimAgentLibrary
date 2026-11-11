## nimagent/nimred_audit/verifier - Independent re-check of audit findings
## ======================================================================

import std/[json, os, strutils, tables]
import ../context/store_contract
import ./types
import ./rules

type
  AuditVerifyResult* = object
    passed*: bool
    checkedFindings*: int
    errors*: seq[string]

proc loadAdmittedJson*(
  inputDir: string,
  relativePath: string
): tuple[ok: bool, node: JsonNode, fingerprint: string, reason: string] =
  let full = inputDir / relativePath
  if not fileExists(full) or symlinkExists(full):
    return (false, nil, "", "Fichier source absent ou symlink: " & relativePath)
  let raw = readFile(full).replace("\r\n", "\n")
  let fp = computeContentSha256(raw)[0 ..< 16]
  try:
    return (true, parseJson(raw), fp, "")
  except CatchableError as e:
    return (false, nil, fp, "JSON invalide (" & e.msg & ")")

proc findRolePath*(manifest: AuditManifest, role: string): string =
  for e in manifest.admittedFiles:
    if e.role == role:
      return e.relativePath
  ""

proc evaluateAllRules*(
  inputDir: string,
  manifest: AuditManifest,
  reference: AuditReference
): tuple[findings: seq[AuditFinding], fingerprints: OrderedTable[string, string], errors: seq[string]] =
  result.findings = @[]
  result.fingerprints = initOrderedTable[string, string]()
  result.errors = @[]

  for entry in manifest.admittedFiles:
    let loaded = loadAdmittedJson(inputDir, entry.relativePath)
    if loaded.ok:
      result.fingerprints[entry.relativePath] = loaded.fingerprint
    else:
      result.errors.add(entry.relativePath & ": " & loaded.reason)
      result.fingerprints[entry.relativePath] = loaded.fingerprint

  proc sourceFor(role: string): tuple[path: string, node: JsonNode, fp: string] =
    let path = findRolePath(manifest, role)
    if path.len == 0:
      return ("", nil, "")
    let loaded = loadAdmittedJson(inputDir, path)
    if not loaded.ok:
      return (path, nil, loaded.fingerprint)
    (path, loaded.node, loaded.fingerprint)

  let iam = sourceFor("iam_admins")
  result.findings.add(evaluateAdminMfa(iam.node, iam.path, iam.fp, reference))
  let logs = sourceFor("logging_policy")
  result.findings.add(evaluateLogRetention(logs.node, logs.path, logs.fp, reference))
  let bak = sourceFor("backup_status")
  result.findings.add(evaluateBackupFreshness(bak.node, bak.path, bak.fp, reference))

proc verifyAuditReport*(
  report: AuditReport,
  inputDir: string,
  manifest: AuditManifest,
  reference: AuditReference
): AuditVerifyResult =
  ## Relit les sources admises, recalcule empreintes et verdicts.
  ## Une source modifiée ou un verdict divergent invalide la vérification.
  result = AuditVerifyResult(passed: true, checkedFindings: 0, errors: @[])
  let live = evaluateAllRules(inputDir, manifest, reference)
  for e in live.errors:
    result.errors.add(e)
    result.passed = false

  for path, expectedFp in report.sourceFingerprints.pairs:
    let liveFp = live.fingerprints.getOrDefault(path, "")
    if liveFp.len == 0:
      result.errors.add("Source '" & path & "' absente lors de verify (empreinte attendue " &
                        expectedFp & ").")
      result.passed = false
    elif liveFp != expectedFp:
      result.errors.add(
        "Source '" & path & "' modifiée: empreinte live=" & liveFp &
        " != rapport=" & expectedFp & "."
      )
      result.passed = false

  if report.findings.len != live.findings.len:
    result.errors.add(
      "Nombre de constats divergent: rapport=" & $report.findings.len &
      " recalcul=" & $live.findings.len & "."
    )
    result.passed = false

  let n = min(report.findings.len, live.findings.len)
  for i in 0 ..< n:
    inc result.checkedFindings
    let a = report.findings[i]
    let b = live.findings[i]
    if a.ruleId != b.ruleId:
      result.errors.add("Ordre/identifiant de règle divergent à l'index " & $i & ".")
      result.passed = false
      continue
    if a.verdict != b.verdict:
      result.errors.add(
        "Verdict recalculé différent pour " & a.ruleId & ": rapport=" & $a.verdict &
        " live=" & $b.verdict & "."
      )
      result.passed = false
    if a.sourceFingerprint.len > 0 and b.sourceFingerprint.len > 0 and
       a.sourceFingerprint != b.sourceFingerprint:
      result.errors.add(
        "Empreinte de preuve divergente pour " & a.ruleId & ": rapport=" &
        a.sourceFingerprint & " live=" & b.sourceFingerprint & "."
      )
      result.passed = false

  if result.errors.len == 0 and result.checkedFindings == 0:
    result.errors.add("Aucun constat à vérifier.")
    result.passed = false
