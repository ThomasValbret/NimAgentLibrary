## examples/nimred/nimred_audit/rules - Deterministic config-export controls
## ==================================================================

import std/[json, options, strutils, times]
import ./types

proc parseIsoDate*(raw: string): Option[DateTime] =
  ## Strict calendar date `YYYY-MM-DD` (exact length, `-` separators, valid day).
  ## Shared by reference admission and backup `lastVerifiedDate` exports.
  let s = raw.strip()
  if s.len != 10:
    return none(DateTime)
  if s[4] != '-' or s[7] != '-':
    return none(DateTime)
  for i in 0 .. 9:
    if i == 4 or i == 7:
      continue
    if s[i] notin {'0'..'9'}:
      return none(DateTime)
  try:
    let y = parseInt(s[0 .. 3])
    let m = parseInt(s[5 .. 6])
    let d = parseInt(s[8 .. 9])
    if y < 1 or m < 1 or m > 12:
      return none(DateTime)
    let month = Month(m)
    let maxDay = getDaysInMonth(month, y)
    if d < 1 or d > maxDay:
      return none(DateTime)
    return some(dateTime(y, month, d, 0, 0, 0, 0, utc()))
  except CatchableError:
    return none(DateTime)

proc daysBetween*(earlier, later: DateTime): int =
  int((later.toTime.toUnix - earlier.toTime.toUnix) div 86_400)

proc evaluateAdminMfa*(
  source: JsonNode,
  sourceFile: string,
  fingerprint: string,
  reference: AuditReference
): AuditFinding =
  ## MFA obligatoire pour les comptes administrateurs.
  let expected = if reference.adminMfaRequired: "true" else: "false"
  if source == nil or source.kind != JObject:
    return AuditFinding(
      ruleId: $aridAdminMfa,
      verdict: avIndetermine,
      observedValue: "",
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "",
      sourceFingerprint: fingerprint,
      reason: "Export IAM illisible ou absent."
    )
  if not source.hasKey("admins") or source["admins"].kind != JArray:
    return AuditFinding(
      ruleId: $aridAdminMfa,
      verdict: avIndetermine,
      observedValue: "",
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "admins",
      sourceFingerprint: fingerprint,
      reason: "Champ 'admins' manquant ou ambigu."
    )
  if source["admins"].len == 0:
    return AuditFinding(
      ruleId: $aridAdminMfa,
      verdict: avIndetermine,
      observedValue: "0 admins",
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "admins",
      sourceFingerprint: fingerprint,
      reason: "Aucun compte administrateur listé; impossible de juger la MFA."
    )
  var missingIdx = -1
  var failingId = ""
  var enabledCount = 0
  var totalCount = 0
  for i in 0 ..< source["admins"].len:
    let admin = source["admins"][i]
    if admin.kind != JObject:
      return AuditFinding(
        ruleId: $aridAdminMfa,
        verdict: avIndetermine,
        observedValue: "",
        expectedThreshold: expected,
        sourceFile: sourceFile,
        evidenceLocation: "admins[" & $i & "]",
        sourceFingerprint: fingerprint,
        reason: "Entrée administrateur non objet JSON."
      )
    if not admin.hasKey("mfaEnabled") or admin["mfaEnabled"].kind != JBool:
      missingIdx = i
      break
    inc totalCount
    if admin["mfaEnabled"].getBool(false):
      inc enabledCount
    elif reference.adminMfaRequired:
      failingId = admin{"id"}.getStr(admin{"username"}.getStr("admin_" & $i))
      missingIdx = i
      break
  if missingIdx >= 0 and failingId.len == 0:
    return AuditFinding(
      ruleId: $aridAdminMfa,
      verdict: avIndetermine,
      observedValue: "",
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "admins[" & $missingIdx & "].mfaEnabled",
      sourceFingerprint: fingerprint,
      reason: "Valeur MFA manquante ou non booléenne."
    )
  if failingId.len > 0:
    return AuditFinding(
      ruleId: $aridAdminMfa,
      verdict: avNonConforme,
      observedValue: "false",
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "admins[" & $missingIdx & "].mfaEnabled",
      sourceFingerprint: fingerprint,
      reason: "Compte administrateur '" & failingId & "' sans MFA alors que le référentiel l'exige."
    )
  if not reference.adminMfaRequired:
    let mixed = $enabledCount & "/" & $totalCount & " comptes sous MFA"
    return AuditFinding(
      ruleId: $aridAdminMfa,
      verdict: avConforme,
      observedValue: mixed,
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "admins[*].mfaEnabled",
      sourceFingerprint: fingerprint,
      reason: "MFA facultative selon le référentiel; état observé: " & mixed & "."
    )
  AuditFinding(
    ruleId: $aridAdminMfa,
    verdict: avConforme,
    observedValue: "true",
    expectedThreshold: expected,
    sourceFile: sourceFile,
    evidenceLocation: "admins[*].mfaEnabled",
    sourceFingerprint: fingerprint,
    reason: "Tous les comptes administrateurs listés ont MFA=" & expected & "."
  )

