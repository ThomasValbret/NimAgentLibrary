# Recette — NimRed Audit Pilot

**SHA documenté:** `703e453c752a5f15cb65bb6e5ef0cad888f7d407` (`origin/main`)
**Nim:** 2.4.0 · profil Autonomous No-SQL · `-d:nimagentNoNetwork -u:ssl`

## Compilation

```bash
mkdir -p build/examples
nim c -d:release -d:nimagentNoNetwork -u:ssl --path:src \
  -o:build/examples/nimred_audit_cli examples/nimred_audit_cli.nim
```

## Dossier d’entrée (lecture seule) et `runDir` séparé

```
<inputDir>/
  manifest.json
  reference.json
  exports/…          # uniquement les chemins listés dans le manifeste
<runDir>/            # distinct de <inputDir> : findings.json, report.md, checkpoint
audit_task_config.json
```

`audit_task_config.json` minimal (référentiel via fichier, sans bloc embarqué) :

```json
{
  "sessionId": "nimred_operator",
  "goal": "Audit configuration exports against an explicit reference.",
  "inputDir": "/chemin/absolu/input",
  "runDir": "/chemin/absolu/run",
  "budgetMaxSteps": 32,
  "budgetMaxToolCalls": 24
}
```

## Préparation manuelle (sans `--init-fixture`)

Utilisez ce parcours quand les exports d’origine n’utilisent pas les noms NimRed.
Gardez les originaux, les exports préparés et les rapports **hors Git**.

### Champs attendus après conversion

| Rôle manifeste | Fichier typique | Champs lus par le pilote |
|---|---|---|
| `iam_admins` | `exports/iam_admins.json` | `admins[]` avec `mfaEnabled` (booléen) ; `id`/`username` pour le motif |
| `logging_policy` | `exports/logging_policy.json` | `retentionDays` (entier) |
| `backup_status` | `exports/backup_status.json` | `lastVerifiedDate` (`YYYY-MM-DD`) |

### Exemple de mapping (schéma étranger → NimRed)

| Source (exemple) | Transformation | Cible NimRed | Ne pas faire |
|---|---|---|---|
| `privileged_users[].login` | copie | `admins[].id` / `username` | — |
| `privileged_users[].two_factor` (`yes`/`no`) | booléen | `admins[].mfaEnabled` | inventer une valeur absente |
| `log_keep_days` | copie | `retentionDays` | — |
| `job_completed_on` (exécution) | **ignorer** | — | la substituer à `lastVerifiedDate` |
| (aucune date de vérification) | laisser absent | `lastVerifiedDate` omis | fabriquer une date |

Une donnée absente reste absente. La date d’exécution d’une sauvegarde ne remplace pas la date de sa vérification.

### Référentiel (`reference.json`)

Objet JSON explicite : `referenceId`, `referenceVersion` (chaînes non vides),
`adminMfaRequired` (booléen, `false` valide), `logRetentionDaysMin` et
`backupMaxAgeDays` (entiers ≥ 0), `asOfDate` calendaire exacte `YYYY-MM-DD`.

Un fichier `reference.json` valide a priorité sur le référentiel embarqué. Si le fichier existe mais est invalide, le pilote refuse l’entrée, même avec un référentiel embarqué valide. Le pilote utilise ce dernier uniquement en l’absence du fichier. La sauvegarde et la relecture de la configuration conservent ce référentiel.

À la reprise, modifier un seuil impose de réévaluer le constat concerné, même à `referenceId` et `referenceVersion` identiques. Le cas 5b vérifie qu’une rétention observée de 120 jours passe de conforme à non conforme lorsque le seuil passe de 90 à 180 jours. Les cas 5e1, 5e2 et 9 couvrent le refus du fichier invalide, la priorité, le repli et la sérialisation. [Tests de la recette](../../tests/test_nimred_audit_pilot.nim)

### Avant `--run` : noter le verdict attendu

Pour chaque contrôle : valeur observée, seuil, emplacement de la preuve, verdict
(`conforme` / `non_conforme` / `indetermine`).

## Commandes opérateur

```bash
BIN=./build/examples/nimred_audit_cli
AUDIT_CONFIG=/chemin/absolu/audit_task_config.json

# Processus 1 — exécution
"$BIN" --config="$AUDIT_CONFIG" --run

# Processus 2 — vérification indépendante (mêmes entrées)
"$BIN" --config="$AUDIT_CONFIG" --verify
```

### Vérification sur une copie du dossier

1. Copier `<inputDir>`, `<runDir>` (au moins `findings.json`) et la config.
2. Réécrire `inputDir` / `runDir` dans la config copiée.
3. Relancer `--verify` (même machine ou seconde machine).
4. Modifier uniquement une preuve de la copie (ex. `retentionDays`) puis `--verify` :
   attendre `passed: false` et un code de sortie non nul.

## Fixture rapide (développement)

```bash
./build/examples/nimred_audit_cli --init-fixture=./tmp/audit_demo --variant=nominal --run
./build/examples/nimred_audit_cli --config=./tmp/audit_demo/audit_task_config.json --verify
```

## Résultats fixture (régression)

| Scénario | Résultat |
|----------|----------|
| 1. Nominale | MFA=`non_conforme`, rétention=`conforme`, backup=`indetermine` ; `verify` OK |
| 2. Avant/après correction | MFA et backup passent à `conforme` ; empreintes IAM/backup changent |
| 3. Reprise + mutation | Stop après 1er constat, resume ; MFA recalculé |
| 3b. Reprise propre | Identique à une exécution continue |
| 4 / 5c / 5d. Verify négatif | Preuve ou constat altéré → `passed: false`, exit ≠ 0 |
| 5b. Resume seuil 90→180 | Rétention 120 j → `non_conforme` / `180 days` |
| 5e0. `reference.json` `{}` | Rejet explicite, pas de rapport validé |

## Essai sur dossier réel

**EN ATTENTE D’EXPORTS AUTORISÉS ET ANONYMISÉS.**
Procédure : suivi de la section « Préparation manuelle », puis run / verify / copie / tamper ci-dessus.

## Corrections de revue (contrat)

- `run` / `resume` / `verify` partagent le lecteur borné Deep.
- Référentiel : champs explicites ; `{}` rejeté ; `asOfDate` = `YYYY-MM-DD` strict.
- MFA facultative (`adminMfaRequired: false`) → constat `conforme` avec état mixte (`1/2 comptes sous MFA`).
- `independentVerification.passed == false` → code de sortie non nul.
