# A2 · Qualification des stratégies d’édition

La recette a testé le commit `388c60652c00903dc1280e88c4868f3e5afb05d3` sur la base `7a5ae5c635845b37931811fc179fb4ba4f42df7d`. Pour reproduire cette qualification, exécuter `bash scripts/qa/a2_ci.sh` dans un checkout propre du commit avec Docker et les images épinglées disponibles. Le script annonce le répertoire des journaux et y conserve la commande effective, la sortie de chaque étape et les résultats JSON des essais.

Le conteneur Linux amd64 a utilisé Nim 2.4.0, Nimble 0.26.2, Git 2.39.5 et Python 3.11.18 sous UID 65534, avec la seule interface réseau de boucle locale. Les 18 étapes ont renvoyé le code 0. Les suites des outils, de Code Zero et du cœur/CLI ont validé respectivement 9, 15 et 6 cas.

## Résultats du banc

Les 33 vérifications sur fichiers ont donné le résultat attendu. Le remplacement exact a refusé la cible ambiguë. Le contexte du diff et les coordonnées de Hashline ont permis aux deux autres formats de sélectionner la bonne occurrence. Les trois stratégies ont refusé la révision périmée, le verrou concurrent et le chemin hors périmètre. Aucune écriture partielle. Le test de concurrence entre processus a également vérifié qu’une seule modification aboutit.

| Stratégie | Éditions appliquées | Refus attendus | Proposition médiane (octets) | Temps écoulé médian (ms) | Allocations Nim médianes |
|---|---:|---:|---:|---:|---:|
| Exact | 6 | 5 | 142 | 66,71 | 3368 |
| Patch | 7 | 4 | 293 | 75,44 | 3661 |
| Hashline | 7 | 4 | 193 | 68,74 | 3481 |

Chaque médiane porte sur les onze scénarios de la stratégie, refus compris, avec une observation par scénario. Le CSV conserve le statut attendu, le statut obtenu, la vérification indépendante, les octets, le temps écoulé, le CPU du processus et les compteurs de l’allocateur Nim. Les processus Git ont leur propre comptabilité CPU et mémoire. [Mesures par essai](a2_editing_metrics.csv)

## Consommateurs et portée

Après installation Nimble hors ligne, les consommateurs externes ont compilé sous les profils `offline`, `standard` et `openai`. Le test applicatif sur la fixture initiale échouait avec le code 1 (`40` au lieu de `42`). Après exécution du codeur à réponses simulées, ce même test compilé par l’oracle indépendant a réussi dans chaque profil. Le second assemblage a converti deux heures en 120 minutes. La CLI a retrouvé le même objectif entre processus et a conservé son annulation.

La préparation OpenAI a produit deux variantes du même modèle sur le même commit avec des sessions et des workspaces distincts et zéro envoi. Ces mesures qualifient le chemin d’édition, les contrôles et le câblage. La qualité des propositions d’un modèle réel et ses coûts restent à mesurer. Cette recette couvre les suites affectées par A2. [Commandes de qualification](../../scripts/qa/a2_ci.sh)

## Reçu par étape

L’empreinte SHA-256 permet de rapprocher chaque résultat du journal brut conservé par le lanceur.

| Étape | Statut | Code | SHA-256 du journal |
|---|---|---:|---|
| `isolation` | PASS | 0 | `512a1ecb5f0ae4d63fcfe85d0eaaec502b29801e6f605216ba21a36a61ddf5e0` |
| `compiler` | PASS | 0 | `7966b6a1cd923841fbc3205836a1e1945111171c984079303b5bc5a93a96aec0` |
| `diff` | PASS | 0 | `4b809008732840152c546ea7beedcaa877c63b9c0ad3851c03e938d5b16b080a` |
| `test_work_tools` | PASS | 0 | `214d900c52b807462f8771145d36d594ace361392271986081e14b49a72ae2dd` |
| `test_code_zero` | PASS | 0 | `29ea9fb1000fe0a8772c48b22bfb40e6ac309562f7a5e9b62776dad5735b3a96` |
| `test_core_and_cli` | PASS | 0 | `48c935b4c96da36e91b4584026536a6575d8ed194b28561f842d3fc127df1da6` |
| `benchmark` | PASS | 0 | `7e0eb4d47dce31f7faef89b23ceddc84d6955de8d72efe3d51f45c102826a91b` |
| `install` | PASS | 0 | `264310f3f2a8413d845eaee4d38c8624d0646c51214d63b37f8edf2c2b6b85e8` |
| `red_oracle` | PASS | 0 | `c4d48454d830ce90e4e5a414d5c318f5f50c1dede00657e4bda0a0e1e239b661` |
| `consumer_offline` | PASS | 0 | `d7a31f2c5c1a942c816170f44b66e109b4ddef876bef503fb74e6bc6dd42f2ce` |
| `oracle_offline` | PASS | 0 | `d36408d129d66c473cb42ea2f661a1ef7c5b7cf590d1403f88e484d68297966b` |
| `consumer_standard` | PASS | 0 | `4cbd34b443fd6cfe2142f33985dae8f1c69a1eca14f5b7bbd844dc4a3f9cedf9` |
| `oracle_standard` | PASS | 0 | `ad64d28a0392e44a35facab991041974efbadf60fc8043a89331ead11ca91e46` |
| `consumer_openai` | PASS | 0 | `2195d0d2967c196937db332d62fa8968b7948bcc1003f6a015b841b1a0d55186` |
| `oracle_openai` | PASS | 0 | `c9dee72edabfd44f15db00865ae6df5e342c5b20fef3add5711cee1611e2bb05` |
| `durable_cli` | PASS | 0 | `349de21eb5fa0c334a51aa3062e1c28074d309e582d525f0f60c90bb9e6c0cd3` |
| `prepare_openai` | PASS | 0 | `3a8990b5029799d60bd97e2e068a98ba4ce3125956748e31d1ca6e94f1003bce` |
| `verify_preparation` | PASS | 0 | `e96147a503d8541de336390b9344aeb7cf190485ee3250e33068c1ebc6f277d6` |
