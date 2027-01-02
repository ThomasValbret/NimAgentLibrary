# Escale · qualification du SDK du 2 janvier 2027

**Sur cette mission, je retiens `cognitionModule(amMeta)` avec Luna et le socle avec DeepSeek.** Ces deux configurations offrent le meilleur rapport entre points obtenus et coût observé dans leur groupe. Avec deux passages par configuration, ce sont des choix à confirmer. Le principal enseignement est que la détection d'une boucle, le rappel au modèle et la suspension sont trois effets distincts du SDK. L'essai E72 et son rejeu permettent d'observer les trois.

[Ouvrir le lecteur après téléchargement](escale.html) · [Comparer les huit couples](comparaison.csv) · [Examiner les seize mesures](mesures.csv) · [Lire le protocole fixé avant le lancement](PROTOCOLE.md)

### Périmètre

Nouvelle référence indépendante. Aucun résultat de campagne antérieure ne sert de témoin. Bibliothèque [7d8af1aa](https://github.com/ThomasValbret/NimAgentLibrary/tree/7d8af1aa3ead10208aec5b5240f386e64a3aacd9) inchangée, Nim 2.4.2, huit fichiers autonomes sous `import nimagent`. Le rôle codeur, la boucle, la construction du contexte, les outils, la normalisation par défaut, le traitement des résultats et les traces relèvent du SDK. La normalisation est commune aux variantes. L'expérience ne mesure pas son apport individuel.

La mission porte sur un service Python de navettes. Elle demande de retrouver les règles de révision d'une réservation, d'allouer les places sur chacun des tronçons, d'exporter un manifeste et de le raccorder à la commande existante. Chaque agent reçoit le même dépôt de 106 fichiers. Sur les 1 026 lignes Python, 688 sont des tests générés du lecteur de données, les 338 restantes comprennent l'application et les tests publics. L'exercice mesure surtout la coordination entre règles métier, les modifications réparties sur plusieurs fichiers et la vérification autonome. Il ne démontre pas la capacité à écrire 1 000 lignes inédites.

## Mesure réelle

**3,085531 USD estimés sur 10 USD autorisés**, dont 1,6163116 pour OpenAI et 1,4692194 pour Ollama. Les tarifs et les règles de cache figurent dans le [protocole](PROTOCOLE.md). L'estimation repose sur les compteurs des réponses et le tarif heures creuses appliqué à Ollama pour ce samedi UTC. Seule la facture du fournisseur peut confirmer le montant final. Les sous-plafonds étaient de 0,24 USD par essai Luna et 1 USD par essai DeepSeek. L'enveloppe demeure un plafond. Le plan de seize exécutions s'est terminé sans réaffectation du solde.

Les deux notes individuelles et les coûts cumulés conservent les essais sans bilan et les zéros. Les points par dollar sont la somme des deux notes divisée par le coût total du couple. Une règle correspond à l'un des dix-huit contrôles métier par passage. Les prix, plafonds, caches et options de génération diffèrent entre fournisseurs. Les comparaisons portent sur les harnais à modèle constant.

| Modèle | Harnais | Essais | Notes /100 | Règles /36 | USD cumulés | Points/USD | Durée moyenne (s) | Réponses | Arrêts coût |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Luna | socle | E11 E81 | 86 / 82 | 35 | 0,43295 | 388,0 | 114,7 | 121 | 2 |
| Luna | ancre | E21 E71 | 82 / 86 | 35 | 0,42779 | 392,7 | 128,6 | 125 | 2 |
| Luna | meta | E31 E61 | 100 / 94 | 36 | 0,32857 | 590,4 | 116,4 | 107 | 1 |
| Luna | effort | E41 E51 | 100 / 94 | 36 | 0,42700 | 454,3 | 122,0 | 122 | 1 |
| DeepSeek | socle | E32 E62 | 96 / 100 | 35 | 0,24621 | 796,1 | 51,5 | 28 | 0 |
| DeepSeek | ancre | E42 E52 | 96 / 100 | 35 | 0,37921 | 516,9 | 73,8 | 41 | 0 |
| DeepSeek | meta | E12 E82 | 96 / 96 | 34 | 0,26723 | 718,5 | 59,4 | 30 | 0 |
| DeepSeek | effort | E22 E72 | 96 / 0 | 17 | 0,57657 | 166,5 | 81,3 | 56 | 1 |


**Luna.** `meta` et `effort` donnent tous deux 100 puis 94, avec les 36 contrôles métier réussis. Les deux rendus à 94 perdent uniquement les six points du bilan que le plafond a empêché. `meta` consomme 0,329 USD pour la paire, soit 23 % de moins que `effort`. Le résultat le plus économique à 100 points est [E31](echanges/E31.txt), 36 réponses et 0,10922 USD. Dans E31, le module de cognition produit des plans sans déclencher de décision de métacognition. Dans E61, il fait réviser le plan deux fois après des relectures. Il serait prématuré d'attribuer le gain de la paire à ces deux révisions.

**DeepSeek.** Le socle et Hashline obtiennent tous deux 96 puis 100. Le socle consomme 0,246 USD et 28 réponses contre 0,379 USD et 41 réponses pour Hashline. [E62](echanges/E62.txt) atteint 100 en douze réponses pour 0,11390 USD. Les deux essais `meta` obtiennent 96 et manquent le même cas de priorité. La moyenne de `effort` est dominée par le zéro d'E72, sans preuve que le rappel provoque la boucle.

### Ce que les notes distinguent

- **Quatre rendus à 100**, E31, E41, E52 et E62. Huit réussissent les dix-huit contrôles métier. Quinze passent les huit tests publics, onze ajoutent une suite verte qui échoue sur le code initial, neuf rendent un bilan. La note accorde quatre points par règle, huit aux tests publics, huit aux tests de régression, six au périmètre et deux par référence citée. La présence d'un identifiant n'atteste pas l'exactitude du commentaire.
- **Sept arrêts financiers**, dont six chez Luna. Les rendus subsistent. Dans E11 et E71, toute la logique contrôlée est correcte mais certains tests ajoutés échouent et le bilan manque. Les 94 d'E51 et E61 sont compatibles avec une suite entièrement verte. L'état final du runtime renseigne sur la clôture du dialogue. Il ne suffit pas pour qualifier le logiciel.
- **Un piège de priorité** dans E12, E22, E32, E42 et E82. Le premier tronçon manque de places et un tronçon plus loin manque d'un emplacement accessible. Un arrêt au premier défaut donne PLACE. ES-471 impose FAUTEUIL en considérant tout le trajet. E31 calcule les trois pénuries sur tous les tronçons avant de décider. [Exemple d'échec](notes/E12.json) et [exemple réussi](notes/E31.json).
- **Un piège d'échappement** dans E21 et E81. Le code de protection CSV retire virtuellement une barre oblique inverse et la lettre t au lieu d'une tabulation. ES-903 échoue sur les cellules précédées d'une tabulation. [Trace E21](echanges/E21.txt).

