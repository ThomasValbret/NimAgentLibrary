# Audit fonctionnel — delegation/subagent

| Champ | Valeur |
|---|---|
| SHA | `2c8972af2daab88616e9e2a824a171e227248229` |
| Contrat | `docs/contracts/delegation.md` |
| Verdict | **conforme** |

## Critères vérifiés

1. Réponse bornée via dispatch hôte (`newSubagent` + `installTool`) : reply UTF-8 tronquée (`replyBytes`), statut/`truncated`/`totalBytes` exposés.
2. Usage / modèle attribué au bon sous-agent (fixtures `main` / `specialist` / `smaller` ; observations enfant vs parent).
3. Dépassement de portée privée → échec fermé (preuves hors scope absentes du prompt enfant ; override modèle via args outil refusé ; `parent_scope_denied` / outils write refusés dans `test_bounded_delegation`).

## Commandes

```bash
nim c -r --path:src -o:build/tests/test_bounded_delegation \
  tests/test_bounded_delegation.nim
# EXIT:0

nim c -r --path:src -o:build/audit-fonctionnel/bin/subagent_consumer \
  tests/consumers/wave2/subagent.nim
# EXIT:0
```

## Sorties (extrait)

```
[Suite] Bounded optional delegation
EXIT:0

PASS subagent constructor, governed host dialogue, bounded UTF-8 reply, cancellation and durable reopen
EXIT:0
```
