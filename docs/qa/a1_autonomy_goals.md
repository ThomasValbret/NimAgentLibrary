# Reçu Lot A1 — autonomie par objectifs

## Base et isolation

- Base figée : `c59e0a1c11d9d7e5f597bde41c8200763fc98169`
- SHA testé : `644e08aa717b39fdc5f9eb8473d1ba28163beca4`
- Branche : `feat/autonomy-goals-v0`
- Worktree : `/tmp/nimagent-a1-20261119/W` (état propre au moment de la CI)
- PR #18 `postv3/repair-outcome` : ouverte, non modifiée
- CI GitHub-hosted : non attendue (`runner_id=0`) ; recette indépendante ci-dessous

## CI externe (PASS)

Commande : `bash scripts/qa/ci_external.sh`  
14/14 étapes PASS (toolchain 2.4.0, `git diff --check`, suites A1/procédures/SDK,
exemples, profils offline/standard/openai, archive+consommateur isolé, absence
d’URL fournisseur dans les fixtures). Artefacts locaux non versionnés sous
`build/ci-external/`.

## Limite

Les scénarios déterministes (fournisseurs simulés, outils inertes) ne mesurent pas
la qualité d’un LLM réel.

## Recette CI externe

```bash
export PATH="/root/.choosenim/toolchains/nim-2.4.0/bin:$PATH"
bash scripts/qa/ci_external.sh
# reçus : build/ci-external/summary.md et receipt.jsonl
```

## Scénarios couverts (`tests/test_autonomy_goals.nim`)

Agent simple, multi-étapes, contradiction, outil refusé, preuve périmée, objectif
non atteint (réponse non vérifiée), limite de révision, redémarrage durable, deux
objectifs, annulation, compatibilité `runSync`, comparaison d’appels, mandat
système sans hausse de permissions.