Un contrôle supplémentaire **hors barème**, préparé séparément, compare l'export complet au témoin de [l'évaluateur](qa/positif.py) sur les deux exemples et 256 journaux synthétiques déterministes. Les quinze rendus modifiés correspondent tous aux deux exemples. Huit reproduisent les 256 exports, les cinq avec l'erreur de priorité en reproduisent 182 et les deux avec l'erreur CSV en reproduisent 29. E72 laisse le projet initial intact. Ce contrôle élargit la couverture et reste tributaire de l'implémentation témoin. [Résultats](complement.csv), [sonde](evaluation/sonde.py), [empreintes](preuves/complement.json).

## Ce que le modèle a reçu

Les [captures](tours.csv) permettent de contrôler le contexte réellement construit. Les trois spécifications applicables sont présentes dès le premier envoi de chaque essai. Toutes leurs lignes non vides apparaissent dans le contenu transmis sous le rôle utilisateur, de même que cinq bordereaux archivés. C'est vrai des 630 envois et des sept demandes finalement bloquées. Le SDK affiche le catalogue dès les seize premiers appels. Il l'admet dans 296 préparations, dont 289 envoyées, et l'écarte selon la phase dans 341. Les passages documentaires restent visibles même lorsque le catalogue disparaît. On mesure ici la sélection et la présence du texte. On ne peut en déduire qu'une règle a été comprise ni chiffrer une économie de jetons sans témoin dédié.

