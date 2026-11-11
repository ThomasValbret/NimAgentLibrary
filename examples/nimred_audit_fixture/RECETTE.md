# Recette — NimRed Audit Pilot

**Branche:** `feat/nimred-audit-pilot`
**Base SHA testé:** `e133064d08933676311943e37133168b77054cd4` (`origin/main` post-Deep)
**Nim:** 2.4.0 · profil Autonomous No-SQL · `-d:nimagentNoNetwork -u:ssl`

## Reproduction

```bash
nim c -d:nimagentNoNetwork -u:ssl --path:src -o:build/tests/test_nimred_audit_pilot \
  -r tests/test_nimred_audit_pilot.nim

nim c -d:release -d:nimagentNoNetwork -u:ssl --path:src \
  -o:build/examples/nimred_audit_cli examples/nimred_audit_cli.nim
```

## Résultats fixture

| Scénario | Résultat |
|----------|----------|
| 1. Nominale | MFA=`non_conforme`, rétention=`conforme`, backup=`indetermine` ; `verify` OK |
| 2. Avant/après correction | MFA et backup passent à `conforme` ; empreintes IAM/backup changent ; rétention stable |
| 3. Reprise + mutation | Stop après 1er constat, resume ; MFA recalculé ; pas de constat périmé |
| 3b. Reprise propre | Identique à une exécution continue (verdicts + empreintes) |
| 4. Verify négatif | Modification `logging_policy.json` → `verify` invalide avec motif d’empreinte |
| 5. CLI offline | `init-fixture --run` + `--verify` OK |
| 5b. Resume seuil 90→180 (même id/version) | Rétention 120 j → `non_conforme` / seuil `180 days` ; `verify` OK |
| 5b2. Resume propre | Constats réutilisés ; `verify` intégrée OK |
| 5c/5d. Verify négatif CLI | Preuve ou constat altéré → `passed: false`, exit ≠ 0 |
| 5e. Sans `reference.json` | Fallback sur `reference` embarqué complet ; fichier corrompu → diagnostic explicite |
| 5e0/5e1. `reference.json` `{}` / type faux | Rejet explicite, exit ≠ 0, pas de rapport validé (pas de défauts parseur) |
| 5e2. Fichier vs embarqué | Fichier valide gagne ; embarqué incomplet seul échoue ; embarqué complet OK |
| 5e3. Resume/verify référentiel invalide | Rejet et exit ≠ 0 |

Rapport d’exemple versionné : `sample_report/findings.json` et `sample_report/report.md`.

## Essai sur dossier réel

Séparé de la recette fixtures : aucun export autorisé et anonymisé fourni dans cet environnement. Non exécuté.
À noter pour un prochain essai : temps de préparation (manifeste + mapping des champs), écarts de schéma vs `admins[]` / `retentionDays` / `lastVerifiedDate`, et données à normaliser avant admission.

## Corrections de revue

- CI `nimble examples` : indentation de la boucle `for exFile` rétablie.
- `verify` compare le constat entier (verdict, observé, seuil, chemin, emplacement, empreinte, motif si indéterminé) + identité/version/`asOfDate` du référentiel.
- `run` / `resume` / `verify` partagent `readAuthorizedCorpusFile` (Deep) via `nimred_audit/io`.
- Résolution unique (`resolveEffectiveReference` + `admitReferenceFromJson`) : `reference.json` admis fait foi et doit exposer explicitement `referenceId`, `referenceVersion`, `adminMfaRequired` (booléen, `false` valide), `logRetentionDaysMin` / `backupMaxAgeDays` (entiers ≥ 0) et `asOfDate` calendaire exacte `YYYY-MM-DD` (séparateurs `-`, jour valide, pas de suffixe). Un objet `{}` ou un champ manquant/mauvais type est rejeté même si un bloc embarqué est valide. Fichier absent → admission du bloc `reference` de config s’il satisfait le même contrat. `auditConfigToJson` / `FromJson` préservent ce bloc (ou l’omettent si le fichier est la seule source). L’effectif runtime circule jusqu’à la vérif intégrée (`AuditRunOutcome.effectiveReference`) et est persisté dans le checkpoint (`effective_reference`). Un changement de paramètre à la reprise (même id/version) réouvre les évaluations avant publication.
- MFA : si `adminMfaRequired` est `false`, un export mixte est `conforme` avec un `observedValue` du type `1/2 comptes sous MFA` ; si `true`, la règle actuelle de non-conformité reste inchangée.
- Toute commande dont `independentVerification.passed` est `false` sort en code non nul (recette CLI 5b/5c/5d). Un arrêt volontaire sans rapport conserve exit 0.
