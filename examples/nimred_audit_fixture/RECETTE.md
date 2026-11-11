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

Rapport d’exemple versionné : `sample_report/findings.json` et `sample_report/report.md`.

## Essai sur dossier réel

Séparé de la recette fixtures : aucun export autorisé et anonymisé fourni dans cet environnement. Non exécuté.
À noter pour un prochain essai : temps de préparation (manifeste + mapping des champs), écarts de schéma vs `admins[]` / `retentionDays` / `lastVerifiedDate`, et données à normaliser avant admission.

## Corrections de revue

- CI `nimble examples` : indentation de la boucle `for exFile` rétablie.
- `verify` compare le constat entier (verdict, observé, seuil, chemin, emplacement, empreinte, motif si indéterminé) + identité/version/`asOfDate` du référentiel.
- `run` / `resume` / `verify` partagent `readAuthorizedCorpusFile` (Deep) via `nimred_audit/io`.
- Résolution unique du référentiel (`resolveEffectiveReference` ← `reference.json` admis) ; l’effectif est persisté dans le checkpoint (`effective_reference`). Un changement à la reprise réouvre les évaluations avant publication du rapport.
- Toute commande dont `independentVerification.passed` est `false` sort en code non nul (recette CLI 5b/5c).