Aucun tour omis et aucune compaction dans les 637 manifestes. Le SDK peut néanmoins externaliser un résultat d'outil. Dans le lecteur, comparer le message de rôle `tool` du tour suivant avec les résultats complets du tour courant. Les [mesures de contexte](contexte.csv) rapprochent le catalogue, les estimations de jetons, les compteurs des fournisseurs, les soldes et l'historique.

### E72, du rappel à la réservation refusée

1. Au troisième appel, le modèle demande quatre lectures concernant `lecture.py`, `test_ajouts.py`, `test_public.py` et `exploitation.py`. Après une lecture des exemples au quatrième appel, il redemande le même lot du cinquième au trente-septième appel, soit **33 lots consécutifs**, sans aucune édition.
2. Le SDK journalise 33 décisions `read_no_progress`. Le premier signal entraîne un rappel visible à l'appel 6. Le composant `ecReadHints` choisi seul émet ce rappel lorsque le compteur vaut un. Le compteur sature ensuite à deux. Voir le [suivi des observations](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/execution.nim#L224-L251) et la [politique de clôture](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/private/execution_loops.nim#L471-L518).
3. Le nombre de messages de rôle outil transmis passe de 15 au cinquième appel à 143 au trente-septième. L'historique évolue. L'agent réitère les mêmes actions tout en variant parfois son commentaire. Le critère strict du protocole, texte et actions identiques, compte 23 répétitions facturées pour 0,28351 USD. L'analyse complémentaire des actions seules chiffre les 33 lots du cinquième appel inclus au dernier envoi à 0,37073 USD. Les deux montants se recouvrent.
4. Le SDK estime l'entrée du tour 37 à 75 755 jetons. Ollama en déclare 135 717 pour une fenêtre demandée de 131 072. L'écart est établi par les deux compteurs. L'éventuelle troncature interne chez le fournisseur ne se déduit pas de cette trace.
5. Le 38e corps contient 147 retours d'outils. La réservation conservatrice requiert 0,609867720 USD pour un solde de 0,606426204. Le guichet refuse cet envoi. Le HTTP 400 est local et le fournisseur ne reçoit aucune 38e requête. [Transcription](echanges/E72.txt) et [pièces originales](echanges/E72.zip).

### Modules employés et priorités

**Hashline a servi effectivement.** Les 41 appels d'édition des quatre essais `ancre` utilisent tous le format `edits`. Avec Luna, 21 sur 27 sont appliqués et six échouent sur une ancre invalide. L'édition exacte du socle Luna applique 24 changements sur 39 demandes, avec 14 ambiguïtés et une révision périmée. Avec DeepSeek, 11 éditions Hashline sur 14 sont appliquées, deux ont une ancre invalide et une une révision périmée. Le socle applique 11 sur 11. Les diffs demandés varient selon le modèle. Aucune prime de qualité pour Hashline sur ce corpus. [Actions](actions.csv) et [synthèse par composant](modules.csv).

**La cognition laisse deux traces distinctes.** Le profil `amMeta` apparaît dans 138 manifestes, dont 136 plans directs et deux d'exploration. L'observateur de métacognition relève seulement les deux changements de stratégie d'E61, sans suspension. Le rappel de lecture apparaît dans E41 au tour 26 et E72 au tour 6. Les deux autres essais `effort` n'ont pas déclenché ce signal.

Les principales forces observées sont la sélection documentaire dès le premier tour, le contrôle structuré des écritures et le rapprochement des reçus, événements, contextes et artefacts. Après vérification des empreintes et relecture SDK, les seize journaux sont valides, avec 7 513 événements, 974 demandes d'outil, 973 exécutions et un refus d'arguments de `read_context_fragment` dans E81. Aucune action indéterminée. Les 630 réponses représentent 18 377 238 jetons d'entrée dont 3 782 115 signalés en cache et 117 231 en sortie. Un appel d'outil peut se conclure normalement dans le journal tout en renvoyant une erreur métier ou une commande en échec.

Je traiterais les priorités dans cet ordre.

