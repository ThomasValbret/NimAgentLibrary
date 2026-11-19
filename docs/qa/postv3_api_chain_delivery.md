# Post V3-R1 — chaîne de production et modèle API prévu

Date : 2026-11-19. Base main contrôlée :
`1ed44fc3449c4550b9cecf26db89c12ed06379b5` (après PR #14/`116d38b` et clôture
V3-R1 PR #15/#16). Branche candidat : `postv3/api-chain`. Worktree isolé :
`/tmp/nimagent-postv3-20261119/I`. Les résultats historiques sous `llama3.2`
restent attachés à leurs SHA, configurations et scénarios ; ils ne sont pas
aggrégés comme qualification du modèle API prévu.

## Causes établies (traces)

| Échec | Première divergence | Classification | Preuve |
|---|---|---|---|
| Vague 3 A (2 cas) | `workSearch(..., maxResults="…")` refusé (type chaîne) | Défaut de contrat d’outil **corrigé en V3-R1** ; le message d’erreur était présent au tour suivant | `docs/qa/v3r1_delivery.md` ; diagnostic privé `…/v3r1/R/diagnostic-A.md` |
| V3-R1 A principal (POST 18–19) | Recherche valide, `hits=[]`, `filesExamined=3` **sans chemins** ; le modèle invente ensuite un `workEdit` en texte libre (non exécuté) | Information **absente du retour d’outil** (chemins examinés) + limite de poursuite du modèle local | `wire.jsonl` req `6eec261b…` outil `{"hits":[],"filesExamined":3,…}` ; réponse texte avec JSON non natif |
| V3-R1 A réservé (POST 20–21) | Hit README seulement ; source `project/…` jamais lue ; texte libre simulant `workCommand` | Même lacune de projection des chemins ouverts + choix/poursuite modèle | `wire.jsonl` req `4b2319a7…` ; hit README + prose |
| V3-R1 mémoire (POST 22) | Faits transmis : URI, SHA, `Revision: 1.`, `60 seconds.` ; le modèle invente le label `20261118-v3r1` | Information **présente mais mal exploitée** (modèle) ; gate correct | Fragment dans req `98239c4a…` ; `post-exit-supplemental.json` |
| Contrepreuves déterministes réparation/mémoire | — | Chaîne SDK (CAS, diff, vérificateur, reprise) **OK** sans modèle | V3-R1 reçus ; non attribuable au modèle |

Aucune conversion de texte libre en appel d’outil n’a été observée (comportement
voulu). Le refus de schéma initial n’est plus la première divergence après V3-R1.

## Corrections livrées sur le chemin normal

1. **`workSearch` → `examinedPaths`** : liste bornée des fichiers autorisés
   effectivement ouverts. Après zéro hit, un `workRead` peut viser un chemin
   concret. Description d’outil et docs alignées. Autorité/révision/CAS inchangés.
2. **`localCalibratedContextRequest`** : constructeur de contexte dédié aux
   sous-tâches locales (extraits, contraintes, options, format de sortie). Ne
   sélectionne aucun fournisseur et n’implémente aucun basculement API→local.
3. **Campagne réelle / exemples** : `NIMAGENT_CAMPAIGN_PROVIDER=openai|api|openrouter`
   exige clé + modèle API, profil OpenAI-capable, et **refuse** le repli local.
   `ollama`/`local` restent opt-in pour recettes calibrées locales.

## Accès API et enveloppe

- Fournisseur/modèle prévus (hôte) : OpenRouter OpenAI-compatible,
  `anthropic/claude-sonnet-4.5` (`SURGICAL_MODEL`), clés présentes hors dépôt.
- **Blocage** : aucune enveloppe monétaire/POST payante autorisée pour cette
  mission. Le reliquat Ollama (18 POST / 1 620 s) n’autorise pas de dépense API.
- Alerte Quentin : commentaire sur l’issue #10 (2026-11-19).
- Chemin de production compilable et exécutable dès restauration de l’accès :
  `NIMAGENT_CAMPAIGN_PROVIDER=api`, `OPENAI_API_KEY`, `NIMAGENT_API_MODEL`,
  `OPENAI_BASE_URL`/`OPENROUTER_BASE_URL`, profil `openai|standard|cli`.

## Vérifications déterministes

- `tests/test_work_tools.nim` (Nim 2.4.0) : OK, y compris `examinedPaths` et miss.
- `tests/test_context_selection_api.nim` : OK, y compris contexte local calibré.
- Exemples `repair`/`revision` : compilation `ollama` et `openai` OK.
- Consommateur `wave3_real/repair` profil `openai` : quitte avec
  `API campaign requires OPENAI_API_KEY; refusing local fallback` (code 2) sans
  appeler un modèle local.

## Requalification API

Aucun nouvel appel payant. Parcours encore **non qualifiés** sur le modèle API
prévu : réparation A (principal + variante), révision mémoire réelle 60→45.
Dès enveloppe accordée : figer SHA installé, modèle, paramètres, scénario et
critères ; rejouer le cas motivant `examinedPaths`, puis variante réservée si le
budget le permet.

## Appels et coûts

Nouveaux essais payants : **0**. Inférences Ollama ajoutées : **0**.

CI GitHub Actions pour `bd4e7e7` : run [44487550423](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44487550423) a échoué en 3 s (`runner_id: 0`, `steps: []`), même classe que le lancement main post-#16 ; GitHub refuse le rerun (« workflow file may be broken »). Relance sur `d27b640` : run [44487731125](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/44487731125), même échec d’affectation. Contrôles locaux : `test_work_tools`, `test_context_selection_api`, `test_sdk_simple_api`, `wave3_verify.py self-test`, et `python3 tests/wave3_acceptance.py --revision d27b640…` (6/6 offline+standard) OK. Fusion différée tant que la CI Actions n’a pas un runner.
