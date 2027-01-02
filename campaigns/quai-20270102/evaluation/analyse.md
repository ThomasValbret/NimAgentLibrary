# Quai · Quelles capacités de NimAgentLibrary améliorer en premier ?

**Je traiterais d’abord les répétitions sans progrès et les retours du shell.** Dans l’environnement chargé sur Ollama, les trois bulletins utiles étaient déjà présents par leur identifiant au premier appel outillé des sept harnais. Six ont laissé le projet intact. Le seul à livrer a utilisé l’éditeur déclaré, la commande approuvée et le shell. Son résultat passe les 33 tests publics, mais seulement cinq des douze groupes cachés. Ajouter des outils ne suffira pas à résoudre ce problème.

[Tableau interactif hors ligne](../quai.html) · [Mesures](../mesures.csv) · [Contrastes à modèle égal](../contrastes.csv) · [320 fiches du SDK](../modules.csv) · [Protocole](../PROTOCOLE.md) · [Consigne](../mission.txt) · [Sources](../agents)

Le SDK est resté à la révision [7d8af1aa](https://github.com/ThomasValbret/NimAgentLibrary/tree/7d8af1aa3ead10208aec5b5240f386e64a3aacd9). Aucun module ajouté, aucun changement dans la bibliothèque. Les 28 essais isolés ont été lancés par Omnitest, exécution `run-20270102T044646-8a098720fabf727e`. Ils totalisent 949 appels facturables estimés, 36 583 775 jetons d’entrée dont 21 928 122 lus en cache, 503 609 en sortie et 1 712 demandes d’outils. Les contrôles hors ligne ont reproduit les trois tables de mesure depuis les ZIP publics.

**Coût du nouvel essai estimé à 6,84018 USD, soit 6,46 € hors taxes.** Le cumul avec les deux séries Gazette atteint environ 13,09 € hors taxes, soit 15,71 € avec une provision hypothétique de 20 %. J’ai utilisé le reliquat des 20 € antérieurs. Aucun nouveau crédit n’a été supposé. Les [tarifs et le taux retenu](../PROTOCOLE.md) donnent une estimation à partir des usages reçus. Ils ne constituent pas une facture.

## Harnais à conserver comme références

Chaque case correspond à une seule réalisation. Les écarts servent à choisir les prochaines vérifications. Aucune moyenne entre fournisseurs ne sert à sélectionner un agent. Le [tableau des compromis](../frontières.csv) compare coût et qualité à modèle et environnement fixes.

| Bloc | Essai à retenir | Note | USD | Pourquoi |
|---|---|---:|---:|---|
| Luna, 21 fichiers | [Q21 · plan](../echanges/Q21.txt) | 97 | 0,07266 | Seule livraison avec les 12 familles métier. Douze nouveaux tests, tous verts. |
| Luna, 21 fichiers | [Q41 · finalisation](../echanges/Q41.txt) | 91,25 | 0,03103 | Le moins cher de ce bloc. Aucun déclenchement de la finalisation. |
| Luna, 294 fichiers | [Q53 · méthodes](../echanges/Q53.txt) | 90,50 | 0,03008 | Quatorze appels et neuf régressions. Le [témoin Q33](../echanges/Q33.txt) gagne 0,75 point pour 0,04690 USD. |
| DeepSeek, 21 fichiers | [Q12 · finalisation](../echanges/Q12.txt) | 70,50 | 0,34797 | Meilleur score et plus faible coût de ce bloc. Réponse tronquée. Le code passe les tests publics et 56 tests ajoutés. |
| DeepSeek, 294 fichiers | [Q54 · déclaré](../echanges/Q54.txt) | 52,25 | 0,41382 | Dix éditions appliquées et 50 tests ajoutés. Seule modification du corpus dans ce bloc. Arrêt budgétaire. |

Pour une prochaine comparaison courte, je garderais **témoin, plan et méthodes** sous Luna, avec le même shell. Pour Ollama, je garderais **déclaré** dans les deux arbres. Il a produit des corrections vérifiables en [Q32](../notes/Q32.json) et [Q54](../notes/Q54.json). Je lui opposerais la relecture des observations avec une gestion explicite de la stagnation. Sur l’arbre court, les résultats de Q12 en font une piste à répliquer. Le test ne permet pas de créditer la finalisation de son avantage.

## Ce que les traces changent dans le diagnostic

### 1. Une commande terminée peut contenir un refus

Le journal donne 1 711 événements `jekToolCompleted` et un `jekToolDenied`. Dans le détail des 382 demandes de shell, 251 sont au statut ok, 97 denied, 31 nonzero_exit, 2 timed_out et une demande est bloquée avant exécution. Les 97 refus internes indiquent tous `invalid working directory` pour `cwd=/travail`. Le schéma exige un chemin relatif. Les [48 tentatives de Q22](../echanges/Q22.txt) et les [40 de Q24](../echanges/Q24.txt) ont toutes échoué de cette manière. Le contrôle [à fournisseur simulé](../preuves/controle_cwd.zip) a exécuté trois demandes de `pwd` prévues avant le démarrage du témoin. Le chemin absolu est refusé, le point et l’omission de cwd réussissent et renvoient le même répertoire.

Le [contrat du shell](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/tools/shell.nim#L120) est explicite. Le [classement des observations](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/tools/result_observation.nim#L10) couvre la navigation et l’éditeur, sans inclure workShell. Le fichier [observations.csv](../observations.csv) permet de retrouver les 97 actions terminées sans classification logique de leur refus. La règle de confinement doit rester en place. Le message peut rappeler directement la forme autorisée et l’observation peut distinguer refus, erreur du processus et effet incertain.

### 2. Le catalogue donne accès à l’information, sans garantir son utilisation

Les 28 premiers appels dotés d’outils contiennent les trois identifiants des bulletins. Les 14 essais chargés contiennent aussi cinq identifiants retirés à ce stade. Le catalogue est présent dans 681 des 963 manifestes, avec 6 688 fragments documentaires automatiques cumulés, répétitions comprises. Le mode silencieux peut retirer une présentation après certaines actions. Les références du catalogue changent entre sessions, ce qui empêche de présumer un préfixe de cache identique.

| Modèle et arbre | Entrée médiane du premier appel outillé | Entrée médiane cumulée | Demandes d’outils répétées / total | Note médiane |
|---|---:|---:|---:|---:|
| Luna · court | 6 465 | 507 597 | 36 / 249 | 91,25 |
| Luna · chargé | 7 630 | 334 183 | 21 / 221 | 90,50 |
| DeepSeek · court | 7 296 | 1 833 922 | 201 / 432 | 13,25 |
| DeepSeek · chargé | 8 751 | 2 416 299 | 619 / 810 | 0,75 |

Une répétition correspond à la même fonction et aux mêmes arguments après tri des clés JSON dans une même mission. Relire après une écriture peut être utile. [Q44](../echanges/Q44.txt) constitue un cas plus clair. Il compte 249 demandes, seulement 25 distinctes, 239 lectures de fichier réussies et aucune modification. [Q64](../echanges/Q64.txt) comptabilise 70 workRead et 43 artifactRead, sans aucune demande d’édition. Le [détail par essai](../diagnostic.csv) sépare cet enlisement des refus du shell.

Le [surcoût du bruit](../bruit.csv) varie selon le harnais. Avec Luna, le premier contexte augmente, tandis que le nombre médian d’appels passe de 28 à 18. Avec DeepSeek, il passe de 45 à 48 et le volume d’entrée cumulé augmente. Cet essai ne mesure pas l’économie absolue de la sélection automatique, restée active partout. Le mode progressif apporte plus de contexte au départ dans les quatre blocs que le témoin. Il n’améliore pas régulièrement la livraison. Le temps de Q33 inclut deux expirations de commandes locales.

### 3. Hashline a bien été utilisé

| Mandat et format effectif | Demandes | Appliquées | Détail |
|---|---:|---:|---|
| Déclaré · remplacement exact | 46 | 45 | Une révision dépassée |
| Déclaré · patch | 5 | 0 | Cinq formats refusés |
| Hashline · ancres numérotées | 48 | 18 | 25 empreintes incompatibles, 2 ancres mal formées et 3 révisions dépassées |

Parmi les quatre essais Hashline, trois ont demandé une édition. [Q42](../echanges/Q42.txt) a appliqué une seule de ses 23 demandes. Les deux essais Luna avec Hashline passent les tests publics, échouent sur une partie de leurs propres régressions et n’ont plus de réponse finale. Ils valent 77,25 chacun, contre 91,25 pour déclaré dans les deux arbres. Les 99 demandes d’édition donnent 63 applications. Le garde-fou contre une ancre incorrecte a fonctionné. La difficulté observée concerne la production et la récupération des ancres. Les outils d’édition sont disponibles avec le shell dans les deux variantes. Cette comparaison porte sur les stratégies proposées et leur utilisation autonome.

### 4. Une fin de budget externe reste invisible à la finalisation

Le plan a été généré quatre fois. Les manifestes signalent 142 relectures pour méthodes et 110 pour finalisation. **Aucune phase de finalisation n’a été activée**. À modèle et arbre fixes, les demandes initiales du témoin, de méthodes et de finalisation sont identiques après retrait des références variables de catalogue et de révision. La [décision de fin](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/cognition/catalog.nim#L414) peut se déclencher sur une dernière étape, une dernière inférence, un dernier POST ou un signal explicite de disponibilité. Ces leviers étaient absents puisque les limites internes étaient ouvertes et le plafond monétaire externe. Le [contrôle SDK positif](../preuves/suites/context_selection_api.txt) confirme le déclenchement avec une limite interne.

Les douze clôtures ordinaires, quatorze arrêts et deux sorties tronquées comptent toutes dans les résultats. Les quatorze `provider_error` correspondent exactement à quatorze réservations refusées localement avant envoi. Le coût réservé pour l’appel suivant est conservateur. Un arrêt sous le plafond nominal reste donc possible. Les deux réponses partielles Q12 et Q22 ont atteint les plafonds de sortie ajustés à 32 603 et 199 jetons. Aucun des quatorze essais DeepSeek n’a rendu un bilan terminal complet dans ces conditions. Le barème figé accorde six points de citations à Q12 et quatre à Q22 pour le texte partiel. Si l’on exigeait un bilan achevé pour créditer les références, ces scores passeraient à 64,50 et 0,75. Les tableaux conservent le barème initial.

### 5. Les oracles révèlent ce que les 33 tests publics laissent passer

Dix-huit livraisons passent les 33 tests publics et seize apportent des tests verts qui détectent une régression sur R1. Seule [Q21](../notes/Q21.json) couvre les douze groupes cachés. Elle retire les zéros de tête avant conversion en entier. Les [tests de montants](../qa/hidden.py) comprennent 5 000 zéros initiaux, autorisés par le bulletin. Les autres solutions échouent toutes sur le groupe montant, parfois pour d’autres raisons. Le test de robustesse monte à 12 000 zéros.

Les [784 verdicts cachés](../cas.csv) rendent visibles trois échecs communs aux 28 essais concernant l’identité stricte. Les tests distinguent par exemple un booléen du nombre 1, ou les deux occurrences d’une heure locale ambiguë. Le bulletin impose des événements strictement identiques, sans énumérer ces pièges. Il faut conserver cette ambiguïté à l’esprit avant d’attribuer tous les écarts au SDK. Q21 perd trois points sur quatre cas liés à l’identité, dont le rechargement du stockage. Le témoin R1 inchangé obtient 0,75 point. Huit essais ne modifient aucun fichier et [Q62](../notes/Q62.json) laisse une erreur de syntaxe.

## Priorités proposées avant toute nouvelle brique

| Rang | Travail sur l’existant | Contrôle d’acceptation proposé |
|---|---|---|
| 1 | Relier la réponse logique du shell à l’observation SDK. Rendre un refus de cwd directement corrigeable, sans accepter le chemin absolu. | Sur les 97 réponses concernées, distinguer correctement le refus de lancement, sans qualifier une action incertaine de réussite. Rejouer le contrôle des trois chemins. |
| 2 | Qualifier les options existantes [ecReadHints et ecStagnationReport](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/private/execution_loops.nim#L476) face aux lectures sans progrès. | Reprendre les scénarios Q44 et Q64. Mesurer les lectures identiques avant la première écriture et les arrêts injustifiés après modification. Maintenir le classement automatique. |
| 3 | Rapprocher coût réservé, motif d’arrêt et tour de restitution. Évaluer les mécanismes de budget, de scheduler et de finalisation déjà présents. | Tester une coupure par coût connue, une coupure de transport et une vraie limite de sortie. Distinguer les trois motifs et vérifier la possibilité de produire un état d’avancement sans dépasser le plafond. |
| 4 | Comparer les présentations Hashline existantes, notamment [ancres jumelées et présentation compacte](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/tools/work_tools.nim#L42), puis le retour après désaccord. | Mesurer le taux d’application au premier essai et après relecture à format constant. Toute ancre périmée doit continuer à être refusée. |
| 5 | Qualifier les preuves de révision [RevisionChecks](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/workspace/verification.nim) et [candidateGoalVerifier](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/workspace/goal_verifier.nim) sur une projection indépendante. | Invalider une preuve après toute modification, shell compris. Garder les oracles cachés hors du contexte et tester les échecs de vérification indépendamment du discours final. |

La force mesurée du SDK tient à la composition de capacités déjà disponibles et à la précision des preuves. Les sept fichiers partagent le même rôle et la même boucle publique. Les changements de configuration suffisent pour étudier un plan, une relecture, un classement différent et deux mandats d’édition. Les journaux permettent de remonter d’une note faible à une cause précise. Les gains potentiels les mieux étayés concernent la façon d’utiliser ces informations pendant l’exécution. Pour établir une amélioration reproductible, il faudra répéter les comparaisons les plus informatives avec des variantes inédites de la tâche et des positions inversées.