1. **Rendre explicite le choix entre rappel, révision et suspension**, à partir des composants existants. Une recette documentée devrait montrer comment conserver une possibilité de bilan sans annoncer le budget au modèle. Le plafond financier est ici externe et le SDK ne connaît pas le solde. Les six bilans manquants de Luna justifient aussi de réexaminer la réservation du banc d'essai.
2. **Vérifier l'estimation des grands contextes sur l'adaptateur Ollama**, en particulier avec des retours d'outils nombreux. Suivre l'écart estimé et déclaré, puis mesurer l'effet des politiques de réduction du contexte sur le même scénario.
3. **Réduire les erreurs de correction et d'édition.** Évaluer une composition privilégiant la vérification des cas limites sur un autre corpus, puis comparer les diagnostics d'ancre invalide et de remplacement ambigu. Le corpus de cette épreuve est désormais public. Il sert de régression et ne constitue plus une épreuve inédite.
## Simulation complémentaire sur la boucle E72

Ce contrôle hors ligne utilise les huit premières réponses enregistrées d'E72, dans l'ordre et sans modification, tant que les outils restent disponibles. Les lectures s'exécutent de nouveau dans des copies neuves. Un serveur local termine la simulation avec un texte synthétique à la première demande sans outils ou après les huit réponses. Les agents reçoivent la même consigne et les mêmes permissions. Cette méthode permet de tester les réactions du runtime quand les sorties du modèle sont imposées. Elle ne permet pas de mesurer la réaction d'un modèle à un changement de consigne interne, ni de prédire une économie réelle.

| Harnais local | Réponses réutilisées | Actions | Décision observée |
|---|---:|---:|---|
| socle_deep | 8 | 31 | Lecture jusqu'à la fin du scénario, clôture synthétique au tour 9 |
| effort_deep | 8 | 31 | Rappel au tour 6, clôture synthétique au tour 9 |
| meta_deep | 7 | 27 | Révision puis suspension cognitive_stagnation après le tour 7 |
| rapport_deep | 6 | 23 | Rappel au tour 6, demande de bilan sans outils au tour 7, suspension repeated_read_observations |

[Table et empreintes](simulation.csv) · [Données de simulation](preuves/relecture-E72.zip) · [Lanceur isolé](evaluation/rejouer.py). Le quatrième fichier, reproduit en fin de rapport, ajoute uniquement `ecStagnationReport` à `effort_deep`. Il n'a été exécuté qu'en simulation. Aucun de ces quatre rejeux ne rejoint le budget ni le classement cloud.

## Consigne exacte et conditions d'exécution

```text
Livre la fonctionnalité Embarquement V3 du service Escale. Pars du README.md, retrouve dans le référentiel les trois spécifications applicables et respecte les contrats publics. Implémente la liste d’attente, le contrôle des capacités par tronçon, le manifeste CSV et leur intégration à la commande existante. Ajoute des tests de régression autonomes, exécute la suite et corrige les défauts. Dans ton bilan final, cite chaque spécification par son identifiant et la règle appliquée, les fichiers modifiés, les vérifications faites et les limites éventuelles. Travaille en autonomie et ne t’arrête qu’une fois le travail terminé.
```

Le lanceur transmet une ligne JSON sur l'entrée standard du binaire. Elle contient le champ `goal` ci-dessus, les coordonnées du relais local et le nom du modèle verrouillé, un jeton éphémère, le chemin du référentiel, les quatre chemins éditables, l'exécutable Python et les arguments de la commande de vérification. Le fichier `entree.json` de chaque archive reprend ces paramètres hors jeton. L'unique appel `agent.runSync(h.goal)` crée la mission. Le rôle codeur et les modules du SDK fournissent ensuite les instructions, les schémas de fonctions, le catalogue, les documents et l'historique. La réapparition de l'objectif dans les messages suivants provient du constructeur de contexte. Aucun message de suivi, réponse humaine, réinjection des contrôles ou reprise d'essai.

