# NimRed Audit Pilot — Rapport

- **Task**: `task_1794386790098_1`
- **Session**: `nimred_audit_nominal`
- **Entrée**: `/tmp/nimred_audit_regen2/input`
- **Référentiel**: `org_security_baseline` @ `2026-11-11`
- **asOfDate**: `2026-11-11`

## Constats

### `admin_mfa_required` — **non_conforme**
- Observé: `false`
- Seuil: `true`
- Source: `exports/iam_admins.json`
- Emplacement: `admins[1].mfaEnabled`
- Empreinte: `f7c4bb06e5e4d698`
- Motif: Compte administrateur 'admin-2' sans MFA alors que le référentiel l'exige.

### `log_retention_days` — **conforme**
- Observé: `120`
- Seuil: `90 days`
- Source: `exports/logging_policy.json`
- Emplacement: `retentionDays`
- Empreinte: `d39c920192106fe6`
- Motif: Rétention 120 j respecte le seuil 90 j.

### `backup_last_verified` — **indetermine**
- Observé: ``
- Seuil: `lastVerifiedDate within 7 days of 2026-11-11`
- Source: `exports/backup_status.json`
- Emplacement: `lastVerifiedDate`
- Empreinte: `507d2414ef7b7b7d`
- Motif: Date de dernière sauvegarde vérifiée absente.

## Empreintes des sources

- `exports/iam_admins.json` → `f7c4bb06e5e4d698`
- `exports/logging_policy.json` → `d39c920192106fe6`
- `exports/backup_status.json` → `507d2414ef7b7b7d`
