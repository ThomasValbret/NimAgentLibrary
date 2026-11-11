## nimagent/nimred_audit/io - Shared bounded reader for run / resume / verify
## =========================================================================
## Reuses Deep's `readAuthorizedCorpusFile` so admitted export bytes (and their
## fingerprints) are resolved under the same authorized input root for every
## command. Manifest validation rejects unsafe or unreadable entries up front.

import std/[json, strutils, tables]
import ../context/store_contract
import ../deep/verifier as deepVerifier
import ./types

export deepVerifier.ControlledCorpusReadResult
export deepVerifier.readAuthorizedCorpusFile
export deepVerifier.resolveAuthorizedCorpusRoot
export deepVerifier.hasUnsafeCorpusRelPath

type
  AdmittedReadResult* = object
    ok*: bool
    code*: string
    reason*: string
    relativePath*: string
    content*: string
    fingerprint*: string
    node*: JsonNode

proc fingerprintAdmittedContent*(raw: string): string =
  ## Fingerprint of the exact bytes used for evaluation (CRLF normalized).
  computeContentSha256(raw.replace("\r\n", "\n"))[0 ..< 16]

proc readAdmittedBytes*(
  inputDir: string,
  relativePath: string
): AdmittedReadResult =
  ## Bounded read under `inputDir`. Fingerprint is computed from the same bytes
  ## that callers must evaluate (normalized content).
  result = AdmittedReadResult(
    ok: false,
    code: "",
    reason: "",
    relativePath: relativePath.strip().replace('\\', '/'),
    content: "",
    fingerprint: "",
    node: nil
  )
  let auth = readAuthorizedCorpusFile(inputDir, relativePath)
  result.relativePath =
    if auth.normalizedUri.len > 0: auth.normalizedUri
    else: relativePath.strip().replace('\\', '/')
  if not auth.ok:
    result.code = auth.code
    result.reason = auth.reason
    return
  let normalized = auth.content.replace("\r\n", "\n")
  result.ok = true
  result.code = "ok"
  result.content = normalized
  result.fingerprint = fingerprintAdmittedContent(normalized)

proc loadAdmittedJson*(
  inputDir: string,
  relativePath: string
): AdmittedReadResult =
  result = readAdmittedBytes(inputDir, relativePath)
  if not result.ok:
    return
  try:
    result.node = parseJson(result.content)
  except CatchableError as e:
    result.ok = false
    result.code = "invalid_json"
    result.reason = "JSON invalide (" & e.msg & ")"
    result.node = nil

proc findRolePath*(manifest: AuditManifest, role: string): string =
  for e in manifest.admittedFiles:
    if e.role == role:
      return e.relativePath.strip().replace('\\', '/')
  ""

proc validateAdmittedManifest*(
  inputDir: string,
  manifest: AuditManifest
): tuple[ok: bool, errors: seq[string]] =
  ## Same admission gate for run, resume, and verify: every listed path must be
  ## readable under the authorized input root as a regular file.
  result.ok = true
  result.errors = @[]
  let root = resolveAuthorizedCorpusRoot(inputDir)
  if not root.ok:
    result.ok = false
    result.errors.add(root.reason)
    return
  if manifest.admittedFiles.len == 0:
    result.ok = false
    result.errors.add("Manifeste sans fichiers admis.")
    return
  var seenRoles = initOrderedTable[string, string]()
  for entry in manifest.admittedFiles:
    let rel = entry.relativePath.strip().replace('\\', '/')
    if hasUnsafeCorpusRelPath(rel):
      result.ok = false
      result.errors.add("Chemin non admis dans le manifeste: " & entry.relativePath)
      continue
    if entry.role.len == 0:
      result.ok = false
      result.errors.add("Rôle manquant pour " & rel)
      continue
    if seenRoles.hasKey(entry.role):
      result.ok = false
      result.errors.add(
        "Rôle dupliqué '" & entry.role & "': " & seenRoles[entry.role] & " et " & rel
      )
    else:
      seenRoles[entry.role] = rel
    let loaded = readAdmittedBytes(inputDir, rel)
    if not loaded.ok:
      result.ok = false
      result.errors.add(rel & ": " & loaded.reason)

proc loadInputManifest*(inputDir: string): AuditManifest =
  let path = "manifest.json"
  let loaded = loadAdmittedJson(inputDir, path)
  if not loaded.ok:
    raise newException(
      CatchableError,
      "manifest.json illisible sous " & inputDir & ": " & loaded.reason
    )
  result = auditManifestFromJson(loaded.node)
  let gate = validateAdmittedManifest(inputDir, result)
  if not gate.ok:
    raise newException(
      CatchableError,
      "Manifeste refusé: " & gate.errors.join("; ")
    )

proc loadInputReference*(inputDir: string): AuditReference =
  let loaded = loadAdmittedJson(inputDir, "reference.json")
  if not loaded.ok:
    raise newException(
      CatchableError,
      "reference.json illisible sous " & inputDir & ": " & loaded.reason
    )
  referenceFromJson(loaded.node)

proc referencesEqual*(a, b: AuditReference): bool =
  a.referenceId == b.referenceId and
  a.referenceVersion == b.referenceVersion and
  a.adminMfaRequired == b.adminMfaRequired and
  a.logRetentionDaysMin == b.logRetentionDaysMin and
  a.backupMaxAgeDays == b.backupMaxAgeDays and
  a.asOfDate == b.asOfDate

proc hasUsableEmbeddedReference*(r: AuditReference): bool =
  ## Embedded config reference is usable only when it carries a real identity.
  r.referenceId.strip().len > 0

proc resolveEffectiveReference*(
  inputDir: string,
  embedded: AuditReference = AuditReference()
): AuditReference =
  ## Single resolution for run / resume / verify.
  ## 1. Admitted `reference.json` under the authorized input root wins when present.
  ## 2. If the file is entirely absent, fall back to a usable embedded config reference
  ##    (legacy callers). Prefer migrating to `reference.json`.
  ## 3. Present-but-unreadable files raise an explicit diagnostic (no silent fallback).
  let loaded = loadAdmittedJson(inputDir, "reference.json")
  if loaded.ok:
    return referenceFromJson(loaded.node)
  if loaded.code == "corpus_file_not_found":
    if hasUsableEmbeddedReference(embedded):
      return embedded
    raise newException(
      CatchableError,
      "Référentiel manquant: aucun reference.json sous " & inputDir &
      " et la configuration n'embarque pas de référence utilisable " &
      "(référenceId vide). Migrez vers un reference.json admis, ou fournissez " &
      "un bloc \"reference\" dans audit_task_config.json."
    )
  raise newException(
    CatchableError,
    "reference.json illisible sous " & inputDir & ": " & loaded.reason &
    " (code=" & loaded.code & ")"
  )

proc describeReference*(r: AuditReference): string =
  r.referenceId & "@" & r.referenceVersion &
  " (mfa=" & $r.adminMfaRequired &
  ", retention>=" & $r.logRetentionDaysMin &
  ", backupMaxAge=" & $r.backupMaxAgeDays &
  ", asOf=" & r.asOfDate & ")"