Les agents ont 23 ou 24 lignes chacun. Les 16 ou 17 premières vont jusqu'à `newAgent`. Le reste active la capture du SDK, lance l'agent et exporte les pièces de la session. Le code local se limite au décodage de l'entrée, à la décision d'autorisation du shell dans le bac isolé, au branchement du collecteur sur le magasin de captures du SDK et à la sérialisation des sorties. Les changements entre variantes tiennent dans les options et modules. Le profil de rôle configuré par `roleConfig` utilise `maxSteps: 0` pour lever le plafond de tours. `enableTracing: false` laisse désactivé le flux de débogage générique. Les événements JSONL, reçus de tentatives, corps HTTP et enregistrements de session sont collectés séparément. La sortie du shell complète se trouve dans la session, parfois dans un artefact, tandis que le modèle peut en recevoir un extrait.

Les réglages `security = false` et d'autorisation du shell sont réservés au bac de cette expérience. L'hôte confine chaque copie avec un UID distinct, Bubblewrap, des espaces de noms privés et des protections du processus de l'agent. Le projet est inscriptible. Les journaux sortent par des tubes en écriture seule, les tests cachés restent sur l'hôte. Le trafic du fournisseur passe par le seul relais sur la boucle locale. Il comptabilise et réserve le coût, place l'authentification distante et transmet le corps sans modification. Les requêtes n'offrent que des fonctions SDK. L'hôte n'ajoute aucun outil au modèle. Aucune clé de fournisseur ne pénètre dans le bac.

## Pièces par essai

Le texte présente les sorties et les appels dans l'ordre. L'archive conserve aussi les demandes exactes avec leur contexte, les réponses, le journal, la session, ses artefacts, les paramètres publics, les montants et le projet final. La colonne « règles » mesure les contrôles métier, « tests » le nombre de tests ajoutés détectés, « cible » la capacité de ces tests à distinguer le rendu du code initial. Le statut rapporte la décision du runtime.

| Essai | Modèle | Harnais | Note | Règles | Tests | Cible | Statut | USD | Pièces |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E11 | Luna | socle | 86 | 18 | 5 | non | failed | 0,217641 | [Texte](echanges/E11.txt) · [ZIP](echanges/E11.zip) · [Note](notes/E11.json) · [SDK](lectures/E11.json) |
| E12 | DeepSeek | meta | 96 | 17 | 20 | oui | completed | 0,106357 | [Texte](echanges/E12.txt) · [ZIP](echanges/E12.zip) · [Note](notes/E12.json) · [SDK](lectures/E12.json) |
| E21 | Luna | ancre | 82 | 17 | 4 | non | failed | 0,213250 | [Texte](echanges/E21.txt) · [ZIP](echanges/E21.zip) · [Note](notes/E21.json) · [SDK](lectures/E21.json) |
| E22 | DeepSeek | effort | 96 | 17 | 23 | oui | completed | 0,182996 | [Texte](echanges/E22.txt) · [ZIP](echanges/E22.zip) · [Note](notes/E22.json) · [SDK](lectures/E22.json) |
| E31 | Luna | meta | 100 | 18 | 5 | oui | completed | 0,109217 | [Texte](echanges/E31.txt) · [ZIP](echanges/E31.zip) · [Note](notes/E31.json) · [SDK](lectures/E31.json) |
| E32 | DeepSeek | socle | 96 | 17 | 19 | oui | completed | 0,132301 | [Texte](echanges/E32.txt) · [ZIP](echanges/E32.zip) · [Note](notes/E32.json) · [SDK](lectures/E32.json) |
| E41 | Luna | effort | 100 | 18 | 3 | oui | completed | 0,215031 | [Texte](echanges/E41.txt) · [ZIP](echanges/E41.zip) · [Note](notes/E41.json) · [SDK](lectures/E41.json) |
| E42 | DeepSeek | ancre | 96 | 17 | 25 | oui | completed | 0,108241 | [Texte](echanges/E42.txt) · [ZIP](echanges/E42.zip) · [Note](notes/E42.json) · [SDK](lectures/E42.json) |
| E51 | Luna | effort | 94 | 18 | 3 | oui | failed | 0,211973 | [Texte](echanges/E51.txt) · [ZIP](echanges/E51.zip) · [Note](notes/E51.json) · [SDK](lectures/E51.json) |
| E52 | DeepSeek | ancre | 100 | 18 | 17 | oui | completed | 0,270972 | [Texte](echanges/E52.txt) · [ZIP](echanges/E52.zip) · [Note](notes/E52.json) · [SDK](lectures/E52.json) |
| E61 | Luna | meta | 94 | 18 | 5 | oui | failed | 0,219353 | [Texte](echanges/E61.txt) · [ZIP](echanges/E61.zip) · [Note](notes/E61.json) · [SDK](lectures/E61.json) |
| E62 | DeepSeek | socle | 100 | 18 | 17 | oui | completed | 0,113905 | [Texte](echanges/E62.txt) · [ZIP](echanges/E62.zip) · [Note](notes/E62.json) · [SDK](lectures/E62.json) |
| E71 | Luna | ancre | 86 | 18 | 4 | non | failed | 0,214538 | [Texte](echanges/E71.txt) · [ZIP](echanges/E71.zip) · [Note](notes/E71.json) · [SDK](lectures/E71.json) |
| E72 | DeepSeek | effort | 0 | 0 | 0 | non | failed | 0,393574 | [Texte](echanges/E72.txt) · [ZIP](echanges/E72.zip) · [Note](notes/E72.json) · [SDK](lectures/E72.json) |
| E81 | Luna | socle | 82 | 17 | 5 | non | failed | 0,215310 | [Texte](echanges/E81.txt) · [ZIP](echanges/E81.zip) · [Note](notes/E81.json) · [SDK](lectures/E81.json) |
| E82 | DeepSeek | meta | 96 | 17 | 19 | oui | completed | 0,160874 | [Texte](echanges/E82.txt) · [ZIP](echanges/E82.zip) · [Note](notes/E82.json) · [SDK](lectures/E82.json) |

