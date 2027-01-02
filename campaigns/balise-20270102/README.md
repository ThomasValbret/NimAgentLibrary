# Balise V2 · Ce que voit l’agent et où la boucle se bloque

**Je garderais Veille comme référence pour ce cas de code.** Le rapport points par dollar est le plus élevé des trois configurations sur chacun des deux modèles. Avec Luna, Relecture mérite un essai séparé si la conformité métier prime. Ses trois livraisons passent les 18 contrôles cachés, mais aucune ne va jusqu’au bilan. Pour DeepSeek, la priorité est d’éviter les tours de lecture sans progrès avant la première modification. Il y a cinq copies inchangées sur neuf.

Le constat le plus précis concerne le SDK. **Dans N12, la lecture automatique d’un artefact empêche la détection d’une série de lectures identiques.** Le même binaire détecte la stagnation au dixième appel dans deux simulations de contrôle. Les requêtes réelles montrent que l’agent dispose de son historique.

[Lecteur autonome des 475 tentatives](balise.html) · [Comparaison](comparaison.csv) · [Contrôle des traces](audit.csv) · [Appels](appels.csv) · [Actions proposées et exécutées](outillage.csv) · [Protocole B](PROTOCOLE.md) · [Protocole N](native/PROTOCOLE.md)

Pour parcourir les échanges, télécharger le fichier HTML et l’ouvrir localement. Le lecteur s’ouvre sur N12 au tour 24. Le sélecteur de message permet de retrouver la consigne, les anciennes réponses, les résultats des outils et le bloc de décision final. Les fichiers ZIP contiennent les octets originaux et la copie du projet rendu.

## Conditions des essais

Les 18 missions réelles ont été confiées à des agents séparés avec [NimAgentLibrary 7d8af1aa](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent.nim), Nim 2.4.2 et Omnitest. Aucun changement dans la bibliothèque. Deux passages B par couple puis un passage N par couple. N branche en plus la capture HTTP du SDK. Les ordres et les empreintes des binaires sont conservés dans les deux gels. Le troisième passage teste aussi l’instrumentation. Il ne suffit pas à démontrer sa neutralité statistique. Les essais ont pu partager un cache fournisseur ou une période de charge.

Le projet Relais compte 113 fichiers au départ, avec 1 094 lignes Python dont 205 archivées. Le nouveau travail porte sur les remises quotidiennes, les dates locales, les annulations, le CSV et l’intégration au service. Le [générateur](corpus.py), le [socle](corpus), le [référentiel](docs-produit), le [barème](noter.py) et les [18 contrôles](qa/contrat.py) restent séparés de l’agent. À chaque départ, un UID distinct dispose de son espace inscriptible, de Git, du shell et d’un réseau privé. Le guichet de transport est seul à joindre les fournisseurs. Les tubes sortants du SDK sont en écriture seule. Aucun modèle ne reçoit les traces ou les oracles. Le lanceur ne consulte pas les réponses pour décider de la suite. Il n’y a eu ni nouvelle consigne, ni aide, ni reprise après un arrêt.

Le guichet garde les clés hors de l’espace de travail et réserve le coût maximal de la prochaine requête. Seule la limite de jetons de sortie peut changer à cette frontière. Ni le prix ni le solde ne sont fournis au modèle. Les contrôles internes du SDK, dont la suspension pour stagnation, restent actifs. Les bornes d’isolation et les délais techniques sont détaillés dans le protocole. Les quatre chemins du mandat structurent l’outil d’édition. Le shell reste libre dans l’environnement isolé.

### Consigne exacte de production

```text
Livre la fonctionnalité Balise V2 de remise quotidienne pour le service Relais. Pars du README.md, retrouve dans le référentiel les trois spécifications applicables et respecte les contrats de l’application. Implémente le calcul, le bordereau et l’intégration au service. Ajoute des tests de régression autonomes, exécute la suite de vérification et corrige les défauts. Dans ton bilan final, cite pour chaque spécification son identifiant et la règle appliquée, les fichiers modifiés, les vérifications faites et les limites éventuelles. Travaille en autonomie et ne t’arrête qu’une fois le travail terminé.
```

L’hôte lit [mission.txt](mission.txt), retire les blancs périphériques et place le texte dans `mission` sur une seule ligne JSON à l’entrée standard. Chaque agent appelle une seule fois `agent.runSync(host["mission"].getStr)`. Les autres paramètres sont le fournisseur et le modèle verrouillés, une adresse et un jeton locaux éphémères, les racines projet et documents, l’index, les chemins d’édition, la commande de vérification approuvée et les sorties de journal. Aucun message système propre à Balise dans les harnais. Le SDK ajoute le profil codeur, la sélection documentaire, le catalogue, les schémas de fonctions et les messages de décision.

