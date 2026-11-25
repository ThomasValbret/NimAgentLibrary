# Recette — homogénéité runtime / composition / observation

| Champ | Valeur |
| --- | --- |
| Base | `8c3de09532c7e42eee54efa9d7da710cb9319d09` (main après clôture #36) |
| Code qualifié | `60b55f8f456aa4c3ac52164591263b51c156d753` |
| Tête publiée (reçu/docs) | `820f6b1936262923d8dbc5daed268a17acf1c01e` |
| Branche | `feat/runtime-composition-events` |
| Recette | `bash scripts/qa/integration_ci.sh` → PASS isolation…a2 ; live SKIPPED |
| Suite | `test_runtime_composition` 14 OK (A–I + alias) dans exhaustive |
| Consommateurs installés | `generalist`, `file_worker` exit 0 (sans `--path:src`) |

Machine : [runtime_composition_ci.json](runtime_composition_ci.json).  
Matrice : [runtime_composition_matrix.md](runtime_composition_matrix.md).  
Note API : [../runtime_composition.md](../runtime_composition.md).

## Défaut reproduit puis corrigé

`runResult(..., onChunk=...)` forçait `emStream` (ReAct streamé) même si
`executionMode == emPlanAndExecute`. Corrigé : `onChunk` active seulement la
transmission progressive ; l’organisation reste celle de l’agent.

## Limites restantes

Chronos bufferise le corps SSE ; réception progressive qualifiée sur HTTP
standard. Pas de budget d’appel fournisseur réel dans ce lot.
