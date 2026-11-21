# Post V3-R1 — chaîne de production et qualification API

Date : 2026-11-19. Base main contrôlée :
`1ed44fc3449c4550b9cecf26db89c12ed06379b5`. Branche : `postv3/api-chain`.
Worktree : `/tmp/nimagent-postv3-20261119/I`. PR :
https://github.com/ThomasValbret/NimAgentLibrary/pull/17

**HEAD candidat à fusionner** : `6603911be912b100e1dfd7bade15b8cd94faae00`
(documentation seule après l’essai). **Paquet sous essai API** :
`c96da7ebc412a24bd2802373381fb26f00abe60d`. Le delta HEAD − essai ne touche
que `docs/qa/postv3_api_chain_delivery.md` : **aucun impact comportemental**
sur les scénarios A-main / A-r1-reserve / mémoire 60→45. Chaque preuve reste
liée au SHA du paquet exécuté (`c96da7e…`).

Campagne OpenAI temporaire (enveloppe Quentin, 3 EUR / 24 h) : **12 POST**,
≈ **0,003 EUR** estimés. A-main : `rsPartial` en HTTPS direct puis **PASS**
via proxy de journalisation. Variante réservée : **FAIL modèle** (chaîne SDK
OK). Mémoire 60→45 : **PASS** interprocessus. Cas historique label/URI
V3-R1 : **non rejoué**. Clôture sans nouvelle inférence. Fusion bloquée tant
que Actions n’assigne pas de runner.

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

## Campagne API temporaire (autorisation Quentin)

- Enveloppe : **3 EUR / 24 h**, OpenAI direct (OpenRouter hors campagne).
- Modèle figé : `gpt-4o-mini`, `OPENAI_BASE_URL=https://api.openai.com/v1`.
- **Paquet exécuté** : `c96da7ebc412a24bd2802373381fb26f00abe60d` (preuves liées à ce SHA).
- Preuves privées : `/opt/NimAgentLibrary-qualification/20261119-postv3-api/R/`
  (clé en mode 600 hors git ; non reproduite). Clôture **sans nouvelle inférence**.

| Scénario | Verdict | POST | Preuve (SHA paquet `c96da7e…`) | Notes |
|---|---|---:|---|---|
| A-main (HTTPS direct) | `rsPartial` | (hors proxy) | `R/A-main.stdout` | Pas d’édition ; wire HTTPS brut non capturé |
| A-main (via proxy) | **PASS** | 4 | `R/A-main2.stdout` + `R/http.jsonl` | workRead → workEdit → workCommand verify → rapport ; vérificateur indépendant OK |
| A-r1-reserve | **FAIL modèle** | 4 | `R/A-r1-reserve.stdout` + `R/http.jsonl` | Chaîne SDK OK ; formule exponentielle non trouvée |
| Mémoire 60→45 (`example_usage_revision`) | **PASS** | 2 | `R/MEM2-*.stdout` + `R/http.jsonl` | observe 60 ; enfant+parent → 45 ; reprise interprocessus |

- Tokens journalisés (proxy) : 12 531 in / 1 385 out ; estimation conservatrice **≈ 0,003 EUR** (≪ 3 EUR) ; **12 POST** au total.
- Critères historiques V3-R1 label/URI `Revision: 1` sur recovery-objective : **non rejoués**.
- Solde Ollama : non utilisé.

## CI Actions

Point de reprise : run
[44494337967](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44494337967)
(`6603911…`, `pull_request`, job `test (2.4.0)`, labels `ubuntu-22.04`,
`runner_id: 0`, `steps: []`, durée facturable **0 ms**).

| Run | SHA | Labels | runner_id | Verdict |
|---|---|---|---:|---|
| [44494337967](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44494337967) | `6603911` | ubuntu-22.04 | 0 | échec immédiat |
| [44487963364](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44487963364) | `e1507ae` | ubuntu-latest | 0 | idem (avant pin) |
| [44356120424](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44356120424) (main post-#16) | `1ed44fc` | ubuntu-latest | 0 | **première coupure** 2026-11-18T17:12Z |
| [44339900527](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44339900527) (dernier vert) | `4703a83` | ubuntu-latest | 1000000062 | succès, 22 steps |

Diff YAML vs dernier vert : uniquement `workflow_dispatch:` et un pin
`ubuntu-22.04` (diagnostic). Les échecs avec `ubuntu-latest` **avant** ce pin
montrent que le label n’est **pas** la cause. Permissions Actions du dépôt :
activées (`allowed_actions: all`). Runners self-hosted du dépôt : **0**.
Annotations check-run : **403** (jeton). `workflow_dispatch` : **403**
« Resource not accessible by personal access token » — caractérise les droits
du jeton pour le déclenchement manuel, pas le YAML.

**Cause établie (classe)** : aucune affectation de runner GitHub-hosted depuis
le push main `1ed44fc` (2026-11-18 ~17:12Z). Pas d’échec d’étape applicative.
Cause facturable probable (minutes / plafond de dépenses / billing compte) :
**inaccessible** au jeton (`users/…/settings/billing/actions` → 403). Protection
de branche `main` : API 403 « Upgrade to GitHub Pro… » (dépôt privé).

**Action administrateur du dépôt (ThomasValbret)** :

1. Ouvrir **https://github.com/settings/billing** (ou Billing and plans du
   compte propriétaire) → section **Actions** : vérifier minutes restantes et
   **Spending limit** (souvent 0 $ après crédits → jobs refusés sans runner).
2. Si le plafond est 0 ou les minutes privées épuisées : relever le spending
   limit Actions **ou** attendre le reset mensuel **ou** rendre le dépôt
   public le temps du contrôle.
3. Relancer CI sur `6603911…` (Actions → CI → Run workflow, ou re-run du run
   `44494337967`) avec un compte/jeton ayant le droit `actions: write`
   (fine-grained) / scope `workflow`.
4. Optionnel pour le jeton d’agent : accorder aussi `checks: read` (annotations).

Dès qu’un runner est assigné et que la suite passe : fusionner `#17` selon les
protections du dépôt ; pas de nouvelle campagne API pour cette clôture.

## SHA candidat et contrôles locaux

- HEAD documentation : `6603911be912b100e1dfd7bade15b8cd94faae00`
- Paquet API qualifié : `c96da7ebc412a24bd2802373381fb26f00abe60d`
- `tests/postv3_api_provider_acceptance.py` : 12/12 cas, 0 appel réseau/modèle
- `tests/wave3_acceptance.py` : 6/6 fixtures + compile-only openai repair/revision
- `tests/test_work_tools.nim` : examinedPaths OK

## Suite post-fusion (réparation observable)

Voir [postv3_repair_outcome.md](postv3_repair_outcome.md) : mécanisme d’arrêt =
`finish_reason=length` sur `workEdit` incomplet ; proxy facultatif (succès HTTPS
direct sans température explicite). Effet température = hypothèse (révisions
distinctes). Verdict `verified` seulement après edit puis verify couvrant la
dernière révision. PR #18.

## Appels et coûts

Essais payants OpenAI : **12 POST journalisés**, ≈ **0,003 EUR** estimés.
Inférences Ollama : **0**. Clé temporaire hors dépôt — révocation à l’échéance
par le détenteur du projet OpenAI (Quentin) ; pas d’API de révocation avec la
clé projet seule.