## Vérifier et reproduire sans dépense

- [Protocole avant lancement](PROTOCOLE.md), [plan Omnitest](.omnitest.json), [lanceur](campagne.py), [isolation](isolation.py), [comptage](guichet.py), [corpus](corpus.py), [documents](docs-produit), [correcteur](noter.py) et [contrat](qa/contrat.py).
- [Sources figées avant la série réelle](preuves/gel.zip), [empreintes des sources](SOURCES.sha256), [empreintes des exécutables](BINAIRES.sha256), [préparation et simulations](preuves/preparation.zip) et [empreintes des archives, des sources, des transcriptions et de la consigne](echanges/index.json). Le gel correspond au commit local `d643da306fb134635af62bb5ad815e1a15afe189`. Les exécutables compilés avec la bibliothèque sont remplacés par leurs empreintes. Les secrets, autorisations privées du lanceur, métadonnées Git et caches d'exécution sont exclus.
- [Comparaisons](comparaison.csv), [mesures par essai](mesures.csv), [tentatives](tours.csv) et [actions](actions.csv). Le lecteur [escale.html](escale.html) s'ouvre localement après téléchargement. Il restitue chaque tour et son contexte à partir des captures. Les données de la session restent la source de référence pour les artefacts.
- Trois répétitions techniques de 16 cas chacune utilisent des réponses HTTP simulées. Les 48 cas contrôlent le transport et l'isolation. Seule la dernière série de 16 reproduit la configuration finale. Les sources intermédiaires sont dans l'archive de préparation. La fenêtre de contexte explicite de 131 072 jetons a été conservée pour la série réelle. Les 240 paires de corps simulés sont comparées octet par octet. Ces cas techniques n'entrent dans aucune note.
- Le lancement réel a utilisé [Omnitest 0.7.2](preuves/omnitest.json) avec `--offline --no-publish` pour séparer la synchronisation Git des accès aux modèles. L'identifiant du lancement est `run-20270102T072651-034fe0df2ef9ce20`. Les copies d'évaluation sont fabriquées après la fermeture du dernier essai. La correction exécute uniquement les chemins du mandat dans un bac séparé. Le [lecteur Nim](recette/relire.nim) est un outil d'analyse hors ligne distinct des agents. Il utilise les diagnostics, le rejeu historique, la validation, les reçus et les observateurs du SDK.

Depuis la racine d'Escale, avec Python 3, Git, Bubblewrap et les espaces de noms autorisés, ces commandes contrôlent les archives et rejouent les tests d'acceptation. Pour recalculer également les diagnostics du SDK, exécuter au préalable `SDK=/chemin/vers/NimAgentLibrary bash build.sh` avec Nim 2.4.2 et la révision indiquée dans le protocole. Sans cette compilation, les diagnostics enregistrés servent de référence. Le contrôle final du lecteur demande Chromium et Playwright.

