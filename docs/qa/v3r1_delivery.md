# V3-R1 — diagnostic ciblé et consolidation mémoire

Date : 2026-11-18. Base main contrôlée : `116d38b420545e40190cca96f3c7a41685630778`.
Le travail est isolé dans `v3r1/integration`; aucun checkout main ni archive
historique n’a été réinitialisé ou nettoyé.

## Verdicts

| Parcours | Révision / mesure | Verdict |
|---|---|---|
| A de la vague 3, deux cas initiaux | paquet de la vague 3, 0/2 réparations | Échec modèle établi. Les appels d’outil natifs utilisaient `maxResults` comme chaîne; le dispatch a correctement refusé le type et son erreur est revenue au modèle. Aucun `workRead`/SHA de révision, édition ou commande n’a suivi. L’état source est resté identique et les vérificateurs ont échoué. |
| A après correction du contrat de recherche, deux cas (principal et réservé) | paquet `279034873c1db34783740b1d22574f876cbbe707`, 0/2 réparations | L’appel de recherche est maintenant valide. Le modèle a choisi des recherches littérales sans résultat utile ou seulement le README, puis a inventé une correction dans le texte sans appel natif. Aucun fichier n’a été lu/édité/commandé, les diffs sont donc vides et les vérificateurs indépendants ont échoué. Limite de choix d’outil et de poursuite du modèle, pas échec d’édition SDK. |
| Contrepreuve réparation déterministe | même source du candidat | Lecture/recherche valides, révision livrée par lecture, CAS périmé refusé sans écrasement, erreur visible au tour outil suivant, relecture et CAS valide, artefact diff égal au fichier effectivement testé, vérificateur indépendant réussi. La réapplication sur le baseline reproduit le même SHA source. Ce n’est pas une réussite du modèle. |
| Mémoire installée déterministe | paquet `279034873c1db34783740b1d22574f876cbbe707`; deux variantes 12→7 et 60→45 | Les parcours attendus passent avec fournisseur fixture et zéro inférence. Persistance interprocessus, historique/provenance, invalidation limitée, snapshots, manifestes parent/enfant, quotas avant lecture, fermeture MCP et absence de rejeu sont vérifiés. Ce n’est pas une preuve de raisonnement du modèle. |
| Mémoire réelle réservée 60→45 | paquet `279034873c1db34783740b1d22574f876cbbe707`, 1 POST, 0 parcours complet | Arrêt correct après le constat initial. Le modèle a donné 60 secondes, l’URI complète et le SHA de la source, mais a attribué le label `20261118-v3r1` au lieu de `Revision: 1`. Le gate a donc refusé la fiche et empêché toute mutation/reprise. La réponse omettait aussi un point final dans la ligne de valeur; cet écart de ponctuation est un défaut de stricte comparaison du banc, sans effet sur le verdict car le label était déjà faux. Aucun POST enfant/parent, aucun retry. |

La réparation reste à **0/2** sur les nouveaux cas ciblés. Le parcours mémoire
réel est **0/1 complet** sur le paquet courant. Le résultat indique une limite
probable du modèle à recopier fidèlement les métadonnées documentaires; un seul
exemple ne justifie pas de généralisation. Les mécanismes mémoire SDK sont
vérifiés déterministement sur le paquet installé courant. Les succès historiques
de reprise restent attribués à leurs SHAs antérieurs et ne sont pas agrégés à
ce taux.

## Cause et correction de réparation

Les requêtes originales contenaient tous les outils et schémas natifs attendus.
`workRead` exposait le SHA courant et `workEdit` demandait une révision attendue;
aucune révision ne manquait du contrat. Le modèle n’a pas appelé la lecture, donc
il ne pouvait pas obtenir ce SHA. Le refus de `maxResults` chaîne était visible
dans le message outil suivant. Le diff vide n’était pas un défaut d’export :
aucune édition n’avait eu lieu, l’état avant/après avait le même SHA et la
vérification portait sur cet état inchangé.

Le premier schéma rendait `maxResults` optionnel et exposé au modèle malgré une
borne hôte déjà configurée. Le modèle a envoyé une chaîne dans les cas initiaux.
Le correctif retire ce paramètre du schéma de recherche et de l’appel attendu;
la limite reste `WorkToolLimits.maxSearchResults`. La description indique que la
recherche est une sous-chaîne littérale insensible à la casse, et non une
recherche sémantique. Le correctif améliore la surface d’appel, mais les deux
essais après correction montrent que le modèle doit encore choisir des termes
discriminants et poursuivre après zéro résultat.

## État campagne réelle

