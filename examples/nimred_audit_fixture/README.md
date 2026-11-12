# NimRed Audit Pilot — dossier d’exemple

## Format du dossier d’entrée (lecture seule)

```
input/
  manifest.json      # fichiers admis + rôles
  reference.json     # seuils versionnés
  exports/
    iam_admins.json
    logging_policy.json
    backup_status.json
```

Le programme n’ouvre que les chemins listés dans `manifest.json`.
Le référentiel fournit les seuils (MFA admin, rétention min, âge max sauvegarde, `asOfDate`).
Les résultats vont dans un `runDir` séparé (`findings.json`, `report.md`, journal, checkpoint).

## Critères de recette

| # | Scénario | Attendu |
|---|----------|---------|
| 1 | Fixture nominale | MFA=`non_conforme`, rétention=`conforme`, backup=`indetermine` ; `verify` OK |
| 2 | Export corrigé | MFA et backup passent à `conforme` ; empreintes des sources concernées changent |
| 3 | Reprise | Stop après 1er constat, resume ; rapport = exécution continue ; mutation source → pas de constat périmé |
| 4 | Verify négatif | Modifier une source après rapport → `verify` échoue avec motif d’empreinte |

## Commandes

```bash
nim c -d:release -d:nimagentNoNetwork -u:ssl --path:src \
  -o:build/examples/nimred_audit_cli examples/nimred_audit_cli.nim

./build/examples/nimred_audit_cli --init-fixture=./tmp/audit_demo --variant=nominal --run
./build/examples/nimred_audit_cli --config=./tmp/audit_demo/audit_task_config.json --verify
```

Pour une préparation manuelle (exports au schéma étranger, sans `--init-fixture`),
suivre `RECETTE.md` § « Préparation manuelle ».
