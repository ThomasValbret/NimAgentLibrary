# Audit fonctionnel — mission_trace

| Champ | Valeur |
|---|---|
| SHA | `2c8972af2daab88616e9e2a824a171e227248229` |
| Contrat | `docs/contracts/mission_trace.md` |
| Verdict | **conforme** |

## Critères vérifiés

1. Rejeu déterministe (`replayMissionTraceJson`) : mêmes entrées → même décision / findings ; jamais d’exécution d’outils ni promotion.
2. Comparaison documentée (`compareMissionTracesJson`) : booléens de sécurité en tri-état `absent`/`false`/`true` ; régressions détectées.
3. Export JSON diagnostique canonique : défaut `demMetadata` / `projectMissionTraceFromJournal` **sans** prompt ni arguments d’outil (marqueurs absents).

## Commandes

```bash
nim c -r --path:src -o:build/tests/test_mission_trace_replay \
  tests/test_mission_trace_replay.nim
nim c -r --path:src -o:build/tests/test_mission_trace_compare_regressions \
  tests/test_mission_trace_compare_regressions.nim
nim c -r --path:src -o:build/tests/test_trace_export_redaction \
  tests/test_trace_export_redaction.nim
nim c -r --path:src -o:build/tests/test_diagnostic_export_privacy \
  tests/test_diagnostic_export_privacy.nim
nim c -r --path:src -o:build/audit-fonctionnel/bin/repro_mission_export \
  build/audit-fonctionnel/repro_mission_export.nim
```

## Sorties (extrait)

```
[Suite] Mission Trace Replay / offline validator
EXIT:0
[Suite] Mission Trace Compare Regressions
EXIT:0
[Suite] Trace Export Redaction
EXIT:0
[Suite] Diagnostic export privacy
EXIT:0

PASS default demMetadata / projectMissionTraceFromJournal omits prompt+args
PASS compareMissionTracesJson + replayMissionTraceJson deterministic
ALL MISSION_TRACE EXPORT REPRO PASS
EXIT:0
```