Registre cumulatif original conservé, sans remise à zéro :
`/opt/NimAgentLibrary-qualification/20261118-wave3/campaign.sqlite` et
`wire.jsonl`. État final : **22 POST, 22 retournés, 0 inconnus**;
15 145 jetons d’entrée et 5 369 de sortie rapportés; 373,308 secondes
d’inférence observées et 1 980 secondes réservées (22 slots de 90 s). Le solde
conservateur est de 18 requêtes et 1 620 secondes réservées; le plafond global
reste 40 requêtes/3 600 secondes. Zéro appel API payant et aucun téléchargement
de poids. Les 17 appels historiques, quatre appels de réparation R1 et l’unique
appel mémoire R1 restent traçables par ligne et empreinte brute.

La campagne mémoire utilisait `llama3.2:latest`, Ollama 0.40.13, poids locaux
SHA-256 `dde5aa3fc5ffc17176b5e8bdc82f587b24b2678c6c66101bf7da77af9f7ccdff`,
serveur possédé sur loopback, `OLLAMA_NO_CLOUD=1`, température 0, contexte 8192,
maximum 768 jetons, retries 0, délai 85 s. Le provider n’a reçu ni clé API ni
variable de vérificateur. Le serveur possédé a été arrêté; les serveurs
préexistants sont restés intacts.

Le premier binaire B de la vague 3 demeure non attesté et exclu de toute preuve
de réussite. Les quatre POST de réparation R1 sont reliés aux requêtes/réponses
brutes et aux séries de scénarios dans les reçus privés. La ligne mémoire 22 est
`returned`; le snapshot original du runner a été conservé. Son hash DB avait été
capturé avant checkpoint SQLite; un reçu séparé post-sortie confirme le DB final
SHA-256 `f5d9122d3bc212ce2eed934e6f893b4d7859a00423eff75dc621cc17c3623aae`,
le wire SHA-256 `6ef4d1837a1ea611bf4a5b41b5496d063ee923ab8d7df5f762ab133d318320d9`
et la ligne retournée. Les preuves privées complètes sont hors du dépôt dans
`/opt/NimAgentLibrary-qualification/20261118-v3r1/R/` et `/Q/`.

## Contrôles déterministes et intégration

- `tests/test_work_tools.nim`, Nim 2.4.0 : 6/6 réussis.
- Contrepreuves edit/CAS/diff/vérificateur : réussies sans modèle.
- Acceptation installée worktools relue par Q depuis le paquet après migration
  du schéma : offline 45 modules / standard 64 modules, sans import interne.
- Acceptation mémoire installée sur le candidat : deux cas réussis, zéro
  inférence; compilation Nim 2.4.2, GCC 13.3.
- `nimble wave3_acceptance` avec Nim 2.4.2 : suites self-test, quickstart,
  réparation déterministe, révision, profils offline/standard et consommateurs
  vague 3 réussis. La recette mémoire installée est intégrée à cette tâche.
- `nimble test` complet avec Nim 2.4.2 : exit 0; les contrats source, profils,
  runtimes et suites Code Zero passent. `tests/wave3_verify.py self-test`
  valide également le cas réservé de temporisation et son vérificateur externe.
- Installation du paquet testé depuis le candidat Git complet; aucun `--path:src`
  pour le consommateur externe. Imports : `nimagent`, `nimagent/memory`,
  `nimagent/mcp`, `nimagent/delegation`; pour les outils de travail :
  `nimagent`, `nimagent/worktools`.

Le modèle réel n’a utilisé qu’un serveur local MCP fixture Python stdlib,
protocol version 2025-06-18 / stdio. L’enfant était en lecture seule. La
campagne ne qualifie pas les transports MCP hors Linux/stdio, l’annulation
coopérative comme arrêt forcé, ni une garantie monétaire générale.

Les changements de correction/recette sont dans
[`v3r1_code.patch`](v3r1_code.patch) (19 chemins, SHA-256
`ed44841729fdb0c8eaf7cfc6544ac062220f18f934610fdb88141204bde1721a`; diff
sans lignes de contexte vides afin de rester propre sous `git diff --check`;
sa réapplication a été vérifiée avec `git apply --check --unidiff-zero` sur
une archive isolée du SHA de base).
PR #15 a été fusionnée normalement en `4703a83546a5a96b0a79964c393c94292a21ab04` depuis la tête revue `fa8e05cccb39cd2af9d9d78f0b866cb9a897b622`; la CI PR `44327170623` a réussi. La CI exacte de main `44339900527` était en cours lors de cette mise à jour et est suivie dans l’issue #10; aucune réussite de CI main n’est revendiquée avant sa clôture.