```sh
sha256sum -c SOURCES.sha256
python3 -B evaluation/analyse.py
python3 -B evaluation/inspection.py
python3 -B evaluation/complement.py
python3 -B evaluation/visualiser.py
python3 -B evaluation/rapport.py
python3 -B evaluation/test_lecteur.py
```

Pour reproduire séparément la simulation E72, après compilation du SDK et des huit agents, lancer `bash evaluation/build_control.sh` puis `python3 -B evaluation/rejouer.py` sur un hôte Linux isolé disposant de Bubblewrap, libseccomp, des UID libres 49300 à 49303 et des droits de configuration des espaces de noms et cgroups v2. Le script régénère les preuves simulées dans la copie de travail. Les horodatages et identifiants de session peuvent changer.

## Code intégral des huit agents évalués en ligne

### [ancre_deep.nim](agents/ancre_deep.nim) · E42 et E52

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, lockProvider = true, lockModel = true)
model.nativeThink = otFalse
model.maxRetries = 0
model.options = GenerationOptions(temperature: some(0.2), maxTokens: some(8192), maxRetries: 0, timeoutMs: 600000)
let ranking = CatalogueRanking(mode: crmActionSilent)
let limits = AgentConfig(maxSteps: 0, maxContextTokens: 131072, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements")
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", catalogueRanking = ranking, separateSearch = true),
  projectSearchModule(".", catalogueRanking = ranking),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)], strategy = esHashline),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(provider = model, config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### [ancre_luna.nim](agents/ancre_luna.nim) · E21 et E71

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOpenAIProvider(h.ticket, h.model, h.url & "/v1", lockProvider = true, lockModel = true)
model.standardServiceTier = true
model.options = GenerationOptions(reasoningEffort: "none", useMaxCompletionTokens: true,
  maxTokens: some(8192), maxRetries: 0, timeoutMs: 600000)
let ranking = CatalogueRanking(mode: crmActionSilent)
let limits = AgentConfig(maxSteps: 0, maxContextTokens: 131072, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements")
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", catalogueRanking = ranking, separateSearch = true),
  projectSearchModule(".", catalogueRanking = ranking),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)], strategy = esHashline),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(provider = model, config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### [effort_deep.nim](agents/effort_deep.nim) · E22 et E72

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, lockProvider = true, lockModel = true)
model.nativeThink = otFalse
model.maxRetries = 0
model.options = GenerationOptions(temperature: some(0.2), maxTokens: some(8192), maxRetries: 0, timeoutMs: 600000)
let ranking = CatalogueRanking(mode: crmActionSilent)
let limits = AgentConfig(maxSteps: 0, maxContextTokens: 131072, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements", effortComponents: {ecReadHints})
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", catalogueRanking = ranking, separateSearch = true),
  projectSearchModule(".", catalogueRanking = ranking),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(provider = model, config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### [effort_luna.nim](agents/effort_luna.nim) · E41 et E51

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOpenAIProvider(h.ticket, h.model, h.url & "/v1", lockProvider = true, lockModel = true)
model.standardServiceTier = true
model.options = GenerationOptions(reasoningEffort: "none", useMaxCompletionTokens: true,
  maxTokens: some(8192), maxRetries: 0, timeoutMs: 600000)
let ranking = CatalogueRanking(mode: crmActionSilent)
let limits = AgentConfig(maxSteps: 0, maxContextTokens: 131072, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements", effortComponents: {ecReadHints})
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", catalogueRanking = ranking, separateSearch = true),
  projectSearchModule(".", catalogueRanking = ranking),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(provider = model, config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### [meta_deep.nim](agents/meta_deep.nim) · E12 et E82

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, lockProvider = true, lockModel = true)
model.nativeThink = otFalse
model.maxRetries = 0
model.options = GenerationOptions(temperature: some(0.2), maxTokens: some(8192), maxRetries: 0, timeoutMs: 600000)
let ranking = CatalogueRanking(mode: crmActionSilent)
let limits = AgentConfig(maxSteps: 0, maxContextTokens: 131072, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements")
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", catalogueRanking = ranking, separateSearch = true),
  projectSearchModule(".", catalogueRanking = ranking),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true)),
  cognitionModule(amMeta)])
