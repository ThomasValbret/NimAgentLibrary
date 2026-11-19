# Post V3-R1 — chaîne de production et modèle API prévu

Date : 2026-11-19. Base main contrôlée :
`1ed44fc3449c4550b9cecf26db89c12ed06379b5`. Branche : `postv3/api-chain`.
Worktree : `/tmp/nimagent-postv3-20261119/I`. PR :
https://github.com/ThomasValbret/NimAgentLibrary/pull/17

Les résultats historiques sous `llama3.2` restent attachés à leurs SHA. La
réparation complète et la révision mémoire 60→45 restent **non qualifiées sur
API** jusqu’à exécution réelle autorisée.

## Causes établies (traces reprises)

| Échec | Première divergence | Classification | Preuve |
|---|---|---|---|
| Vague 3 A | `maxResults` chaîne | Contrat d’outil, corrigé V3-R1 | `v3r1_delivery.md` |
| V3-R1 A (POST 19/21) | Recherche OK sans chemins examinés | Retour d’outil incomplet → `examinedPaths` | `wire.jsonl` `6eec261b…` / `4b2319a7…` |
| V3-R1 mémoire POST 22 | Faits présents, label inventé | Modèle local | req `98239c4a…` |

## Corrections structurelles

1. **`workSearch.examinedPaths`** — chemins autorisés réellement ouverts.
2. **`localCalibratedContextRequest`** + `examples/example_local_calibrated.nim`
   — sous-tâches locales bornées seulement.
3. **Parcours complets = API explicite** (`examples/journey_api_provider.nim`,
   exemples repair/revision, `wave3_real/common.nim`) :
   - exige `NIMAGENT_CAMPAIGN_PROVIDER=openai|api`
   - exige `OPENAI_API_KEY` et `NIMAGENT_API_MODEL` (pas de `gpt-4o-mini` implicite)
   - `OPENAI_BASE_URL` cohérent (défaut `https://api.openai.com/v1`)
   - refuse `local`/`ollama`, OpenRouter (campagne/endpoint/leftover)
   - erreur lisible **avant** tout appel réseau
4. `wave3_real --run-local` figé aux archives historiques
   (`NIMAGENT_ALLOW_HISTORICAL_OLLAMA=1`) ; compilation consommateurs en profil
   `openai`.

## Vérifications sans inférence payante

Suite installée `tests/postv3_api_provider_acceptance.py` (paquet déplacé) :

- configuration absente / modèle absent / clé absente
- profil local ou ollama sur parcours complet
- OpenRouter campagne, endpoint, leftover incohérent
- URL invalide
- configuration API explicite acceptée (`http://127.0.0.1:9/v1`, construction seule)
- `examinedPaths` présent dans le paquet installé
- contexte local calibré OK hors API

Également : `test_work_tools`, `test_context_selection_api`, `wave3_acceptance`
(fixture) et `wave3_verify.py self-test`.

## Accès API — préparation (hors OpenRouter)

- **Accessible hors dépôt** : `OPENAI_API_KEY` (hôte). OpenRouter **hors campagne**
  sauf nouvelle autorisation explicite de Quentin.
- **Modèle proposé** (outils natifs) : un id OpenAI avec function calling, p.ex.
  `gpt-4o-mini` ou supérieur, figé dans `NIMAGENT_API_MODEL` avant lancement —
  **aucun défaut implicite dans le code**.
- **Plafond proposé** pour la prochaine campagne API (à confirmer) :
  - réparation principale : ≤ 8 POST
  - variante réservée : ≤ 8 POST
  - révision mémoire 60→45 : ≤ 4 POST
  - total proposé : ≤ 20 POST et plafond monétaire à fixer par Quentin avant émission
- Solde Ollama : **ne finance aucun** de ces essais.

## CI Actions

| Run | SHA | Symptôme |
|---|---|---|
| [44487550423](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44487550423) | `bd4e7e7` | `runner_id: 0`, `steps: []`, 3 s |
| [44487731125](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44487731125) | `d27b640` | idem |
| [44487963364](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44487963364) | `e1507ae` | idem |
| [44356120424](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44356120424) (main #16) | `1ed44fc` | même classe |

Workflow candidat **identique** au dernier main vert `4703a83` /
[44339900527](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44339900527)
(hors pin `ubuntu-22.04` + `workflow_dispatch` ajoutés pour diagnostic). Annotations
check-run : jeton **403**. Rerun : *« run cannot be rerun; its workflow file may be
broken »* (message trompeur quand aucun runner n’est assigné).

**Cause ouverte** : affectation de runner GitHub (quota/billing/pool), pas un
échec d’étape du YAML. **Action côté dépôt** : vérifier
Settings → Billing → Actions minutes, et Actions → Runners ; relancer le workflow
(`workflow_dispatch` ou nouveau push) dès qu’un runner `ubuntu-22.04` est
disponible. Fusion structurelle dès CI verte ; qualification API séparée.

## SHA candidat et contrôles locaux

- SHA : `bdfe52bee99d23f96f7963694d221cc3b1b38073`
- `tests/postv3_api_provider_acceptance.py` : 12/12 cas, 0 appel réseau/modèle
- `tests/wave3_acceptance.py` : 6/6 fixtures + compile-only openai repair/revision
- `tests/test_work_tools.nim` : examinedPaths OK

## Appels et coûts

Nouveaux essais payants : **0**. Inférences Ollama ajoutées : **0**.
