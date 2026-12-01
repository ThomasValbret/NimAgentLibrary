# Audit fonctionnel — adaptation/suitability

| Champ | Valeur |
|---|---|
| SHA | `2c8972af2daab88616e9e2a824a171e227248229` |
| Sources | `src/nimagent/adaptation/suitability.nim`, `docs/sdk_capabilities.md` (aptitude modèle) |
| Verdict | **conforme** (+ recommandation, non implémentée) |

## Critères vérifiés

| Scénario | Résultat mesuré |
|---|---|
| `requireToolCalling` + `toolCalling` **non déclaré** | **allow** (défaut permissif) |
| `requireToolCalling` + déclaré `"false"` | refuse `tool_calling` |
| `unsupervisedJobs` + non déclaré | refuse `unsupervised_jobs` |
| `unsupervisedJobs` + déclaré `"true"` (sans tested) | **allow** (règle actuelle : `tool == "true"` suffit) |
| `unsupervisedJobs` + tested `"true"` / `"false"` | allow / refuse |

## Commandes

```bash
nim c -r --path:src -o:build/audit-fonctionnel/bin/repro_suitability \
  build/audit-fonctionnel/repro_suitability.nim
# EXIT:0

# Recette offline (fixture git sample.txt)
nim c -r --path:src -o:build/audit-fonctionnel/bin/accept_behavior_switch \
  tests/accept_behavior_switch.nim /tmp/corrective-seed-…
# EXIT:0 — inclut « PASS suitability preflight rejects unfit tool-calling… »
```

## Sorties (extrait)

```
PASS requireToolCalling + undeclared toolCalling → allow (permissive)
PASS requireToolCalling + declared false → refuse
PASS unsupervisedJobs + undeclared → refuse
PASS unsupervisedJobs + declared true (no tested) → allow (current rule)
PASS unsupervisedJobs + tested true → allow
PASS unsupervisedJobs + tested false → refuse
ALL SUITABILITY REPRO PASS
NOTE: optional strict fail-closed for undeclared requireToolCalling is NOT implemented; recommendation only.

PASS suitability preflight rejects unfit tool-calling and undersized context
EXIT:0
```

## Recommandation (sans implémenter)

Pour les usages **non supervisés** / jobs d’arrière-plan, exposer un mode strict optionnel fail-closed où `requireToolCalling` refuse aussi l’absence de déclaration (au lieu de laisser passer pour qualification hôte). Garder le défaut permissif actuel pour la sélection interactive / qualification manuelle, afin de ne pas casser les profils partiels. Ne pas fusionner `unsupervisedJobs` avec ce mode : `unsupervisedJobs` exige déjà tested/déclaré vrai.