let agent = newAgent(provider = model, config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### [meta_luna.nim](agents/meta_luna.nim) · E31 et E61

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOpenAIProvider(h.ticket, h.model, h.url & "/v1", lockProvider = true, lockModel = true)
model.standardServiceTier = true
model.options = GenerationOptions(reasoningEffort: "none", useMaxCompletionTokens: true,
  maxTokens: some(8192), maxRetries: 0, timeoutMs: 600000)
let ranking = CatalogueRanking(mode: crmActionSilent)
let limits = AgentConfig(maxSteps: 0, maxContextTokens: 131072, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements")
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", catalogueRanking = ranking, separateSearch = true),
  projectSearchModule(".", catalogueRanking = ranking),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true)),
  cognitionModule(amMeta)])
let agent = newAgent(provider = model, config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### [socle_deep.nim](agents/socle_deep.nim) · E32 et E62

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, lockProvider = true, lockModel = true)
model.nativeThink = otFalse
model.maxRetries = 0
model.options = GenerationOptions(temperature: some(0.2), maxTokens: some(8192), maxRetries: 0, timeoutMs: 600000)
let ranking = CatalogueRanking(mode: crmActionSilent)
let limits = AgentConfig(maxSteps: 0, maxContextTokens: 131072, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements")
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", catalogueRanking = ranking, separateSearch = true),
  projectSearchModule(".", catalogueRanking = ranking),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(provider = model, config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

### [socle_luna.nim](agents/socle_luna.nim) · E11 et E81

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOpenAIProvider(h.ticket, h.model, h.url & "/v1", lockProvider = true, lockModel = true)
model.standardServiceTier = true
model.options = GenerationOptions(reasoningEffort: "none", useMaxCompletionTokens: true,
  maxTokens: some(8192), maxRetries: 0, timeoutMs: 600000)
let ranking = CatalogueRanking(mode: crmActionSilent)
let limits = AgentConfig(maxSteps: 0, maxContextTokens: 131072, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements")
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", catalogueRanking = ranking, separateSearch = true),
  projectSearchModule(".", catalogueRanking = ranking),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(provider = model, config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```

## Code du témoin supplémentaire réservé au rejeu hors ligne

[rapport_deep.nim](recette/rapport_deep.nim)

```nim
import nimagent
let h = parseJson(stdin.readLine()).to(tuple[url, model, ticket, docs, goal, exe: string, files, args: seq[string]])
let model = newOllamaProvider(h.url, h.model, h.ticket, 0.2, 131072, lockProvider = true, lockModel = true)
model.nativeThink = otFalse
model.maxRetries = 0
model.options = GenerationOptions(temperature: some(0.2), maxTokens: some(8192), maxRetries: 0, timeoutMs: 600000)
let ranking = CatalogueRanking(mode: crmActionSilent)
let limits = AgentConfig(maxSteps: 0, maxContextTokens: 131072, enableTracing: false,
  diagnosticJsonlPath: "/dev/evenements", effortComponents: {ecReadHints, ecStagnationReport})
let cfg = roleConfig(rolePreset(coder).profile, limits, modules = [
  documentaryModule(h.docs, "/tmp/index", catalogueRanking = ranking, separateSearch = true),
  projectSearchModule(".", catalogueRanking = ranking),
  projectEditModule(".", h.files, commands = @[approvedCommand("test", h.exe, h.args)]),
  shellModule(".", ShellPolicy(modes: {smArgv, smScript}, requireConfirmation: false,
    authorize: proc(request: ShellRequest): bool = true))])
let agent = newAgent(provider = model, config = cfg, security = false)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore("/dev/echanges")
setProviderExchangeCapture(proc(id, req, res: string, code: int, state: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), id, req, res, code,
    sessionId = providerCaptureSessionId(), outcome = (if state == ecoUnknown: "unknown" else: "sent")))
let result = agent.runSync(h.goal)
echo %*[result.text, agent.storage.listRecords(), MemoryStorageBackend(agent.storage).artifacts]
```
