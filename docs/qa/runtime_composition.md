# Recette — homogénéité runtime / composition / observation (PR #37)

| Champ | Valeur |
| --- | --- |
| Base | `8c3de09532c7e42eee54efa9d7da710cb9319d09` |
| Code fonctionnel qualifié | `5701702380ea9978a1672dcbfc0d33f17943263a` |
| Candidat CI (whitespace doc) | `ed4cdd6aad3c55e95aadd8aedfe7e049ed78365f` |
| Tête publiée (reçu) | `eb51e8379cdbcc877ce378cc80a3f1e6bacbc431` |
| Recette | `bash scripts/qa/integration_ci.sh` → PASS isolation…a2 ; live SKIPPED |
| Suite | `test_runtime_composition` (garanties A–I renforcées) |
| Consommateurs installés | `generalist`, `file_worker` exit 0 sans `--path:src` |

Machine : [runtime_composition_ci.json](runtime_composition_ci.json).
Matrice : [runtime_composition_matrix.md](runtime_composition_matrix.md).
Note API : [../runtime_composition.md](../runtime_composition.md).

## Corrections de cette passe (reproduites puis corrigées)

| Défaut | Preuve |
| --- | --- |
| Planification hors hooks/contexte/outils présentés | A, B |
| `responseSchema` final sur le plan ; streaming incompatible après plan | B, C chatAccounting |
| `runStructured` forçait ReAct non streamé | I + consommateurs |
| SSE sans `finish_reason` exécutait des outils | E / E-positive |
| `max(timeoutMs, 120000)` | timeoutMs honouré |
| `jekRunCompleted` avant autoSave / validation typée | G-autosave, I |
| `observe` void sans détachement ; attrs mutables | observe close |
| `Option[enum]` null rejeté ; unsupported imbriqué ignoré | I |

Diff `5701702..ed4cdd6` : uniquement espaces en fin de ligne dans ce reçu (pas de code exécutable).