proc evaluateLogRetention*(
  source: JsonNode,
  sourceFile: string,
  fingerprint: string,
  reference: AuditReference
): AuditFinding =
  let expected = $reference.logRetentionDaysMin
  if source == nil or source.kind != JObject:
    return AuditFinding(
      ruleId: $aridLogRetention,
      verdict: avIndetermine,
      observedValue: "",
      expectedThreshold: expected & " days",
      sourceFile: sourceFile,
      evidenceLocation: "",
      sourceFingerprint: fingerprint,
      reason: "Export de politique de journalisation illisible ou absent."
    )
  if not source.hasKey("retentionDays") or source["retentionDays"].kind != JInt:
    return AuditFinding(
      ruleId: $aridLogRetention,
      verdict: avIndetermine,
      observedValue: "",
      expectedThreshold: expected & " days",
      sourceFile: sourceFile,
      evidenceLocation: "retentionDays",
      sourceFingerprint: fingerprint,
      reason: "Champ 'retentionDays' manquant ou non entier."
    )
  let observed = source["retentionDays"].getInt(0)
  if observed < reference.logRetentionDaysMin:
    return AuditFinding(
      ruleId: $aridLogRetention,
      verdict: avNonConforme,
      observedValue: $observed,
      expectedThreshold: expected & " days",
      sourceFile: sourceFile,
      evidenceLocation: "retentionDays",
      sourceFingerprint: fingerprint,
      reason: "Rétention " & $observed & " j < seuil " & expected & " j."
    )
  AuditFinding(
    ruleId: $aridLogRetention,
    verdict: avConforme,
    observedValue: $observed,
    expectedThreshold: expected & " days",
    sourceFile: sourceFile,
    evidenceLocation: "retentionDays",
    sourceFingerprint: fingerprint,
    reason: "Rétention " & $observed & " j respecte le seuil " & expected & " j."
  )

proc evaluateBackupFreshness*(
  source: JsonNode,
  sourceFile: string,
  fingerprint: string,
  reference: AuditReference
): AuditFinding =
  let expected = "lastVerifiedDate within " & $reference.backupMaxAgeDays & " days of " &
                 reference.asOfDate
  if source == nil or source.kind != JObject:
    return AuditFinding(
      ruleId: $aridBackupFreshness,
      verdict: avIndetermine,
      observedValue: "",
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "",
      sourceFingerprint: fingerprint,
      reason: "Export de sauvegarde illisible ou absent."
    )
  let rawDate = source{"lastVerifiedDate"}.getStr("").strip()
  if rawDate.len == 0:
    return AuditFinding(
      ruleId: $aridBackupFreshness,
      verdict: avIndetermine,
      observedValue: "",
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "lastVerifiedDate",
      sourceFingerprint: fingerprint,
      reason: "Date de dernière sauvegarde vérifiée absente."
    )
  let verifiedOpt = parseIsoDate(rawDate)
  let asOfOpt = parseIsoDate(reference.asOfDate)
  if verifiedOpt.isNone or asOfOpt.isNone:
    return AuditFinding(
      ruleId: $aridBackupFreshness,
      verdict: avIndetermine,
      observedValue: rawDate,
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "lastVerifiedDate",
      sourceFingerprint: fingerprint,
      reason: "Date non interprétable (attendu YYYY-MM-DD)."
    )
  let age = daysBetween(verifiedOpt.get(), asOfOpt.get())
  if age < 0:
    return AuditFinding(
      ruleId: $aridBackupFreshness,
      verdict: avIndetermine,
      observedValue: rawDate,
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "lastVerifiedDate",
      sourceFingerprint: fingerprint,
      reason: "Date de vérification postérieure à asOfDate du référentiel."
    )
  if age > reference.backupMaxAgeDays:
    return AuditFinding(
      ruleId: $aridBackupFreshness,
      verdict: avNonConforme,
      observedValue: rawDate & " (age=" & $age & "d)",
      expectedThreshold: expected,
      sourceFile: sourceFile,
      evidenceLocation: "lastVerifiedDate",
      sourceFingerprint: fingerprint,
      reason: "Dernière vérification trop ancienne (" & $age & " j > " &
              $reference.backupMaxAgeDays & " j)."
    )
  AuditFinding(
    ruleId: $aridBackupFreshness,
    verdict: avConforme,
    observedValue: rawDate & " (age=" & $age & "d)",
    expectedThreshold: expected,
    sourceFile: sourceFile,
    evidenceLocation: "lastVerifiedDate",
    sourceFingerprint: fingerprint,
    reason: "Dernière vérification dans le délai autorisé (" & $age & " j)."
  )