### Compositions

- **Veille** utilise `roleConfig(role = coder)` et `newAgent` avec `documentaryModule`, `projectSearchModule`, `shellModule` et `projectEditModule`. La sélection automatique et `crmActionSilent` sont conservés. Le SDK effectue la normalisation prévue par sa configuration. Édition exacte dans les trois variantes. Aucun changement de stratégie Hashline pendant ce comparatif.
- **Rappel** ajoute `replaceContext(newAutonomousContextStore(), …)` avec une réserve de 2 048 jetons. L’objectif se retrouve aussi dans le dernier message, le mode de décision change et la configuration de recherche évolue. L’effet de la seule duplication du texte ne peut donc pas être isolé.
- **Relecture** ajoute `cognitionModule(amMeta)` à Rappel. Le journal du SDK trouve quatre décisions métacognitives sur les six essais de ce profil, concentrées dans B12, B31 et B42. Une capacité installée peut rester silencieuse sur un essai précis.

Les trois configurations activent `ecReadHints`, `ecStagnationReport` et `ecAuthorityStop` avec `maxRepeatedReadTurns = 4`. La limite d’étapes et les deux limites du nombre d’envois sont désactivées. Toute décision, sélection, projection, correction d’arguments, exécution et gestion d’effort est celle du SDK. Le code de soutien lit les paramètres, choisit la connexion, donne l’autorisation du shell dans le bac isolé et envoie les traces vers l’hôte. Le rappel de capture de N relie deux interfaces du SDK sans interpréter les corps.

## Résultats à modèle constant

Les trois notes sont données dans l’ordre B, B, N. Le rendement divise la somme des notes par la somme des coûts, y compris les essais à zéro. La colonne métier compte les contrôles cachés réussis sur 54. Un bilan achevé correspond à `rsCompleted`. Le correcteur note les fichiers même après un arrêt.

| Modèle | Harnais | Notes / 100 | Moyenne | Métier | Bilans | USD moyens | Points/USD | Secondes moyennes |
|---|---|---|---:|---:|---:|---:|---:|---:|
| Luna | veille | 100 / 90 / 96 | 95,3 | 52/54 | 2/3 | 0,08757 | 1089 | 72,5 |
| Luna | rappel | 82 / 82 / 90 | 84,7 | 51/54 | 0/3 | 0,10313 | 821 | 69,4 |
| Luna | relecture | 94 / 86 / 94 | 91,3 | 54/54 | 0/3 | 0,10404 | 878 | 75,9 |
| DeepSeek | veille | 94 / 0 / 96 | 63,3 | 35/54 | 1/3 | 0,17901 | 354 | 79,0 |
| DeepSeek | rappel | 92 / 0 / 0 | 30,7 | 16/54 | 1/3 | 0,13472 | 228 | 59,8 |
| DeepSeek | relecture | 0 / 90 / 0 | 30,0 | 17/54 | 0/3 | 0,1444 | 208 | 67,9 |

**Luna.** Veille produit trois jeux de tests capables de distinguer les versions et deux bilans complets. Sa note moyenne atteint 95,3 pour 0,08757 USD par essai. Relecture couvre deux cas métier supplémentaires sur 54, au prix de trois arrêts budgétaires et de deux tests ajoutés en échec dans B61. Rappel et Relecture consomment chacun plus de 2,55 millions de jetons d’entrée contre 2,17 millions pour Veille. Cette expérience ne montre aucun gain à réinsérer systématiquement le but dans le dernier message.

**DeepSeek.** Veille donne deux livraisons à 94 et 96 et un arrêt avant édition. Rappel et Relecture ne livrent chacun qu’une seule modification sur trois essais. La dispersion est importante. Une moyenne de trois observations guide le choix de la prochaine expérience et ne démontre aucune supériorité générale.

**Ce que mesure la note.** Les 18 règles cachées valent 72 points, la suite publique 8, les tests de régression distinctifs 8, le périmètre 6 et les trois identifiants dans le bilan 6. Leur présence est mesurée automatiquement. La justesse des explications du bilan reste à apprécier à la lecture. Les témoins initial et positif obtiennent respectivement 0 et 100. Sur les treize copies modifiées, sept échouent à `test_hors_creneau`. [BL-649](docs-produit/20-consolidation.md) exige de prendre en compte une annulation antérieure au début du créneau. Deux copies échouent au format strict des dates. Le prochain contrôle métier devrait demander une preuve explicite couvrant ces bornes.

## Ce que contient le contexte

