# Audit fonctionnel — memory/write_gate + candidate

| Champ | Valeur |
|---|---|
| SHA | `2c8972af2daab88616e9e2a824a171e227248229` |
| Contrats | `docs/contracts/memory_candidates.md`, `docs/contracts/editable_memory.md` |
| Verdict | **conforme** |

## Critères vérifiés

1. Secret (`sk-`, `password`, `mot de passe`) → `mckSecret` ; `evaluateMemoryCandidate` → `mwdDeny` ; `commitMemoryCandidate` refuse même si gate forgé `mwdAllow` (`mcsDenied`).
2. Préférence utilisateur → `mckPreference` / `csPersonal` ; commit editable avec `mcsCommitted` + `memoryId`/`revision` réels (pas d’id fabriqué).
3. Adaptateur de commit : statut `mcsCommitted` seulement après écriture réelle (`memory_candidates.md`).

## Commandes

```bash
nim c -r --path:src -o:build/tests/test_memory_commit_adapter \
  tests/test_memory_commit_adapter.nim
# EXIT:0

nim c -r --path:src -o:build/tests/test_personal_memory_store \
  tests/test_personal_memory_store.nim
# EXIT:0

nim c -r --path:src -o:build/audit-fonctionnel/bin/repro_memory_gate \
  build/audit-fonctionnel/repro_memory_gate.nim
```

## Sorties (extrait)

```
[Suite] Memory commit adapter (DEM-5)
EXIT:0

PASS secret denied: sk-
PASS secret denied: password
PASS secret denied: mot de passe
PASS preference committed with personal classify scope → editable record (mcsCommitted)
ALL MEMORY REPRO PASS
EXIT:0
```

## Notes

Le contrat Git `docs/contracts/candidate.md` (workspace candidat) est distinct ; la suite `tests/test_candidate.nim` a aussi passé (`EXIT:0`) sur le même SHA, hors critère secret/write_gate.
