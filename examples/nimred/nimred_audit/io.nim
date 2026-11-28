## examples/nimred/nimred_audit/io - Shared bounded reader for run / resume / verify
## =========================================================================
## Reuses the SDK's `readAuthorizedCorpusFile` so admitted export bytes (and their
## fingerprints) are resolved under the same authorized input root for every
## command. Manifest validation rejects unsafe or unreadable entries up front.

import std/[json, options, strutils, tables]
import nimagent/context/store_contract
import nimagent/context/corpus_files
import ./types
import ./rules

export corpus_files.ControlledCorpusReadResult
export corpus_files.readAuthorizedCorpusFile
export corpus_files.resolveAuthorizedCorpusRoot
export corpus_files.hasUnsafeCorpusRelPath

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

proc requireObjectField(node: JsonNode, field, source: string): JsonNode =
  if node == nil or node.kind != JObject:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): un objet JSON est exigé."
    )
  if not node.hasKey(field) or node[field] == nil or node[field].kind == JNull:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ manquant `" & field & "`."
    )
  node[field]

proc admitReferenceFromJson*(node: JsonNode, source: string): AuditReference =
  ## Operator-supplied reference contract. Fields must be explicit; parser
  ## defaults must not invent identity or thresholds.
  if node == nil or node.kind != JObject:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): un objet JSON est exigé."
    )
  let idNode = requireObjectField(node, "referenceId", source)
  if idNode.kind != JString or idNode.getStr("").strip().len == 0:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `referenceId` doit être " &
      "une chaîne non vide."
    )
  let verNode = requireObjectField(node, "referenceVersion", source)
  if verNode.kind != JString or verNode.getStr("").strip().len == 0:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `referenceVersion` doit être " &
      "une chaîne non vide."
    )
  let mfaNode = requireObjectField(node, "adminMfaRequired", source)
  if mfaNode.kind != JBool:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `adminMfaRequired` doit être " &
      "un booléen explicite."
    )
  let retNode = requireObjectField(node, "logRetentionDaysMin", source)
  if retNode.kind != JInt:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `logRetentionDaysMin` doit être " &
      "un entier admissible."
    )
  let retVal = retNode.getInt()
  if retVal < 0:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `logRetentionDaysMin` doit être " &
      ">= 0."
    )
  let bakNode = requireObjectField(node, "backupMaxAgeDays", source)
  if bakNode.kind != JInt:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `backupMaxAgeDays` doit être " &
      "un entier admissible."
    )
  let bakVal = bakNode.getInt()
  if bakVal < 0:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `backupMaxAgeDays` doit être " &
      ">= 0."
    )
  let asOfNode = requireObjectField(node, "asOfDate", source)
  if asOfNode.kind != JString:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `asOfDate` doit être une " &
      "chaîne calendaire YYYY-MM-DD."
    )
  let asOf = asOfNode.getStr("").strip()
  if parseIsoDate(asOf).isNone:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `asOfDate` invalide (" &
      asOf & "); format attendu YYYY-MM-DD."
    )
  AuditReference(
    referenceId: idNode.getStr("").strip(),
    referenceVersion: verNode.getStr("").strip(),
    adminMfaRequired: mfaNode.getBool(),
    logRetentionDaysMin: retVal,
    backupMaxAgeDays: bakVal,
    asOfDate: asOf
  )

proc admitReferenceValues*(r: AuditReference, source: string): AuditReference =
  ## Same contract for a programmatically supplied reference (no JSON defaults).
  if r.referenceId.strip().len == 0:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `referenceId` doit être " &
      "une chaîne non vide."
    )
  if r.referenceVersion.strip().len == 0:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `referenceVersion` doit être " &
      "une chaîne non vide."
    )
  if r.logRetentionDaysMin < 0:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `logRetentionDaysMin` doit être " &
      ">= 0."
    )
  if r.backupMaxAgeDays < 0:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `backupMaxAgeDays` doit être " &
      ">= 0."
    )
  if parseIsoDate(r.asOfDate).isNone:
    raise newException(
      CatchableError,
      "Référentiel invalide (" & source & "): champ `asOfDate` invalide (" &
      r.asOfDate & "); format attendu YYYY-MM-DD."
    )
  AuditReference(
    referenceId: r.referenceId.strip(),
    referenceVersion: r.referenceVersion.strip(),
    adminMfaRequired: r.adminMfaRequired,
    logRetentionDaysMin: r.logRetentionDaysMin,
    backupMaxAgeDays: r.backupMaxAgeDays,
    asOfDate: r.asOfDate.strip()
  )

proc loadInputReference*(inputDir: string): AuditReference =
  let loaded = loadAdmittedJson(inputDir, "reference.json")
  if not loaded.ok:
    raise newException(
      CatchableError,
      "reference.json illisible sous " & inputDir & ": " & loaded.reason
    )
  admitReferenceFromJson(loaded.node, "reference.json")

proc referencesEqual*(a, b: AuditReference): bool =
  a.referenceId == b.referenceId and
  a.referenceVersion == b.referenceVersion and
  a.adminMfaRequired == b.adminMfaRequired and
  a.logRetentionDaysMin == b.logRetentionDaysMin and
  a.backupMaxAgeDays == b.backupMaxAgeDays and
  a.asOfDate == b.asOfDate

proc resolveEffectiveReference*(
  inputDir: string,
  embedded: AuditReference = AuditReference(),
  embeddedNode: JsonNode = nil
): AuditReference =
  ## Single resolution for run / resume / verify.
  ## 1. Present + readable `reference.json` is admitted under the operator contract
  ##    (wins even if an embedded config block is incomplete or divergent).
  ## 2. Present but invalid/unreadable file → explicit rejection (no embedded fallback).
  ## 3. Absent file → admit embedded JSON node if provided, else a complete
  ##    programmatic `embedded` value; otherwise raise a migration diagnostic.
  let loaded = loadAdmittedJson(inputDir, "reference.json")
  if loaded.ok:
    return admitReferenceFromJson(loaded.node, "reference.json")
  if loaded.code == "corpus_file_not_found":
    if embeddedNode != nil and embeddedNode.kind == JObject:
      return admitReferenceFromJson(
        embeddedNode,
        "audit_task_config.json:reference"
      )
    if embedded.referenceId.strip().len > 0 or
       embedded.referenceVersion.strip().len > 0 or
       embedded.asOfDate.strip().len > 0:
      return admitReferenceValues(embedded, "audit_task_config.json:reference")
    raise newException(
      CatchableError,
      "Référentiel manquant: aucun reference.json sous " & inputDir &
      " et la configuration n'embarque pas de référence utilisable " &
      "(référenceId vide). Migrez vers un reference.json admis, ou fournissez " &
      "un bloc \"reference\" complet dans audit_task_config.json."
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