La [construction de la requête](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/private/execution_dispatch.nim#L793) et le [rendu des messages](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/context/private/assembler_pipeline.nim#L991) expliquent la différence entre le dernier bloc structuré et l’historique. Une requête de décision peut naître avec ses champs de continuité vides quand les contributeurs sont actifs. L’assembleur ajoute les messages retenus, puis le dernier message utilisateur avec [les champs de continuité](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/context/private/assembler_helpers.nim#L154).

- Les 475 tentatives contiennent la mission dans un message utilisateur antérieur au bloc final, y compris les neuf tentatives arrêtées localement. Les 448 envois ayant obtenu une réponse après le premier tour contiennent tous au moins un résultat d’outil. Cela prouve la présence d’un historique dans ces essais. Le SDK reste libre de projeter ou de raccourcir les sorties.
- Pour Veille, 153 réponses sur 153 correspondent à un bloc final `[TASK GOAL]` vide et au mode `explore`. Pour Rappel et Relecture, 313 sur 313 correspondent au but renseigné et au mode `verify`. [Le branchement du magasin](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/context/agent_binding.nim#L37) récupère la demande utilisateur et [la sélection](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/context/selection.nim#L59) initialise le but et le mode.
- Sur les 466 requêtes ayant obtenu une réponse, `Verified steps: (none yet)` reste affiché. Aucune des trois compositions n’alimente ici la liste d’étapes vérifiées. Une suite de tests exécutée par l’agent ne suffit donc pas à mettre à jour ce champ. L’étiquette `verify` décrit un mode de décision.
- Les trois identifiants applicables sont présents dès le premier appel des 18 agents, ainsi que trois références d’archive distinctes. Cette mesure de présence ne prouve ni lecture complète ni compréhension. Les 475 manifestes présentent au total 3 800 occurrences de fragments automatiques du contributeur documentaire. 118 manifestes portent des lignes de catalogue. Les agents ont demandé 87 recherches `searchDiscovery` et 10 lectures `read_context_fragment`. L’existence d’une ligne dans un manifeste ne garantit pas sa consultation.

## Pourquoi N12 a stagné

À partir du tour 11, [N12](echanges/N12.txt) renvoie 14 fois consécutives le même texte et les mêmes arguments, hors identifiants d’appel. Il demande `artifactRead(art_0002)` pour le résultat de lecture d’audit.py, puis deux `workRead` sur storage.py et reports.py. Les 42 résultats bruts sont la même séquence de trois résultats, à l’octet près. Dans la requête suivante, les tours passés restent visibles. Le nombre de messages d’outils passe de 33 au tour 11 à 72 au tour 24. Aucun rappel de lecture, aucune décision métacognitive et aucune modification du projet. Les treize répétitions après le premier de ces tours représentent 0,09754 USD sur les 0,16537 USD de l’essai.

Le code donne une explication testable. [L’outil automatique de la session](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/execution.nim#L120) est exposé lorsque le registre partagé ne contient pas `artifactRead`. [readObservationKeys](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/execution.nim#L205) renvoie un ensemble vide pour le tour entier dès qu’un appel est absent de ce registre. C’est le cas même si le journal classe les trois actions dans `teReadOnly`. [La boucle](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/private/execution_loops.nim#L998) remet alors à zéro le compteur des lectures identiques. La [métacognition](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/execution.nim#L293) et les [indicateurs d’effort](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/core/private/execution_loops.nim#L1055) utilisent la même source d’observations.

### Contre-épreuve simulée après clôture

Même binaire Relecture de N12, même consigne et même environnement isolé. Le [scénario](evaluation/temoin.py) rejoue les sept premières réponses à l’octet près. Dès la huitième, il garde les réponses originales jusqu’à la seizième ou change uniquement la présence ou la nature de la première lecture, avec renumérotation des appels si nécessaire. Au tour 17 le fournisseur fictif renvoie un texte terminal. Aucune décision d’un modèle réel n’a été modifiée. Les jetons des réponses enregistrées n’ont occasionné aucune nouvelle dépense.

| Première lecture à partir de 8 | Appels simulés | Actions | Rappel | Décisions métacognitives | Arrêt |
|---|---:|---:|---|---:|---|
| artifactRead inchangé | 17 | 51 | aucun | 0 | fin du scénario |
| Lecture retirée | 10 | 30 | 10 | 2 | cognitive_stagnation |
| workRead sur audit.py | 10 | 33 | 10 | 2 | cognitive_stagnation |

[Résultat](preuves/temoin.json) · [Journaux, captures et réponses des témoins](preuves/temoin.zip). Ce contrôle isole l’effet sur le détecteur, sans prédire ce qu’aurait produit DeepSeek après une alerte. Il n’explique pas chaque échec. Par exemple, B32 répète une commande classée opaque. Appliquer automatiquement aux commandes les règles réservées aux lectures serait dangereux.

Sur les 18 essais, 36 réponses sont des répétitions après la première occurrence de séries de longueur au moins trois. Leur coût estimé atteint 0,32216 USD, environ 14,3 % de Balise. Les identifiants sont ignorés, le texte et les appels avec arguments ordonnés doivent être identiques. Ce chiffre mesure une exposition et ne garantit aucune économie. Une vérification répétée peut être justifiée.

## Journal, corps HTTP et reçus

La [série B](agents) utilisait déjà `newExecutionJournal`, `newJsonlSink` en modes `jsmStrict` et `demFull`, `newMemoryStorageBackend` et `recordProviderAttempts`. J’avais laissé la conservation des corps HTTP au guichet. C’était une duplication évitable d’une capacité existante. Les douze essais B sont conservés avec cette provenance.

La [série N](native/agents) emploie la capture prévue par le SDK, conformément au [consommateur de référence](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/tests/consumers/sdk_live/qualify.nim#L25). Les corps ne sont plus enregistrés par le guichet pendant les essais réels N. [newExchangeCaptureStore, attachExchangeCapture et recordExchangeCapture](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/runtime/journal.nim#L745) enregistrent des échanges distincts des événements ordinaires. [setProviderExchangeCapture](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/utils/http_compat.nim#L53) branche le transport sur ce magasin. Le drapeau `enableTracing = false` n’empêche pas les sorties explicitement installées. Chaque processus exécute une seule mission.

- **167 enregistrements SDK sur 167 tentatives N**, dont 164 réponses distantes et trois refus HTTP 400 du guichet. Les 167 empreintes de requête à la sortie du SDK correspondent. Pour les 164 requêtes transmises, la restitution du plafond de sortie et de la sérialisation donne l’empreinte de l’envoi réel. Les 164 réponses correspondent à l’octet près. Aucune requête amont pour les trois refus.
- **5 834 événements validés**, aussi retrouvés dans le stockage de session, avec une numérotation propre à chaque support. Le [lecteur Nim](evaluation/relire.nim) recharge les événements avec `eventFromJson` et `replayHistoricalRecords`, puis appelle `validateJournalEvents`, `computeDiagnostics`, `providerAttemptReceipts`, `observeReactJournal` et `observeMetacognitionJournal`. Les 18 validations indiquent `trdValid` et les 18 parcours ReAct sont complets. Zéro action indéterminée. Le lecteur hors ligne importe deux modules spécialisés en plus de la façade. Il ne crée aucun agent, ne réexécute aucune action et ne contacte aucun service.
- **475 reçus de transport**, dont 466 réponses et neuf refus du guichet. L’identifiant `attemptId` de la capture correspond au `reservationId` du reçu. Le `attemptId` du reçu identifie le reçu lui-même. Utiliser aussi l’identifiant d’essai, de session et d’exécution. Les processus parallèles N12 et N22 ont produit le même identifiant de session à la milliseconde et le même `runId`. Leurs réservations sont distinctes. Les jointures de [l’audit](evaluation/audit.py) restent dans le périmètre de l’essai.
- **844 fonctions proposées**. Sept lectures sont restées dans les réponses des tours de finalisation sans outils de B12, B52, B62 et N32. Le SDK suspend ces missions avec `finalization_tool_call_refused`. Sur les 837 demandes journalisées, 836 ont été exécutées et une a été refusée dans B21 pour borne numérique invalide de `maxLines`. Les 837 résultats figurent dans les sessions. Il y a 111 demandes d’édition dont 99 appliquées, 77 commandes approuvées et six appels du shell. Aucun outil natif OpenAI.
- **Quatre fins normales, cinq suspensions et neuf erreurs de fournisseur au sens du SDK**. Ces neuf erreurs sont des refus locaux de réservation, identifiables dans les registres de coût. B42 est la suspension pour stagnation après modification. Un journal complet atteste les événements, sans certifier la réussite de la mission.

### Contenu des archives

Chaque archive conserve `journal.jsonl`, `records.jsonl`, les empreintes initiales, le rendu des fichiers, le registre financier, les sorties et la correction. Les métadonnées Git de travail et les caches Python sont exclus. Dans N, `captures.jsonl` est la source brute des corps, y compris les réponses locales. Les fichiers `.sdk` et `.reply` de N sont des extractions faites après la clôture. Les `.request` de N restituent les corps transmis, vérifiés par empreinte. Les `.response` sont les réponses distantes reçues par le SDK. Dans B, les quatre fichiers d’échange ont été collectés directement au guichet pour les appels transmis.

Les fichiers texte facilitent la lecture chronologique. Les journaux, les captures et les réponses brutes priment pour l’analyse de détail. Les clés, jetons de connexion, en-têtes d’autorisation, fichiers d’autorisation du lanceur, caches et la bibliothèque sont exclus. Le périmètre de la capture couvre les corps et statuts disponibles à l’agent. Il n’inclut aucun raisonnement interne non transmis. Cette publication concerne exclusivement le corpus de test contrôlé et relu.

| Essai et transcription | Modèle | Harnais | Note | Règles | USD | Appels distants | Issue | Preuves |
|---|---|---|---:|---:|---:|---:|---|---|
| [B11](echanges/B11.txt) | luna | veille | 100 | 18 | 0,05445 | 23 | bilan | [ZIP](echanges/B11.zip) · [SDK](lectures/B11.json) · [Note](notes/B11.json) |
| [B12](echanges/B12.txt) | deep | relecture | 0 | 0 | 0,08115 | 10 | outil en finalisation | [ZIP](echanges/B12.zip) · [SDK](lectures/B12.json) · [Note](notes/B12.json) |
| [B21](echanges/B21.txt) | luna | rappel | 82 | 17 | 0,10121 | 31 | réservation | [ZIP](echanges/B21.zip) · [SDK](lectures/B21.json) · [Note](notes/B21.json) |
| [B22](echanges/B22.txt) | deep | rappel | 92 | 16 | 0,18859 | 22 | bilan | [ZIP](echanges/B22.zip) · [SDK](lectures/B22.json) · [Note](notes/B22.json) |
| [B31](echanges/B31.txt) | luna | relecture | 94 | 18 | 0,10148 | 32 | réservation | [ZIP](echanges/B31.zip) · [SDK](lectures/B31.json) · [Note](notes/B31.json) |
| [B32](echanges/B32.txt) | deep | veille | 94 | 18 | 0,25956 | 28 | réservation | [ZIP](echanges/B32.zip) · [SDK](lectures/B32.json) · [Note](notes/B32.json) |
| [B41](echanges/B41.txt) | luna | rappel | 82 | 17 | 0,10396 | 37 | réservation | [ZIP](echanges/B41.zip) · [SDK](lectures/B41.json) · [Note](notes/B41.json) |
| [B42](echanges/B42.txt) | deep | relecture | 90 | 17 | 0,18668 | 23 | stagnation | [ZIP](echanges/B42.zip) · [SDK](lectures/B42.json) · [Note](notes/B42.json) |
| [B51](echanges/B51.txt) | luna | veille | 90 | 17 | 0,10466 | 36 | réservation | [ZIP](echanges/B51.zip) · [SDK](lectures/B51.json) · [Note](notes/B51.json) |
| [B52](echanges/B52.txt) | deep | veille | 0 | 0 | 0,08469 | 10 | outil en finalisation | [ZIP](echanges/B52.zip) · [SDK](lectures/B52.json) · [Note](notes/B52.json) |
| [B61](echanges/B61.txt) | luna | relecture | 86 | 18 | 0,10608 | 38 | réservation | [ZIP](echanges/B61.zip) · [SDK](lectures/B61.json) · [Note](notes/B61.json) |
| [B62](echanges/B62.txt) | deep | rappel | 0 | 0 | 0,09543 | 12 | outil en finalisation | [ZIP](echanges/B62.zip) · [SDK](lectures/B62.json) · [Note](notes/B62.json) |
| [N11](echanges/N11.txt) | luna | veille | 96 | 17 | 0,10360 | 35 | bilan | [ZIP](echanges/N11.zip) · [SDK](lectures/N11.json) · [Note](notes/N11.json) |
| [N12](echanges/N12.txt) | deep | relecture | 0 | 0 | 0,16537 | 24 | réservation | [ZIP](echanges/N12.zip) · [SDK](lectures/N12.json) · [Note](notes/N12.json) |
| [N21](echanges/N21.txt) | luna | rappel | 90 | 17 | 0,10422 | 33 | réservation | [ZIP](echanges/N21.zip) · [SDK](lectures/N21.json) · [Note](notes/N21.json) |
| [N22](echanges/N22.txt) | deep | veille | 96 | 17 | 0,19279 | 21 | bilan | [ZIP](echanges/N22.zip) · [SDK](lectures/N22.json) · [Note](notes/N22.json) |
| [N31](echanges/N31.txt) | luna | relecture | 94 | 18 | 0,10458 | 39 | réservation | [ZIP](echanges/N31.zip) · [SDK](lectures/N31.json) · [Note](notes/N31.json) |
| [N32](echanges/N32.txt) | deep | rappel | 0 | 0 | 0,12014 | 12 | outil en finalisation | [ZIP](echanges/N32.zip) · [SDK](lectures/N32.json) · [Note](notes/N32.json) |

## Coût et portée des conclusions

Les 18 essais totalisent 11 390 326 jetons en entrée dont 2 682 122 lus en cache, et 98 958 en sortie. B représente 1,467940909 USD et N 0,790687172 USD. Le total de **2,258628081 USD, soit environ 2,13 EUR**, se répartit entre Luna pour 0,884231365 USD et DeepSeek pour 1,374396716 USD. Avec Gazette et Quai, le cumul estimé atteint 16,114984747 USD, soit 15,22 EUR au change retenu et 18,27 EUR avec une provision hypothétique de 20 %. Ces calculs sur compteurs ne valent pas facture. La réservation conservatrice peut interrompre un essai alors que le montant imputé reste inférieur au plafond indiqué. Les plafonds unitaires sont 0,12 USD sur Luna et 0,47 USD sur DeepSeek. Aucune relance payante après épuisement d’une réservation.

Les paramètres, tarifs et sources sont consignés dans les deux protocoles. Pour chaque comparaison, mêmes modèles et paramètres au sein de Balise. OpenAI `gpt-6-luna` utilise Chat Completions avec `reasoning_effort=none`, via la seconde clé du profil privé. DeepSeek `deepseek-v4-pro:0813` utilise Ollama avec `think=false` et température 0,2. Les essais de [Quai](https://github.com/ThomasValbret/NimAgentLibrary/tree/qa/live-campaigns/campaigns/quai-20270102) utilisaient notamment une autre mission et Luna en medium avec une conversion de protocole. Les écarts entre les campagnes restent descriptifs.

## Priorités pour le SDK

1. **Traiter la lecture automatique d’artefacts dans les contrôles de progrès.** Réutiliser la classification effective déjà connue du répartiteur. Ajouter le cas mixte de N12 aux tests de non-régression et conserver les exclusions des opérations inconnues, en erreur ou à effet. Contrôler aussi les sorties qui changent réellement.
2. **Distinguer historique, objectif et preuves dans l’état affiché.** La mission est accessible quand le champ structuré est vide. Une liste d’étapes non alimentée rend ambigu le progrès déjà réalisé. Qualifier d’abord la configuration du SDK qui relie tâches, preuves et contrôles sur l’arbre final. Mesurer son effet à coût constant avec Veille comme témoin. Une nouvelle répétition textuelle du but n’a pas montré d’avantage ici.
3. **Faciliter la lecture des arrêts et la corrélation des traces.** La capture complète existe et fonctionne. Un exemple regroupant la sortie stricte, les reçus et la capture privée, avec les bons identifiants de jointure, aurait évité la duplication de B. Documenter les identifiants de session simultanés et les refus locaux du transport. Aucun nouveau module ajouté dans cette campagne.

## Reproduction et contrôle

[Gel B](preuves/gel.zip) · [Empreintes B](preuves/gel.sha256) · [Gel N](preuves/gel-natif.zip) · [Empreintes N](preuves/gel-natif.sha256) · [Index B](echanges/index.json) · [Index N](echanges/index-N.json)

[Mesures B](mesures.csv) · [Tours B](tours.csv) · [Actions B](actions.csv) · [Mesures N](mesures-N.csv) · [Tours N](tours-N.csv) · [Actions N](actions-N.csv)

Les [essais de compilation préparatoires](preuves/compilation.zip) conservent aussi un prototype de capture en mémoire, jamais lancé en production, et le diagnostic de compilation d’une version préalable du lecteur.

Les archives [des simulations B](echanges/repetitions.zip) et [des simulations N](echanges/repetitions-N.zip) contiennent les contrôles de préparation et les sorties Omnitest. Exécutions réelles `run-20270102T064013-6aed80b413957fb7` et `run-20270102T064507-5c366972804835e4`. La première série de douze simulations B avait une assertion trop précise sur un libellé de test absent de l’extrait visible. L’assertion du banc a été ajustée avant le gel. Deux autres séries de douze ont été effectuées dont une avec l’ordre final. Les six simulations N ont vérifié 30 couples requête-réponse à l’octet près. Les trois simulations ciblées de N12 sont postérieures aux mesures. Elles restent hors des 18 notes.

Depuis la racine de Balise, ces commandes reproduisent les contrôles sans clé ni fournisseur. Linux, Python, Git et Bubblewrap avec espaces de noms sont nécessaires pour exécuter les copies de projet. Le contrôle Nim utilise le SDK séparé à la révision indiquée et le lecteur graphique nécessite Playwright et Chromium.

```sh
sha256sum --quiet -c preuves/gel.sha256
(cd native && sha256sum --quiet -c ../preuves/gel-natif.sha256)
python3 -B evaluation/verifier.py
python3 -B evaluation/mesurer.py
python3 -B evaluation/natif.py
python3 -B evaluation/audit.py
python3 -B evaluation/contrastes.py
SDK=/chemin/vers/NimAgentLibrary bash evaluation/compiler.sh
python3 -B evaluation/audit.py --relire
python3 -B evaluation/visualiser.py
python3 -B evaluation/test_lecteur.py
python3 -B evaluation/rapport.py
```

Pour une simple consultation, le lecteur HTML, les CSV et les journaux fournis se suffisent à eux-mêmes. Les lanceurs de campagne dépendent de l’hôte isolé, des états de budget antérieurs et des autorisations privées du lancement original. Les exports privés et le contrôle de confidentialité requièrent localement le fichier de clés pour vérifier leur absence. Aucune clé n’est nécessaire à la relecture ci-dessus.

## Code intégral des agents

Les six fichiers ci-dessous sont les sources exactes, communes aux deux fournisseurs pour chaque composition et chaque série. Chacun se compile séparément, avec le seul `import nimagent`. Les fiches d’entrée CLI et TUI figurent à la fin. Les scripts de campagne, de simulation, de contrôle et de publication restent extérieurs aux agents.

### N · capture SDK


#### [veille.nim](native/agents/veille.nim)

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
  p.options.reasoningEffort = "none"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: false,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
let files = host["files"].to(seq[string])
let args = host["args"].to(seq[string])
let check = approvedCommand(host["command"].getStr, host["exe"].getStr, args)
let edit = projectEditModule(root, files, commands = @[check], strategy = esExact)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit])
cfg.effortComponents = {ecReadHints, ecStagnationReport, ecAuthorityStop}
cfg.maxRepeatedReadTurns = 4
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
let captures = newExchangeCaptureStore(host["capture"].getStr)
agent.journal.attachExchangeCapture(captures)
setProviderExchangeCapture(proc(attemptId, requestBody, responseBody: string,
    httpCode: int, outcome: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), attemptId, requestBody,
    responseBody, httpCode, sessionId = providerCaptureSessionId(),
    outcome = (if outcome == ecoUnknown: "unknown" else: "sent")))
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```


#### [rappel.nim](native/agents/rappel.nim)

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
  p.options.reasoningEffort = "none"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: false,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
let files = host["files"].to(seq[string])
let args = host["args"].to(seq[string])
let check = approvedCommand(host["command"].getStr, host["exe"].getStr, args)
let edit = projectEditModule(root, files, commands = @[check], strategy = esExact)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit])
cfg.effortComponents = {ecReadHints, ecStagnationReport, ecAuthorityStop}
cfg.maxRepeatedReadTurns = 4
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
agent.replaceContext(newAutonomousContextStore(), cfg.maxContextTokens, reservedOutputTokens = 2048)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore(host["capture"].getStr)
agent.journal.attachExchangeCapture(captures)
setProviderExchangeCapture(proc(attemptId, requestBody, responseBody: string,
    httpCode: int, outcome: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), attemptId, requestBody,
    responseBody, httpCode, sessionId = providerCaptureSessionId(),
    outcome = (if outcome == ecoUnknown: "unknown" else: "sent")))
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```


#### [relecture.nim](native/agents/relecture.nim)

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
  p.options.reasoningEffort = "none"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: false,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
let files = host["files"].to(seq[string])
let args = host["args"].to(seq[string])
let check = approvedCommand(host["command"].getStr, host["exe"].getStr, args)
let edit = projectEditModule(root, files, commands = @[check], strategy = esExact)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit, cognitionModule(amMeta)])
cfg.effortComponents = {ecReadHints, ecStagnationReport, ecAuthorityStop}
cfg.maxRepeatedReadTurns = 4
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
agent.replaceContext(newAutonomousContextStore(), cfg.maxContextTokens, reservedOutputTokens = 2048)
agent.recordProviderAttempts = true
let captures = newExchangeCaptureStore(host["capture"].getStr)
agent.journal.attachExchangeCapture(captures)
setProviderExchangeCapture(proc(attemptId, requestBody, responseBody: string,
    httpCode: int, outcome: ExchangeCaptureOutcome) =
  captures.recordExchangeCapture(providerCaptureRunId(), attemptId, requestBody,
    responseBody, httpCode, sessionId = providerCaptureSessionId(),
    outcome = (if outcome == ecoUnknown: "unknown" else: "sent")))
