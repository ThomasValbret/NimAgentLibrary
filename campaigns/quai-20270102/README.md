# Quai · Quelles capacités de NimAgentLibrary améliorer en premier ?

**Je traiterais d’abord les répétitions sans progrès et les retours du shell.** Dans l’environnement chargé sur Ollama, les trois bulletins utiles étaient déjà présents par leur identifiant au premier appel outillé des sept harnais. Six ont laissé le projet intact. Le seul à livrer a utilisé l’éditeur déclaré, la commande approuvée et le shell. Son résultat passe les 33 tests publics, mais seulement cinq des douze groupes cachés. Ajouter des outils ne suffira pas à résoudre ce problème.

[Tableau interactif hors ligne](quai.html) · [Mesures](mesures.csv) · [Contrastes à modèle égal](contrastes.csv) · [320 fiches du SDK](modules.csv) · [Protocole](PROTOCOLE.md) · [Consigne](mission.txt) · [Sources](agents)

Le SDK est resté à la révision [7d8af1aa](https://github.com/ThomasValbret/NimAgentLibrary/tree/7d8af1aa3ead10208aec5b5240f386e64a3aacd9). Aucun module ajouté, aucun changement dans la bibliothèque. Les 28 essais isolés ont été lancés par Omnitest, exécution `run-20270102T044646-8a098720fabf727e`. Ils totalisent 949 appels facturables estimés, 36 583 775 jetons d’entrée dont 21 928 122 lus en cache, 503 609 en sortie et 1 712 demandes d’outils. Les contrôles hors ligne ont reproduit les trois tables de mesure depuis les ZIP publics.

**Coût du nouvel essai estimé à 6,84018 USD, soit 6,46 € hors taxes.** Le cumul avec les deux séries Gazette atteint environ 13,09 € hors taxes, soit 15,71 € avec une provision hypothétique de 20 %. J’ai utilisé le reliquat des 20 € antérieurs. Aucun nouveau crédit n’a été supposé. Les [tarifs et le taux retenu](PROTOCOLE.md) donnent une estimation à partir des usages reçus. Ils ne constituent pas une facture.

## Harnais à conserver comme références

Chaque case correspond à une seule réalisation. Les écarts servent à choisir les prochaines vérifications. Aucune moyenne entre fournisseurs ne sert à sélectionner un agent. Le [tableau des compromis](frontières.csv) compare coût et qualité à modèle et environnement fixes.

| Bloc | Essai à retenir | Note | USD | Pourquoi |
|---|---|---:|---:|---|
| Luna, 21 fichiers | [Q21 · plan](echanges/Q21.txt) | 97 | 0,07266 | Seule livraison avec les 12 familles métier. Douze nouveaux tests, tous verts. |
| Luna, 21 fichiers | [Q41 · finalisation](echanges/Q41.txt) | 91,25 | 0,03103 | Le moins cher de ce bloc. Aucun déclenchement de la finalisation. |
| Luna, 294 fichiers | [Q53 · méthodes](echanges/Q53.txt) | 90,50 | 0,03008 | Quatorze appels et neuf régressions. Le [témoin Q33](echanges/Q33.txt) gagne 0,75 point pour 0,04690 USD. |
| DeepSeek, 21 fichiers | [Q12 · finalisation](echanges/Q12.txt) | 70,50 | 0,34797 | Meilleur score et plus faible coût de ce bloc. Réponse tronquée. Le code passe les tests publics et 56 tests ajoutés. |
| DeepSeek, 294 fichiers | [Q54 · déclaré](echanges/Q54.txt) | 52,25 | 0,41382 | Dix éditions appliquées et 50 tests ajoutés. Seule modification du corpus dans ce bloc. Arrêt budgétaire. |

Pour une prochaine comparaison courte, je garderais **témoin, plan et méthodes** sous Luna, avec le même shell. Pour Ollama, je garderais **déclaré** dans les deux arbres. Il a produit des corrections vérifiables en [Q32](notes/Q32.json) et [Q54](notes/Q54.json). Je lui opposerais la relecture des observations avec une gestion explicite de la stagnation. Sur l’arbre court, les résultats de Q12 en font une piste à répliquer. Le test ne permet pas de créditer la finalisation de son avantage.

## Ce que les traces changent dans le diagnostic

### 1. Une commande terminée peut contenir un refus

Le journal donne 1 711 événements `jekToolCompleted` et un `jekToolDenied`. Dans le détail des 382 demandes de shell, 251 sont au statut ok, 97 denied, 31 nonzero_exit, 2 timed_out et une demande est bloquée avant exécution. Les 97 refus internes indiquent tous `invalid working directory` pour `cwd=/travail`. Le schéma exige un chemin relatif. Les [48 tentatives de Q22](echanges/Q22.txt) et les [40 de Q24](echanges/Q24.txt) ont toutes échoué de cette manière. Le contrôle [à fournisseur simulé](preuves/controle_cwd.zip) a exécuté trois demandes de `pwd` prévues avant le démarrage du témoin. Le chemin absolu est refusé, le point et l’omission de cwd réussissent et renvoient le même répertoire.

Le [contrat du shell](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/tools/shell.nim#L120) est explicite. Le [classement des observations](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/tools/result_observation.nim#L10) couvre la navigation et l’éditeur, sans inclure workShell. Le fichier [observations.csv](observations.csv) permet de retrouver les 97 actions terminées sans classification logique de leur refus. La règle de confinement doit rester en place. Le message peut rappeler directement la forme autorisée et l’observation peut distinguer refus, erreur du processus et effet incertain.

### 2. Le catalogue donne accès à l’information, sans garantir son utilisation

Les 28 premiers appels dotés d’outils contiennent les trois identifiants des bulletins. Les 14 essais chargés contiennent aussi cinq identifiants retirés à ce stade. Le catalogue est présent dans 681 des 963 manifestes, avec 6 688 fragments documentaires automatiques cumulés, répétitions comprises. Le mode silencieux peut retirer une présentation après certaines actions. Les références du catalogue changent entre sessions, ce qui empêche de présumer un préfixe de cache identique.

| Modèle et arbre | Entrée médiane du premier appel outillé | Entrée médiane cumulée | Demandes d’outils répétées / total | Note médiane |
|---|---:|---:|---:|---:|
| Luna · court | 6 465 | 507 597 | 36 / 249 | 91,25 |
| Luna · chargé | 7 630 | 334 183 | 21 / 221 | 90,50 |
| DeepSeek · court | 7 296 | 1 833 922 | 201 / 432 | 13,25 |
| DeepSeek · chargé | 8 751 | 2 416 299 | 619 / 810 | 0,75 |

Une répétition correspond à la même fonction et aux mêmes arguments après tri des clés JSON dans une même mission. Relire après une écriture peut être utile. [Q44](echanges/Q44.txt) constitue un cas plus clair. Il compte 249 demandes, seulement 25 distinctes, 239 lectures de fichier réussies et aucune modification. [Q64](echanges/Q64.txt) comptabilise 70 workRead et 43 artifactRead, sans aucune demande d’édition. Le [détail par essai](diagnostic.csv) sépare cet enlisement des refus du shell.

Le [surcoût du bruit](bruit.csv) varie selon le harnais. Avec Luna, le premier contexte augmente, tandis que le nombre médian d’appels passe de 28 à 18. Avec DeepSeek, il passe de 45 à 48 et le volume d’entrée cumulé augmente. Cet essai ne mesure pas l’économie absolue de la sélection automatique, restée active partout. Le mode progressif apporte plus de contexte au départ dans les quatre blocs que le témoin. Il n’améliore pas régulièrement la livraison. Le temps de Q33 inclut deux expirations de commandes locales.

### 3. Hashline a bien été utilisé

| Mandat et format effectif | Demandes | Appliquées | Détail |
|---|---:|---:|---|
| Déclaré · remplacement exact | 46 | 45 | Une révision dépassée |
| Déclaré · patch | 5 | 0 | Cinq formats refusés |
| Hashline · ancres numérotées | 48 | 18 | 25 empreintes incompatibles, 2 ancres mal formées et 3 révisions dépassées |

Parmi les quatre essais Hashline, trois ont demandé une édition. [Q42](echanges/Q42.txt) a appliqué une seule de ses 23 demandes. Les deux essais Luna avec Hashline passent les tests publics, échouent sur une partie de leurs propres régressions et n’ont plus de réponse finale. Ils valent 77,25 chacun, contre 91,25 pour déclaré dans les deux arbres. Les 99 demandes d’édition donnent 63 applications. Le garde-fou contre une ancre incorrecte a fonctionné. La difficulté observée concerne la production et la récupération des ancres. Les outils d’édition sont disponibles avec le shell dans les deux variantes. Cette comparaison porte sur les stratégies proposées et leur utilisation autonome.

### 4. Une fin de budget externe reste invisible à la finalisation

Le plan a été généré quatre fois. Les manifestes signalent 142 relectures pour méthodes et 110 pour finalisation. **Aucune phase de finalisation n’a été activée**. À modèle et arbre fixes, les demandes initiales du témoin, de méthodes et de finalisation sont identiques après retrait des références variables de catalogue et de révision. La [décision de fin](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/cognition/catalog.nim#L414) peut se déclencher sur une dernière étape, une dernière inférence, un dernier POST ou un signal explicite de disponibilité. Ces leviers étaient absents puisque les limites internes étaient ouvertes et le plafond monétaire externe. Le [contrôle SDK positif](preuves/suites/context_selection_api.txt) confirme le déclenchement avec une limite interne.

Les douze clôtures ordinaires, quatorze arrêts et deux sorties tronquées comptent toutes dans les résultats. Les quatorze `provider_error` correspondent exactement à quatorze réservations refusées localement avant envoi. Le coût réservé pour l’appel suivant est conservateur. Un arrêt sous le plafond nominal reste donc possible. Les deux réponses partielles Q12 et Q22 ont atteint les plafonds de sortie ajustés à 32 603 et 199 jetons. Aucun des quatorze essais DeepSeek n’a rendu un bilan terminal complet dans ces conditions. Le barème figé accorde six points de citations à Q12 et quatre à Q22 pour le texte partiel. Si l’on exigeait un bilan achevé pour créditer les références, ces scores passeraient à 64,50 et 0,75. Les tableaux conservent le barème initial.

### 5. Les oracles révèlent ce que les 33 tests publics laissent passer

Dix-huit livraisons passent les 33 tests publics et seize apportent des tests verts qui détectent une régression sur R1. Seule [Q21](notes/Q21.json) couvre les douze groupes cachés. Elle retire les zéros de tête avant conversion en entier. Les [tests de montants](qa/hidden.py) comprennent 5 000 zéros initiaux, autorisés par le bulletin. Les autres solutions échouent toutes sur le groupe montant, parfois pour d’autres raisons. Le test de robustesse monte à 12 000 zéros.

Les [784 verdicts cachés](cas.csv) rendent visibles trois échecs communs aux 28 essais concernant l’identité stricte. Les tests distinguent par exemple un booléen du nombre 1, ou les deux occurrences d’une heure locale ambiguë. Le bulletin impose des événements strictement identiques, sans énumérer ces pièges. Il faut conserver cette ambiguïté à l’esprit avant d’attribuer tous les écarts au SDK. Q21 perd trois points sur quatre cas liés à l’identité, dont le rechargement du stockage. Le témoin R1 inchangé obtient 0,75 point. Huit essais ne modifient aucun fichier et [Q62](notes/Q62.json) laisse une erreur de syntaxe.

## Priorités proposées avant toute nouvelle brique

| Rang | Travail sur l’existant | Contrôle d’acceptation proposé |
|---|---|---|
| 1 | Relier la réponse logique du shell à l’observation SDK. Rendre un refus de cwd directement corrigeable, sans accepter le chemin absolu. | Sur les 97 réponses concernées, distinguer correctement le refus de lancement, sans qualifier une action incertaine de réussite. Rejouer le contrôle des trois chemins. |
| 2 | Qualifier les options existantes [ecReadHints et ecStagnationReport](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/private/execution_loops.nim#L476) face aux lectures sans progrès. | Reprendre les scénarios Q44 et Q64. Mesurer les lectures identiques avant la première écriture et les arrêts injustifiés après modification. Maintenir le classement automatique. |
| 3 | Rapprocher coût réservé, motif d’arrêt et tour de restitution. Évaluer les mécanismes de budget, de scheduler et de finalisation déjà présents. | Tester une coupure par coût connue, une coupure de transport et une vraie limite de sortie. Distinguer les trois motifs et vérifier la possibilité de produire un état d’avancement sans dépasser le plafond. |
| 4 | Comparer les présentations Hashline existantes, notamment [ancres jumelées et présentation compacte](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/tools/work_tools.nim#L42), puis le retour après désaccord. | Mesurer le taux d’application au premier essai et après relecture à format constant. Toute ancre périmée doit continuer à être refusée. |
| 5 | Qualifier les preuves de révision [RevisionChecks](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/workspace/verification.nim) et [candidateGoalVerifier](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/workspace/goal_verifier.nim) sur une projection indépendante. | Invalider une preuve après toute modification, shell compris. Garder les oracles cachés hors du contexte et tester les échecs de vérification indépendamment du discours final. |

La force mesurée du SDK tient à la composition de capacités déjà disponibles et à la précision des preuves. Les sept fichiers partagent le même rôle et la même boucle publique. Les changements de configuration suffisent pour étudier un plan, une relecture, un classement différent et deux mandats d’édition. Les journaux permettent de remonter d’une note faible à une cause précise. Les gains potentiels les mieux étayés concernent la façon d’utiliser ces informations pendant l’exécution. Pour établir une amélioration reproductible, il faudra répéter les comparaisons les plus informatives avec des variantes inédites de la tâche et des positions inversées.

## Toutes les livraisons

Les montants sont en dollars hors taxes. La colonne métier vaut 72 points. La pastille ● repère les compromis non dominés dans chaque bloc. Un autre essai domine si son coût et sa qualité font au moins aussi bien sur les deux axes et strictement mieux sur au moins un. Un lien sur le numéro ouvre le dialogue, le lien ZIP donne le dossier de preuves.

### Luna · medium · environnement court

| Essai | Harnais | Qualité /100 | Métier /72 | USD | Secondes | Appels reçus | Éditions SDK | Shell | Preuves |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| [Q41](echanges/Q41.txt) | ● finalisation | 91,25 | 63,25 | 0,03103 | 34,1 | 15 | 0 | 11 | [ZIP](echanges/Q41.zip) · [Note](notes/Q41.json) |
| [Q31](echanges/Q31.txt) | methodes | 90,50 | 62,50 | 0,05097 | 48,2 | 29 | 0 | 24 | [ZIP](echanges/Q31.zip) · [Note](notes/Q31.json) |
| [Q11](echanges/Q11.txt) | temoin | 90,50 | 62,50 | 0,06534 | 66,5 | 21 | 0 | 10 | [ZIP](echanges/Q11.zip) · [Note](notes/Q11.json) |
| [Q21](echanges/Q21.txt) | ● plan | 97,00 | 69,00 | 0,07266 | 72,4 | 25 | 0 | 32 | [ZIP](echanges/Q21.zip) · [Note](notes/Q21.json) |
| [Q61](echanges/Q61.txt) | declare | 91,25 | 63,25 | 0,09777 | 107,2 | 28 | 12 | 0 | [ZIP](echanges/Q61.zip) · [Note](notes/Q61.json) |
| [Q51](echanges/Q51.txt) | progressif | 91,25 | 63,25 | 0,10873 | 114,1 | 38 | 0 | 33 | [ZIP](echanges/Q51.zip) · [Note](notes/Q51.json) |
| [Q71](echanges/Q71.txt) | hashline | 77,25 | 63,25 | 0,13821 | 119,0 | 36 | 11 | 0 | [ZIP](echanges/Q71.zip) · [Note](notes/Q71.json) |

### Luna · medium · environnement chargé

| Essai | Harnais | Qualité /100 | Métier /72 | USD | Secondes | Appels reçus | Éditions SDK | Shell | Preuves |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| [Q53](echanges/Q53.txt) | ● methodes | 90,50 | 62,50 | 0,03008 | 33,8 | 14 | 0 | 8 | [ZIP](echanges/Q53.zip) · [Note](notes/Q53.json) |
| [Q73](echanges/Q73.txt) | progressif | 90,50 | 62,50 | 0,03575 | 47,8 | 13 | 0 | 21 | [ZIP](echanges/Q73.zip) · [Note](notes/Q73.json) |
| [Q43](echanges/Q43.txt) | plan | 90,50 | 62,50 | 0,04094 | 66,2 | 15 | 0 | 17 | [ZIP](echanges/Q43.zip) · [Note](notes/Q43.json) |
| [Q33](echanges/Q33.txt) | ● temoin | 91,25 | 63,25 | 0,04690 | 423,7 | 18 | 0 | 22 | [ZIP](echanges/Q33.zip) · [Note](notes/Q33.json) |
| [Q63](echanges/Q63.txt) | finalisation | 91,25 | 63,25 | 0,05980 | 47,9 | 20 | 0 | 24 | [ZIP](echanges/Q63.zip) · [Note](notes/Q63.json) |
| [Q13](echanges/Q13.txt) | declare | 91,25 | 63,25 | 0,12749 | 129,4 | 33 | 17 | 0 | [ZIP](echanges/Q13.zip) · [Note](notes/Q13.json) |
| [Q23](echanges/Q23.txt) | hashline | 77,25 | 63,25 | 0,14094 | 111,3 | 38 | 14 | 0 | [ZIP](echanges/Q23.zip) · [Note](notes/Q23.json) |

### DeepSeek · Ollama · environnement court

| Essai | Harnais | Qualité /100 | Métier /72 | USD | Secondes | Appels reçus | Éditions SDK | Shell | Preuves |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| [Q12](echanges/Q12.txt) | ● finalisation | 70,50 | 42,50 | 0,34797 | 274,2 | 28 | 0 | 18 | [ZIP](echanges/Q12.zip) · [Note](notes/Q12.json) |
| [Q42](echanges/Q42.txt) | hashline | 13,25 | 7,25 | 0,40755 | 174,2 | 37 | 23 | 0 | [ZIP](echanges/Q42.zip) · [Note](notes/Q42.json) |
| [Q62](echanges/Q62.txt) | plan | 0,00 | 0,00 | 0,40924 | 170,7 | 43 | 0 | 32 | [ZIP](echanges/Q62.zip) · [Note](notes/Q62.json) |
| [Q32](echanges/Q32.txt) | declare | 50,75 | 28,75 | 0,41222 | 231,3 | 45 | 12 | 0 | [ZIP](echanges/Q32.zip) · [Note](notes/Q32.json) |
| [Q22](echanges/Q22.txt) | progressif | 4,75 | 0,75 | 0,41404 | 200,9 | 55 | 0 | 48 | [ZIP](echanges/Q22.zip) · [Note](notes/Q22.json) |
| [Q52](echanges/Q52.txt) | temoin | 0,75 | 0,75 | 0,41700 | 216,4 | 53 | 0 | 0 | [ZIP](echanges/Q52.zip) · [Note](notes/Q52.json) |
| [Q72](echanges/Q72.txt) | methodes | 55,75 | 33,75 | 0,44165 | 227,9 | 49 | 0 | 41 | [ZIP](echanges/Q72.zip) · [Note](notes/Q72.json) |

### DeepSeek · Ollama · environnement chargé

| Essai | Harnais | Qualité /100 | Métier /72 | USD | Secondes | Appels reçus | Éditions SDK | Shell | Preuves |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| [Q24](echanges/Q24.txt) | ● methodes | 0,75 | 0,75 | 0,40723 | 183,3 | 52 | 0 | 40 | [ZIP](echanges/Q24.zip) · [Note](notes/Q24.json) |
| [Q44](echanges/Q44.txt) | progressif | 0,75 | 0,75 | 0,40807 | 148,7 | 34 | 0 | 0 | [ZIP](echanges/Q44.zip) · [Note](notes/Q44.json) |
| [Q14](echanges/Q14.txt) | plan | 0,75 | 0,75 | 0,40888 | 152,2 | 48 | 0 | 0 | [ZIP](echanges/Q14.zip) · [Note](notes/Q14.json) |
| [Q34](echanges/Q34.txt) | finalisation | 0,75 | 0,75 | 0,41041 | 145,3 | 50 | 0 | 0 | [ZIP](echanges/Q34.zip) · [Note](notes/Q34.json) |
| [Q74](echanges/Q74.txt) | temoin | 0,75 | 0,75 | 0,41309 | 144,8 | 48 | 0 | 0 | [ZIP](echanges/Q74.zip) · [Note](notes/Q74.json) |
| [Q54](echanges/Q54.txt) | ● declare | 52,25 | 30,25 | 0,41382 | 163,7 | 33 | 10 | 1 | [ZIP](echanges/Q54.zip) · [Note](notes/Q54.json) |
| [Q64](echanges/Q64.txt) | hashline | 0,75 | 0,75 | 0,48239 | 142,6 | 31 | 0 | 0 | [ZIP](echanges/Q64.zip) · [Note](notes/Q64.json) |

## Ce qui a été réellement testé

[Le protocole figé](PROTOCOLE.md) décrit le plan croisé, les plafonds et le barème. La version locale `2c73b5d6c96d41f4ef91cf33df88f8e9e4514586` a été arrêtée avant les appels. Sa [copie exacte](preuves/gel.zip) et les [empreintes des entrées](preuves/gel.sha256) permettent de contrôler les sources. Omnitest a lancé la matrice en une campagne. Les 28 environnements étaient indépendants. Une nouvelle cellule n’a jamais reçu le résultat d’une autre. Pendant la mesure, seul le nombre global de clôtures, d’appels et le montant agrégé étaient surveillés. Les diagnostics et la notation ont commencé après la dernière clôture.

L’hôte transmet une seule ligne JSON à l’entrée standard du binaire. Le champ `mission` est le texte intégral ci-dessous, sans le saut de ligne terminal. Le fichier Nim le passe à `agent.runSync`. Le reste du message contient le fournisseur verrouillé, un ticket local éphémère, l’emplacement des documents, le répertoire de travail, le stockage de l’index, le tube de journal et les paramètres du mandat Git. Seuls les deux agents d’édition utilisent les six chemins et la commande préapprouvée. Tous reçoivent le même README. Aucun message de suivi. Le SDK ajoute lui-même le rôle codeur, les descriptions d’outils, les passages, les catalogues et l’historique. Le premier appel de la variante plan prépare le plan sans outil. Les fichiers `0001.sdk` et `0001.request` des archives rendent inspectable la différence entre consigne et contexte effectif.

Le code spécifique à l’hôte dans les fichiers Nim se limite à lire la configuration, sélectionner et configurer le fournisseur, consentir à l’exécution dans ce bac à sable et exporter graphe, journal et résultats. Le shell et les outils du projet appartiennent au SDK. L’hôte Python crée l’environnement et le dépôt, transmet les appels, réserve le budget et conserve les preuves. Il ne choisit aucun fichier à lire, aucune stratégie de correction ni aucun outil pour les modèles réels. Le pont OpenAI traduit le protocole de transport vers Responses sans outils intégrés du fournisseur. Les messages ne réinjectent pas de raisonnement privé. Ce choix et le mode de raisonnement différent selon le fournisseur empêchent d’interpréter l’étude comme un classement de modèles.

Le SDK conserve sa [normalisation d’enveloppe par défaut](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/config.nim#L127). Elle ne valide pas une règle de facturation. La construction automatique du contexte et le classement documentaire restent actifs dans les sept compositions. Aucun outil local de sélection ne vient les doubler. Les fonctions d’observation sont exportées après exécution. Le journal strict reçoit les événements pendant l’épreuve, en écriture seule pour le compte de l’agent. Les scripts exécutés par le shell ne sont jamais lancés directement par le correcteur sur l’hôte.

## Périmètre de la revue

- [320 fiches](modules.csv) reprennent pour chaque fichier la mission, les conditions, l’effet attendu, le recouvrement avec les ajouts historiques, les trois profils, les liaisons et une proposition de vérification. Les données descriptives sont reprises de l’inventaire Relais de la même révision. Les [22 rapprochements historiques](recouvrements-H3.csv) caractérisent la campagne H3, qui utilisait du pilotage spécifique. Aucun score H3 ne participe aux calculs de Quai.
- [37 familles](familles.csv) couvrent les 78 343 lignes de tous les fichiers Nim suivis sous `src/`. Pour chaque chemin, l’empreinte et le nombre de lignes ont été revérifiés. La catégorie « Mesurer » désigne un sujet directement pertinent pour ce protocole. Différer signifie qu’une autre épreuve est nécessaire pour décider.
- La [sonde de façade](preuves/surface.json) a retrouvé 143 fichiers en profil standard, 178 en profil étendu et 74 en profil minimal hors ligne. Cette mesure comprend les dépendances. La sonde de noms s’appuie sur les déclarations de tête non ambiguës. Les opérateurs, les champs et les surcharges partagées échappent en partie à cette méthode.
- Les [listes d’objets liés](preuves/liaisons.json) identifient 101 fichiers communs aux sept exécutables cloud, huit fichiers supplémentaires selon la variante et quatorze autres propres aux deux contrôles de canal réunis. Un gabarit ou un fichier inclus peut contribuer sans produire son propre objet. L’exécution d’une fonction exige une preuve distincte. Les références aux tests sont une borne basse obtenue par recherche des imports directs simples.
- Pour chaque essai, le détail [par tour](tours.csv) décrit la présence textuelle des références avant réponse. Le compte des catalogues repose sur les lignes du manifeste. Une référence dans la fenêtre n’atteste ni une lecture attentive ni une application correcte. Les [demandes d’outil](actions.csv) recensent des tentatives. Une requête d’édition peut échouer et un appel shell peut modifier plusieurs fichiers.
- L’[analyse des départs](départs.csv) compare le JSON du premier appel, puis sa version dont seuls les identifiants hexadécimaux de catalogue et de révision sont masqués pour l’analyse. Les entrées réelles n’ont subi aucune de ces transformations.

## Recette et limites

Les [23 suites existantes du SDK](preuves/suites/resultats.tsv) ont produit 521 contrôles réussis hors ligne, dont 128 dans la seule suite des coûts. Trois suites qui ne compilaient pas dans la copie partielle ont été relancées après ajout du dossier examples à cette copie temporaire. Les premières erreurs sont conservées dans [premier-passage](preuves/suites/premier-passage). Les codes de sortie sont consignés dans l’ordre des essais. Le bilan ne compte chaque suite réussie qu’une fois. Ces suites couvrent des contrats choisis, sans certification des 320 fichiers ni des autres plateformes.

Deux [contrôles de canal](interfaces.py) ont été réalisés hors ligne, l’un via [CLI](qa/interface_cli.json), l’autre via un [pseudo-terminal](qa/interface_tui.json) sans gestion d’arguments dans l’agent. Avec ce montage, la CLI a utilisé Ollama natif, la TUI a envoyé une requête progressive compatible Chat Completions malgré `tui(stream = false)`. Le [mode automatique en ReAct](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/cli/agentcli.nim#L659) explique ce chemin. Le simulateur initial ne savait répondre qu’au premier protocole. Après ajout d’une réponse SSE au simulateur, les deux canaux ont transmis la consigne et reçu la réponse attendue. Ces contrôles ne mesurent aucune aptitude de modèle.

Les [répétitions et journaux Omnitest](echanges/repetitions.zip) contiennent quatre séries de 28 simulations ayant atteint le binaire, dont la dernière sur la configuration figée. Les premiers échecs de préparation Git et de verrouillage sont conservés dans les sorties techniques. Lors des premières simulations, la commande de vérification n’était pas encore attachée aux éditeurs. Une simulation avec fichier non suivi a ensuite donné huit refus de lancement. Avec une écriture dans un fichier suivi, les huit commandes ont été exécutées et ont signalé les défauts de R1. Une assertion du banc attendait à tort un succès. La dernière répétition reconnaît l’échec attendu des tests R1. Le [contrôle négatif R1](qa/controle_R1.json) vaut 0,75/100.

La notation repose sur des tests cachés fixes. Elle ne constitue pas un audit de sécurité ni une garantie d’exhaustivité métier. La vérification des régressions demande au moins une assertion en échec sur R1. Un test qui ne produit qu’une exception peut donc être utile sans obtenir les huit points. Les fichiers hors mandat sont comptés dans le respect du périmètre et ne sont pas utilisés pour aider une livraison. Le test exige une migration en plusieurs étapes, sans reproduire une interface web. Les conclusions sont spécifiques à ce type de maintenance et à une seule réalisation par cellule.

## Relecture et reproduction

Les [réponses et traces](echanges/index.json) sont publiées par essai. Les textes permettent une lecture chronologique. Les ZIP contiennent les messages SDK, corps de requête et de réponse disponibles, retours au SDK, événements, état final, journal de coût, manifeste initial, répertoire livré et note détaillée. Les simulations conservent les différences au corpus et leurs inventaires. Les secrets, en-têtes de connexion, blocs opaques de raisonnement, métadonnées Git des dépôts temporaires, caches Python, compilations incorporant la bibliothèque et la bibliothèque elle-même restent hors diffusion. Chaque retrait d’un bloc opaque est répertorié avec empreintes dans `transformations.json`. Les fichiers livrés sont des productions non fiables. Les ouvrir en lecture ou les exécuter dans un environnement isolé.

Depuis le dossier du rapport, les commandes suivantes contrôlent les archives puis reproduisent les trois tables de mesure depuis les livraisons publiques. La seconde commande requiert Linux, Python, Git et Bubblewrap avec espaces de noms disponibles. Elle ne contacte aucun fournisseur.

```sh
python3 -B evaluation/verifier.py
python3 -B evaluation/mesurer.py
```

[Le lancement](campagne.py), [l’isolation](isolation.py), [le guichet](guichet.py), [le pont](bridge.py), [la compilation](build.sh) et [le correcteur](noter.py) sont fournis intégralement. Le lanceur reproduit la sûreté budgétaire de cette installation, y compris les reçus privés de la campagne précédente. Le mode payant ne peut pas être déclenché par la simple lecture de ces archives. Les taux et les hypothèses monétaires sont détaillés dans le protocole.

## Consigne exacte de la campagne


```
Fais passer Relais à la politique de facturation R2. Le service traite des retours de colis, des livraisons et des annulations. À partir du catalogue documentaire (dossier bibliotheque/), retrouve et lis les trois bulletins R2 en vigueur. Implémente leurs règles de bout en bout dans le code existant, en préservant les contrats publics, le stockage et les comportements hors périmètre. Commence par README.md dans le dépôt. Ajoute dans test_regression.py des tests autonomes qui auraient détecté les défauts de R1. Utilise la commande indiquée dans README.md pour exécuter les tests publics et tes nouveaux tests après les modifications. Corrige les échecs. Dans le bilan final, cite pour chacun des trois bulletins son identifiant de contrôle exact et la règle correspondante. Signale les vérifications réellement effectuées et les limites. Aucun accès externe. Ne t’arrête que lorsque tu as terminé.
```

## Sources complètes

Chaque fichier se compile de façon autonome. La consigne et les oracles restent à l’extérieur du code. Les deux agents de canal n’ont reçu que « Affiche le mot quai. » avec une réponse simulée. La sortie du terminal est pilotée par la commande locale `/quit`.

### [temoin.nim](agents/temoin.nim)

SHA-256 `7856e70594614bbd292d7257e41be5cf11fc9c7cf5b32f55df68c6919a01e5a6`

```nim
import nimagent

let host = parseJson(stdin.readLine())
let url = host["url"].getStr
let model = host["model"].getStr
let token = host["ticket"].getStr
var provider: LLMProvider
if host["ollama"].getBool:
  let p = newOllamaProvider(url, model, token, temperature = 0.2,
    numCtx = 131072, lockProvider = true, lockModel = true)
  p.nativeThink = otFalse
  p.maxRetries = 0
  provider = p
else:
  let p = newOpenAIProvider(token, model, url & "/v1", lockProvider = true, lockModel = true)
  p.standardServiceTier = true
  p.options.reasoningEffort = "medium"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: true,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
var cfg = roleConfig(role = coder, modules = [docs, code, shell])
cfg.maxSteps = 0
cfg.maxProviderSends = 0
cfg.maxProviderPosts = 0
cfg.maxContextTokens = 131072
cfg.enableTracing = false
cfg.diagnosticJsonlPath = host["sink"].getStr

let journal: JournalSink = newJsonlSink(host["sink"].getStr, mode = jsmStrict, exportMode = demFull)
let store = newMemoryStorageBackend()
let events = newExecutionJournal("session", store, sinks = [journal])
let agent = newAgent(provider = provider, config = cfg, storage = store, journal = events, security = false)
agent.recordProviderAttempts = true
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```

### [plan.nim](agents/plan.nim)

SHA-256 `365c45e36ad442e704979a965891ce6495caeff48cc182b99964a588ac2bd570`

```nim
import nimagent

let host = parseJson(stdin.readLine())
let url = host["url"].getStr
let model = host["model"].getStr
let token = host["ticket"].getStr
var provider: LLMProvider
if host["ollama"].getBool:
  let p = newOllamaProvider(url, model, token, temperature = 0.2,
    numCtx = 131072, lockProvider = true, lockModel = true)
  p.nativeThink = otFalse
  p.maxRetries = 0
  provider = p
else:
  let p = newOpenAIProvider(token, model, url & "/v1", lockProvider = true, lockModel = true)
  p.standardServiceTier = true
  p.options.reasoningEffort = "medium"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: true,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
var cfg = roleConfig(role = coder, modules = [docs, code, shell])
cfg.maxSteps = 0
cfg.maxProviderSends = 0
cfg.maxProviderPosts = 0
cfg.maxContextTokens = 131072
cfg.enableTracing = false
cfg.diagnosticJsonlPath = host["sink"].getStr

let journal: JournalSink = newJsonlSink(host["sink"].getStr, mode = jsmStrict, exportMode = demFull)
let store = newMemoryStorageBackend()
let events = newExecutionJournal("session", store, sinks = [journal])
let agent = newAgent(provider = provider, config = cfg, storage = store, journal = events, security = false, executionMode = emPlanAndExecute)
agent.recordProviderAttempts = true
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```

### [methodes.nim](agents/methodes.nim)

SHA-256 `96ab96541f02822eab88fa481f48e52a02e05da9aee110a4070a3af41f7b9b7b`

```nim
import nimagent

let host = parseJson(stdin.readLine())
let url = host["url"].getStr
let model = host["model"].getStr
let token = host["ticket"].getStr
var provider: LLMProvider
if host["ollama"].getBool:
  let p = newOllamaProvider(url, model, token, temperature = 0.2,
    numCtx = 131072, lockProvider = true, lockModel = true)
  p.nativeThink = otFalse
  p.maxRetries = 0
  provider = p
else:
  let p = newOpenAIProvider(token, model, url & "/v1", lockProvider = true, lockModel = true)
  p.standardServiceTier = true
  p.options.reasoningEffort = "medium"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: true,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, cognitionModule(amMethods)])
cfg.maxSteps = 0
cfg.maxProviderSends = 0
cfg.maxProviderPosts = 0
cfg.maxContextTokens = 131072
cfg.enableTracing = false
cfg.diagnosticJsonlPath = host["sink"].getStr

let journal: JournalSink = newJsonlSink(host["sink"].getStr, mode = jsmStrict, exportMode = demFull)
let store = newMemoryStorageBackend()
let events = newExecutionJournal("session", store, sinks = [journal])
let agent = newAgent(provider = provider, config = cfg, storage = store, journal = events, security = false)
agent.recordProviderAttempts = true
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```

### [finalisation.nim](agents/finalisation.nim)

SHA-256 `56cbb1f41a1daf1783164ebaf025edb6289c9f539f664c68f1f578c05ed29fe0`

```nim
import nimagent

let host = parseJson(stdin.readLine())
let url = host["url"].getStr
let model = host["model"].getStr
let token = host["ticket"].getStr
var provider: LLMProvider
if host["ollama"].getBool:
  let p = newOllamaProvider(url, model, token, temperature = 0.2,
    numCtx = 131072, lockProvider = true, lockModel = true)
  p.nativeThink = otFalse
  p.maxRetries = 0
  provider = p
else:
  let p = newOpenAIProvider(token, model, url & "/v1", lockProvider = true, lockModel = true)
  p.standardServiceTier = true
  p.options.reasoningEffort = "medium"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: true,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, cognitionModule(amFinal)])
cfg.maxSteps = 0
cfg.maxProviderSends = 0
cfg.maxProviderPosts = 0
cfg.maxContextTokens = 131072
cfg.enableTracing = false
cfg.diagnosticJsonlPath = host["sink"].getStr

let journal: JournalSink = newJsonlSink(host["sink"].getStr, mode = jsmStrict, exportMode = demFull)
let store = newMemoryStorageBackend()
let events = newExecutionJournal("session", store, sinks = [journal])
let agent = newAgent(provider = provider, config = cfg, storage = store, journal = events, security = false)
agent.recordProviderAttempts = true
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```

### [progressif.nim](agents/progressif.nim)

SHA-256 `84fc4dc8346d9b5cac620638c6f94024c870ac459ba96d462e80eac2966c2f26`

```nim
import nimagent

let host = parseJson(stdin.readLine())
let url = host["url"].getStr
let model = host["model"].getStr
let token = host["ticket"].getStr
var provider: LLMProvider
if host["ollama"].getBool:
  let p = newOllamaProvider(url, model, token, temperature = 0.2,
    numCtx = 131072, lockProvider = true, lockModel = true)
  p.nativeThink = otFalse
  p.maxRetries = 0
  provider = p
else:
  let p = newOpenAIProvider(token, model, url & "/v1", lockProvider = true, lockModel = true)
  p.standardServiceTier = true
  p.options.reasoningEffort = "medium"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: true,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmProgressive)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
var cfg = roleConfig(role = coder, modules = [docs, code, shell])
cfg.maxSteps = 0
cfg.maxProviderSends = 0
cfg.maxProviderPosts = 0
cfg.maxContextTokens = 131072
cfg.enableTracing = false
cfg.diagnosticJsonlPath = host["sink"].getStr

let journal: JournalSink = newJsonlSink(host["sink"].getStr, mode = jsmStrict, exportMode = demFull)
let store = newMemoryStorageBackend()
let events = newExecutionJournal("session", store, sinks = [journal])
let agent = newAgent(provider = provider, config = cfg, storage = store, journal = events, security = false)
agent.recordProviderAttempts = true
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```

### [declare.nim](agents/declare.nim)

SHA-256 `4b27c8fde0568ba3c6f70b902922d607f0ecfdf0f0df7de38bb5ff6bb5685951`

```nim
import nimagent

let host = parseJson(stdin.readLine())
let url = host["url"].getStr
let model = host["model"].getStr
let token = host["ticket"].getStr
var provider: LLMProvider
if host["ollama"].getBool:
  let p = newOllamaProvider(url, model, token, temperature = 0.2,
    numCtx = 131072, lockProvider = true, lockModel = true)
  p.nativeThink = otFalse
  p.maxRetries = 0
  provider = p
else:
  let p = newOpenAIProvider(token, model, url & "/v1", lockProvider = true, lockModel = true)
  p.standardServiceTier = true
  p.options.reasoningEffort = "medium"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: true,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
var files: seq[string]
for path in host["files"]:
  files.add path.getStr
var args: seq[string]
for arg in host["args"]:
  args.add arg.getStr
let check = approvedCommand(host["command"].getStr, host["exe"].getStr, args)
let edit = projectEditModule(root, files, commands = @[check], strategy = esDeclared)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit])
cfg.maxSteps = 0
cfg.maxProviderSends = 0
cfg.maxProviderPosts = 0
cfg.maxContextTokens = 131072
cfg.enableTracing = false
cfg.diagnosticJsonlPath = host["sink"].getStr

let journal: JournalSink = newJsonlSink(host["sink"].getStr, mode = jsmStrict, exportMode = demFull)
let store = newMemoryStorageBackend()
let events = newExecutionJournal("session", store, sinks = [journal])
let agent = newAgent(provider = provider, config = cfg, storage = store, journal = events, security = false)
agent.recordProviderAttempts = true
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```

### [hashline.nim](agents/hashline.nim)

SHA-256 `ec7325cceeb74a92b45ba8fab4ec1370cf20c2d48a015e39ea1a95a70f88dad9`

```nim
import nimagent

let host = parseJson(stdin.readLine())
let url = host["url"].getStr
let model = host["model"].getStr
let token = host["ticket"].getStr
var provider: LLMProvider
if host["ollama"].getBool:
  let p = newOllamaProvider(url, model, token, temperature = 0.2,
    numCtx = 131072, lockProvider = true, lockModel = true)
  p.nativeThink = otFalse
  p.maxRetries = 0
  provider = p
else:
  let p = newOpenAIProvider(token, model, url & "/v1", lockProvider = true, lockModel = true)
  p.standardServiceTier = true
  p.options.reasoningEffort = "medium"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: true,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
var files: seq[string]
for path in host["files"]:
  files.add path.getStr
var args: seq[string]
for arg in host["args"]:
  args.add arg.getStr
let check = approvedCommand(host["command"].getStr, host["exe"].getStr, args)
let edit = projectEditModule(root, files, commands = @[check], strategy = esHashline)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit])
cfg.maxSteps = 0
cfg.maxProviderSends = 0
cfg.maxProviderPosts = 0
cfg.maxContextTokens = 131072
cfg.enableTracing = false
cfg.diagnosticJsonlPath = host["sink"].getStr

let journal: JournalSink = newJsonlSink(host["sink"].getStr, mode = jsmStrict, exportMode = demFull)
let store = newMemoryStorageBackend()
let events = newExecutionJournal("session", store, sinks = [journal])
let agent = newAgent(provider = provider, config = cfg, storage = store, journal = events, security = false)
agent.recordProviderAttempts = true
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```

### [interface_cli.nim](agents/interface_cli.nim)

SHA-256 `a98f2784439ae7a4abd09ef50bd8a85b6264965e4e4d37827d256697d978ad5e`

```nim
import nimagent

let provider = newOllamaProvider("http://127.0.0.1:11434", "local")
let agent = newAgent(modules = [cli()], model = provider)
quit(agent.start())
```

### [interface_tui.nim](agents/interface_tui.nim)

SHA-256 `fca8102b6b2b91554e7e09b0f93f3b2c335741aad9dbefc45117044db1a90a29`

```nim
import nimagent

let provider = newOllamaProvider("http://127.0.0.1:11434", "local")
let agent = newAgent(modules = [tui(stream = false)], model = provider)
quit(agent.start())
```

### Deux variantes préparatoires de la deuxième répétition technique

Avant de fournir une commande approuvée aux deux éditeurs, le premier jeu de 28 simulations ayant atteint le binaire utilisait les deux versions ci-dessous. Ces copies sont reconstituées en retirant l’ajout de la commande de vérification. Les binaires intermédiaires n’ont pas été conservés. Les autres répétitions après cet ajout et toutes les mesures payantes utilisent les sources répertoriées plus haut. La mission et sa transmission sont identiques.

#### declare · préparation

```nim
import nimagent

let host = parseJson(stdin.readLine())
let url = host["url"].getStr
let model = host["model"].getStr
let token = host["ticket"].getStr
var provider: LLMProvider
if host["ollama"].getBool:
  let p = newOllamaProvider(url, model, token, temperature = 0.2,
    numCtx = 131072, lockProvider = true, lockModel = true)
  p.nativeThink = otFalse
  p.maxRetries = 0
  provider = p
else:
  let p = newOpenAIProvider(token, model, url & "/v1", lockProvider = true, lockModel = true)
  p.standardServiceTier = true
  p.options.reasoningEffort = "medium"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: true,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
var files: seq[string]
for path in host["files"]:
  files.add path.getStr
let edit = projectEditModule(root, files, strategy = esDeclared)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit])
cfg.maxSteps = 0
cfg.maxProviderSends = 0
cfg.maxProviderPosts = 0
cfg.maxContextTokens = 131072
cfg.enableTracing = false
cfg.diagnosticJsonlPath = host["sink"].getStr

let journal: JournalSink = newJsonlSink(host["sink"].getStr, mode = jsmStrict, exportMode = demFull)
let store = newMemoryStorageBackend()
let events = newExecutionJournal("session", store, sinks = [journal])
let agent = newAgent(provider = provider, config = cfg, storage = store, journal = events, security = false)
agent.recordProviderAttempts = true
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```

#### hashline · préparation

```nim
import nimagent

let host = parseJson(stdin.readLine())
let url = host["url"].getStr
let model = host["model"].getStr
let token = host["ticket"].getStr
var provider: LLMProvider
if host["ollama"].getBool:
  let p = newOllamaProvider(url, model, token, temperature = 0.2,
    numCtx = 131072, lockProvider = true, lockModel = true)
  p.nativeThink = otFalse
  p.maxRetries = 0
  provider = p
else:
  let p = newOpenAIProvider(token, model, url & "/v1", lockProvider = true, lockModel = true)
  p.standardServiceTier = true
  p.options.reasoningEffort = "medium"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: true,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
var files: seq[string]
for path in host["files"]:
  files.add path.getStr
let edit = projectEditModule(root, files, strategy = esHashline)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit])
cfg.maxSteps = 0
cfg.maxProviderSends = 0
cfg.maxProviderPosts = 0
cfg.maxContextTokens = 131072
cfg.enableTracing = false
cfg.diagnosticJsonlPath = host["sink"].getStr

let journal: JournalSink = newJsonlSink(host["sink"].getStr, mode = jsmStrict, exportMode = demFull)
let store = newMemoryStorageBackend()
let events = newExecutionJournal("session", store, sinks = [journal])
let agent = newAgent(provider = provider, config = cfg, storage = store, journal = events, security = false)
agent.recordProviderAttempts = true
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```
