# Consommateurs — composition runtime

Programmes hors dépôt source une fois le paquet installé (`nimble install -y`
depuis la branche). Imports publics uniquement.

| Programme | Démonstration |
| --- | --- |
| `generalist.nim` | PlanAndExecute + observe + fragments, résultat typé, procédure offline |
| `file_worker.nim` | workRead/workEdit, contrôles de révision, événements, réouverture |

Compiler avec le paquet installé (pas `--path:src`) :

```bash
nim c -d:ssl -r tests/consumers/runtime_composition/generalist.nim
nim c -d:ssl -r tests/consumers/runtime_composition/file_worker.nim
```