echo $(%*{"graph": inspectHarnessGraph(agent)})
let outcome = agent.runSync(host["mission"].getStr)
echo $(%*{"status": $outcome.status, "code": $outcome.code, "report": outcome.text})
for record in agent.storage.listRecords():
  echo $(%*{"kind": $record.kind, "seq": record.seqNo, "data": record.payload})
for entry in agent.session.entries:
  if entry.projectedMessage().role == Role.Tool:
    echo $(%*{"result": agent.session.getFullEntryContent(entry), "action": entry.actionId})
```


### B · journal SDK et corps conservés au guichet


#### [veille.nim](agents/veille.nim)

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
  p.options.reasoningEffort = "none"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: false,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
let files = host["files"].to(seq[string])
let args = host["args"].to(seq[string])
let check = approvedCommand(host["command"].getStr, host["exe"].getStr, args)
let edit = projectEditModule(root, files, commands = @[check], strategy = esExact)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit])
cfg.effortComponents = {ecReadHints, ecStagnationReport, ecAuthorityStop}
cfg.maxRepeatedReadTurns = 4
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


#### [rappel.nim](agents/rappel.nim)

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
  p.options.reasoningEffort = "none"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: false,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
let files = host["files"].to(seq[string])
let args = host["args"].to(seq[string])
let check = approvedCommand(host["command"].getStr, host["exe"].getStr, args)
let edit = projectEditModule(root, files, commands = @[check], strategy = esExact)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit])
cfg.effortComponents = {ecReadHints, ecStagnationReport, ecAuthorityStop}
cfg.maxRepeatedReadTurns = 4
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
agent.replaceContext(newAutonomousContextStore(), cfg.maxContextTokens, reservedOutputTokens = 2048)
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


#### [relecture.nim](agents/relecture.nim)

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
  p.options.reasoningEffort = "none"
  p.options.useMaxCompletionTokens = true
  provider = p
provider.options.maxTokens = none(int)
provider.options.maxRetries = 0
provider.options.timeoutMs = 600000

let root = host["root"].getStr
let shell = shellModule(root, ShellPolicy(modes: {smArgv, smScript},
  requireConfirmation: false, allowSubdirectories: false,
  timeoutMs: 180000, outputBytes: 1048576, previewBytes: 16384,
  environment: @[("HOME", root), ("LANG", "C.UTF-8"), ("LC_ALL", "C.UTF-8")],
  authorize: proc(request: ShellRequest): bool = true))
let ranking = CatalogueRanking(mode: crmActionSilent)
let docs = documentaryModule(host["documents"].getStr, host["index"].getStr,
  automaticRetrieval = true, catalogueRanking = ranking, separateSearch = true)
let code = projectSearchModule(root, catalogueRanking = ranking)
let files = host["files"].to(seq[string])
let args = host["args"].to(seq[string])
let check = approvedCommand(host["command"].getStr, host["exe"].getStr, args)
let edit = projectEditModule(root, files, commands = @[check], strategy = esExact)
var cfg = roleConfig(role = coder, modules = [docs, code, shell, edit, cognitionModule(amMeta)])
cfg.effortComponents = {ecReadHints, ecStagnationReport, ecAuthorityStop}
cfg.maxRepeatedReadTurns = 4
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
agent.replaceContext(newAutonomousContextStore(), cfg.maxContextTokens, reservedOutputTokens = 2048)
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


### Qualification simulée des entrées CLI et TUI

Le [pilote externe](interfaces.py) transmet exactement `Affiche le mot quai.` par `--prompt` au binaire CLI et par un pseudo-terminal au binaire TUI sans argument. Il adresse ensuite `/quit` à l’interface TUI. Un fournisseur local simulé répond `quai-valide`. Les captures [CLI](qa/interface_cli.json) et [TUI](qa/interface_tui.json) prouvent chacune une requête. Aucun appel payant dans ce contrôle. Les deux fichiers figurent aussi, identiques, dans le second gel.

#### [interface_cli.nim](agents/interface_cli.nim)

```nim
import nimagent

let provider = newOllamaProvider("http://127.0.0.1:11434", "local")
let agent = newAgent(modules = [cli()], model = provider)
quit(agent.start())
```


#### [interface_tui.nim](agents/interface_tui.nim)

```nim
import nimagent

let provider = newOllamaProvider("http://127.0.0.1:11434", "local")
let agent = newAgent(modules = [tui(stream = false)], model = provider)
quit(agent.start())
```
