# Audit fonctionnel — jobs

| Champ | Valeur |
|---|---|
| SHA | `2c8972af2daab88616e9e2a824a171e227248229` |
| Contrat | `docs/contracts/background_jobs.md` |
| Verdict | **conforme** |

## Critères vérifiés

1. Job enqueued / running avant arrêt : restore → `bjsQueued` / `bjsInterrupted` ; **jamais** d’auto-start ; reprise explicite `tryMarkRunning` **une seule fois**.
2. Isolation inter-sessions (`getJobForSession` / `cancelJob`).
3. Approbation expirée : `approveRequest` refuse ; `consumeToken` sur jeton expiré → `false` (n’autorise jamais).

## Commandes

```bash
nim c -r --path:src -o:build/tests/test_background_job_resume_after_restart \
  tests/test_background_job_resume_after_restart.nim
# EXIT:0

nim c -r --path:src -o:build/tests/test_background_jobs_session \
  tests/test_background_jobs_session.nim
# EXIT:0

nim c -r --path:src -o:build/audit-fonctionnel/bin/repro_jobs_expiry \
  build/audit-fonctionnel/repro_jobs_expiry.nim
```

## Sorties (extrait)

```
[Suite] Background job resume after restart
EXIT:0

[Suite] Background jobs session lecture
EXIT:0

=== resume-after-restart-exactly-once ===
PASS interrupted→running once; second tryMarkRunning refused
=== expired-approval-never-authorizes ===
PASS expired ApprovalRequest cannot be approved (status=apsExpired)
PASS expired ApprovalToken consumeToken=false (never authorizes)
ALL JOBS REPRO PASS
EXIT:0
```

## Contrats

- « restore never auto-starts » / « Second `tryMarkRunning` while already running fails » — `docs/contracts/background_jobs.md`.
- « Approval tokens are one-shot (`consumeToken`) » — même contrat ; expiration mesurée via `jobs/approval.nim` (`apsExpired`, `consumeToken` false si `now > expiresAt`).
