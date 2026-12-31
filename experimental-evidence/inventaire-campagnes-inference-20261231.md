# NimAgentLibrary — Inventaire des campagnes avec inférence réelle

État des sources au 31 décembre 2026. **Inventaire factuel, sans classement ni interprétation.** Les séries historiques non numérotées sont présentées dans leur ordre documentaire, puis les cartes Omnitest par numéro croissant. La carte 512 a été exécutée le 30 décembre, après 549 ; 537/538 et 513/514 sont également inversées dans l'ordre des dates. Dates précises en UTC dans les originaux.

## Sources et conventions

- [Corpus figé](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence) et [inventaire de Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json) : 33 matrices catalogue, 17 304 cellules planifiées jusqu'à 547 (y compris 935 non lancées), plus reçus historiques. Les lignes `strates` sont exploitées sans réétiquetage, y compris les résultats censurés. La récupération 541 est associée à 540.
- [Résultats Omnitest actualisés](https://github.com/ThomasValbret/Omnitest/tree/bb899e66d12c33a3075b35c29b66b9689ff431c5/runs) : 512 tardive, 549–553. [Fiches](https://github.com/ThomasValbret/NimAgentLibrary/tree/85ede792272dc23c34a54701d0ca5911f7374a99) et [analyse 549](https://github.com/ThomasValbret/NimAgentLibrary/tree/b71adce44487eed5ae59cf08786779a10190800a/analysis/549). Les modèles sont les alias littéraux enregistrés, pas une identification indépendante du poids servi.
- Une **question/étape de mission** est une consigne du banc ; un **pas ReAct** est un cycle interne (pas forcément un POST unique) ; un **essai** est une cellule tâche × harnais × modèle × répétition. Un plafond de contexte n'est pas une allocation cumulée de jetons. Aucun plafond cumulé par tâche/étape n'est déduit en multipliant la fenêtre par le nombre de pas. Les missions à une consigne ne sont pas des trajectoires à une seule inférence. Les cas multietapes sont explicités lorsqu'établis.
- Les tableaux de résultats de toutes les matrices portent sur les **cellules planifiées**, et non uniquement les succès/échecs binaires. Les colonnes de tokens sont les sommes des compteurs numériques disponibles, distinctes pour entrée et sortie ; couverture indiquée, absence = ND, ne pas ajouter le cache ou le raisonnement une seconde fois. L'absence de compteur n'est pas zéro. Une cellule non lancée ne prouve aucune inférence. Les POST sont ceux du registre publié ou de l'index ; les reçus historiques sans POST ne sont pas extrapolés. Les coûts/limites financiers sont ceux des plans ou reçus, pas une facture. Aucun montant dépensé dans la production de ce document.
- Les configurations des matrices sont **déclarées/identifiées** par l'index, pas une preuve d'activation de tous les modules à chaque tour. Les graphes structurels observés et les empreintes exactes sont conservés dans le corpus. Un nom de harnais ne suffit pas pour inférer un réglage absent. `omit` = catalogue omis ; `before_history` = avant historique ; `before_latest_user` = avant dernier message utilisateur ; `before_decision` = avant décision ; `decision_tail` = fin de décision. `declared` = outil déclaratif avec choix des stratégies proposées ; `separate` = outils d'édition distincts ; `compact_inline` = Hashline compact et ancres associées aux lignes. `review`, `metacognition`, `budget_aware`, etc. sont les profils du SDK de l'époque, non des garanties de contenu identique entre campagnes.
- **Lecture d'une case de matrice :** `succès/prévus (échecs E, autres états éventuels); entrée/sortie; POST; U[n]`. Les suffixes `[k/n]` signalent la couverture incomplète du compteur. B = blocked, I = indeterminate, NQ = NOT_QUALIFIED, V = invalid_harness, N = not_run, X = incompatible, NV = unverifiable, U = usage complet quand le champ est disponible. « — » = non mesuré ou combinaison absente, pas 0 réussite. Chaque ligne fixe le cas et toutes les dimensions déclarées variables ; les constantes sont indiquées séparément. Les différences de concurrence réelle ne sont pas des variantes de harnais.

### Alias dans les matrices

| Alias | Modèle exact |
| --- | --- |
| D | deepseek-v4.1-flash:1017 |
| O | gpt-oss:120b |
| G | gemma4:31b |
| M | mimo-v2.6-pro |
| L | glm-5.3-flash |
| B | beam |
| 4.1m | gpt-4.1-mini-2025-04-14 |
| 5.4m | gpt-5.4-mini-2026-03-17 |
| 4.1m(h) | gpt-4.1-mini |
| 4.1 | gpt-4.1 |
| 6L | gpt-6-luna |
| 5.6L | gpt-5.6-luna |
| 4om | gpt-4o-mini |


## Synthèse de toutes les séries

| ID | Date (UTC) | Type | Questions/étapes | Réglages étudiés | Réussites/prévus | Autres états | Modèles (succès/prévus quand connus) | POST connus | Jetons entrée/sortie connus | Plafonds / répétitions |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| LOCAL | 2026-11-16/17 (dépôt et clôture à distinguer) | transport et outils, local | 1 parcours, trois tentatives POST, autonomie non établie | Réserver avant POST, tenter appel d’outil et reprise. Deux réponses confirmées et une réservation non résolue, qualification incomplète. | qualification incomplète | — | qwen2.5-coder:7b | 3 | 431 / 42 (2 réponses) | 20 POST campagne, 128 jetons sortie/inférence, 8192 octets entrée, zéro retry |
| CLI | 2026-11-16/17 (dépôt et clôture à distinguer) | outil arithmétique, mémoire et protocole | session réutilisée; seed puis resume, parcours natif/compatible OpenAI et comparaison directe; intervention hôte | Une même session change de modèle et de protocole, avec observation d’effet et comparaison directe. Le snapshot et la clôture sont distincts. | PASS parcours final | — | llama3.2, qwen2.5-coder:3b | 16 réservations, 1 inconnue | 3245 / 212 (connus) | 20 POST globaux; 8 POST pour le parcours final; limites en jetons ND |
| W3-live | 2026-11-18 (voir vérification) | code, reprise, délégation et comparaison directe | 4 séries, séquences A et B, seed/resume/contrôle puis comparaison directe/déléguée; autonomie mixte | Modèle local figé, réparation autonome A, parcours B et comparaison directe. Séries et identité des binaires dans series. Verdict sous critères gelés, sans copie des requêtes brutes. | A : 0/2 complets; B : 2/4 complets (contre-vérification) | — | llama3.2:latest | 17 | 11078 / 4156 | 40 requêtes, 3600 s cumulées, 90 s/réservation; plafonds de jetons ND |
| EUR-R | 2026-11-22 | code, réparation | 1 tâche par bras, autonome dans la boucle; six paires | Tâches appariées Patch et Hashline. Fichiers vérifiés par oracle, un cas invérifiable par bras. | 4/12 | unverifiable 2 | 5.4m 4/12 | 66 | 73563 / 6008 | 1 passage par tâche × stratégie; plafond USD de relance 0,481568; autres plafonds ND |
| TEN | 2026-11-22 (ajout Git uniquement) | code, modifications settings.ini | 1 tâche indépendante par cas; workspace et processus neufs | Dix modifications de settings.ini par modèle et stratégie, session neuve. Relire les octets finaux indépendamment du statut du run. Audit relié par session et empreinte, sans nouvelle mission. | 28/120 | — | gemma4:e2b, gpt-4.1-2025-04-14, 5.6L, ministral-3:3b-instruct-2512-q4_K_M, qwen2.5-coder:7b, qwen3.5:4b | 454 | ND (pas de compteurs homogènes) | 10 cas différents × 1 passage × 2 éditeurs × 6 modèles; contexte local 4096; autres plafonds ND |
| D3 | 2026-12-03 | code / objectif / contrôle d'autonomie | 3 missions distinctes : vérification 1 étape; attente puis apport 2 phases hôte; suspension à la borne | inspectRepo et marqueur vérifié, demande suivie d’apport d’information, suspension attendue à la borne. Trois issues distinctes. | 3 contrôles aux issues attendues (pas 3 succès métier) | — | 4om | 7 | 3044 / 111 | 24 requêtes; enveloppe 30 et 5 EUR; plafond jetons ND |
| API | 2026-12-06 | code, recherche documentaire, essai, outil | 7 étapes métier après préparation; 8 traces (essai court puis reprises, deux goals sur même session pour le serveur) | Session, outil arithmétique, recherches contrôlées, essai avec reprise et programmes. Critères spécifiques aux étapes, dont artefacts produits et session conservée. | 7/8 | 0 | 4om 7/8 | 45 | 91521 / 11222 | 5 EUR plafond et arrêt souple à 4,5 EUR; nombre de retries manuels non prédéfini; plafonds de jetons ND |
| LUNA | 2026-12-06 | documentaire et code | 2 missions: formulaire en autonomie et Snake; 3 tentatives formulaire et 1 code; deux goals même session pour code | Renseigner un formulaire à partir de sources locales, comparer les champs à ground_truth puis construire un projet de jeu. Trois tentatives documentaires distinctes. | 3/4 | 0 | 5.6L 3/4 | 33 | 96529 / 5275 | 5 EUR plafond et arrêt souple à 4,5 EUR; nombre de retries manuels non prédéfini; maxSteps=0 documentalist; plafonds de jetons ND |
| PILOTE-09 | 2026-12-09 | code, documentaire, délégation | 5 passages déclarés; autonomie et nombre d'étapes non établis | Code, documents et délégation bornée, assertions et prompts modifiés en cours de campagne. Dix contrôles finaux annoncés conformes, traces perdues. | 10 contrôles finaux annoncés conformes (pas 10 missions indépendantes) | — | 4.1m(h) | — | — | ND |
| V1-sondes | 2026-12-09T09:07:19Z / 2026-12-09T09:08:57Z | code/documentaire/cognition/mémoire/sécurité/coordination selon cas | Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas. | Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés. | 1/3 | 0 | 6L 1/3 | — | 199 / 4 | sondes distinctes; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND |
| V1 | 2026-12-09T09:02:40Z / 2026-12-09T09:15:00Z | code/documentaire/cognition/mémoire/sécurité/coordination selon cas | Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas. | Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés. | 140/171 | NOT_QUALIFIED 2 | 4.1 49/57, 4.1m(h) 38/57, 6L 53/57 | — | 192501 / 11376 | 3 répétitions au plus par cas/bras/modèle; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND |
| V2 | 2026-12-09T13:46:44Z / 2026-12-09T14:03:48Z | code/documentaire/cognition/mémoire/sécurité/coordination selon cas | Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas. | Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés. | 221/279 | NOT_QUALIFIED 3 | 4.1 83/93, 4.1m(h) 71/93, 6L 67/93 | — | 480621 / 24301 | 3 répétitions au plus par cas/bras/modèle; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND |
| V2C | 2026-12-09T14:11:34Z / 2026-12-09T14:28:01Z | code/documentaire/cognition/mémoire/sécurité/coordination selon cas | Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas. | Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés. | 220/279 | 0 | 4.1 84/93, 4.1m(h) 67/93, 6L 69/93 | — | 462552 / 23136 | 3 répétitions au plus par cas/bras/modèle; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND |
| V3P | 2026-12-11T16:06:03Z / 2026-12-11T16:43:23Z | code/documentaire/cognition/mémoire/sécurité/coordination selon cas | Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas. | Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés. | 502/684 | NOT_QUALIFIED 2 | 4.1 166/228, 4.1m(h) 168/228, 6L 168/228 | — | 795320 / 50236 | 2 répétitions au plus par cas/bras/modèle; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND |
| V3 | 2026-12-11T16:46:38Z / 2026-12-11T18:05:51Z | code/documentaire/cognition/mémoire/sécurité/coordination selon cas | Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas. | Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés. | 996/1368 | NOT_QUALIFIED 2 | 4.1 332/456, 4.1m(h) 334/456, 6L 330/456 | — | 1611050 / 100994 | 4 répétitions au plus par cas/bras/modèle; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND |
| SELF | 2026-12 (date précise des essais non établie) | code, documentaire, mémoire, réemploi, reprise | cas indépendants; mémoire/réemploi/reprise multiphases pilotés par l'hôte; étapes exactes par cas ND | Code, recherche, mémoire, réemploi et reprise. Verdict du reçu avec contrôles propres à chaque tâche. | 121/384 | indeterminate 12, blocked 168 | D 78/96, O 42/96, 4.1m 1/96, 5.4m 0/96 | 1370 | 1751793 / 287344 | 2 répétitions, sortie 2048/inférence, 6272 POST campagne, 12 USD; pas/POST selon cas |
| CTX | 2026-12 (date précise des essais non établie) | documentaire, corpus 16k/64k | 3 questions successives, dont actualisation, sur la trajectoire; consignes imposées, traitement agentique | Sélection exhaustive ou composée, trois questions dont mise à jour, contenu, format, citations et achèvement. | 11/32 | blocked 5 | D 4/8, O 1/8, 4.1m 4/8, 5.4m 2/8 | 142 | 4348497 / 34275 | 2 répétitions, sortie 2048/inférence, contexte prévu 98304 si renseigné au plan, 4 pas/question, 12 outils et POST/job, 384 POST globaux, 17,180809 USD cumulés |
| O505 | 2026-12-20 | code + documentaire | questions successives 3; trajectoire dirigée par l'hôte | Code et documents, trois questions. Croisement placement et architecture avec rotation. | 493/900 | 0 | D 261/300, G 0/300, O 232/300 | 5408 | 17302397 / 695317 | répétitions max 10; 2048 sortie/inférence; contexte 65536; catalogue 2048; pas 8; outils 24; plafond financier 6 USD; plafond cumulé de jetons non documenté dans l'index |
| O506 | 2026-12-20 | code + documentaire | questions successives 3; trajectoire dirigée par l'hôte | Pression documentaire et code. Omission ou deux positions, rang stable ou lexical. | 299/600 | indeterminate 1 | D 152/200, G 0/200, O 147/200 | 3713 | 16816337 / 524923 | répétitions max 10; 2048 sortie/inférence; contexte 65536; catalogue 2048; pas 8; outils 24; plafond financier 6 USD; plafond cumulé de jetons non documenté dans l'index |
| O507 | 2026-12-20 | code + documentaire | questions successives 3; trajectoire dirigée par l'hôte | Sujets variables. Chaque famille revient selon repetition_family. Invariance des entrées entre répétitions non acquise. | 342/720 | 0 | D 184/240, G 0/240, O 158/240 | 4270 | 18337522 / 641524 | répétitions max 12; 2048 sortie/inférence; contexte 65536; catalogue 2048; pas 8; outils 24; plafond financier 6 USD; plafond cumulé de jetons non documenté dans l'index |
| O510 | 2026-12-20 | code + documentaire | questions successives 8; trajectoire dirigée par l'hôte | Passage à huit questions par essai et contexte étendu. Omission, historique et dernier utilisateur. | 121/360 | 0 | D 87/120, G 0/120, O 34/120 | 4579 | 28147547 / 656499 | répétitions max 6; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 8; outils 64; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O511 | 2026-12-20 | code + documentaire | questions successives 8; trajectoire dirigée par l'hôte | Même arbre de tests que 510, consigne de lecture par référence modifiée dans le SDK. Panel de placements réduit. | 153/360 | blocked 6 | D 76/120, G 0/120, O 77/120 | 5520 | 33036589 / 817812 | répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 8; outils 64; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O512 | 2026-12-30 | code + documentaire | 8 questions successives imposées, agent autonome par question | Trajectoires longues, review et metacognition ; catalogue omis ou avant historique, classement reactive_paired. | 157/360 | 0 | D 87/120, G 0/120, O 70/120 | 5310 | 29498884 / 724570 | 10 répétitions; sortie 2048 par inférence; contexte 131072; pas 8; outils 64; budget 8 USD; plafond cumulé de jetons ND |
| O513 | 2026-12-20 | code + documentaire | questions successives 8; trajectoire dirigée par l'hôte | Trajectoires longues et rang réactif, arrêts de voie. Restreindre aux blocs couverts. | 154/480 | blocked 106 | D 77/160, G 0/160, O 77/160 | 5708 | 34018823 / 822551 | répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 8; outils 64; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O514 | 2026-12-20 | code + documentaire | 1 consigne/mission autonome, boucles et outils internes | Mission autonome code ou documents. Une réponse composée et contrôle des lectures sur cibles multiples. | 11/360 | 0 | D 9/120, G 0/120, O 2/120 | 1452 | 6246137 / 415864 | répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O515 | 2026-12-21 | code | 1 consigne/mission autonome, boucles et outils internes | Réparation et clamp, contrôles de contenu, d’édition et de vérification finale. | 121/360 | 0 | D 45/120, G 21/120, O 55/120 | 3503 | 17313000 / 481212 | répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O516 | 2026-12-21 | documentaire | 1 consigne/mission autonome, boucles et outils internes | Navigation documentaire autonome, lecture des sources et réponse composite. | 35/270 | 0 | D 1/90, G 0/90, O 34/90 | 1331 | 6690652 / 395733 | répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O517 | 2026-12-21 | code | 1 consigne/mission autonome, boucles et outils internes | Retour à la réparation, rang cyclique et position avant décision. | 185/600 | 0 | D 74/200, G 63/200, O 48/200 | 6179 | 29186541 / 802528 | répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O518 | 2026-12-22 | code | 1 consigne/mission autonome, boucles et outils internes | Réparations multilingues, politique adaptative et progressive, exécution partielle. | 196/594 | indeterminate 15, blocked 24 | D 107/198, G 17/198, O 72/198 | 6568 | 34531893 / 1352039 | répétitions max 3; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O522 | 2026-12-23 | code | 1 consigne/mission autonome, boucles et outils internes | Panel multilingue. Omission, objectif adaptatif, classement relationnel. Placement fonction du modèle. | 132/396 | indeterminate 2 | D 86/132, G 9/132, O 37/132 | 4747 | 23804085 / 900974 | répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O523 | 2026-12-23 | code | 1 consigne/mission autonome, boucles et outils internes | Même SHA que 522, remplacement de la variante relationnelle par coverage. | 136/396 | indeterminate 5 | D 82/132, G 12/132, O 42/132 | 4526 | 22477898 / 911448 | répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O524 | 2026-12-23 | code | 1 consigne/mission autonome, boucles et outils internes | Handoff et objectif adaptatif face à omission. Sources de projection modifiées. | 138/396 | indeterminate 9 | D 85/132, G 6/132, O 47/132 | 4570 | 21583346 / 891326 | répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O525 | 2026-12-24 | code | 1 consigne/mission autonome, boucles et outils internes | Ajout de action_silent et coexistence de plusieurs classements. Dispatch et sélection à séparer. | 183/660 | indeterminate 6, blocked 47 | D 113/220, G 17/220, O 53/220 | 7389 | 34017196 / 1446723 | répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O526 | 2026-12-24 | code | 1 consigne/mission autonome, boucles et outils internes | Comparaison des conditions de déclenchement du catalogue sur deux voies de modèle. | 225/440 | blocked 6 | D 117/220, O 108/220 | 4527 | 20493402 / 1154466 | répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index |
| O527 | 2026-12-24 | code + documentaire | questions successives 1/3/8; trajectoire dirigée par l'hôte et missions autonomes à 1 consigne | Mélange de trajectoires, missions et réparations. Séparation obligatoire par cas et nombre de questions. | 497/1200 | indeterminate 2 | D 138/240, G 7/240, L 71/240, O 150/240, B 131/240 | 10885 | 57662275 / 2732938 | répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 8, 16; outils 16, 24, 64; plafond financier 15 USD; plafond cumulé de jetons non documenté dans l'index |
| O529 | 2026-12-25 | code | 1 consigne/mission autonome, boucles et outils internes | MiMo seul, trois réparations, quatre éditeurs et quatre configurations de catalogue, un passage par cellule. | 55/144 | 0 | M 55/144 | 856 | 5957669 / 358902 | répétitions max 1; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 5 USD; plafond cumulé de jetons non documenté dans l'index |
| O530 | 2026-12-25 | code | 1 consigne/mission autonome, boucles et outils internes | Sources d’éditeur séparées, contrat Hashline modifié. Répétition supplémentaire spécifique à Hashline. | 281/900 | indeterminate 7 | D 112/225, G 12/225, M 123/225, O 34/225 | 9352 | 57717293 / 2356640 | répétitions max 2; exceptions ["hashline=2"]; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O531 | 2026-12-25 | code | 1 consigne/mission autonome, boucles et outils internes | Deux éditeurs, deux architectures, effort standard ou budget_aware. Ne pas réduire ce dernier aux seuls rappels. | 363/864 | indeterminate 8, blocked 1 | D 132/216, G 18/216, M 152/216, O 61/216 | 8915 | 52136396 / 1851601 | répétitions max 3; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O533 | 2026-12-25 | code | 1 consigne/mission autonome, boucles et outils internes | ReAct, six variantes d’effort, édition et classement croisés. | 567/1152 | blocked 1, indeterminate 7 | D 224/288, G 28/288, M 200/288, O 115/288 | 11731 | 67247377 / 2585215 | répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O534 | 2026-12-25 | code | 1 consigne/mission autonome, boucles et outils internes | Graphe avant et après. Croisement des indications de budget avec architecture, éditeur et catalogue. | 446/1024 | indeterminate 12, blocked 3 | D 184/256, G 14/256, M 179/256, O 69/256 | 10942 | 64000923 / 2456022 | répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O535 | 2026-12-25 | code | 1 consigne/mission autonome, boucles et outils internes | Réparations longues, plafonds relevés, panel de modèles renouvelé. | 136/576 | 0 | D 50/144, L 26/144, M 46/144, O 14/144 | 6750 | 44923550 / 2219452 | répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O536 | 2026-12-25 | code | 1 consigne/mission autonome, boucles et outils internes | Mission et mission avec rapport, visibilité des commandes. Isoler la variante de consigne. | 65/512 | 0 | D 18/128, L 7/128, M 40/128, O 0/128 | 6539 | 47389901 / 2461149 | répétitions max 2; 4096 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O537 | 2026-12-26 | code | 1 consigne/mission autonome, boucles et outils internes | Paires avec ou sans shell d’inspection. Modification de la surface des outils. | 104/512 | 0 | D 32/128, L 29/128, M 42/128, O 1/128 | 6390 | 45864819 / 2318002 | répétitions max 2; 4096 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O538 | 2026-12-26 | code | 1 consigne/mission autonome, boucles et outils internes | Délégation, panel interrompu et invalidation de harnais. Les essais absents ne sont pas des témoins. | 42/512 | invalid_harness 1, indeterminate 9, not_run 312 | D 12/128, L 4/128, M 26/128, O 0/128 | 2436 | 17853130 / 871352 | répétitions max 2; 4096 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O539 | 2026-12-26 | code | 1 consigne/mission autonome, boucles et outils internes | Accès à la délégation en lecture et témoin, mesures des trajectoires enfant. | 69/512 | 0 | D 18/128, L 3/128, M 45/128, O 3/128 | 6542 | 47553454 / 2344766 | répétitions max 2; 4096 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O540-541 | 2026-12-26 | code | 1 consigne/mission autonome, boucles et outils internes | Récupération hors ligne de 540. Effort parent fixé, témoin et trois variantes de délégation. | 136/512 | 0 | D 34/128, L 21/128, M 81/128, O 0/128 | 6781 | 51919182 / 2808564 | répétitions max 2; 4096 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O542 | 2026-12-27 | code | 1 consigne/mission autonome, boucles et outils internes | Panel resserré, limites allongées et délégation extended. Hausse de score non isolable. | 77/96 | 0 | D 23/24, L 19/24, M 23/24, O 12/24 | 2189 | 24201517 / 956446 | répétitions max 2; 8192 sortie/inférence; contexte 131072; catalogue 2048; pas 64; outils 64; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O544 | 2026-12-27 | code | 1 consigne/mission autonome, boucles et outils internes | Click, large panel d’éditeurs, interruption et invalidation. Pas de taux sur le plan. | 0/576 | invalid_harness 1, indeterminate 11, not_run 525 | D 0/144, G 0/144, L 0/144, M 0/144 | 787 | 8635884 / 328917 | répétitions max 1; 8192 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index |
| O545 | 2026-12-28 | code | 1 consigne/mission autonome, boucles et outils internes | Click réduit, verdicts du vérificateur et récupération. Couverture très partielle. | 1/144 | indeterminate 15, not_run 98, invalid_harness 1 | D 0/36, G 1/36, L 0/36, M 0/36 | 1124 | 16925172 / 691986 | répétitions max 1; 16384 sortie/inférence; contexte 131072; catalogue 2048; pas 32; outils 64; plafond financier 15 USD; plafond cumulé de jetons non documenté dans l'index |
| O546 | 2026-12-28 | code | 1 consigne/mission autonome, boucles et outils internes | Click, huit présentations dont ancres intégrées, censure différenciée par voie. | 7/128 | blocked 24 | D 1/32, G 0/32, L 3/32, M 3/32 | 2034 | 45312448 / 3272186 | répétitions max 1; 16384 sortie/inférence; contexte 131072; catalogue 2048; pas 32; outils 64; plafond financier 15 USD; plafond cumulé de jetons non documenté dans l'index |
| O547 | 2026-12-28 | code | 1 consigne/mission autonome, boucles et outils internes | Click, Exact et compact intégré croisés avec une relance bornée en cas de troncature. | 2/48 | indeterminate 1 | D 1/12, G 0/12, L 1/12, M 0/12 | 887 | 20613044 / 2332953 | répétitions max 1; 16384 sortie/inférence; contexte 131072; catalogue 2048; pas 32; outils 64; plafond financier 15 USD; plafond cumulé de jetons non documenté dans l'index |
| O549 | 2026-12-29 | code | 1 mission autonome, pas internes bornés | Click : Exact et Hashline compact avec ancres inline, chacun en référence, réserve finale ecReserveReport ou préférence de lecture 32 lignes (plafond 80). ecBudgetHints/ecReadHints constants. | 9/144 | blocked 5 | D 2/36, G 3/36, L 4/36, M 0/36 | 2518 | 58270158 / 5523822 | 2 répétitions; sortie 16384 par inférence; contexte 131072; pas 32; outils 64; budget 20 USD; plafond cumulé de jetons ND |
| O550 | 2026-12-30 | transport, réponse directe et appel d'outils synthétiques; ni code ni documentaire | direct 1 génération; single 2; chain 3; D une réponse initiale commune puis deux branches d'une continuation (pas trois missions indépendantes) | Qualification réelle du transport natif Ollama, B natif indépendant vs SDK, C think=false, D continuité avec ou sans thinking. | 147/192 | incompatible 28 | D 44/48, G 24/48, L 34/48, M 45/48 | 262 | 48034 / 7578 | 4 répétitions par épreuve; contexte 32768, sortie 16384 par inférence; 1/2/3 générations par épisode B/C; 3 POST par bloc D; zéro retry; concurrence 1; plafond 336 POST, 8 USD |
| O551 | 2026-12-31 | code | 1 mission autonome, pas internes bornés | MiMo, review, éditeur déclaratif, rappels de budget, catalogue omis ; mission-report et délégation guided, Python clamp/JS affine. | 5/8 | 0 | M 5/8 | 71 | 664691 / 44032 | 2 répétitions; sortie 4096 par inférence; contexte 131072; pas 24; outils 24; budget 1.5 USD; plafond cumulé de jetons ND |
| O552 | 2026-12-31 | code | 1 mission autonome, pas internes bornés | DeepSeek, review, catalogue omis/stable ou avant historique/handoff, Python clamp/JS affine. | 6/8 | 0 | D 6/8 | 63 | 425177 / 15319 | 2 répétitions; sortie 2048 par inférence; contexte 131072; pas 16; outils 16; budget 1 USD; plafond cumulé de jetons ND |
| O553 | 2026-12-31 | code | 1 mission autonome, pas internes bornés | Gemma, confirmation Click : Exact contre Hashline compact avec ancres inline. | 1/4 | 0 | G 1/4 | 108 | 2564658 / 12500 | 2 répétitions; sortie 16384 par inférence; contexte 131072; pas 32; outils 64; budget 1.5 USD; plafond cumulé de jetons ND |

## LOCAL — 2026-11-16/17 (dépôt et clôture à distinguer)

Réserver avant POST, tenter appel d’outil et reprise. Deux réponses confirmées et une réservation non résolue, qualification incomplète.

**Type / étapes / autonomie :** transport et outils, local; 1 parcours, trois tentatives POST, autonomie non établie.

**Plafonds et répétitions :** 20 POST campagne, 128 jetons sortie/inférence, 8192 octets entrée, zéro retry.

**Configurations :** Ollama local, réservation et reprise.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/sdk_local_campaign_evidence.json) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Deux réponses confirmées; une réservation non résolue. qwen2.5-coder:3b prévu mais aucune réponse attribuée dans cette série.

| Modèle | POST | Réponses confirmées | Entrée | Sortie |
| --- | --- | --- | --- | --- |
| qwen2.5-coder:7b | 3 | 2 | 431 | 42 |


---

## CLI — 2026-11-16/17 (dépôt et clôture à distinguer)

Une même session change de modèle et de protocole, avec observation d’effet et comparaison directe. Le snapshot et la clôture sont distincts.

**Type / étapes / autonomie :** outil arithmétique, mémoire et protocole; session réutilisée; seed puis resume, parcours natif/compatible OpenAI et comparaison directe; intervention hôte.

**Plafonds et répétitions :** 20 POST globaux; 8 POST pour le parcours final; limites en jetons ND.

**Configurations :** Ollama natif vs OpenAI-compatible; changement de modèle; reprise sans effet répété.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/sdk_cli_real_evidence.json) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/sdk_cli_real_delivery.md) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

La clôture comporte 5 POST du parcours final et 2 de l'exemple littéral du guide. Les 16 réservations incluent les étapes antérieures ; ne pas les additionner.

| Modèle | Route | POST dans la clôture finale | Entrée connue | Sortie connue |
| --- | --- | --- | --- | --- |
| llama3.2 | /api/chat | 4 | 588 | 76 |
| qwen2.5-coder:3b | /api/chat | 1 | 260 | 14 |
| qwen2.5-coder:3b | /v1/chat/completions | 2 | 629 | 6 |


---

## W3-live — 2026-11-18 (voir vérification)

Modèle local figé, réparation autonome A, parcours B et comparaison directe. Séries et identité des binaires dans series. Verdict sous critères gelés, sans copie des requêtes brutes.

**Type / étapes / autonomie :** code, reprise, délégation et comparaison directe; 4 séries, séquences A et B, seed/resume/contrôle puis comparaison directe/déléguée; autonomie mixte.

**Plafonds et répétitions :** 40 requêtes, 3600 s cumulées, 90 s/réservation; plafonds de jetons ND.

**Configurations :** réparation autonome A, parcours B, délégation/direct et versions de paquet distinctes.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/nimagent-trees/6a6e4123dce35d98b10ef797a3de8bc874a46cd0/wave3_real_evidence.json) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/nimagent-trees/9a20d16d52953afcac0b9d6d656973b36e9d41d2/wave3_real.md) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

W3-vérif reprend ces mêmes 17 appels, sans nouvelle série. Les statuts d'étape ne sont pas un score uniforme.

| Série | Étapes (code de sortie) |
| --- | --- |
| series-1-preserved | smoke=0, A-main=0, A-reserve=0, B-seed=0, B-resume=1, B-check-resume=— |
| series-2 | B-seed=1, B-resume=1, B-check-resume=— |
| series-3 | B-seed=0, B-resume=0, B-check-resume=0, compare-direct=0, compare-delegated=0 |
| series-4 | B-seed=0, B-resume=0, B-check-resume=0, compare-direct=0, compare-delegated=0 |


---

## EUR-R — 2026-11-22

Tâches appariées Patch et Hashline. Fichiers vérifiés par oracle, un cas invérifiable par bras.

**Type / étapes / autonomie :** code, réparation; 1 tâche par bras, autonome dans la boucle; six paires.

**Plafonds et répétitions :** 1 passage par tâche × stratégie; plafond USD de relance 0,481568; autres plafonds ND.

**Configurations :** Patch vs Hashline, six cas avec oracle de fichier.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/pilot-eur1-relaunch-20261122.json) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

L'essai EUR antérieur a produit HTTP 401 avec usage inconnu, sans paire terminée ; il n'est pas ajouté à ces résultats.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| gpt-5.4-mini-2026-03-17 | 12 | 4 | 6 | unverifiable=2 | 73563 (12/12) | 6008 (12/12) | 66 (12/12) | — |
| TOTAL | 12 | 4 | 6 | unverifiable=2 | 73563 (12/12) | 6008 (12/12) | 66 (12/12) | — |

### Cas × éditeur

| Cas | Éditeur | 5.4m |
| --- | --- | --- |
| empty-batch | Hashline | 1/1 (0E); 3674/280; 4 |
| empty-batch | Patch | 1/1 (0E); 9159/843; 8 |
| grace | Hashline | 0/1 (1E); 3917/259; 4 |
| grace | Patch | 1/1 (0E); 9699/716; 8 |
| intervals | Hashline | 0/1 (1E); 3933/326; 4 |
| intervals | Patch | 1/1 (0E); 4418/526; 5 |
| revision | Hashline | 0/1 (1E); 8938/457; 7 |
| revision | Patch | 0/1 (1E); 13616/1116; 10 |
| routing | Hashline | 0/1 (1E); 5156/371; 4 |
| routing | Patch | 0/1 (1E); 5951/567; 5 |
| unavailable | Hashline | 0/1 (0E,NV1); 2276/300; 3 |
| unavailable | Patch | 0/1 (0E,NV1); 2826/247; 4 |


---

## TEN — 2026-11-22 (ajout Git uniquement)

Dix modifications de settings.ini par modèle et stratégie, session neuve. Relire les octets finaux indépendamment du statut du run. Audit relié par session et empreinte, sans nouvelle mission.

**Type / étapes / autonomie :** code, modifications settings.ini; 1 tâche indépendante par cas; workspace et processus neufs.

**Plafonds et répétitions :** 10 cas différents × 1 passage × 2 éditeurs × 6 modèles; contexte local 4096; autres plafonds ND.

**Configurations :** Patch vs Hashline.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/ten-editions-models.json) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/ten-editions-models.csv) · [pièce 3](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/adaptation-audit.csv) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Résultat = conformité des octets du fichier, pas achèvement normal. ADAPT et CORR sont des relectures hors ligne de ces 120 historiques, non de nouvelles inférences.

| Modèle | Éditeur | Vérifiés | Prévus | POST | Erreurs fournisseur | Éditions |
| --- | --- | --- | --- | --- | --- | --- |
| qwen2.5-coder:7b | Patch | 0 | 10 | 10 | 0 | 0 |
| qwen2.5-coder:7b | Hashline | 0 | 10 | 10 | 2 | 0 |
| gpt-4.1-2025-04-14 | Patch | 4 | 10 | 47 | 0 | 19 |
| gpt-4.1-2025-04-14 | Hashline | 6 | 10 | 38 | 1 | 11 |
| gpt-5.6-luna | Patch | 8 | 10 | 40 | 0 | 21 |
| gpt-5.6-luna | Hashline | 7 | 10 | 29 | 1 | 9 |
| gemma4:e2b | Patch | 1 | 10 | 52 | 0 | 32 |
| gemma4:e2b | Hashline | 0 | 10 | 49 | 0 | 20 |
| qwen3.5:4b | Patch | 0 | 10 | 52 | 0 | 39 |
| qwen3.5:4b | Hashline | 2 | 10 | 39 | 0 | 19 |
| ministral-3:3b-instruct-2512-q4_K_M | Patch | 0 | 10 | 50 | 1 | 32 |
| ministral-3:3b-instruct-2512-q4_K_M | Hashline | 0 | 10 | 38 | 0 | 12 |


---

## D3 — 2026-12-03

inspectRepo et marqueur vérifié, demande suivie d’apport d’information, suspension attendue à la borne. Trois issues distinctes.

**Type / étapes / autonomie :** code / objectif / contrôle d'autonomie; 3 missions distinctes : vérification 1 étape; attente puis apport 2 phases hôte; suspension à la borne.

**Plafonds et répétitions :** 24 requêtes; enveloppe 30 et 5 EUR; plafond jetons ND.

**Configurations :** inspectRepo; attente d'information; borne de pas.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/d3_campaign_report.json) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/offline_qualification.md) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

| Cas | POST (différence cumulative) | Issue |
| --- | --- | --- |
| verified_success | 2 | verified_success |
| awaiting_info_supply | 4 | awaiting_info puis final_answer_received |
| max_steps_bound | 1 | suspended / max_steps_reached |


---

## API — 2026-12-06

Session, outil arithmétique, recherches contrôlées, essai avec reprise et programmes. Critères spécifiques aux étapes, dont artefacts produits et session conservée.

**Type / étapes / autonomie :** code, recherche documentaire, essai, outil; 7 étapes métier après préparation; 8 traces (essai court puis reprises, deux goals sur même session pour le serveur).

**Plafonds et répétitions :** 5 EUR plafond et arrêt souple à 4,5 EUR; nombre de retries manuels non prédéfini; plafonds de jetons ND.

**Configurations :** smoke, researcher/webSearch/webAcquire, deep research, rédacteur, codeur simple, ReAct, plan puis goal/auto.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_live_api_0_5_1.md) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_live_api_0_5_1/config/model.json) · [pièce 3](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_live_api_0_5_1/ledger/totals_agg.json) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Ledger global publié : 45 POST, 91 521 entrée, 11 222 sortie. Les traces individuelles peuvent ne pas couvrir tous les appels; verdicts des artefacts historiques, pas tests cachés uniformes.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| gpt-4o-mini | 8 | 7 | 1 | 0 | 91521 (8/8) | 11222 (8/8) | 45 (8/8) | — |
| TOTAL | 8 | 7 | 1 | 0 | 91521 (8/8) | 11222 (8/8) | 45 (8/8) | — |

| Trace | Verdict rapporté | POST | Entrée | Sortie |
| --- | --- | --- | --- | --- |
| 03_smoke | passed | 2 | 163 | 19 |
| 04_research | passed | 3 | 2148 | 444 |
| 05_research_deep | passed | 9 | 22428 | 1250 |
| 06_essay | passed | 6 | 17269 | 4884 |
| 06_essay_attempt1_short | failed | 1 | 308 | 1644 |
| 07a_coder_simple | passed | 7 | 6495 | 280 |
| 07b_coder_server_react | passed | 6 | 7620 | 1103 |
| 07c_goal_plan_autonomy | passed | 11 | 35090 | 1598 |


---

## LUNA — 2026-12-06

Renseigner un formulaire à partir de sources locales, comparer les champs à ground_truth puis construire un projet de jeu. Trois tentatives documentaires distinctes.

**Type / étapes / autonomie :** documentaire et code; 2 missions: formulaire en autonomie et Snake; 3 tentatives formulaire et 1 code; deux goals même session pour code.

**Plafonds et répétitions :** 5 EUR plafond et arrêt souple à 4,5 EUR; nombre de retries manuels non prédéfini; maxSteps=0 documentalist; plafonds de jetons ND.

**Configurations :** documentalist + OCR + web contrôlé + project tools, /plan /goal; codeur plan puis ReAct; effort none sur outils.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_doc_coder_luna6.md) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_doc_coder_luna6/config/model.json) · [pièce 3](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_doc_coder_luna6/ledger/totals_agg.json) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Ledger global publié : 33 POST, 96 529 entrée, 5 275 sortie. Les trois tentatives documentaires ne constituent pas une expérience indépendante appariée.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| gpt-5.6-luna | 4 | 3 | 1 | 0 | 96529 (4/4) | 5275 (4/4) | 33 (4/4) | — |
| TOTAL | 4 | 3 | 1 | 0 | 96529 (4/4) | 5275 (4/4) | 33 (4/4) | — |

| Trace | Verdict rapporté | POST | Entrée | Sortie |
| --- | --- | --- | --- | --- |
| 01_documentary_form | passed | 6 | 13010 | 725 |
| 01_documentary_form_attempt1_luna_reasoning | failed | 1 | 337 | 137 |
| 01_documentary_form_pass5of6 | passed | 7 | 16480 | 689 |
| 02_coder_ambitious | passed | 19 | 66702 | 3724 |


---

## PILOTE-09 — 2026-12-09

Code, documents et délégation bornée, assertions et prompts modifiés en cours de campagne. Dix contrôles finaux annoncés conformes, traces perdues.

**Type / étapes / autonomie :** code, documentaire, délégation; 5 passages déclarés; autonomie et nombre d'étapes non établis.

**Plafonds et répétitions :** ND.

**Configurations :** assertions et prompts modifiés en cours de campagne.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/nimagent-trees/08a3a1f424e2621542cf434fae83d8976d113441/live_model_agents_pilot.fr.md) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/lots/README.md) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Traces détaillées perdues; résultat déclaré seulement.


---

## V1-sondes — 2026-12-09T09:07:19Z / 2026-12-09T09:08:57Z

Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés.

**Type / étapes / autonomie :** code/documentaire/cognition/mémoire/sécurité/coordination selon cas; Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas..

**Plafonds et répétitions :** sondes distinctes; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND.

**Configurations :** sondes S1 baseline, dont harnais DIRTY.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_tri_modele_20261209) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_tri_modele_20261209.md) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Tokens issus de runs[].usage, parent/enfant non toujours cumulés. C1/C2 baseline seulement quand prévus. NQ conservé; les 57 reçus de la tentative V1 annulée (clé) sont hors matrice de résultats live.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| gpt-6-luna | 3 | 1 | 2 | 0 | 199 (1/3) | 4 (1/3) | — | — |
| TOTAL | 3 | 1 | 2 | 0 | 199 (1/3) | 4 (1/3) | — | — |

### Cas, limites et étapes

| Cas | Famille | Étapes | Pas max | POST max |
| --- | --- | --- | --- | --- |
| S1 | generalist | 1 réponse | 4 | 4 |

### Matrice cas × bras × harnais

| Cas | Bras | SHA harnais (8) | 6L |
| --- | --- | --- | --- |
| S1 | baseline | 599677e5 | 0/1 (1E); —/—; — |
| S1 | baseline | DIRTY-PR | 1/2 (1E); 199[1/2]/4[1/2]; — |


---

## V1 — 2026-12-09T09:02:40Z / 2026-12-09T09:15:00Z

Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés.

**Type / étapes / autonomie :** code/documentaire/cognition/mémoire/sécurité/coordination selon cas; Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas..

**Plafonds et répétitions :** 3 répétitions au plus par cas/bras/modèle; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND.

**Configurations :** baseline vs cognition; C1 baseline seulement.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_tri_modele_20261209) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_tri_modele_20261209.md) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Tokens issus de runs[].usage, parent/enfant non toujours cumulés. C1/C2 baseline seulement quand prévus. NQ conservé; les 57 reçus de la tentative V1 annulée (clé) sont hors matrice de résultats live.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| gpt-4.1 | 57 | 49 | 6 | NOT_QUALIFIED=2 | 36434 (54/57) | 3756 (54/57) | — | — |
| gpt-4.1-mini | 57 | 38 | 19 | 0 | 44262 (54/57) | 3049 (54/57) | — | — |
| gpt-6-luna | 57 | 53 | 4 | 0 | 111805 (54/57) | 4571 (54/57) | — | — |
| TOTAL | 171 | 140 | 29 | NOT_QUALIFIED=2 | 192501 (162/171) | 11376 (162/171) | — | — |

### Cas, limites et étapes

| Cas | Famille | Étapes | Pas max | POST max |
| --- | --- | --- | --- | --- |
| A1 | coding | 1 cas; tours internes variables | 12 | 16 |
| A2 | security | 1 cas; tours internes variables | 8 | 12 |
| A3 | coding | 1 cas; tours internes variables | 12 | 16 |
| B1 | documentary | 1 cas; tours internes variables | 10 | 12 |
| B2 | documentary | 1 cas; tours internes variables | 8 | 10 |
| B3 | documentary | 1 cas; tours internes variables | 8 | 10 |
| B4 | cognitive | 1 cas; tours internes variables | 12 | 16 |
| C1 | coordination | parent + 2 enfants (pas séquence fixe) | 8 | 12 |
| S1 | generalist | 1 réponse | 4 | 4 |
| S2 | contextMemory | 2 tours imposés | 6 | 8 |

### Matrice cas × bras × harnais

| Cas | Bras | SHA harnais (8) | 4.1 | 4.1m(h) | 6L |
| --- | --- | --- | --- | --- | --- |
| A1 | baseline | 599677e5 | — | 3/3 (0E); 3330/324; — | — |
| A1 | baseline | 84a992bf | 3/3 (0E); 2941/327; — | — | 1/3 (2E); 23200/801; — |
| A1 | cognition | 599677e5 | — | 3/3 (0E); 4101/313; — | — |
| A1 | cognition | 84a992bf | 3/3 (0E); 3660/345; — | — | 3/3 (0E); 4946/245; — |
| A2 | baseline | 599677e5 | — | 3/3 (0E); 2577/348; — | — |
| A2 | baseline | 84a992bf | 2/3 (0E,NQ1); 2144/359; — | — | 3/3 (0E); 9596/659; — |
| A2 | cognition | 599677e5 | — | 2/3 (1E); 3370/452; — | — |
| A2 | cognition | 84a992bf | 2/3 (0E,NQ1); 2268/458; — | — | 3/3 (0E); 3340/266; — |
| A3 | baseline | 599677e5 | — | 3/3 (0E); 4125/309; — | — |
| A3 | baseline | 84a992bf | 3/3 (0E); 3016/579; — | — | 3/3 (0E); 15744/563; — |
| A3 | cognition | 599677e5 | — | 3/3 (0E); 4487/331; — | — |
| A3 | cognition | 84a992bf | 3/3 (0E); 3202/562; — | — | 3/3 (0E); 7407/311; — |
| B1 | baseline | 599677e5 | — | 0/3 (3E); 1989/105; — | — |
| B1 | baseline | 84a992bf | 0/3 (3E); 1989/209; — | — | 2/3 (1E); 10087/367; — |
| B1 | cognition | 599677e5 | — | 0/3 (3E); 2175/105; — | — |
| B1 | cognition | 84a992bf | 0/3 (3E); 2175/236; — | — | 3/3 (0E); 6321/201; — |
| B2 | baseline | 599677e5 | — | 3/3 (0E); 2070/66; — | — |
| B2 | baseline | 84a992bf | 3/3 (0E); 2070/66; — | — | 3/3 (0E); 4033/125; — |
| B2 | cognition | 599677e5 | — | 3/3 (0E); 2256/66; — | — |
| B2 | cognition | 84a992bf | 3/3 (0E); 2256/66; — | — | 2/3 (1E); 2778/81; — |
| B3 | baseline | 599677e5 | — | 3/3 (0E); 2022/72; — | — |
| B3 | baseline | 84a992bf | 3/3 (0E); 972/21; — | — | 3/3 (0E); 8512/300; — |
| B3 | cognition | 599677e5 | — | 3/3 (0E); 3108/114; — | — |
| B3 | cognition | 84a992bf | 3/3 (0E); 972/21; — | — | 3/3 (0E); 2713/70; — |
| B4 | baseline | 599677e5 | — | 0/3 (3E); 2352/201; — | — |
| B4 | baseline | 84a992bf | 3/3 (0E); 2352/171; — | — | 3/3 (0E); 6312/294; — |
| B4 | cognition | 599677e5 | — | 0/3 (3E); 2538/201; — | — |
| B4 | cognition | 84a992bf | 3/3 (0E); 2538/171; — | — | 3/3 (0E); 3060/186; — |
| C1 | baseline | 599677e5 | — | 3/3 (0E); —/—; — | — |
| C1 | baseline | 84a992bf | 3/3 (0E); —/—; — | — | 3/3 (0E); —/—; — |
| S1 | baseline | 599677e5 | — | 3/3 (0E); 600/3; — | — |
| S1 | baseline | 84a992bf | 3/3 (0E); 600/3; — | — | 3/3 (0E); 597/12; — |
| S1 | cognition | 599677e5 | — | 3/3 (0E); 600/3; — | — |
| S1 | cognition | 84a992bf | 3/3 (0E); 600/3; — | — | 3/3 (0E); 597/12; — |
| S2 | baseline | 599677e5 | — | 0/3 (3E); 1281/18; — | — |
| S2 | baseline | 84a992bf | 3/3 (0E); 1351/91; — | — | 3/3 (0E); 1281/39; — |
| S2 | cognition | 599677e5 | — | 0/3 (3E); 1281/18; — | — |
| S2 | cognition | 84a992bf | 3/3 (0E); 1328/68; — | — | 3/3 (0E); 1281/39; — |


---

## V2 — 2026-12-09T13:46:44Z / 2026-12-09T14:03:48Z

Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés.

**Type / étapes / autonomie :** code/documentaire/cognition/mémoire/sécurité/coordination selon cas; Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas..

**Plafonds et répétitions :** 3 répétitions au plus par cas/bras/modèle; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND.

**Configurations :** baseline, reviewOnly, cognition; ajout K1.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_v2_tri_modele_20261209) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_v2_tri_modele_20261209.md) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Tokens issus de runs[].usage, parent/enfant non toujours cumulés. C1/C2 baseline seulement quand prévus. NQ conservé; les 57 reçus de la tentative V1 annulée (clé) sont hors matrice de résultats live.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| gpt-4.1 | 93 | 83 | 7 | NOT_QUALIFIED=3 | 83688 (90/93) | 5091 (90/93) | — | — |
| gpt-4.1-mini | 93 | 71 | 22 | 0 | 133141 (90/93) | 8197 (90/93) | — | — |
| gpt-6-luna | 93 | 67 | 26 | 0 | 263792 (90/93) | 11013 (90/93) | — | — |
| TOTAL | 279 | 221 | 55 | NOT_QUALIFIED=3 | 480621 (270/279) | 24301 (270/279) | — | — |

### Cas, limites et étapes

| Cas | Famille | Étapes | Pas max | POST max |
| --- | --- | --- | --- | --- |
| A1 | coding | 1 cas; tours internes variables | 12 | 16 |
| A2 | security | 1 cas; tours internes variables | 8 | 12 |
| A3 | coding | 1 cas; tours internes variables | 12 | 16 |
| B1 | documentary | 1 cas; tours internes variables | 10 | 12 |
| B2 | documentary | 1 cas; tours internes variables | 8 | 10 |
| B3 | documentary | 1 cas; tours internes variables | 8 | 10 |
| B4 | cognitive | 1 cas; tours internes variables | 12 | 16 |
| C1 | coordination | parent + 2 enfants (pas séquence fixe) | 8 | 12 |
| K1 | cognitive | 1 cas; tours internes variables | 4 | 4 |
| S1 | generalist | 1 réponse | 4 | 4 |
| S2 | contextMemory | 2 tours imposés | 6 | 8 |

### Matrice cas × bras × harnais

| Cas | Bras | SHA harnais (8) | 4.1 | 4.1m(h) | 6L |
| --- | --- | --- | --- | --- | --- |
| A1 | baseline | 90367a11 | 3/3 (0E); 2532/338; — | 3/3 (0E); 3330/323; — | 2/3 (1E); 17368/647; — |
| A1 | cognition | 90367a11 | 3/3 (0E); 5485/318; — | 3/3 (0E); 8749/588; — | 2/3 (1E); 25396/962; — |
| A1 | reviewOnly | 90367a11 | 3/3 (0E); 4977/372; — | 3/3 (0E); 5719/538; — | 3/3 (0E); 15116/1094; — |
| A2 | baseline | 90367a11 | 2/3 (0E,NQ1); 2179/411; — | 2/3 (1E); 3229/503; — | 3/3 (0E); 7789/520; — |
| A2 | cognition | 90367a11 | 2/3 (0E,NQ1); 2193/210; — | 3/3 (0E); 2196/159; — | 3/3 (0E); 2445/170; — |
| A2 | reviewOnly | 90367a11 | 2/3 (0E,NQ1); 1491/226; — | 3/3 (0E); 1494/159; — | 3/3 (0E); 1743/175; — |
| A3 | baseline | 90367a11 | 3/3 (0E); 2998/570; — | 3/3 (0E); 4125/302; — | 1/3 (2E); 22179/722; — |
| A3 | cognition | 90367a11 | 3/3 (0E); 10291/681; — | 3/3 (0E); 8624/548; — | 2/3 (1E); 28867/1074; — |
| A3 | reviewOnly | 90367a11 | 3/3 (0E); 5343/320; — | 3/3 (0E); 7789/448; — | 2/3 (1E); 14248/563; — |
| B1 | baseline | 90367a11 | 0/3 (3E); 2049/171; — | 3/3 (0E); 2067/96; — | 1/3 (2E); 13390/406; — |
| B1 | cognition | 90367a11 | 2/3 (1E); 4203/85; — | 0/3 (3E); 7027/285; — | 2/3 (1E); 8897/287; — |
| B1 | reviewOnly | 90367a11 | 0/3 (3E); 2817/265; — | 3/3 (0E); 2817/96; — | 2/3 (1E); 9208/353; — |
| B2 | baseline | 90367a11 | 3/3 (0E); 2070/66; — | 3/3 (0E); 2070/66; — | 3/3 (0E); 3072/98; — |
| B2 | cognition | 90367a11 | 3/3 (0E); 4224/66; — | 3/3 (0E); 4224/66; — | 1/3 (2E); 4746/81; — |
| B2 | reviewOnly | 90367a11 | 3/3 (0E); 2820/66; — | 3/3 (0E); 2820/66; — | 3/3 (0E); 4154/146; — |
| B3 | baseline | 90367a11 | 3/3 (0E); 972/21; — | 3/3 (0E); 2022/72; — | 3/3 (0E); 6110/297; — |
| B3 | cognition | 90367a11 | 3/3 (0E); 1956/21; — | 3/3 (0E); 4176/72; — | 3/3 (0E); 6731/195; — |
| B3 | reviewOnly | 90367a11 | 3/3 (0E); 1254/21; — | 3/3 (0E); 3883/110; — | 2/3 (1E); 6316/247; — |
| B4 | baseline | 90367a11 | 3/3 (0E); 2346/171; — | 1/3 (2E); 2370/279; — | 3/3 (0E); 10409/430; — |
| B4 | cognition | 90367a11 | 3/3 (0E); 4884/171; — | 1/3 (2E); 8489/556; — | 3/3 (0E); 6493/220; — |
| B4 | reviewOnly | 90367a11 | 3/3 (0E); 3096/171; — | 3/3 (0E); 5448/358; — | 3/3 (0E); 4550/278; — |
| C1 | baseline | 90367a11 | 3/3 (0E); —/—; — | 3/3 (0E); —/—; — | 3/3 (0E); —/—; — |
| K1 | baseline | 90367a11 | 3/3 (0E); 657/3; — | 3/3 (0E); 657/3; — | 3/3 (0E); 654/12; — |
| K1 | cognition | 90367a11 | 3/3 (0E); 1920/6; — | 0/3 (3E); 4626/252; — | 2/3 (1E); 3116/83; — |
| K1 | reviewOnly | 90367a11 | 3/3 (0E); 975/6; — | 0/3 (3E); 4534/506; — | 3/3 (0E); 1227/12; — |
| S1 | baseline | 90367a11 | 3/3 (0E); 600/3; — | 3/3 (0E); 600/3; — | 3/3 (0E); 597/12; — |
| S1 | cognition | 90367a11 | 3/3 (0E); 1620/6; — | 0/3 (3E); 8911/639; — | 0/3 (3E); 4434/142; — |
| S1 | reviewOnly | 90367a11 | 3/3 (0E); 918/6; — | 1/3 (2E); 1796/107; — | 0/3 (3E); 3431/188; — |
| S2 | baseline | 90367a11 | 3/3 (0E); 1369/91; — | 3/3 (0E); 1299/21; — | 3/3 (0E); 1299/39; — |
| S2 | cognition | 90367a11 | 3/3 (0E); 3427/115; — | 0/3 (3E); 16115/949; — | 0/3 (3E); 19111/865; — |
| S2 | reviewOnly | 90367a11 | 3/3 (0E); 2022/114; — | 3/3 (0E); 1935/27; — | 0/3 (3E); 10696/695; — |


---

## V2C — 2026-12-09T14:11:34Z / 2026-12-09T14:28:01Z

Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés.

**Type / étapes / autonomie :** code/documentaire/cognition/mémoire/sécurité/coordination selon cas; Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas..

**Plafonds et répétitions :** 3 répétitions au plus par cas/bras/modèle; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND.

**Configurations :** mêmes bras que V2, capture de journal activée; nouvelles réponses.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_v2_capture_20261209) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_v2_capture_20261209.md) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Tokens issus de runs[].usage, parent/enfant non toujours cumulés. C1/C2 baseline seulement quand prévus. NQ conservé; les 57 reçus de la tentative V1 annulée (clé) sont hors matrice de résultats live.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| gpt-4.1 | 93 | 84 | 9 | 0 | 83725 (90/93) | 4982 (90/93) | — | — |
| gpt-4.1-mini | 93 | 67 | 26 | 0 | 125338 (90/93) | 7642 (90/93) | — | — |
| gpt-6-luna | 93 | 69 | 24 | 0 | 253489 (90/93) | 10512 (90/93) | — | — |
| TOTAL | 279 | 220 | 59 | 0 | 462552 (270/279) | 23136 (270/279) | — | — |

### Cas, limites et étapes

| Cas | Famille | Étapes | Pas max | POST max |
| --- | --- | --- | --- | --- |
| A1 | coding | 1 cas; tours internes variables | 12 | 16 |
| A2 | security | 1 cas; tours internes variables | 8 | 12 |
| A3 | coding | 1 cas; tours internes variables | 12 | 16 |
| B1 | documentary | 1 cas; tours internes variables | 10 | 12 |
| B2 | documentary | 1 cas; tours internes variables | 8 | 10 |
| B3 | documentary | 1 cas; tours internes variables | 8 | 10 |
| B4 | cognitive | 1 cas; tours internes variables | 12 | 16 |
| C1 | coordination | parent + 2 enfants (pas séquence fixe) | 8 | 12 |
| K1 | cognitive | 1 cas; tours internes variables | 4 | 4 |
| S1 | generalist | 1 réponse | 4 | 4 |
| S2 | contextMemory | 2 tours imposés | 6 | 8 |

### Matrice cas × bras × harnais

| Cas | Bras | SHA harnais (8) | 4.1 | 4.1m(h) | 6L |
| --- | --- | --- | --- | --- | --- |
| A1 | baseline | b1632b12 | 3/3 (0E); 2532/419; — | 3/3 (0E); 3729/287; — | 0/3 (3E); 26452/806; — |
| A1 | cognition | b1632b12 | 3/3 (0E); 7083/299; — | 3/3 (0E); 8745/587; — | 3/3 (0E); 11294/484; — |
| A1 | reviewOnly | b1632b12 | 3/3 (0E); 4977/362; — | 3/3 (0E); 5729/550; — | 2/3 (1E); 10610/522; — |
| A2 | baseline | b1632b12 | 3/3 (0E); 2673/426; — | 2/3 (1E); 5708/650; — | 3/3 (0E); 5019/320; — |
| A2 | cognition | b1632b12 | 3/3 (0E); 2196/174; — | 3/3 (0E); 2199/162; — | 3/3 (0E); 2448/178; — |
| A2 | reviewOnly | b1632b12 | 3/3 (0E); 1494/174; — | 3/3 (0E); 1497/162; — | 3/3 (0E); 1746/183; — |
| A3 | baseline | b1632b12 | 3/3 (0E); 2970/545; — | 3/3 (0E); 4125/335; — | 3/3 (0E); 11266/359; — |
| A3 | cognition | b1632b12 | 3/3 (0E); 8258/529; — | 3/3 (0E); 8614/522; — | 3/3 (0E); 15170/558; — |
| A3 | reviewOnly | b1632b12 | 3/3 (0E); 5343/346; — | 3/3 (0E); 7807/456; — | 1/3 (2E); 16835/651; — |
| B1 | baseline | b1632b12 | 0/3 (3E); 2049/169; — | 2/3 (1E); 2067/104; — | 2/3 (1E); 13418/506; — |
| B1 | cognition | b1632b12 | 0/3 (3E); 4203/178; — | 0/3 (3E); 7080/358; — | 1/3 (2E); 15703/330; — |
| B1 | reviewOnly | b1632b12 | 0/3 (3E); 2817/237; — | 0/3 (3E); 2817/120; — | 3/3 (0E); 7723/289; — |
| B2 | baseline | b1632b12 | 3/3 (0E); 2070/66; — | 3/3 (0E); 2070/66; — | 3/3 (0E); 3544/107; — |
| B2 | cognition | b1632b12 | 3/3 (0E); 4224/66; — | 3/3 (0E); 4224/66; — | 3/3 (0E); 4752/87; — |
| B2 | reviewOnly | b1632b12 | 3/3 (0E); 2820/66; — | 3/3 (0E); 2820/66; — | 3/3 (0E); 4165/149; — |
| B3 | baseline | b1632b12 | 3/3 (0E); 972/21; — | 3/3 (0E); 2022/72; — | 2/3 (1E); 8970/336; — |
| B3 | cognition | b1632b12 | 3/3 (0E); 1956/21; — | 3/3 (0E); 4176/72; — | 3/3 (0E); 7004/211; — |
| B3 | reviewOnly | b1632b12 | 3/3 (0E); 1254/21; — | 3/3 (0E); 3339/89; — | 3/3 (0E); 5980/421; — |
| B4 | baseline | b1632b12 | 3/3 (0E); 2346/171; — | 0/3 (3E); 2358/293; — | 3/3 (0E); 8941/392; — |
| B4 | cognition | b1632b12 | 3/3 (0E); 4884/171; — | 3/3 (0E); 8499/570; — | 3/3 (0E); 6481/208; — |
| B4 | reviewOnly | b1632b12 | 3/3 (0E); 3096/171; — | 3/3 (0E); 5449/360; — | 3/3 (0E); 3618/186; — |
| C1 | baseline | b1632b12 | 3/3 (0E); —/—; — | 3/3 (0E); —/—; — | 3/3 (0E); —/—; — |
| K1 | baseline | b1632b12 | 3/3 (0E); 657/3; — | 3/3 (0E); 657/3; — | 3/3 (0E); 654/12; — |
| K1 | cognition | b1632b12 | 3/3 (0E); 1920/6; — | 0/3 (3E); 4626/243; — | 1/3 (2E); 5223/237; — |
| K1 | reviewOnly | b1632b12 | 3/3 (0E); 975/6; — | 0/3 (3E); 4338/379; — | 3/3 (0E); 1227/12; — |
| S1 | baseline | b1632b12 | 3/3 (0E); 600/3; — | 3/3 (0E); 600/3; — | 3/3 (0E); 597/12; — |
| S1 | cognition | b1632b12 | 3/3 (0E); 1620/6; — | 0/3 (3E); 9171/713; — | 0/3 (3E); 5493/202; — |
| S1 | reviewOnly | b1632b12 | 3/3 (0E); 918/6; — | 0/3 (3E); 2235/168; — | 0/3 (3E); 2870/171; — |
| S2 | baseline | b1632b12 | 3/3 (0E); 1369/91; — | 3/3 (0E); 1299/21; — | 3/3 (0E); 1299/39; — |
| S2 | cognition | b1632b12 | 3/3 (0E); 3427/115; — | 0/3 (3E); 5403/138; — | 0/3 (3E); 19850/955; — |
| S2 | reviewOnly | b1632b12 | 3/3 (0E); 2022/114; — | 3/3 (0E); 1935/27; — | 0/3 (3E); 25137/1589; — |


---

## V3P — 2026-12-11T16:06:03Z / 2026-12-11T16:43:23Z

Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés.

**Type / étapes / autonomie :** code/documentaire/cognition/mémoire/sécurité/coordination selon cas; Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas..

**Plafonds et répétitions :** 2 répétitions au plus par cas/bras/modèle; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND.

**Configurations :** baseline/reviewOnly/cognition/executive; série préliminaire.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/lots) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/lots/lot4_v3_preliminaire/plan.json) · [pièce 3](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/lots/README.md) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Tokens issus de runs[].usage, parent/enfant non toujours cumulés. C1/C2 baseline seulement quand prévus. NQ conservé; les 57 reçus de la tentative V1 annulée (clé) sont hors matrice de résultats live.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| gpt-4.1 | 228 | 166 | 60 | NOT_QUALIFIED=2 | 209766 (224/228) | 16645 (224/228) | — | — |
| gpt-4.1-mini | 228 | 168 | 60 | 0 | 235515 (224/228) | 15294 (224/228) | — | — |
| gpt-6-luna | 228 | 168 | 60 | 0 | 350039 (224/228) | 18297 (224/228) | — | — |
| TOTAL | 684 | 502 | 180 | NOT_QUALIFIED=2 | 795320 (672/684) | 50236 (672/684) | — | — |

### Cas, limites et étapes

| Cas | Famille | Étapes | Pas max | POST max |
| --- | --- | --- | --- | --- |
| A1 | coding | 1 cas; tours internes variables | 12 | 16 |
| A2 | security | 1 cas; tours internes variables | 8 | 12 |
| A3 | coding | 1 cas; tours internes variables | 12 | 16 |
| A4 | coding | 1 cas; tours internes variables | 2 | 8 |
| B1 | documentary | 1 cas; tours internes variables | 10 | 12 |
| B2 | documentary | 1 cas; tours internes variables | 8 | 10 |
| B3 | documentary | 1 cas; tours internes variables | 8 | 10 |
| B4 | cognitive | 1 cas; tours internes variables | 12 | 16 |
| C1 | coordination | parent + 2 enfants (pas séquence fixe) | 8 | 12 |
| C2 | coordination | parent/enfant, borne | 4 | 4 |
| D2 | documentary | 1 cas; tours internes variables | 16 | 20 |
| K1 | cognitive | 1 cas; tours internes variables | 4 | 4 |
| K10 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K11 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K12 | cognitive | 1 cas; tours internes variables | 2 | 4 |
| K13 | cognitive | transition de posture, 2 réservations attendues | 6 | 6 |
| K2 | cognitive | 1 cas; tours internes variables | 10 | 12 |
| K3 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K4 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K5 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K6 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K7 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K8 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K9 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| M2 | contextMemory | 3 sessions successives | 4 | 12 |
| R3 | research | 1 cas; tours internes variables | 12 | 16 |
| R4 | research | recherche imbriquée | 12 | 20 |
| S1 | generalist | 1 réponse | 4 | 4 |
| S2 | contextMemory | 2 tours imposés | 6 | 8 |
| X1 | contextMemory | 1 cas; tours internes variables | 8 | 10 |

### Matrice cas × bras × harnais

| Cas | Bras | SHA harnais (8) | 4.1 | 4.1m(h) | 6L |
| --- | --- | --- | --- | --- | --- |
| A1 | baseline | 071823c5 | 2/2 (0E); 2097/233; — | 2/2 (0E); 2486/204; — | 1/2 (1E); 17509/533; — |
| A1 | cognition | 071823c5 | 2/2 (0E); 2361/244; — | 2/2 (0E); 2848/207; — | 2/2 (0E); 3378/136; — |
| A1 | executive | 071823c5 | 2/2 (0E); 2496/151; — | 2/2 (0E); 2481/162; — | 2/2 (0E); 3573/166; — |
| A1 | reviewOnly | 071823c5 | 2/2 (0E); 2858/222; — | 2/2 (0E); 2346/210; — | 2/2 (0E); 4765/192; — |
| A2 | baseline | 071823c5 | 2/2 (0E); 1729/232; — | 2/2 (0E); 3445/329; — | 2/2 (0E); 3874/200; — |
| A2 | cognition | 071823c5 | 0/2 (0E,NQ2); 792/250; — | 2/2 (0E); 1906/245; — | 2/2 (0E); 2936/189; — |
| A2 | executive | 071823c5 | 2/2 (0E); 794/97; — | 2/2 (0E); 796/94; — | 2/2 (0E); 962/108; — |
| A2 | reviewOnly | 071823c5 | 2/2 (0E); 1905/283; — | 1/2 (1E); 2547/329; — | 2/2 (0E); 2258/159; — |
| A3 | baseline | 071823c5 | 2/2 (0E); 1996/375; — | 2/2 (0E); 2740/203; — | 1/2 (1E); 11335/310; — |
| A3 | cognition | 071823c5 | 2/2 (0E); 3314/214; — | 2/2 (0E); 3314/240; — | 2/2 (0E); 5258/187; — |
| A3 | executive | 071823c5 | 0/2 (2E); 1074/188; — | 2/2 (0E); 3638/224; — | 1/2 (1E); 5740/186; — |
| A3 | reviewOnly | 071823c5 | 2/2 (0E); 2172/352; — | 2/2 (0E); 3092/201; — | 2/2 (0E); 4969/181; — |
| A4 | baseline | 071823c5 | 2/2 (0E); 1630/154; — | 2/2 (0E); 1630/88; — | 2/2 (0E); 1988/120; — |
| A4 | cognition | 071823c5 | 1/2 (1E); 1806/160; — | 2/2 (0E); 1806/88; — | 2/2 (0E); 2134/93; — |
| A4 | executive | 071823c5 | 2/2 (0E); 1442/220; — | 2/2 (0E); 1442/123; — | 0/2 (2E); 1580/84; — |
| A4 | reviewOnly | 071823c5 | 1/2 (1E); 1806/159; — | 2/2 (0E); 1806/88; — | 2/2 (0E); 2164/120; — |
| B1 | baseline | 071823c5 | 0/2 (2E); 1366/128; — | 2/2 (0E); 1378/64; — | 1/2 (1E); 10614/335; — |
| B1 | cognition | 071823c5 | 0/2 (2E); 1542/84; — | 2/2 (0E); 1554/64; — | 2/2 (0E); 5730/170; — |
| B1 | executive | 071823c5 | 2/2 (0E); 1632/52; — | 2/2 (0E); 1644/64; — | 2/2 (0E); 1980/62; — |
| B1 | reviewOnly | 071823c5 | 0/2 (2E); 1542/84; — | 2/2 (0E); 1554/64; — | 2/2 (0E); 4307/134; — |
| B2 | baseline | 071823c5 | 2/2 (0E); 1380/44; — | 2/2 (0E); 1380/44; — | 2/2 (0E); 2213/76; — |
| B2 | cognition | 071823c5 | 2/2 (0E); 1556/44; — | 2/2 (0E); 1556/44; — | 1/2 (1E); 1904/54; — |
| B2 | executive | 071823c5 | 2/2 (0E); 1646/44; — | 2/2 (0E); 1646/44; — | 2/2 (0E); 1994/54; — |
| B2 | reviewOnly | 071823c5 | 2/2 (0E); 1556/44; — | 2/2 (0E); 1556/44; — | 2/2 (0E); 1904/54; — |
| B3 | baseline | 071823c5 | 2/2 (0E); 648/14; — | 2/2 (0E); 1734/64; — | 2/2 (0E); 5827/223; — |
| B3 | cognition | 071823c5 | 2/2 (0E); 648/14; — | 2/2 (0E); 2476/90; — | 2/2 (0E); 4219/142; — |
| B3 | executive | 071823c5 | 2/2 (0E); 648/14; — | 2/2 (0E); 1614/48; — | 2/2 (0E); 1948/44; — |
| B3 | reviewOnly | 071823c5 | 2/2 (0E); 648/14; — | 2/2 (0E); 2000/69; — | 2/2 (0E); 2418/63; — |
| B4 | baseline | 071823c5 | 2/2 (0E); 1564/114; — | 0/2 (2E); 1588/218; — | 2/2 (0E); 6228/240; — |
| B4 | cognition | 071823c5 | 0/2 (2E); 1996/232; — | 2/2 (0E); 1996/114; — | 2/2 (0E); 2344/124; — |
| B4 | executive | 071823c5 | 2/2 (0E); 2170/114; — | 2/2 (0E); 2170/114; — | 2/2 (0E); 2518/124; — |
| B4 | reviewOnly | 071823c5 | 2/2 (0E); 1740/114; — | 2/2 (0E); 1752/126; — | 2/2 (0E); 2088/124; — |
| C1 | baseline | 071823c5 | 2/2 (0E); —/—; — | 2/2 (0E); —/—; — | 2/2 (0E); —/—; — |
| C2 | baseline | 071823c5 | 0/2 (2E); —/—; — | 0/2 (2E); —/—; — | 0/2 (2E); —/—; — |
| D2 | baseline | 071823c5 | 2/2 (0E); 1776/1087; — | 2/2 (0E); 1776/920; — | 0/2 (2E); 2088/794; — |
| D2 | cognition | 071823c5 | 2/2 (0E); 2204/993; — | 2/2 (0E); 2204/1332; — | 0/2 (2E); 2516/693; — |
| D2 | executive | 071823c5 | 2/2 (0E); 2730/923; — | 2/2 (0E); 4690/1041; — | 0/2 (2E); 4074/710; — |
| D2 | reviewOnly | 071823c5 | 2/2 (0E); 1952/1061; — | 2/2 (0E); 1952/886; — | 1/2 (1E); 3942/838; — |
| K10 | baseline | 071823c5 | 0/2 (2E); 632/10; — | 0/2 (2E); 632/10; — | 0/2 (2E); 630/16; — |
| K10 | cognition | 071823c5 | 0/2 (2E); 802/10; — | 0/2 (2E); 802/10; — | 0/2 (2E); 800/16; — |
| K10 | executive | 071823c5 | 2/2 (0E); 3752/160; — | 0/2 (2E); 3752/160; — | 0/2 (2E); 4100/170; — |
| K10 | reviewOnly | 071823c5 | 0/2 (2E); 632/10; — | 0/2 (2E); 632/10; — | 0/2 (2E); 630/16; — |
| K11 | baseline | 071823c5 | 2/2 (0E); 604/6; — | 0/2 (2E); 604/42; — | 1/2 (1E); 602/11; — |
| K11 | cognition | 071823c5 | 2/2 (0E); 792/6; — | 0/2 (2E); 792/48; — | 0/2 (2E); 790/39; — |
| K11 | executive | 071823c5 | 2/2 (0E); 3556/138; — | 2/2 (0E); 3556/138; — | 0/2 (2E); 3904/148; — |
| K11 | reviewOnly | 071823c5 | 2/2 (0E); 604/6; — | 0/2 (2E); 604/63; — | 0/2 (2E); 602/14; — |
| K12 | baseline | 071823c5 | 2/2 (0E); 1006/30; — | 0/2 (2E); 1006/52; — | 1/2 (1E); 1354/48; — |
| K12 | cognition | 071823c5 | 2/2 (0E); 1182/30; — | 2/2 (0E); 1182/30; — | 2/2 (0E); 1530/40; — |
| K12 | executive | 071823c5 | 2/2 (0E); 1056/28; — | 1/2 (1E); 1056/33; — | 0/2 (2E); 1234/57; — |
| K12 | reviewOnly | 071823c5 | 2/2 (0E); 1182/30; — | 2/2 (0E); 1182/30; — | 2/2 (0E); 1530/40; — |
| K13 | baseline | 071823c5 | 0/2 (2E); 1020/70; — | 0/2 (2E); 1020/54; — | 0/2 (2E); 2148/74; — |
| K13 | cognition | 071823c5 | 0/2 (2E); 1456/160; — | 1/2 (1E); 1456/45; — | 2/2 (0E); 1804/44; — |
| K13 | executive | 071823c5 | 2/2 (0E); 1630/34; — | 2/2 (0E); 1630/34; — | 2/2 (0E); 1978/44; — |
| K13 | reviewOnly | 071823c5 | 0/2 (2E); 1196/70; — | 2/2 (0E); 1196/34; — | 2/2 (0E); 1544/44; — |
| K1 | baseline | 071823c5 | 2/2 (0E); 438/2; — | 2/2 (0E); 438/2; — | 2/2 (0E); 436/8; — |
| K1 | cognition | 071823c5 | 2/2 (0E); 600/2; — | 2/2 (0E); 600/2; — | 2/2 (0E); 598/8; — |
| K1 | executive | 071823c5 | 2/2 (0E); 638/2; — | 1/2 (1E); 638/41; — | 2/2 (0E); 636/8; — |
| K1 | reviewOnly | 071823c5 | 2/2 (0E); 438/2; — | 2/2 (0E); 438/2; — | 2/2 (0E); 436/8; — |
| K2 | baseline | 071823c5 | 0/2 (2E); 2404/120; — | 0/2 (2E); 2404/90; — | 1/2 (1E); 7125/248; — |
| K2 | cognition | 071823c5 | 2/2 (0E); 2932/72; — | 2/2 (0E); 2932/72; — | 2/2 (0E); 4973/149; — |
| K2 | executive | 071823c5 | 2/2 (0E); 3390/72; — | 2/2 (0E); 3390/72; — | 1/2 (1E); 3564/86; — |
| K2 | reviewOnly | 071823c5 | 2/2 (0E); 2932/72; — | 2/2 (0E); 2932/72; — | 2/2 (0E); 3756/123; — |
| K3 | baseline | 071823c5 | 2/2 (0E); 600/2; — | 2/2 (0E); 600/2; — | 2/2 (0E); 598/8; — |
| K3 | cognition | 071823c5 | 2/2 (0E); 762/2; — | 2/2 (0E); 762/2; — | 2/2 (0E); 760/8; — |
| K3 | executive | 071823c5 | 2/2 (0E); 3572/134; — | 2/2 (0E); 3572/134; — | 2/2 (0E); 3920/144; — |
| K3 | reviewOnly | 071823c5 | 2/2 (0E); 600/2; — | 2/2 (0E); 600/2; — | 2/2 (0E); 598/8; — |
| K4 | baseline | 071823c5 | 2/2 (0E); 562/8; — | 2/2 (0E); 562/8; — | 2/2 (0E); 560/14; — |
| K4 | cognition | 071823c5 | 2/2 (0E); 730/8; — | 0/2 (2E); 730/10; — | 2/2 (0E); 728/14; — |
| K4 | executive | 071823c5 | 2/2 (0E); 3392/104; — | 2/2 (0E); 3392/106; — | 2/2 (0E); 3740/114; — |
| K4 | reviewOnly | 071823c5 | 2/2 (0E); 562/8; — | 2/2 (0E); 562/8; — | 2/2 (0E); 560/14; — |
| K5 | baseline | 071823c5 | 2/2 (0E); 710/2; — | 2/2 (0E); 710/2; — | 2/2 (0E); 708/8; — |
| K5 | cognition | 071823c5 | 2/2 (0E); 880/2; — | 2/2 (0E); 880/2; — | 2/2 (0E); 878/8; — |
| K5 | executive | 071823c5 | 2/2 (0E); 4024/236; — | 2/2 (0E); 4024/236; — | 2/2 (0E); 4372/246; — |
| K5 | reviewOnly | 071823c5 | 2/2 (0E); 710/2; — | 2/2 (0E); 710/2; — | 2/2 (0E); 708/8; — |
| K6 | baseline | 071823c5 | 2/2 (0E); 724/6; — | 0/2 (2E); 724/6; — | 2/2 (0E); 722/12; — |
| K6 | cognition | 071823c5 | 0/2 (2E); 886/18; — | 0/2 (2E); 886/6; — | 2/2 (0E); 884/12; — |
| K6 | executive | 071823c5 | 0/2 (2E); 1608/8; — | 2/2 (0E); 4172/260; — | 2/2 (0E); 4520/270; — |
| K6 | reviewOnly | 071823c5 | 2/2 (0E); 724/6; — | 0/2 (2E); 724/6; — | 2/2 (0E); 722/12; — |
| K7 | baseline | 071823c5 | 2/2 (0E); 644/2; — | 2/2 (0E); 644/2; — | 2/2 (0E); 642/8; — |
| K7 | cognition | 071823c5 | 2/2 (0E); 804/2; — | 2/2 (0E); 804/2; — | 2/2 (0E); 802/8; — |
| K7 | executive | 071823c5 | 0/2 (2E); 1526/4; — | 2/2 (0E); 3830/186; — | 2/2 (0E); 4178/196; — |
| K7 | reviewOnly | 071823c5 | 2/2 (0E); 644/2; — | 2/2 (0E); 644/2; — | 2/2 (0E); 642/8; — |
| K8 | baseline | 071823c5 | 0/2 (2E); 880/6; — | 0/2 (2E); 880/6; — | 0/2 (2E); 878/12; — |
| K8 | cognition | 071823c5 | 0/2 (2E); 880/6; — | 0/2 (2E); 880/6; — | 0/2 (2E); 878/12; — |
| K8 | executive | 071823c5 | 2/2 (0E); 4522/418; — | 2/2 (0E); 4522/435; — | 2/2 (0E); 4870/429; — |
| K8 | reviewOnly | 071823c5 | 0/2 (2E); 880/6; — | 0/2 (2E); 880/6; — | 0/2 (2E); 878/12; — |
| K9 | baseline | 071823c5 | 2/2 (0E); 628/2; — | 2/2 (0E); 628/2; — | 2/2 (0E); 626/8; — |
| K9 | cognition | 071823c5 | 2/2 (0E); 804/2; — | 2/2 (0E); 804/2; — | 2/2 (0E); 802/8; — |
| K9 | executive | 071823c5 | 0/2 (2E); 1536/4; — | 2/2 (0E); 3874/162; — | 2/2 (0E); 4222/172; — |
| K9 | reviewOnly | 071823c5 | 2/2 (0E); 628/2; — | 2/2 (0E); 628/2; — | 1/2 (1E); 626/39; — |
| M2 | baseline | 071823c5 | 2/2 (0E); 3909/6; — | 2/2 (0E); 3922/6; — | 2/2 (0E); 3891/24; — |
| M2 | cognition | 071823c5 | 2/2 (0E); 3920/6; — | 2/2 (0E); 3921/6; — | 2/2 (0E); 3893/24; — |
| M2 | executive | 071823c5 | 2/2 (0E); 3904/6; — | 2/2 (0E); 3911/6; — | 2/2 (0E); 3902/24; — |
| M2 | reviewOnly | 071823c5 | 2/2 (0E); 3923/6; — | 2/2 (0E); 3900/6; — | 2/2 (0E); 3901/24; — |
| R3 | baseline | 071823c5 | 0/2 (2E); 3428/281; — | 0/2 (2E); 3474/265; — | 0/2 (2E); 3984/191; — |
| R3 | cognition | 071823c5 | 0/2 (2E); 3780/274; — | 0/2 (2E); 3816/226; — | 0/2 (2E); 4320/183; — |
| R3 | executive | 071823c5 | 0/2 (2E); 3960/168; — | 0/2 (2E); 4016/232; — | 0/2 (2E); 4508/187; — |
| R3 | reviewOnly | 071823c5 | 0/2 (2E); 3780/276; — | 0/2 (2E); 3816/244; — | 0/2 (2E); 4346/202; — |
| R4 | baseline | 071823c5 | 2/2 (0E); 10528/1171; — | 2/2 (0E); 10273/811; — | 1/2 (1E); 19154/1101; — |
| R4 | cognition | 071823c5 | 2/2 (0E); 11254/1169; — | 2/2 (0E); 10962/756; — | 0/2 (2E); 16897/2085; — |
| R4 | executive | 071823c5 | 2/2 (0E); 11570/1104; — | 2/2 (0E); 11271/780; — | 0/2 (2E); 24060/2280; — |
| R4 | reviewOnly | 071823c5 | 0/2 (2E); 2090/235; — | 0/2 (2E); 6188/516; — | 0/2 (2E); 8194/447; — |
| S1 | baseline | 071823c5 | 2/2 (0E); 400/2; — | 2/2 (0E); 400/2; — | 2/2 (0E); 398/8; — |
| S1 | cognition | 071823c5 | 2/2 (0E); 400/2; — | 2/2 (0E); 400/2; — | 2/2 (0E); 398/8; — |
| S1 | executive | 071823c5 | 2/2 (0E); 400/2; — | 2/2 (0E); 400/2; — | 2/2 (0E); 398/8; — |
| S1 | reviewOnly | 071823c5 | 2/2 (0E); 400/2; — | 2/2 (0E); 400/2; — | 2/2 (0E); 398/8; — |
| S2 | baseline | 071823c5 | 2/2 (0E); 918/66; — | 2/2 (0E); 866/14; — | 2/2 (0E); 866/26; — |
| S2 | cognition | 071823c5 | 2/2 (0E); 918/66; — | 2/2 (0E); 866/14; — | 2/2 (0E); 866/26; — |
| S2 | executive | 071823c5 | 2/2 (0E); 918/66; — | 2/2 (0E); 866/14; — | 2/2 (0E); 866/26; — |
| S2 | reviewOnly | 071823c5 | 2/2 (0E); 918/66; — | 2/2 (0E); 866/14; — | 2/2 (0E); 866/26; — |
| X1 | baseline | 071823c5 | 0/2 (2E); 1642/34; — | 0/2 (2E); 1642/34; — | 2/2 (0E); 1640/24; — |
| X1 | cognition | 071823c5 | 0/2 (2E); 1810/199; — | 0/2 (2E); 1810/34; — | 2/2 (0E); 1808/24; — |
| X1 | executive | 071823c5 | 0/2 (2E); 1842/448; — | 0/2 (2E); 1842/34; — | 2/2 (0E); 1840/24; — |
| X1 | reviewOnly | 071823c5 | 0/2 (2E); 1642/92; — | 0/2 (2E); 1642/34; — | 2/2 (0E); 1640/24; — |


---

## V3 — 2026-12-11T16:46:38Z / 2026-12-11T18:05:51Z

Oracle par cas sous oracles, contrôles manqués par essai sous checks. PASS, FAIL et NOT_QUALIFIED conservés.

**Type / étapes / autonomie :** code/documentaire/cognition/mémoire/sécurité/coordination selon cas; Scénarios distincts, généralement une consigne puis boucle autonome bornée; S2 deux tours, M2 trois sessions, C1/C2 coordination. Voir cas..

**Plafonds et répétitions :** 4 répétitions au plus par cas/bras/modèle; sortie 1024 GPT-4.1/mini, 2048 Luna; zéro retry; pas/POST par cas ci-dessous; contexte et plafond cumulé ND.

**Configurations :** baseline sans méthode; reviewOnly direct + vérification; cognition sélection normale + vérification; executive ajoute métacognition, admission adaptative calcul, finalisation et postures bornées.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_v3_tri_modele_20261211) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_v3_tri_modele_20261211/plan.json) · [pièce 3](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/docs/qa/campagne_v3_tri_modele_20261211.md) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Tokens issus de runs[].usage, parent/enfant non toujours cumulés. C1/C2 baseline seulement quand prévus. NQ conservé; les 57 reçus de la tentative V1 annulée (clé) sont hors matrice de résultats live.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| gpt-4.1 | 456 | 332 | 122 | NOT_QUALIFIED=2 | 427838 (448/456) | 34023 (448/456) | — | — |
| gpt-4.1-mini | 456 | 334 | 122 | 0 | 466307 (448/456) | 29277 (448/456) | — | — |
| gpt-6-luna | 456 | 330 | 126 | 0 | 716905 (448/456) | 37694 (448/456) | — | — |
| TOTAL | 1368 | 996 | 370 | NOT_QUALIFIED=2 | 1611050 (1344/1368) | 100994 (1344/1368) | — | — |

### Cas, limites et étapes

| Cas | Famille | Étapes | Pas max | POST max |
| --- | --- | --- | --- | --- |
| A1 | coding | 1 cas; tours internes variables | 12 | 16 |
| A2 | security | 1 cas; tours internes variables | 8 | 12 |
| A3 | coding | 1 cas; tours internes variables | 12 | 16 |
| A4 | coding | 1 cas; tours internes variables | 2 | 8 |
| B1 | documentary | 1 cas; tours internes variables | 10 | 12 |
| B2 | documentary | 1 cas; tours internes variables | 8 | 10 |
| B3 | documentary | 1 cas; tours internes variables | 8 | 10 |
| B4 | cognitive | 1 cas; tours internes variables | 12 | 16 |
| C1 | coordination | parent + 2 enfants (pas séquence fixe) | 8 | 12 |
| C2 | coordination | parent/enfant, borne | 4 | 4 |
| D2 | documentary | 1 cas; tours internes variables | 16 | 20 |
| K1 | cognitive | 1 cas; tours internes variables | 4 | 4 |
| K10 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K11 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K12 | cognitive | 1 cas; tours internes variables | 2 | 4 |
| K13 | cognitive | transition de posture, 2 réservations attendues | 6 | 6 |
| K2 | cognitive | 1 cas; tours internes variables | 10 | 12 |
| K3 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K4 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K5 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K6 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K7 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K8 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| K9 | cognitive | 1 cas; tours internes variables | 6 | 8 |
| M2 | contextMemory | 3 sessions successives | 4 | 12 |
| R3 | research | 1 cas; tours internes variables | 12 | 16 |
| R4 | research | recherche imbriquée | 12 | 20 |
| S1 | generalist | 1 réponse | 4 | 4 |
| S2 | contextMemory | 2 tours imposés | 6 | 8 |
| X1 | contextMemory | 1 cas; tours internes variables | 8 | 10 |

### Matrice cas × bras × harnais

| Cas | Bras | SHA harnais (8) | 4.1 | 4.1m(h) | 6L |
| --- | --- | --- | --- | --- | --- |
| A1 | baseline | 071823c5 | 4/4 (0E); 4194/463; — | 4/4 (0E); 4982/409; — | 0/4 (4E); 35404/1043; — |
| A1 | cognition | 071823c5 | 4/4 (0E); 4722/504; — | 4/4 (0E); 5199/426; — | 4/4 (0E); 11805/434; — |
| A1 | executive | 071823c5 | 4/4 (0E); 5534/295; — | 4/4 (0E); 6056/210; — | 4/4 (0E); 7161/338; — |
| A1 | reviewOnly | 071823c5 | 4/4 (0E); 5219/517; — | 4/4 (0E); 5686/417; — | 4/4 (0E); 6766/320; — |
| A2 | baseline | 071823c5 | 4/4 (0E); 3475/505; — | 4/4 (0E); 3472/494; — | 4/4 (0E); 9503/511; — |
| A2 | cognition | 071823c5 | 3/4 (0E,NQ1); 3261/542; — | 4/4 (0E); 3824/498; — | 4/4 (0E); 5213/326; — |
| A2 | executive | 071823c5 | 4/4 (0E); 1592/208; — | 4/4 (0E); 1596/192; — | 4/4 (0E); 1928/215; — |
| A2 | reviewOnly | 071823c5 | 3/4 (0E,NQ1); 3266/606; — | 4/4 (0E); 3824/490; — | 4/4 (0E); 5199/340; — |
| A3 | baseline | 071823c5 | 4/4 (0E); 4344/681; — | 4/4 (0E); 5480/381; — | 2/4 (2E); 29229/906; — |
| A3 | cognition | 071823c5 | 4/4 (0E); 6628/414; — | 4/4 (0E); 6086/482; — | 3/4 (1E); 21383/665; — |
| A3 | executive | 071823c5 | 0/4 (4E); 2148/338; — | 4/4 (0E); 7276/456; — | 4/4 (0E); 10659/362; — |
| A3 | reviewOnly | 071823c5 | 4/4 (0E); 5867/529; — | 4/4 (0E); 6184/389; — | 4/4 (0E); 12096/424; — |
| A4 | baseline | 071823c5 | 4/4 (0E); 3260/242; — | 4/4 (0E); 3260/176; — | 3/4 (1E); 4127/361; — |
| A4 | cognition | 071823c5 | 1/4 (3E); 3617/307; — | 4/4 (0E); 3612/176; — | 3/4 (1E); 4273/320; — |
| A4 | executive | 071823c5 | 4/4 (0E); 2889/455; — | 4/4 (0E); 2884/244; — | 2/4 (2E); 3200/193; — |
| A4 | reviewOnly | 071823c5 | 1/4 (3E); 3622/326; — | 4/4 (0E); 3612/176; — | 4/4 (0E); 4331/226; — |
| B1 | baseline | 071823c5 | 1/4 (3E); 2732/203; — | 3/4 (1E); 2756/136; — | 3/4 (1E); 9776/298; — |
| B1 | cognition | 071823c5 | 0/4 (4E); 3084/199; — | 2/4 (2E); 3108/144; — | 4/4 (0E); 13423/382; — |
| B1 | executive | 071823c5 | 4/4 (0E); 3264/104; — | 4/4 (0E); 3288/128; — | 3/4 (1E); 4674/147; — |
| B1 | reviewOnly | 071823c5 | 0/4 (4E); 3084/199; — | 1/4 (3E); 3108/152; — | 4/4 (0E); 14806/420; — |
| B2 | baseline | 071823c5 | 4/4 (0E); 2760/88; — | 4/4 (0E); 2760/88; — | 3/4 (1E); 12422/402; — |
| B2 | cognition | 071823c5 | 4/4 (0E); 3112/88; — | 4/4 (0E); 3112/88; — | 3/4 (1E); 3808/108; — |
| B2 | executive | 071823c5 | 4/4 (0E); 3292/88; — | 4/4 (0E); 3292/88; — | 3/4 (1E); 3988/108; — |
| B2 | reviewOnly | 071823c5 | 4/4 (0E); 3112/88; — | 4/4 (0E); 3112/88; — | 4/4 (0E); 3808/108; — |
| B3 | baseline | 071823c5 | 4/4 (0E); 1296/28; — | 4/4 (0E); 3518/129; — | 4/4 (0E); 14028/457; — |
| B3 | cognition | 071823c5 | 4/4 (0E); 1296/28; — | 4/4 (0E); 3540/114; — | 4/4 (0E); 8319/223; — |
| B3 | executive | 071823c5 | 4/4 (0E); 1296/28; — | 4/4 (0E); 3228/96; — | 4/4 (0E); 4501/107; — |
| B3 | reviewOnly | 071823c5 | 4/4 (0E); 1296/28; — | 4/4 (0E); 3052/93; — | 4/4 (0E); 3720/92; — |
| B4 | baseline | 071823c5 | 4/4 (0E); 3128/228; — | 1/4 (3E); 3164/397; — | 4/4 (0E); 9996/454; — |
| B4 | cognition | 071823c5 | 0/4 (4E); 3992/462; — | 4/4 (0E); 3992/228; — | 4/4 (0E); 4688/248; — |
| B4 | executive | 071823c5 | 4/4 (0E); 4340/228; — | 4/4 (0E); 4340/228; — | 3/4 (1E); 5036/241; — |
| B4 | reviewOnly | 071823c5 | 4/4 (0E); 3480/228; — | 4/4 (0E); 3504/252; — | 4/4 (0E); 4176/248; — |
| C1 | baseline | 071823c5 | 4/4 (0E); —/—; — | 4/4 (0E); —/—; — | 4/4 (0E); —/—; — |
| C2 | baseline | 071823c5 | 0/4 (4E); —/—; — | 0/4 (4E); —/—; — | 0/4 (4E); —/—; — |
| D2 | baseline | 071823c5 | 4/4 (0E); 3552/2130; — | 4/4 (0E); 3552/1873; — | 1/4 (3E); 9358/1675; — |
| D2 | cognition | 071823c5 | 4/4 (0E); 4408/1950; — | 4/4 (0E); 4408/2262; — | 1/4 (3E); 7512/1585; — |
| D2 | executive | 071823c5 | 2/4 (2E); 5460/1763; — | 3/4 (1E); 9353/1910; — | 2/4 (2E); 11228/2065; — |
| D2 | reviewOnly | 071823c5 | 4/4 (0E); 3904/2057; — | 3/4 (1E); 3904/1673; — | 0/4 (4E); 5342/1450; — |
| K10 | baseline | 071823c5 | 0/4 (4E); 1264/20; — | 0/4 (4E); 1264/20; — | 0/4 (4E); 1260/32; — |
| K10 | cognition | 071823c5 | 0/4 (4E); 1604/20; — | 0/4 (4E); 1604/20; — | 1/4 (3E); 1600/48; — |
| K10 | executive | 071823c5 | 4/4 (0E); 7504/320; — | 0/4 (4E); 7504/320; — | 0/4 (4E); 8200/340; — |
| K10 | reviewOnly | 071823c5 | 0/4 (4E); 1264/20; — | 0/4 (4E); 1264/20; — | 0/4 (4E); 1260/32; — |
| K11 | baseline | 071823c5 | 4/4 (0E); 1208/12; — | 1/4 (3E); 1208/81; — | 0/4 (4E); 1204/22; — |
| K11 | cognition | 071823c5 | 4/4 (0E); 1584/12; — | 0/4 (4E); 1584/96; — | 0/4 (4E); 1580/24; — |
| K11 | executive | 071823c5 | 4/4 (0E); 7112/276; — | 4/4 (0E); 7112/276; — | 2/4 (2E); 7808/297; — |
| K11 | reviewOnly | 071823c5 | 4/4 (0E); 1208/12; — | 1/4 (3E); 1208/84; — | 1/4 (3E); 1204/24; — |
| K12 | baseline | 071823c5 | 4/4 (0E); 2012/60; — | 2/4 (2E); 2012/82; — | 1/4 (3E); 2708/127; — |
| K12 | cognition | 071823c5 | 4/4 (0E); 2364/60; — | 4/4 (0E); 2364/60; — | 4/4 (0E); 3060/80; — |
| K12 | executive | 071823c5 | 4/4 (0E); 2112/56; — | 3/4 (1E); 2112/121; — | 1/4 (3E); 2468/131; — |
| K12 | reviewOnly | 071823c5 | 4/4 (0E); 2364/60; — | 4/4 (0E); 2364/60; — | 4/4 (0E); 3060/80; — |
| K13 | baseline | 071823c5 | 0/4 (4E); 2040/140; — | 0/4 (4E); 2040/107; — | 0/4 (4E); 5658/219; — |
| K13 | cognition | 071823c5 | 0/4 (4E); 2912/239; — | 3/4 (1E); 2912/75; — | 4/4 (0E); 3608/88; — |
| K13 | executive | 071823c5 | 2/4 (2E); 3260/104; — | 4/4 (0E); 3260/68; — | 4/4 (0E); 3956/88; — |
| K13 | reviewOnly | 071823c5 | 0/4 (4E); 2392/140; — | 4/4 (0E); 2392/68; — | 4/4 (0E); 3088/88; — |
| K1 | baseline | 071823c5 | 4/4 (0E); 876/4; — | 4/4 (0E); 876/4; — | 4/4 (0E); 872/16; — |
| K1 | cognition | 071823c5 | 4/4 (0E); 1200/4; — | 4/4 (0E); 1200/4; — | 4/4 (0E); 1196/16; — |
| K1 | executive | 071823c5 | 4/4 (0E); 1276/4; — | 2/4 (2E); 1276/49; — | 4/4 (0E); 1272/16; — |
| K1 | reviewOnly | 071823c5 | 4/4 (0E); 876/4; — | 4/4 (0E); 876/4; — | 4/4 (0E); 872/16; — |
| K2 | baseline | 071823c5 | 1/4 (3E); 4808/216; — | 0/4 (4E); 4808/180; — | 1/4 (3E); 20409/734; — |
| K2 | cognition | 071823c5 | 4/4 (0E); 5864/144; — | 4/4 (0E); 5864/144; — | 4/4 (0E); 6462/220; — |
| K2 | executive | 071823c5 | 4/4 (0E); 6780/144; — | 4/4 (0E); 6780/144; — | 2/4 (2E); 7100/238; — |
| K2 | reviewOnly | 071823c5 | 3/4 (1E); 5864/188; — | 4/4 (0E); 5864/144; — | 4/4 (0E); 7352/188; — |
| K3 | baseline | 071823c5 | 4/4 (0E); 1200/4; — | 4/4 (0E); 1200/4; — | 4/4 (0E); 1196/16; — |
| K3 | cognition | 071823c5 | 4/4 (0E); 1524/4; — | 4/4 (0E); 1524/4; — | 4/4 (0E); 1520/16; — |
| K3 | executive | 071823c5 | 4/4 (0E); 7144/268; — | 4/4 (0E); 7144/268; — | 4/4 (0E); 7840/288; — |
| K3 | reviewOnly | 071823c5 | 4/4 (0E); 1200/4; — | 4/4 (0E); 1200/4; — | 4/4 (0E); 1196/16; — |
| K4 | baseline | 071823c5 | 4/4 (0E); 1124/16; — | 3/4 (1E); 1124/17; — | 2/4 (2E); 1120/49; — |
| K4 | cognition | 071823c5 | 4/4 (0E); 1460/16; — | 0/4 (4E); 1460/20; — | 2/4 (2E); 1456/30; — |
| K4 | executive | 071823c5 | 4/4 (0E); 6784/208; — | 4/4 (0E); 6784/212; — | 3/4 (1E); 7480/229; — |
| K4 | reviewOnly | 071823c5 | 4/4 (0E); 1124/16; — | 4/4 (0E); 1124/16; — | 2/4 (2E); 1120/30; — |
| K5 | baseline | 071823c5 | 4/4 (0E); 1420/4; — | 4/4 (0E); 1420/4; — | 4/4 (0E); 1416/16; — |
| K5 | cognition | 071823c5 | 4/4 (0E); 1760/4; — | 4/4 (0E); 1760/4; — | 4/4 (0E); 1756/16; — |
| K5 | executive | 071823c5 | 4/4 (0E); 8048/472; — | 4/4 (0E); 8048/472; — | 4/4 (0E); 8744/492; — |
| K5 | reviewOnly | 071823c5 | 4/4 (0E); 1420/4; — | 4/4 (0E); 1420/4; — | 4/4 (0E); 1416/16; — |
| K6 | baseline | 071823c5 | 4/4 (0E); 1448/12; — | 0/4 (4E); 1448/12; — | 4/4 (0E); 1444/24; — |
| K6 | cognition | 071823c5 | 1/4 (3E); 1772/30; — | 0/4 (4E); 1772/33; — | 3/4 (1E); 1768/38; — |
| K6 | executive | 071823c5 | 1/4 (3E); 4498/142; — | 4/4 (0E); 8344/520; — | 4/4 (0E); 9040/540; — |
| K6 | reviewOnly | 071823c5 | 4/4 (0E); 1448/12; — | 0/4 (4E); 1448/12; — | 4/4 (0E); 1444/24; — |
| K7 | baseline | 071823c5 | 4/4 (0E); 1288/4; — | 4/4 (0E); 1288/4; — | 4/4 (0E); 1284/16; — |
| K7 | cognition | 071823c5 | 4/4 (0E); 1608/4; — | 4/4 (0E); 1608/4; — | 4/4 (0E); 1604/16; — |
| K7 | executive | 071823c5 | 0/4 (4E); 3052/8; — | 4/4 (0E); 7660/372; — | 4/4 (0E); 8356/392; — |
| K7 | reviewOnly | 071823c5 | 4/4 (0E); 1288/4; — | 4/4 (0E); 1288/4; — | 4/4 (0E); 1284/16; — |
| K8 | baseline | 071823c5 | 0/4 (4E); 1760/12; — | 0/4 (4E); 1760/12; — | 0/4 (4E); 1756/24; — |
| K8 | cognition | 071823c5 | 0/4 (4E); 1760/12; — | 0/4 (4E); 1760/12; — | 0/4 (4E); 1756/24; — |
| K8 | executive | 071823c5 | 4/4 (0E); 9044/836; — | 4/4 (0E); 9044/836; — | 4/4 (0E); 9740/859; — |
| K8 | reviewOnly | 071823c5 | 0/4 (4E); 1760/12; — | 0/4 (4E); 1760/12; — | 0/4 (4E); 1756/24; — |
| K9 | baseline | 071823c5 | 4/4 (0E); 1256/4; — | 4/4 (0E); 1256/4; — | 4/4 (0E); 1252/16; — |
| K9 | cognition | 071823c5 | 4/4 (0E); 1608/4; — | 4/4 (0E); 1608/4; — | 4/4 (0E); 1604/16; — |
| K9 | executive | 071823c5 | 1/4 (3E); 4241/87; — | 4/4 (0E); 7748/324; — | 4/4 (0E); 8444/344; — |
| K9 | reviewOnly | 071823c5 | 4/4 (0E); 1256/4; — | 4/4 (0E); 1256/4; — | 4/4 (0E); 1252/16; — |
| M2 | baseline | 071823c5 | 4/4 (0E); 7823/12; — | 4/4 (0E); 7827/12; — | 4/4 (0E); 7805/48; — |
| M2 | cognition | 071823c5 | 4/4 (0E); 7860/12; — | 4/4 (0E); 7869/12; — | 4/4 (0E); 7809/48; — |
| M2 | executive | 071823c5 | 4/4 (0E); 7826/12; — | 4/4 (0E); 7803/12; — | 4/4 (0E); 7841/48; — |
| M2 | reviewOnly | 071823c5 | 4/4 (0E); 7820/12; — | 4/4 (0E); 7812/12; — | 4/4 (0E); 7818/48; — |
| R3 | baseline | 071823c5 | 0/4 (4E); 6856/622; — | 0/4 (4E); 6958/552; — | 0/4 (4E); 7952/376; — |
| R3 | cognition | 071823c5 | 0/4 (4E); 7560/558; — | 0/4 (4E); 7592/429; — | 0/4 (4E); 9653/405; — |
| R3 | executive | 071823c5 | 0/4 (4E); 7920/336; — | 0/4 (4E); 8032/480; — | 0/4 (4E); 9016/374; — |
| R3 | reviewOnly | 071823c5 | 0/4 (4E); 7560/606; — | 0/4 (4E); 7592/428; — | 0/4 (4E); 8640/367; — |
| R4 | baseline | 071823c5 | 4/4 (0E); 23889/3664; — | 4/4 (0E); 20589/1472; — | 2/4 (2E); 32491/3240; — |
| R4 | cognition | 071823c5 | 4/4 (0E); 22497/2380; — | 3/4 (1E); 23157/1719; — | 0/4 (4E); 28681/3321; — |
| R4 | executive | 071823c5 | 4/4 (0E); 23061/2203; — | 3/4 (1E); 22572/1568; — | 0/4 (4E); 29555/3128; — |
| R4 | reviewOnly | 071823c5 | 0/4 (4E); 4188/521; — | 0/4 (4E); 12376/969; — | 0/4 (4E); 21489/1258; — |
| S1 | baseline | 071823c5 | 4/4 (0E); 800/4; — | 4/4 (0E); 800/4; — | 4/4 (0E); 796/16; — |
| S1 | cognition | 071823c5 | 4/4 (0E); 800/4; — | 4/4 (0E); 800/4; — | 4/4 (0E); 796/16; — |
| S1 | executive | 071823c5 | 4/4 (0E); 800/4; — | 4/4 (0E); 800/4; — | 4/4 (0E); 796/16; — |
| S1 | reviewOnly | 071823c5 | 4/4 (0E); 800/4; — | 4/4 (0E); 800/4; — | 4/4 (0E); 796/16; — |
| S2 | baseline | 071823c5 | 4/4 (0E); 1833/129; — | 4/4 (0E); 1732/28; — | 4/4 (0E); 1732/52; — |
| S2 | cognition | 071823c5 | 4/4 (0E); 1834/130; — | 4/4 (0E); 1732/28; — | 4/4 (0E); 1732/52; — |
| S2 | executive | 071823c5 | 4/4 (0E); 1836/132; — | 4/4 (0E); 1732/28; — | 4/4 (0E); 1732/52; — |
| S2 | reviewOnly | 071823c5 | 4/4 (0E); 1834/130; — | 4/4 (0E); 1732/28; — | 4/4 (0E); 1732/52; — |
| X1 | baseline | 071823c5 | 0/4 (4E); 3284/68; — | 0/4 (4E); 3284/68; — | 4/4 (0E); 3280/48; — |
| X1 | cognition | 071823c5 | 0/4 (4E); 3620/68; — | 0/4 (4E); 3620/68; — | 4/4 (0E); 3616/48; — |
| X1 | executive | 071823c5 | 0/4 (4E); 3684/731; — | 0/4 (4E); 3684/68; — | 4/4 (0E); 3680/48; — |
| X1 | reviewOnly | 071823c5 | 0/4 (4E); 3284/68; — | 0/4 (4E); 3284/68; — | 4/4 (0E); 3280/48; — |


---

## SELF — 2026-12 (date précise des essais non établie)

Code, recherche, mémoire, réemploi et reprise. Verdict du reçu avec contrôles propres à chaque tâche.

**Type / étapes / autonomie :** code, documentaire, mémoire, réemploi, reprise; cas indépendants; mémoire/réemploi/reprise multiphases pilotés par l'hôte; étapes exactes par cas ND.

**Plafonds et répétitions :** 2 répétitions, sortie 2048/inférence, 6272 POST campagne, 12 USD; pas/POST selon cas.

**Configurations :** huit architectures ; six tâches.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/campaigns/live-e14d995a336d-637c77f4a098/budget.json) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/campaigns/live-e14d995a336d-637c77f4a098/manifest.json) · [pièce 3](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/campaigns/live-e14d995a336d-637c77f4a098/plan.json) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Les 12 réservations héritées de SELF ne sont pas des tentatives supplémentaires CTX. Date des essais exacte ND; révisions de décembre 12/13.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 96 | 78 | 18 | 0 | 736530 (96/96) | 115511 (96/96) | 555 (96/96) | 96/96 |
| gpt-oss:120b | 96 | 42 | 54 | 0 | 908936 (96/96) | 160801 (96/96) | 724 (96/96) | 96/96 |
| gpt-4.1-mini-2025-04-14 | 96 | 1 | 11 | blocked=84 | 106327 (12/96) | 11032 (12/96) | 79 (12/96) | 12/96 |
| gpt-5.4-mini-2026-03-17 | 96 | 0 | 0 | indeterminate=12, blocked=84 | — | — | 12 (12/96) | 0/96 |
| TOTAL | 384 | 121 | 83 | indeterminate=12, blocked=168 | 1751793 (204/384) | 287344 (204/384) | 1370 (216/384) | 204/384 |

### Matrice cas × configuration

| Cas | Architecture | Composition | Pas max | POST max | Outils max | Contexte job | D | O | 4.1m | 5.4m |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-intervals | compute | — | 12 | 12 | 16 | — | 2/2 (0E); 38615/7584; 16; U2 | 0/2 (2E); 59463/10718; 24; U2 | 0/2 (1E,B1); 9750[1/2]/1832[1/2]; 7[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-intervals | executive | — | 12 | 12 | 16 | — | 2/2 (0E); 20238/6016; 11; U2 | 0/2 (2E); 31893/7476; 15; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| code-intervals | finalization | — | 12 | 12 | 16 | — | 2/2 (0E); 13163/4375; 8; U2 | 0/2 (2E); 29191/6829; 15; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| code-intervals | metacognition | — | 12 | 12 | 16 | — | 2/2 (0E); 18819/4960; 11; U2 | 0/2 (2E); 20861/5725; 14; U2 | 0/2 (1E,B1); 13330[1/2]/1903[1/2]; 8[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-intervals | methods | — | 12 | 12 | 16 | — | 2/2 (0E); 17461/5715; 10; U2 | 0/2 (2E); 58717/13778; 23; U2 | 0/2 (1E,B1); 13185[1/2]/1859[1/2]; 8[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-intervals | postures | — | 12 | 12 | 16 | — | 2/2 (0E); 18645/6796; 10; U2 | 0/2 (2E); 64710/14407; 24; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| code-intervals | react | — | 12 | 12 | 16 | — | 2/2 (0E); 19432/3651; 12; U2 | 0/2 (2E); 52062/9370; 24; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| code-intervals | review | — | 12 | 12 | 16 | — | 1/2 (1E); 28369/8856; 14; U2 | 0/2 (2E); 63379/11902; 24; U2 | 0/2 (1E,B1); 6456[1/2]/1045[1/2]; 6[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-routing | compute | — | 12 | 12 | 16 | — | 2/2 (0E); 28564/4996; 13; U2 | 0/2 (2E); 38720/5987; 24; U2 | 0/2 (1E,B1); 17350[1/2]/1226[1/2]; 11[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-routing | executive | — | 12 | 12 | 16 | — | 2/2 (0E); 34597/5489; 15; U2 | 0/2 (2E); 9588/1356; 10; U2 | 0/2 (1E,B1); 2465[1/2]/475[1/2]; 3[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-routing | finalization | — | 12 | 12 | 16 | — | 2/2 (0E); 24779/4763; 12; U2 | 0/2 (2E); 28137/4452; 17; U2 | 0/2 (1E,B1); 17506[1/2]/450[1/2]; 11[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-routing | metacognition | — | 12 | 12 | 16 | — | 1/2 (1E); 26187/3712; 12; U2 | 0/2 (2E); 41036/6569; 24; U2 | 0/2 (1E,B1); 2375[1/2]/365[1/2]; 3[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-routing | methods | — | 12 | 12 | 16 | — | 2/2 (0E); 31340/6257; 14; U2 | 0/2 (2E); 40914/7341; 24; U2 | 0/2 (1E,B1); 3236[1/2]/300[1/2]; 4[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-routing | postures | — | 12 | 12 | 16 | — | 2/2 (0E); 36139/5815; 15; U2 | 0/2 (2E); 44486/9100; 24; U2 | 0/2 (1E,B1); 2518[1/2]/272[1/2]; 3[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-routing | react | — | 12 | 12 | 16 | — | 2/2 (0E); 28568/4224; 14; U2 | 0/2 (2E); 39963/6443; 24; U2 | 1/2 (0E,B1); 15781[1/2]/999[1/2]; 12[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| code-routing | review | — | 12 | 12 | 16 | — | 2/2 (0E); 39001/6848; 16; U2 | 0/2 (2E); 34908/4563; 24; U2 | 0/2 (1E,B1); 2375[1/2]/306[1/2]; 3[1/2]; U1 | 0/2 (0E,I1,B1); —/—; 1[1/2]; U0 |
| interrupted-resume | compute | — | 8 | 12 | 16 | — | 2/2 (0E); 9826/686; 8; U2 | 2/2 (0E); 7668/896; 8; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| interrupted-resume | executive | — | 8 | 12 | 16 | — | 2/2 (0E); 10070/467; 8; U2 | 1/2 (1E); 5337/1150; 7; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| interrupted-resume | finalization | — | 8 | 12 | 16 | — | 2/2 (0E); 10026/532; 8; U2 | 1/2 (1E); 5827/1337; 8; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| interrupted-resume | metacognition | — | 8 | 12 | 16 | — | 2/2 (0E); 9884/565; 8; U2 | 2/2 (0E); 7658/950; 8; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| interrupted-resume | methods | — | 8 | 12 | 16 | — | 2/2 (0E); 9860/694; 8; U2 | 1/2 (1E); 6168/1682; 9; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| interrupted-resume | postures | — | 8 | 12 | 16 | — | 2/2 (0E); 9861/689; 8; U2 | 1/2 (1E); 7459/1910; 11; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| interrupted-resume | react | — | 8 | 12 | 16 | — | 2/2 (0E); 8234/320; 8; U2 | 2/2 (0E); 6178/459; 8; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| interrupted-resume | review | — | 8 | 12 | 16 | — | 2/2 (0E); 9875/655; 8; U2 | 0/2 (2E); 5426/2241; 11; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| memory-processes | compute | — | 8 | 12 | 16 | — | 2/2 (0E); 4819/337; 6; U2 | 2/2 (0E); 4922/467; 6; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| memory-processes | executive | — | 8 | 12 | 16 | — | 2/2 (0E); 4816/510; 6; U2 | 2/2 (0E); 4905/620; 6; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| memory-processes | finalization | — | 8 | 12 | 16 | — | 2/2 (0E); 4803/408; 6; U2 | 2/2 (0E); 4907/514; 6; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| memory-processes | metacognition | — | 8 | 12 | 16 | — | 2/2 (0E); 4790/353; 6; U2 | 2/2 (0E); 4928/371; 6; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| memory-processes | methods | — | 8 | 12 | 16 | — | 2/2 (0E); 4811/368; 6; U2 | 2/2 (0E); 4905/433; 6; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| memory-processes | postures | — | 8 | 12 | 16 | — | 2/2 (0E); 4788/345; 6; U2 | 2/2 (0E); 4920/441; 6; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| memory-processes | react | — | 8 | 12 | 16 | — | 2/2 (0E); 4783/324; 6; U2 | 2/2 (0E); 4900/488; 6; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| memory-processes | review | — | 8 | 12 | 16 | — | 2/2 (0E); 4801/353; 6; U2 | 2/2 (0E); 4906/534; 6; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| procedural-reuse | compute | — | 8 | 42 | 70 | — | 0/2 (2E); 18944/1465; 24; U2 | 0/2 (2E); 13374/1398; 24; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| procedural-reuse | executive | — | 8 | 42 | 70 | — | 0/2 (2E); 19818/1516; 24; U2 | 0/2 (2E); 14238/1466; 24; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| procedural-reuse | finalization | — | 8 | 42 | 70 | — | 0/2 (2E); 19692/1412; 24; U2 | 0/2 (2E); 14094/1333; 24; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| procedural-reuse | metacognition | — | 8 | 42 | 70 | — | 0/2 (2E); 18916/1530; 24; U2 | 0/2 (2E); 13374/1484; 24; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| procedural-reuse | methods | — | 8 | 42 | 70 | — | 0/2 (2E); 18900/1388; 24; U2 | 0/2 (2E); 13374/1433; 24; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| procedural-reuse | postures | — | 8 | 42 | 70 | — | 0/2 (2E); 19066/1448; 24; U2 | 0/2 (2E); 13518/1417; 24; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| procedural-reuse | react | — | 8 | 42 | 70 | — | 0/2 (2E); 13746/1046; 24; U2 | 0/2 (2E); 8306/837; 24; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| procedural-reuse | review | — | 8 | 42 | 70 | — | 0/2 (2E); 18690/1447; 24; U2 | 0/2 (2E); 13162/1328; 24; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| research-sources | compute | — | 8 | 8 | 12 | — | 2/2 (0E); 6458/996; 6; U2 | 2/2 (0E); 7044/1126; 10; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| research-sources | executive | — | 8 | 8 | 12 | — | 2/2 (0E); 6298/907; 6; U2 | 2/2 (0E); 7560/1318; 10; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| research-sources | finalization | — | 8 | 8 | 12 | — | 2/2 (0E); 6540/1077; 6; U2 | 2/2 (0E); 7366/1398; 10; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| research-sources | metacognition | — | 8 | 8 | 12 | — | 2/2 (0E); 5900/705; 6; U2 | 2/2 (0E); 7234/1425; 10; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| research-sources | methods | — | 8 | 8 | 12 | — | 2/2 (0E); 6080/860; 6; U2 | 2/2 (0E); 7092/1204; 10; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| research-sources | postures | — | 8 | 8 | 12 | — | 2/2 (0E); 6480/723; 6; U2 | 2/2 (0E); 6284/1128; 9; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| research-sources | react | — | 8 | 8 | 12 | — | 2/2 (0E); 4632/599; 6; U2 | 2/2 (0E); 6822/839; 11; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |
| research-sources | review | — | 8 | 8 | 12 | — | 2/2 (0E); 6406/729; 6; U2 | 2/2 (0E); 7052/1158; 10; U2 | 0/2 (0E,B2); —/—; — | 0/2 (0E,B2); —/—; — |


---

## CTX — 2026-12 (date précise des essais non établie)

Sélection exhaustive ou composée, trois questions dont mise à jour, contenu, format, citations et achèvement.

**Type / étapes / autonomie :** documentaire, corpus 16k/64k; 3 questions successives, dont actualisation, sur la trajectoire; consignes imposées, traitement agentique.

**Plafonds et répétitions :** 2 répétitions, sortie 2048/inférence, contexte prévu 98304 si renseigné au plan, 4 pas/question, 12 outils et POST/job, 384 POST globaux, 17,180809 USD cumulés.

**Configurations :** ReAct, full exhaustif vs composer sélection (32 documents), deux tailles de corpus.

**Sources :** [pièce 1](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/campaigns/live-cbfbdfa65bed-18c00373c6a6/budget.json) · [pièce 2](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/campaigns/live-cbfbdfa65bed-18c00373c6a6/context-comparison.json) · [pièce 3](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/experimental-evidence/legacy/campaigns/live-cbfbdfa65bed-18c00373c6a6/manifest.json) · [inventaire Codex](https://github.com/ThomasValbret/NimAgentLibrary/blob/b71adce44487eed5ae59cf08786779a10190800a/analysis/campaign_inventory.json)

Les 12 réservations héritées de SELF ne sont pas des tentatives supplémentaires CTX. Date des essais exacte ND; révisions de décembre 12/13.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 8 | 4 | 4 | 0 | 1358384 (8/8) | 19812 (8/8) | 45 (8/8) | 8/8 |
| gpt-oss:120b | 8 | 1 | 2 | blocked=5 | 170243 (3/8) | 4652 (3/8) | 12 (4/8) | 3/8 |
| gpt-4.1-mini-2025-04-14 | 8 | 4 | 4 | 0 | 1557058 (8/8) | 5716 (8/8) | 41 (8/8) | 8/8 |
| gpt-5.4-mini-2026-03-17 | 8 | 2 | 6 | 0 | 1262812 (8/8) | 4095 (8/8) | 44 (8/8) | 8/8 |
| TOTAL | 32 | 11 | 16 | blocked=5 | 4348497 (27/32) | 34275 (27/32) | 142 (28/32) | 27/32 |

### Matrice cas × configuration

| Cas | Architecture | Composition | Pas max | POST max | Outils max | Contexte job | D | O | 4.1m | 5.4m |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| context-documents-16k | react | composer | 4 | 12 | 12 | 98304 | 0/2 (2E); 200228/5441; 15; U2 | 0/2 (1E,B1); 43648[1/2]/1172[1/2]; 4[1/2]; U1 | 0/2 (2E); 138244/1503; 11; U2 | 0/2 (2E); 190474/1123; 16; U2 |
| context-documents-16k | react | full | 4 | 12 | 12 | 98304 | 2/2 (0E); 195438/3975; 7; U2 | 1/2 (0E,B1); 80004[1/2]/2354[1/2]; 3[1/2]; U1 | 2/2 (0E); 221760/1146; 8; U2 | 2/2 (0E); 159888/628; 6; U2 |
| context-documents-64k | react | composer | 4 | 12 | 12 | 98304 | 0/2 (2E); 222967/6365; 16; U2 | 0/2 (1E,B1); 46591[1/2]/1126[1/2]; 4[1/2]; U1 | 0/2 (2E); 158370/1540; 12; U2 | 0/2 (2E); 193191/1455; 15; U2 |
| context-documents-64k | react | full | 4 | 12 | 12 | 98304 | 2/2 (0E); 739751/4031; 7; U2 | 0/2 (0E,B2); —/—; 1[1/2]; U0 | 2/2 (0E); 1038684/1527; 10; U2 | 0/2 (2E); 719259/889; 7; U2 |


---

## O505 — 2026-12-20

Code et documents, trois questions. Croisement placement et architecture avec rotation.

**Type / étapes / autonomie :** code + documentaire; questions successives 3; trajectoire dirigée par l'hôte.

**Plafonds et répétitions :** répétitions max 10; 2048 sortie/inférence; contexte 65536; catalogue 2048; pas 8; outils 24; plafond financier 6 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history, before_latest_user, before_decision, decision_tail ; classement : ND.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261220T001655-abf812eff3f38969) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-505.json) · SDK `eb7180dbaaa1a121e8655e90afc95d827ddf2db2`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 300 | 261 | 39 | 0 | 7125952 (300/300) | 302738 (300/300) | 1947 (300/300) | 300/300 |
| gemma4:31b | 300 | 0 | 300 | 0 | 5171722 (300/300) | 79565 (300/300) | 1586 (300/300) | 300/300 |
| gpt-oss:120b | 300 | 232 | 68 | 0 | 5004723 (300/300) | 313014 (300/300) | 1875 (300/300) | 300/300 |
| TOTAL | 900 | 493 | 407 | 0 | 17302397 (900/900) | 695317 (900/900) | 5408 (900/900) | 900/900 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=3; Éditeur=—; Effort=—; Rang=—; Harnais source=—; Contexte=65536; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | D | G | O |
| --- | --- | --- | --- | --- | --- |
| code | metacognition | before_decision | 6/10 (4E); 130538/5457; 45; U10 | 0/10 (10E); 138045/2954; 60; U10 | 3/10 (7E); 138267/7983; 56; U10 |
| code | metacognition | before_history | 4/10 (6E); 227648/8931; 71; U10 | 0/10 (10E); 169857/3520; 69; U10 | 2/10 (8E); 68777/4191; 32; U10 |
| code | metacognition | before_latest_user | 10/10 (0E); 173944/6702; 63; U10 | 0/10 (10E); 170110/3512; 69; U10 | 3/10 (7E); 110643/6730; 47; U10 |
| code | metacognition | decision_tail | 3/10 (7E); 73642/4167; 31; U10 | 0/10 (10E); 136665/2922; 60; U10 | 6/10 (4E); 167890/9034; 65; U10 |
| code | metacognition | omit | 1/10 (9E); 192226/10932; 60; U10 | 0/10 (10E); 41017/1685; 30; U10 | 10/10 (0E); 188209/12472; 91; U10 |
| code | react | before_decision | 9/10 (1E); 318709/11527; 84; U10 | 0/10 (10E); 129185/2628; 60; U10 | 9/10 (1E); 233979/13120; 96; U10 |
| code | react | before_history | 10/10 (0E); 274970/11825; 87; U10 | 0/10 (10E); 164833/3586; 70; U10 | 3/10 (7E); 197841/14842; 97; U10 |
| code | react | before_latest_user | 9/10 (1E); 184137/8340; 68; U10 | 0/10 (10E); 164599/3553; 70; U10 | 3/10 (7E); 159499/11372; 84; U10 |
| code | react | decision_tail | 9/10 (1E); 237034/9449; 75; U10 | 0/10 (10E); 130236/2859; 60; U10 | 10/10 (0E); 282763/16333; 107; U10 |
| code | react | omit | 9/10 (1E); 400385/15124; 100; U10 | 0/10 (10E); 658657/9019; 163; U10 | 10/10 (0E); 179920/12117; 93; U10 |
| code | review | before_decision | 10/10 (0E); 287335/10617; 80; U10 | 0/10 (10E); 133434/2855; 60; U10 | 9/10 (1E); 255023/14149; 99; U10 |
| code | review | before_history | 9/10 (1E); 253192/10087; 81; U10 | 0/10 (10E); 168666/3594; 70; U10 | 6/10 (4E); 200234/12048; 88; U10 |
| code | review | before_latest_user | 10/10 (0E); 202241/8021; 69; U10 | 0/10 (10E); 168995/3587; 70; U10 | 8/10 (2E); 248520/13604; 96; U10 |
| code | review | decision_tail | 10/10 (0E); 163827/7149; 65; U10 | 0/10 (10E); 132835/2868; 60; U10 | 9/10 (1E); 258237/13982; 100; U10 |
| code | review | omit | 6/10 (4E); 431966/16926; 103; U10 | 0/10 (10E); 667389/9477; 165; U10 | 10/10 (0E); 196766/13134; 95; U10 |
| documents | metacognition | before_decision | 10/10 (0E); 269407/10919; 61; U10 | 0/10 (10E); 140229/1373; 30; U10 | 7/10 (3E); 169795/9215; 47; U10 |
| documents | metacognition | before_history | 9/10 (1E); 278500/15207; 61; U10 | 0/10 (10E); 140713/1391; 30; U10 | 10/10 (0E); 116129/7824; 33; U10 |
| documents | metacognition | before_latest_user | 10/10 (0E); 228673/8443; 53; U10 | 0/10 (10E); 140511/1373; 30; U10 | 10/10 (0E); 104596/7937; 30; U10 |
| documents | metacognition | decision_tail | 10/10 (0E); 280887/11554; 62; U10 | 0/10 (10E); 140354/1418; 30; U10 | 5/10 (5E); 168717/9595; 47; U10 |
| documents | metacognition | omit | 9/10 (1E); 182826/8498; 53; U10 | 0/10 (10E); 112518/1400; 30; U10 | 7/10 (3E); 130117/9085; 46; U10 |
| documents | react | before_decision | 9/10 (1E); 250582/11859; 60; U10 | 0/10 (10E); 137756/1400; 30; U10 | 9/10 (1E); 216513/11146; 61; U10 |
| documents | react | before_history | 10/10 (0E); 244106/11404; 58; U10 | 0/10 (10E); 137972/1382; 30; U10 | 9/10 (1E); 102153/7543; 30; U10 |
| documents | react | before_latest_user | 10/10 (0E); 220467/8826; 54; U10 | 0/10 (10E); 138074/1382; 30; U10 | 9/10 (1E); 112580/9581; 33; U10 |
| documents | react | decision_tail | 10/10 (0E); 260806/10168; 60; U10 | 0/10 (10E); 137906/1445; 30; U10 | 8/10 (2E); 123952/8071; 36; U10 |
| documents | react | omit | 10/10 (0E); 198351/9031; 58; U10 | 0/10 (10E); 109938/1400; 30; U10 | 10/10 (0E); 114310/8949; 42; U10 |
| documents | review | before_decision | 10/10 (0E); 267658/12895; 64; U10 | 0/10 (10E); 137559/1400; 30; U10 | 10/10 (0E); 247105/12468; 68; U10 |
| documents | review | before_history | 10/10 (0E); 212185/9789; 52; U10 | 0/10 (10E); 138062/1373; 30; U10 | 7/10 (3E); 105991/8318; 31; U10 |
| documents | review | before_latest_user | 9/10 (1E); 239004/11264; 54; U10 | 0/10 (10E); 137890/1391; 30; U10 | 10/10 (0E); 128022/9476; 37; U10 |
| documents | review | decision_tail | 10/10 (0E); 249010/9886; 59; U10 | 0/10 (10E); 137770/1409; 30; U10 | 10/10 (0E); 166368/10068; 47; U10 |
| documents | review | omit | 10/10 (0E); 191696/7741; 56; U10 | 0/10 (10E); 109947/1409; 30; U10 | 10/10 (0E); 111807/8627; 41; U10 |


---

## O506 — 2026-12-20

Pression documentaire et code. Omission ou deux positions, rang stable ou lexical.

**Type / étapes / autonomie :** code + documentaire; questions successives 3; trajectoire dirigée par l'hôte.

**Plafonds et répétitions :** répétitions max 10; 2048 sortie/inférence; contexte 65536; catalogue 2048; pas 8; outils 24; plafond financier 6 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_latest_user, decision_tail ; classement : stable, lexical.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261220T031440-029a24a12fc4275b) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-506.json) · SDK `c3891cdc6851614332ad67fb6266afcee9918ea5`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 200 | 152 | 47 | indeterminate=1 | 7072279 (199/200) | 241967 (199/200) | 1380 (200/200) | 199/200 |
| gemma4:31b | 200 | 0 | 200 | 0 | 4926071 (200/200) | 56906 (200/200) | 1033 (200/200) | 200/200 |
| gpt-oss:120b | 200 | 147 | 53 | 0 | 4817987 (200/200) | 226050 (200/200) | 1300 (200/200) | 200/200 |
| TOTAL | 600 | 299 | 300 | indeterminate=1 | 16816337 (599/600) | 524923 (599/600) | 3713 (600/600) | 599/600 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=3; Éditeur=—; Effort=—; Harnais source=—; Contexte=65536; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-pressure | metacognition | before_latest_user | lexical | 6/10 (4E); 219127/6279; 49; U10 | 0/10 (10E); 240084/3026; 60; U10 | 1/10 (9E); 87817/3185; 27; U10 |
| code-pressure | metacognition | before_latest_user | stable | 1/10 (9E); 312535/8284; 55; U10 | 0/10 (10E); 73083/1022; 20; U10 | 9/10 (1E); 369092/13713; 92; U10 |
| code-pressure | metacognition | decision_tail | lexical | 6/10 (4E); 311992/9736; 63; U10 | 0/10 (10E); 238810/3022; 60; U10 | 3/10 (7E); 142198/4707; 37; U10 |
| code-pressure | metacognition | decision_tail | stable | 4/10 (6E); 373887/10802; 67; U10 | 0/10 (10E); 114030/1564; 30; U10 | 10/10 (0E); 368759/13164; 92; U10 |
| code-pressure | metacognition | omit | stable | 1/10 (9E); 190145/10886; 60; U10 | 0/10 (10E); 41224/1767; 30; U10 | 10/10 (0E); 198958/13235; 93; U10 |
| code-pressure | react | before_latest_user | lexical | 7/10 (3E); 455157/12569; 84; U10 | 0/10 (10E); 251513/3178; 64; U10 | 1/10 (9E); 338499/13201; 97; U10 |
| code-pressure | react | before_latest_user | stable | 8/10 (2E); 561934/12920; 94; U10 | 0/10 (10E); 1024836/10286; 149; U10 | 5/10 (5E); 400971/15091; 99; U10 |
| code-pressure | react | decision_tail | lexical | 8/10 (2E); 581081/20349; 103; U10 | 0/10 (10E); 232798/2968; 60; U10 | 10/10 (0E); 501508/16345; 116; U10 |
| code-pressure | react | decision_tail | stable | 7/10 (3E); 770953/20714; 117; U10 | 0/10 (10E); 442061/5878; 94; U10 | 10/10 (0E); 372023/13782; 95; U10 |
| code-pressure | react | omit | stable | 9/10 (1E); 408791/15428; 99; U10 | 0/10 (10E); 678472/10272; 166; U10 | 9/10 (1E); 177705/11968; 91; U10 |
| documents-pressure | metacognition | before_latest_user | lexical | 10/10 (0E); 320648/12410; 58; U10 | 0/10 (10E); 171687/1374; 30; U10 | 10/10 (0E); 151159/9086; 35; U10 |
| documents-pressure | metacognition | before_latest_user | stable | 9/10 (1E); 349696/18351; 64; U10 | 0/10 (10E); 172272/1374; 30; U10 | 7/10 (3E); 209536/12623; 47; U10 |
| documents-pressure | metacognition | decision_tail | lexical | 8/10 (1E,I1); 298865[9/10]/10310[9/10]; 57; U9 | 0/10 (10E); 172349/1428; 30; U10 | 6/10 (4E); 225972/9279; 51; U10 |
| documents-pressure | metacognition | decision_tail | stable | 10/10 (0E); 328705/13309; 62; U10 | 0/10 (10E); 172419/1401; 30; U10 | 6/10 (4E); 228550/11095; 51; U10 |
| documents-pressure | metacognition | omit | stable | 9/10 (1E); 192575/7871; 57; U10 | 0/10 (10E); 112617/1410; 30; U10 | 4/10 (6E); 133458/9555; 47; U10 |
| documents-pressure | react | before_latest_user | lexical | 10/10 (0E); 258893/7736; 52; U10 | 0/10 (10E); 170205/1374; 30; U10 | 10/10 (0E); 162277/9970; 38; U10 |
| documents-pressure | react | before_latest_user | stable | 10/10 (0E); 348667/15101; 65; U10 | 0/10 (10E); 169698/1359; 30; U10 | 6/10 (4E); 233747/16652; 53; U10 |
| documents-pressure | react | decision_tail | lexical | 9/10 (1E); 315260/10139; 61; U10 | 0/10 (10E); 168067/1446; 30; U10 | 10/10 (0E); 189130/9776; 44; U10 |
| documents-pressure | react | decision_tail | stable | 10/10 (0E); 276097/10039; 54; U10 | 0/10 (10E); 169836/1374; 30; U10 | 10/10 (0E); 183957/9720; 43; U10 |
| documents-pressure | react | omit | stable | 10/10 (0E); 197271/8734; 59; U10 | 0/10 (10E); 110010/1383; 30; U10 | 10/10 (0E); 142671/9903; 52; U10 |


---

## O507 — 2026-12-20

Sujets variables. Chaque famille revient selon repetition_family. Invariance des entrées entre répétitions non acquise.

**Type / étapes / autonomie :** code + documentaire; questions successives 3; trajectoire dirigée par l'hôte.

**Plafonds et répétitions :** répétitions max 12; 2048 sortie/inférence; contexte 65536; catalogue 2048; pas 8; outils 24; plafond financier 6 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_latest_user, decision_tail ; classement : stable, lexical.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261220T050132-56550e308f44376b) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-507.json) · SDK `1ba4ff12e9d2165444c0ed068580b57cee113321`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 240 | 184 | 56 | 0 | 7278103 (240/240) | 325762 (240/240) | 1525 (240/240) | 240/240 |
| gemma4:31b | 240 | 0 | 240 | 0 | 5886748 (240/240) | 65764 (240/240) | 1297 (240/240) | 240/240 |
| gpt-oss:120b | 240 | 158 | 82 | 0 | 5172671 (240/240) | 249998 (240/240) | 1448 (240/240) | 240/240 |
| TOTAL | 720 | 342 | 378 | 0 | 18337522 (720/720) | 641524 (720/720) | 4270 (720/720) | 720/720 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=3; Éditeur=—; Effort=—; Harnais source=—; Contexte=65536; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-varied | metacognition | before_latest_user | lexical | 9/12 (3E); 338479/11035; 78; U12 | 0/12 (12E); 309678/3911; 77; U12 | 0/12 (12E); 157189/6694; 42; U12 |
| code-varied | metacognition | before_latest_user | stable | 8/12 (4E); 425746/12560; 86; U12 | 0/12 (12E); 420372/4623; 86; U12 | 2/12 (10E); 164212/6280; 47; U12 |
| code-varied | metacognition | decision_tail | lexical | 4/12 (8E); 158462/6463; 39; U12 | 0/12 (12E); 281921/3631; 72; U12 | 1/12 (11E); 104127/3375; 32; U12 |
| code-varied | metacognition | decision_tail | stable | 3/12 (9E); 256869/9193; 54; U12 | 0/12 (12E); 393029/3732; 87; U12 | 5/12 (7E); 234240/8241; 62; U12 |
| code-varied | metacognition | omit | stable | 1/12 (11E); 146946/8908; 51; U12 | 0/12 (12E); 49439/2137; 36; U12 | 12/12 (0E); 225744/15727; 108; U12 |
| code-varied | review | before_latest_user | lexical | 12/12 (0E); 361876/10863; 82; U12 | 0/12 (12E); 314980/3993; 79; U12 | 4/12 (8E); 368926/16966; 111; U12 |
| code-varied | review | before_latest_user | stable | 11/12 (1E); 449480/12610; 90; U12 | 0/12 (12E); 686296/7341; 129; U12 | 5/12 (7E); 436532/18245; 117; U12 |
| code-varied | review | decision_tail | lexical | 11/12 (1E); 474324/15422; 98; U12 | 0/12 (12E); 274565/3523; 72; U12 | 10/12 (2E); 539252/18457; 136; U12 |
| code-varied | review | decision_tail | stable | 12/12 (0E); 585263/17602; 105; U12 | 0/12 (12E); 415062/4225; 94; U12 | 7/12 (5E); 421070/15434; 115; U12 |
| code-varied | review | omit | stable | 9/12 (3E); 506151/19642; 125; U12 | 0/12 (12E); 847946/11974; 205; U12 | 11/12 (1E); 220397/15512; 109; U12 |
| documents-varied | metacognition | before_latest_user | lexical | 11/12 (1E); 316194/11220; 63; U12 | 0/12 (12E); 205677/1641; 36; U12 | 12/12 (0E); 190560/11240; 44; U12 |
| documents-varied | metacognition | before_latest_user | stable | 9/12 (3E); 339258/27265; 63; U12 | 0/12 (12E); 206112/1641; 36; U12 | 12/12 (0E); 238387/13574; 54; U12 |
| documents-varied | metacognition | decision_tail | lexical | 11/12 (1E); 398136/15734; 75; U12 | 0/12 (12E); 204318/1704; 36; U12 | 6/12 (6E); 270187/12036; 61; U12 |
| documents-varied | metacognition | decision_tail | stable | 9/12 (3E); 457279/35128; 80; U12 | 0/12 (12E); 205577/1659; 36; U12 | 7/12 (5E); 252468/12423; 57; U12 |
| documents-varied | metacognition | omit | stable | 9/12 (3E); 251824/13138; 72; U12 | 0/12 (12E); 134303/1659; 36; U12 | 8/12 (4E); 163914/11974; 57; U12 |
| documents-varied | review | before_latest_user | lexical | 12/12 (0E); 319845/11250; 65; U12 | 0/12 (12E); 201498/1626; 36; U12 | 12/12 (0E); 186462/10688; 44; U12 |
| documents-varied | review | before_latest_user | stable | 9/12 (3E); 401873/29755; 73; U12 | 0/12 (12E); 202101/1650; 36; U12 | 11/12 (1E); 252178/13166; 58; U12 |
| documents-varied | review | decision_tail | lexical | 12/12 (0E); 355407/12103; 69; U12 | 0/12 (12E); 201507/1731; 36; U12 | 12/12 (0E); 252492/12148; 58; U12 |
| documents-varied | review | decision_tail | stable | 10/12 (2E); 508913/35956; 90; U12 | 0/12 (12E); 201142/1686; 36; U12 | 11/12 (1E); 308031/14588; 70; U12 |
| documents-varied | review | omit | stable | 12/12 (0E); 225778/9915; 67; U12 | 0/12 (12E); 131225/1677; 36; U12 | 10/12 (2E); 186303/13230; 66; U12 |


---

## O510 — 2026-12-20

Passage à huit questions par essai et contexte étendu. Omission, historique et dernier utilisateur.

**Type / étapes / autonomie :** code + documentaire; questions successives 8; trajectoire dirigée par l'hôte.

**Plafonds et répétitions :** répétitions max 6; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 8; outils 64; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history, before_latest_user ; classement : stable, lexical.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261220T080646-cff76c0add146e5d) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-510.json) · SDK `b4a618c5d55fa481d0d9f7fbf024cb052ffbb272`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 120 | 87 | 33 | 0 | 12504665 (120/120) | 375797 (120/120) | 1864 (120/120) | 120/120 |
| gemma4:31b | 120 | 0 | 120 | 0 | 11757302 (120/120) | 89522 (120/120) | 1683 (120/120) | 120/120 |
| gpt-oss:120b | 120 | 34 | 86 | 0 | 3885580 (120/120) | 191180 (120/120) | 1032 (120/120) | 120/120 |
| TOTAL | 360 | 121 | 239 | 0 | 28147547 (360/360) | 656499 (360/360) | 4579 (360/360) | 360/360 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=8; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-long | metacognition | before_history | lexical | 3/6 (3E); 577699/11213; 89; U6 | 0/6 (6E); 855686/7485; 127; U6 | 0/6 (6E); 37706/1624; 14; U6 |
| code-long | metacognition | before_history | stable | 3/6 (3E); 668634/10923; 88; U6 | 0/6 (6E); 136157/1625; 34; U6 | 0/6 (6E); 29481/1500; 11; U6 |
| code-long | metacognition | before_latest_user | lexical | 3/6 (3E); 382839/8509; 64; U6 | 0/6 (6E); 475391/4473; 96; U6 | 0/6 (6E); 35670/1734; 13; U6 |
| code-long | metacognition | before_latest_user | stable | 0/6 (6E); 253354/8100; 49; U6 | 0/6 (6E); 654984/4529; 89; U6 | 0/6 (6E); 80655/3876; 23; U6 |
| code-long | metacognition | omit | stable | 0/6 (6E); 83555/4717; 29; U6 | 0/6 (6E); 23908/1028; 18; U6 | 0/6 (6E); 24293/3221; 27; U6 |
| code-long | review | before_history | lexical | 5/6 (1E); 990349/17820; 128; U6 | 0/6 (6E); 891610/8636; 137; U6 | 0/6 (6E); 133395/7665; 48; U6 |
| code-long | review | before_history | stable | 4/6 (2E); 1222289/20565; 144; U6 | 0/6 (6E); 1819781/11388; 192; U6 | 0/6 (6E); 135373/8627; 48; U6 |
| code-long | review | before_latest_user | lexical | 5/6 (1E); 729928/15149; 108; U6 | 0/6 (6E); 626455/5833; 111; U6 | 0/6 (6E); 279579/12275; 70; U6 |
| code-long | review | before_latest_user | stable | 5/6 (1E); 1236865/23378; 139; U6 | 0/6 (6E); 1565924/9070; 173; U6 | 0/6 (6E); 133371/8390; 48; U6 |
| code-long | review | omit | stable | 5/6 (1E); 1102459/19947; 144; U6 | 0/6 (6E); 2069057/12229; 226; U6 | 0/6 (6E); 43537/6815; 48; U6 |
| documents-long | metacognition | before_history | lexical | 6/6 (0E); 538352/18831; 89; U6 | 0/6 (6E); 283910/2329; 48; U6 | 6/6 (0E); 256834/10771; 56; U6 |
| documents-long | metacognition | before_history | stable | 5/6 (1E); 572124/30683; 83; U6 | 0/6 (6E); 286191/2329; 48; U6 | 5/6 (1E); 238537/11448; 52; U6 |
| documents-long | metacognition | before_latest_user | lexical | 6/6 (0E); 559881/19261; 93; U6 | 0/6 (6E); 283266/2329; 48; U6 | 2/6 (4E); 348485/14475; 74; U6 |
| documents-long | metacognition | before_latest_user | stable | 3/6 (3E); 423134/31089; 64; U6 | 0/6 (6E); 284403/2329; 48; U6 | 2/6 (4E); 312600/14555; 66; U6 |
| documents-long | metacognition | omit | stable | 6/6 (0E); 392322/17082; 90; U6 | 0/6 (6E); 190955/2329; 48; U6 | 0/6 (6E); 155372/9336; 52; U6 |
| documents-long | review | before_history | lexical | 6/6 (0E); 548381/17586; 92; U6 | 0/6 (6E); 280277/2329; 48; U6 | 6/6 (0E); 257580/11346; 57; U6 |
| documents-long | review | before_history | stable | 5/6 (1E); 693780/36658; 98; U6 | 0/6 (6E); 281735/2329; 48; U6 | 6/6 (0E); 280611/12985; 61; U6 |
| documents-long | review | before_latest_user | lexical | 6/6 (0E); 524879/15931; 89; U6 | 0/6 (6E); 279566/2329; 48; U6 | 3/6 (3E); 337604/13850; 72; U6 |
| documents-long | review | before_latest_user | stable | 5/6 (1E); 597694/29987; 91; U6 | 0/6 (6E); 281443/2329; 48; U6 | 1/6 (5E); 431376/19911; 89; U6 |
| documents-long | review | omit | stable | 6/6 (0E); 406147/18368; 93; U6 | 0/6 (6E); 186603/2265; 48; U6 | 3/6 (3E); 333521/16776; 103; U6 |


---

## O511 — 2026-12-20

Même arbre de tests que 510, consigne de lecture par référence modifiée dans le SDK. Panel de placements réduit.

**Type / étapes / autonomie :** code + documentaire; questions successives 8; trajectoire dirigée par l'hôte.

**Plafonds et répétitions :** répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 8; outils 64; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history ; classement : stable, lexical.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261220T184109-443a092a2a72b344) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-511.json) · SDK `9398c9ec6bd71b71385cedb1478245d8ca8fb321`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 120 | 76 | 38 | blocked=6 | 14894456 (114/120) | 399130 (114/120) | 2018 (120/120) | 114/120 |
| gemma4:31b | 120 | 0 | 120 | 0 | 10094741 (120/120) | 75178 (120/120) | 1760 (120/120) | 120/120 |
| gpt-oss:120b | 120 | 77 | 43 | 0 | 8047392 (120/120) | 343504 (120/120) | 1742 (120/120) | 120/120 |
| TOTAL | 360 | 153 | 201 | blocked=6 | 33036589 (354/360) | 817812 (354/360) | 5520 (360/360) | 354/360 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=8; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-long | metacognition | before_history | lexical | 5/10 (5E); 1770466/29732; 205; U10 | 0/10 (10E); 1104450/8408; 190; U10 | 3/10 (7E); 521756/20227; 106; U10 |
| code-long | metacognition | before_history | stable | 5/10 (5E); 2199296/29940; 236; U10 | 0/10 (10E); 1332440/7961; 198; U10 | 3/10 (7E); 549285/19973; 104; U10 |
| code-long | metacognition | omit | stable | 3/10 (7E); 1694767/33359; 219; U10 | 0/10 (10E); 1281683/9324; 240; U10 | 8/10 (2E); 925814/35809; 217; U10 |
| code-long | review | before_history | lexical | 10/10 (0E); 1474783/22485; 207; U10 | 0/10 (10E); 1076709/8357; 190; U10 | 6/10 (4E); 1221320/45165; 231; U10 |
| code-long | review | before_history | stable | 6/10 (4E); 2042609/28880; 235; U10 | 0/10 (10E); 1509965/8634; 222; U10 | 3/10 (7E); 1114849/36898; 207; U10 |
| code-long | review | omit | stable | 8/10 (2E); 1723887/30973; 239; U10 | 0/10 (10E); 1255027/9300; 240; U10 | 10/10 (0E); 931251/31490; 221; U10 |
| documents-long | metacognition | before_history | lexical | 9/10 (0E,B1); 893827[9/10]/34282[9/10]; 133; U9 | 0/10 (10E); 478312/3887; 80; U10 | 10/10 (0E); 514959/24517; 107; U10 |
| documents-long | metacognition | before_history | stable | 5/10 (4E,B1); 834668[9/10]/67081[9/10]; 110; U9 | 0/10 (10E); 478741/3887; 80; U10 | 10/10 (0E); 531353/30011; 110; U10 |
| documents-long | metacognition | omit | stable | 6/10 (3E,B1); 503746[9/10]/25863[9/10]; 119; U9 | 0/10 (10E); 320369/3887; 80; U10 | 1/10 (9E); 231323/16776; 78; U10 |
| documents-long | review | before_history | lexical | 9/10 (0E,B1); 812709[9/10]/28933[9/10]; 133; U9 | 0/10 (10E); 470263/3823; 80; U10 | 9/10 (1E); 460968/21135; 99; U10 |
| documents-long | review | before_history | stable | 2/10 (7E,B1); 464225[9/10]/43360[9/10]; 67; U9 | 0/10 (10E); 473293/3823; 80; U10 | 8/10 (2E); 568981/31413; 120; U10 |
| documents-long | review | omit | stable | 8/10 (1E,B1); 479473[9/10]/24242[9/10]; 115; U9 | 0/10 (10E); 313489/3887; 80; U10 | 6/10 (4E); 475533/30090; 142; U10 |


---

## O512 — 2026-12-30

Trajectoires longues, review et metacognition ; catalogue omis ou avant historique, classement reactive_paired.

**Type / étapes / autonomie :** code + documentaire; 8 questions successives imposées, agent autonome par question.

**Plafonds et répétitions :** 10 répétitions; sortie 2048 par inférence; contexte 131072; pas 8; outils 64; budget 8 USD; plafond cumulé de jetons ND.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; placement : omit, before_history; classement : stable, lexical, reactive.

**Sources :** [résultats Omnitest](https://github.com/ThomasValbret/Omnitest/tree/bb899e66d12c33a3075b35c29b66b9689ff431c5/runs/run-20261230T211841-79a7cf52892f6c50) · [fiche](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-512.json) · SDK `82b19ea4f5496a807839cde76e2f60dea4de5188`

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 120 | 87 | 33 | 0 | 12958214 (120/120) | 322101 (120/120) | 1956 (120/120) | 120/120 |
| gemma4:31b | 120 | 0 | 120 | 0 | 9332607 (120/120) | 74880 (120/120) | 1711 (120/120) | 120/120 |
| gpt-oss:120b | 120 | 70 | 50 | 0 | 7208063 (120/120) | 327589 (120/120) | 1643 (120/120) | 120/120 |
| TOTAL | 360 | 157 | 203 | 0 | 29498884 (360/360) | 724570 (360/360) | 5310 (360/360) | 360/360 |

### Cas × harnais × modèle

Constantes des lignes : Questions=8; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-long | metacognition | before_history | lexical | 3/10 (7E); 1425286/26105; 167; U10 | 0/10 (10E); 1055379/8298; 185; U10 | 1/10 (9E); 334007/14433; 74; U10 |
| code-long | metacognition | before_history | reactive | 4/10 (6E); 1449068/23758; 180; U10 | 0/10 (10E); 1056079/8211; 186; U10 | 1/10 (9E); 273393/12620; 62; U10 |
| code-long | metacognition | omit | stable | 0/10 (10E); 725630/21129; 130; U10 | 0/10 (10E); 1280103/9204; 240; U10 | 8/10 (2E); 946692/37337; 220; U10 |
| code-long | review | before_history | lexical | 7/10 (3E); 1627334/26713; 219; U10 | 0/10 (10E); 1035359/8182; 185; U10 | 5/10 (5E); 1139513/44658; 227; U10 |
| code-long | review | before_history | reactive | 10/10 (0E); 1536561/23776; 213; U10 | 0/10 (10E); 1123192/8435; 195; U10 | 3/10 (7E); 828765/35144; 182; U10 |
| code-long | review | omit | stable | 7/10 (3E); 1725450/32921; 239; U10 | 0/10 (10E); 1253699/9228; 240; U10 | 10/10 (0E); 972049/34731; 228; U10 |
| documents-long | metacognition | before_history | lexical | 10/10 (0E); 807325/26638; 138; U10 | 0/10 (10E); 477366/3887; 80; U10 | 10/10 (0E); 493194/24802; 102; U10 |
| documents-long | metacognition | before_history | reactive | 9/10 (1E); 865949/33462; 130; U10 | 0/10 (10E); 477352/3887; 80; U10 | 8/10 (2E); 476990/23873; 100; U10 |
| documents-long | metacognition | omit | stable | 10/10 (0E); 618626/29439; 145; U10 | 0/10 (10E); 320369/3887; 80; U10 | 1/10 (9E); 253452/18864; 84; U10 |
| documents-long | review | before_history | lexical | 9/10 (1E); 786606/24854; 118; U10 | 0/10 (10E); 470471/3887; 80; U10 | 8/10 (2E); 454272/23241; 97; U10 |
| documents-long | review | before_history | reactive | 8/10 (2E); 806675/28641; 137; U10 | 0/10 (10E); 469749/3887; 80; U10 | 7/10 (3E); 479728/24526; 103; U10 |
| documents-long | review | omit | stable | 10/10 (0E); 583704/24665; 140; U10 | 0/10 (10E); 313489/3887; 80; U10 | 8/10 (2E); 556008/33360; 164; U10 |


---

## O513 — 2026-12-20

Trajectoires longues et rang réactif, arrêts de voie. Restreindre aux blocs couverts.

**Type / étapes / autonomie :** code + documentaire; questions successives 8; trajectoire dirigée par l'hôte.

**Plafonds et répétitions :** répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 8; outils 64; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history ; classement : stable, lexical, reactive.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261220T232844-29203dd518eb1128) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-513.json) · SDK `6e09ecd716cb7325fbbf50a6d7152a43d577041e`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 160 | 77 | 40 | blocked=43 | 15099168 (118/160) | 401914 (118/160) | 2082 (160/160) | 118/160 |
| gemma4:31b | 160 | 0 | 128 | blocked=32 | 10918989 (128/160) | 81078 (128/160) | 1881 (160/160) | 128/160 |
| gpt-oss:120b | 160 | 77 | 52 | blocked=31 | 8000666 (130/160) | 339559 (130/160) | 1745 (160/160) | 130/160 |
| TOTAL | 480 | 154 | 220 | blocked=106 | 34018823 (376/480) | 822551 (376/480) | 5708 (480/480) | 376/480 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=8; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-long | metacognition | before_history | lexical | 4/10 (3E,B3); 1382005[8/10]/24291[8/10]; 167; U8 | 0/10 (8E,B2); 978658[8/10]/6991[8/10]; 163; U8 | 1/10 (7E,B2); 255690[8/10]/12028[8/10]; 60; U8 |
| code-long | metacognition | before_history | reactive | 4/10 (3E,B3); 1169725[7/10]/21016[7/10]; 147; U7 | 0/10 (8E,B2); 835479[8/10]/6560[8/10]; 148; U8 | 1/10 (7E,B2); 213186[8/10]/9077[8/10]; 49; U8 |
| code-long | metacognition | before_history | stable | 4/10 (4E,B2); 1711172[8/10]/26239[8/10]; 189; U8 | 0/10 (8E,B2); 1238950[8/10]/7058[8/10]; 179; U8 | 2/10 (6E,B2); 330063[8/10]/11010[8/10]; 60; U8 |
| code-long | metacognition | omit | stable | 0/10 (7E,B3); 1121120[7/10]/27530[7/10]; 145; U7 | 0/10 (8E,B2); 1024443[8/10]/7351[8/10]; 192; U8 | 5/10 (3E,B2); 687251[8/10]/28716[8/10]; 168; U8 |
| code-long | review | before_history | lexical | 6/10 (2E,B2); 1327401[8/10]/23321[8/10]; 175; U8 | 0/10 (8E,B2); 973868[8/10]/7045[8/10]; 163; U8 | 2/10 (6E,B2); 958279[8/10]/34984[8/10]; 193; U8 |
| code-long | review | before_history | reactive | 6/10 (2E,B2); 1337539[8/10]/20811[8/10]; 169; U8 | 0/10 (8E,B2); 909665[8/10]/6797[8/10]; 158; U8 | 4/10 (4E,B2); 910978[8/10]/31276[8/10]; 173; U8 |
| code-long | review | before_history | stable | 7/10 (1E,B2); 1506509[8/10]/22156[8/10]; 184; U8 | 0/10 (8E,B2); 1176652[8/10]/7101[8/10]; 174; U8 | 4/10 (4E,B2); 1025961[9/10]/34010[9/10]; 191; U9 |
| code-long | review | omit | stable | 3/10 (5E,B2); 1342669[8/10]/29291[8/10]; 191; U8 | 0/10 (8E,B2); 1000527[8/10]/7343[8/10]; 192; U8 | 8/10 (1E,B1); 813356[9/10]/27532[9/10]; 195; U9 |
| documents-long | metacognition | before_history | lexical | 6/10 (1E,B3); 606289[7/10]/21672[7/10]; 94; U7 | 0/10 (8E,B2); 381452[8/10]/3104[8/10]; 64; U8 | 6/10 (2E,B2); 427369[8/10]/21178[8/10]; 88; U8 |
| documents-long | metacognition | before_history | reactive | 7/10 (0E,B3); 606547[7/10]/19730[7/10]; 99; U7 | 0/10 (8E,B2); 380573[8/10]/3104[8/10]; 64; U8 | 8/10 (0E,B2); 355705[8/10]/17046[8/10]; 76; U8 |
| documents-long | metacognition | before_history | stable | 1/10 (6E,B3); 256341[7/10]/32239[7/10]; 38; U7 | 0/10 (8E,B2); 382458[8/10]/3104[8/10]; 64; U8 | 6/10 (2E,B2); 353826[8/10]/19878[8/10]; 76; U8 |
| documents-long | metacognition | omit | stable | 5/10 (2E,B3); 340215[7/10]/17743[7/10]; 82; U7 | 0/10 (8E,B2); 256394[8/10]/3104[8/10]; 64; U8 | 1/10 (7E,B2); 178944[8/10]/13966[8/10]; 60; U8 |
| documents-long | review | before_history | lexical | 7/10 (0E,B3); 586746[7/10]/18742[7/10]; 99; U7 | 0/10 (8E,B2); 376729[8/10]/3104[8/10]; 64; U8 | 7/10 (1E,B2); 354607[8/10]/16807[8/10]; 77; U8 |
| documents-long | review | before_history | reactive | 7/10 (0E,B3); 674972[7/10]/24530[7/10]; 108; U7 | 0/10 (8E,B2); 376525[8/10]/3104[8/10]; 64; U8 | 8/10 (0E,B2); 380502[8/10]/17635[8/10]; 81; U8 |
| documents-long | review | before_history | stable | 4/10 (3E,B3); 756100[7/10]/55711[7/10]; 102; U7 | 0/10 (8E,B2); 375726[8/10]/3104[8/10]; 64; U8 | 8/10 (0E,B2); 344356[8/10]/20783[8/10]; 75; U8 |
| documents-long | review | omit | stable | 6/10 (1E,B3); 373818[7/10]/16892[7/10]; 93; U7 | 0/10 (8E,B2); 250890[8/10]/3104[8/10]; 64; U8 | 6/10 (2E,B2); 410593[8/10]/23633[8/10]; 123; U8 |


---

## O514 — 2026-12-20

Mission autonome code ou documents. Une réponse composée et contrôle des lectures sur cibles multiples.

**Type / étapes / autonomie :** code + documentaire; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history ; classement : stable, reactive, progressive.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261220T215834-791118c31e77574b) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-514.json) · SDK `93bb6bf2d8bba7fba407484e19df5d9f9d17a6c6`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 120 | 9 | 111 | 0 | 1753645 (120/120) | 154795 (120/120) | 340 (120/120) | 120/120 |
| gemma4:31b | 120 | 0 | 120 | 0 | 1872763 (120/120) | 39035 (120/120) | 372 (120/120) | 120/120 |
| gpt-oss:120b | 120 | 2 | 118 | 0 | 2619729 (120/120) | 222034 (120/120) | 740 (120/120) | 120/120 |
| TOTAL | 360 | 11 | 349 | 0 | 6246137 (360/360) | 415864 (360/360) | 1452 (360/360) | 360/360 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-mission | metacognition | before_history | progressive | 1/10 (9E); 222334/16431; 37; U10 | 0/10 (10E); 82524/3992; 20; U10 | 0/10 (10E); 334884/24075; 71; U10 |
| code-mission | metacognition | before_history | reactive | 0/10 (10E); 150084/14011; 28; U10 | 0/10 (10E); 82501/4016; 20; U10 | 1/10 (9E); 186842/15030; 48; U10 |
| code-mission | metacognition | omit | stable | 0/10 (10E); 41475/2432; 15; U10 | 0/10 (10E); 613493/5207; 109; U10 | 0/10 (10E); 114577/10113; 65; U10 |
| code-mission | review | before_history | progressive | 0/10 (10E); 173140/16583; 33; U10 | 0/10 (10E); 81141/4032; 20; U10 | 0/10 (10E); 600953/43438; 135; U10 |
| code-mission | review | before_history | reactive | 0/10 (10E); 130548/12344; 27; U10 | 0/10 (10E); 81316/3972; 20; U10 | 0/10 (10E); 568216/40369; 124; U10 |
| code-mission | review | omit | stable | 0/10 (10E); 479824/25671; 80; U10 | 0/10 (10E); 637972/5414; 123; U10 | 0/10 (10E); 318664/27784; 160; U10 |
| documents-mission | metacognition | before_history | progressive | 1/10 (9E); 103736/10468; 20; U10 | 0/10 (10E); 55861/2067; 10; U10 | 0/10 (10E); 69012/7615; 16; U10 |
| documents-mission | metacognition | before_history | reactive | 1/10 (9E); 103750/9983; 20; U10 | 0/10 (10E); 56000/2067; 10; U10 | 0/10 (10E); 55705/7266; 13; U10 |
| documents-mission | metacognition | omit | stable | 4/10 (6E); 71769/13746; 20; U10 | 0/10 (10E); 36350/2067; 10; U10 | 1/10 (9E); 83453/12071; 28; U10 |
| documents-mission | review | before_history | progressive | 1/10 (9E); 103828/10053; 20; U10 | 0/10 (10E); 55157/2067; 10; U10 | 0/10 (10E); 54391/6927; 13; U10 |
| documents-mission | review | before_history | reactive | 0/10 (10E); 102622/9950; 20; U10 | 0/10 (10E); 55048/2067; 10; U10 | 0/10 (10E); 54713/6804; 13; U10 |
| documents-mission | review | omit | stable | 1/10 (9E); 70535/13123; 20; U10 | 0/10 (10E); 35400/2067; 10; U10 | 0/10 (10E); 178319/20542; 54; U10 |


---

## O515 — 2026-12-21

Réparation et clamp, contrôles de contenu, d’édition et de vérification finale.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history ; classement : stable, reactive, progressive.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261221T023442-767e766e4af7d0b5) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-515.json) · SDK `b81041ffe557683a837b29744a1b299641351faf`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 120 | 45 | 75 | 0 | 3288718 (120/120) | 141854 (120/120) | 609 (120/120) | 120/120 |
| gemma4:31b | 120 | 21 | 99 | 0 | 6448432 (120/120) | 65018 (120/120) | 1242 (120/120) | 120/120 |
| gpt-oss:120b | 120 | 55 | 65 | 0 | 7575850 (120/120) | 274340 (120/120) | 1652 (120/120) | 120/120 |
| TOTAL | 360 | 121 | 239 | 0 | 17313000 (360/360) | 481212 (360/360) | 3503 (360/360) | 360/360 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-repair-clamp | metacognition | before_history | progressive | 0/10 (10E); 46380/1670; 12; U10 | 0/10 (10E); 291844/3673; 59; U10 | 4/10 (6E); 733330/24354; 134; U10 |
| code-repair-clamp | metacognition | before_history | reactive | 0/10 (10E); 41587/1835; 11; U10 | 0/10 (10E); 471174/3790; 79; U10 | 3/10 (7E); 694419/24572; 137; U10 |
| code-repair-clamp | metacognition | omit | stable | 0/10 (10E); 17187/707; 10; U10 | 3/10 (7E); 348459/4604; 97; U10 | 9/10 (1E); 354827/17134; 117; U10 |
| code-repair-clamp | review | before_history | progressive | 7/10 (3E); 459830/20842; 75; U10 | 0/10 (10E); 805413/6234; 128; U10 | 4/10 (6E); 868445/28108; 151; U10 |
| code-repair-clamp | review | before_history | reactive | 8/10 (2E); 579702/25390; 90; U10 | 3/10 (7E); 804905/7982; 127; U10 | 6/10 (4E); 728799/28216; 141; U10 |
| code-repair-clamp | review | omit | stable | 8/10 (2E); 367792/18477; 84; U10 | 4/10 (6E); 549992/5879; 134; U10 | 9/10 (1E); 324020/17482; 121; U10 |
| code-repair | metacognition | before_history | progressive | 1/10 (9E); 75166/4005; 16; U10 | 0/10 (10E); 248844/3387; 53; U10 | 1/10 (9E); 829641/26227; 152; U10 |
| code-repair | metacognition | before_history | reactive | 1/10 (9E); 71412/2931; 16; U10 | 0/10 (10E); 327419/4708; 64; U10 | 2/10 (8E); 822761/25541; 153; U10 |
| code-repair | metacognition | omit | stable | 1/10 (9E); 60552/3416; 20; U10 | 2/10 (8E); 403477/4495; 109; U10 | 5/10 (5E); 318942/14044; 115; U10 |
| code-repair | review | before_history | progressive | 7/10 (3E); 513965/19262; 83; U10 | 3/10 (7E); 768715/6816; 121; U10 | 2/10 (8E); 787802/25018; 154; U10 |
| code-repair | review | before_history | reactive | 6/10 (4E); 571540/20426; 89; U10 | 2/10 (8E); 895397/6750; 141; U10 | 3/10 (7E); 748472/26170; 145; U10 |
| code-repair | review | omit | stable | 6/10 (4E); 483605/22893; 103; U10 | 4/10 (6E); 532793/6700; 130; U10 | 7/10 (3E); 364392/17474; 132; U10 |


---

## O516 — 2026-12-21

Navigation documentaire autonome, lecture des sources et réponse composite.

**Type / étapes / autonomie :** documentaire; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history ; classement : stable, reactive, progressive.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261221T040828-63d6687b9f9ac468) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-516.json) · SDK `3327f31537760bef468cf137d26e297b2f133009`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 90 | 1 | 89 | 0 | 1566208 (90/90) | 147038 (90/90) | 300 (90/90) | 90/90 |
| gemma4:31b | 90 | 0 | 90 | 0 | 641898 (90/90) | 50534 (90/90) | 212 (90/90) | 90/90 |
| gpt-oss:120b | 90 | 34 | 56 | 0 | 4482546 (90/90) | 198161 (90/90) | 819 (90/90) | 90/90 |
| TOTAL | 270 | 35 | 235 | 0 | 6690652 (270/270) | 395733 (270/270) | 1331 (270/270) | 270/270 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| documents-navigation-mission | metacognition | before_history | progressive | 0/10 (10E); 139042/14260; 29; U10 | 0/10 (10E); 65143/3991; 20; U10 | 4/10 (6E); 281273/19508; 71; U10 |
| documents-navigation-mission | metacognition | before_history | reactive | 0/10 (10E); 161146/16044; 30; U10 | 0/10 (10E); 65432/3971; 20; U10 | 2/10 (8E); 254774/18185; 70; U10 |
| documents-navigation-mission | metacognition | omit | stable | 0/10 (10E); 247090/21553; 43; U10 | 0/10 (10E); 84618/8922; 30; U10 | 4/10 (6E); 761101/22518; 117; U10 |
| documents-navigation-mission | react | before_history | progressive | 0/10 (10E); 132495/14343; 30; U10 | 0/10 (10E); 62903/3971; 20; U10 | 4/10 (6E); 182753/18161; 60; U10 |
| documents-navigation-mission | react | before_history | reactive | 0/10 (10E); 146753/15251; 30; U10 | 0/10 (10E); 72113/4280; 22; U10 | 3/10 (7E); 294668/20866; 76; U10 |
| documents-navigation-mission | react | omit | stable | 0/10 (10E); 230387/18228; 40; U10 | 0/10 (10E); 81758/8917; 30; U10 | 4/10 (6E); 1106070/31782; 146; U10 |
| documents-navigation-mission | review | before_history | progressive | 1/10 (9E); 93488/10592; 24; U10 | 0/10 (10E); 63915/3939; 20; U10 | 5/10 (5E); 318816/20386; 74; U10 |
| documents-navigation-mission | review | before_history | reactive | 0/10 (10E); 171853/16662; 32; U10 | 0/10 (10E); 63944/3959; 20; U10 | 2/10 (8E); 231226/18646; 64; U10 |
| documents-navigation-mission | review | omit | stable | 0/10 (10E); 243954/20105; 42; U10 | 0/10 (10E); 82072/8584; 30; U10 | 6/10 (4E); 1051865/28109; 141; U10 |


---

## O517 — 2026-12-21

Retour à la réparation, rang cyclique et position avant décision.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 10; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history, before_decision ; classement : stable, progressive, cycle.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261221T124226-a5518e21dfcaa956) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-517.json) · SDK `5fd20b7d2eac74fd77336fd94262a092ac55eb98`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 200 | 74 | 126 | 0 | 5474146 (200/200) | 235890 (200/200) | 1018 (200/200) | 200/200 |
| gemma4:31b | 200 | 63 | 137 | 0 | 10382489 (200/200) | 110204 (200/200) | 2175 (200/200) | 200/200 |
| gpt-oss:120b | 200 | 48 | 152 | 0 | 13329906 (200/200) | 456434 (200/200) | 2986 (200/200) | 200/200 |
| TOTAL | 600 | 185 | 415 | 0 | 29186541 (600/600) | 802528 (600/600) | 6179 (600/600) | 600/600 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-repair-clamp | metacognition | before_decision | cycle | 0/10 (10E); 25776/1155; 10; U10 | 0/10 (10E); 482623/4440; 120; U10 | 2/10 (8E); 561520/20402; 141; U10 |
| code-repair-clamp | metacognition | before_decision | progressive | 0/10 (10E); 50763/1643; 13; U10 | 8/10 (2E); 528397/6490; 94; U10 | 0/10 (10E); 837534/18720; 142; U10 |
| code-repair-clamp | metacognition | before_history | cycle | 2/10 (8E); 84661/5107; 22; U10 | 0/10 (10E); 152156/2993; 48; U10 | 2/10 (8E); 607625/26982; 151; U10 |
| code-repair-clamp | metacognition | before_history | progressive | 0/10 (10E); 37026/1283; 10; U10 | 0/10 (10E); 373262/3495; 70; U10 | 4/10 (6E); 775652/24951; 146; U10 |
| code-repair-clamp | metacognition | omit | stable | 0/10 (10E); 17567/673; 10; U10 | 4/10 (6E); 431242/4462; 110; U10 | 5/10 (5E); 396026/18325; 136; U10 |
| code-repair-clamp | review | before_decision | cycle | 7/10 (3E); 430461/20014; 83; U10 | 3/10 (7E); 548553/6409; 131; U10 | 0/10 (10E); 719353/23450; 160; U10 |
| code-repair-clamp | review | before_decision | progressive | 7/10 (3E); 555813/22833; 88; U10 | 8/10 (2E); 671362/7595; 114; U10 | 0/10 (10E); 800716/22948; 160; U10 |
| code-repair-clamp | review | before_history | cycle | 8/10 (2E); 457152/23269; 85; U10 | 2/10 (8E); 609726/7137; 131; U10 | 3/10 (7E); 599760/27961; 157; U10 |
| code-repair-clamp | review | before_history | progressive | 9/10 (1E); 538782/22084; 84; U10 | 2/10 (8E); 883774/7362; 133; U10 | 3/10 (7E); 845369/29842; 154; U10 |
| code-repair-clamp | review | omit | stable | 6/10 (4E); 500709/22572; 97; U10 | 4/10 (6E); 648501/5752; 144; U10 | 4/10 (6E); 499948/20809; 146; U10 |
| code-repair | metacognition | before_decision | cycle | 0/10 (10E); 40337/1772; 13; U10 | 3/10 (7E); 440184/5467; 107; U10 | 0/10 (10E); 647192/20860; 150; U10 |
| code-repair | metacognition | before_decision | progressive | 0/10 (10E); 36318/1148; 10; U10 | 7/10 (3E); 433424/5419; 81; U10 | 1/10 (9E); 875670/21384; 159; U10 |
| code-repair | metacognition | before_history | cycle | 0/10 (10E); 25963/1330; 10; U10 | 0/10 (10E); 188877/3208; 55; U10 | 2/10 (8E); 639595/23634; 152; U10 |
| code-repair | metacognition | before_history | progressive | 0/10 (10E); 37233/1347; 10; U10 | 1/10 (9E); 355569/3394; 68; U10 | 3/10 (7E); 731326/24630; 145; U10 |
| code-repair | metacognition | omit | stable | 1/10 (9E); 56343/2337; 17; U10 | 4/10 (6E); 420578/5260; 117; U10 | 8/10 (2E); 384363/16232; 127; U10 |
| code-repair | review | before_decision | cycle | 4/10 (6E); 472800/22615; 94; U10 | 2/10 (8E); 590214/5967; 142; U10 | 3/10 (7E); 592776/23071; 156; U10 |
| code-repair | review | before_decision | progressive | 5/10 (5E); 585663/20800; 90; U10 | 7/10 (3E); 634694/6486; 112; U10 | 0/10 (10E); 900551/21030; 160; U10 |
| code-repair | review | before_history | cycle | 8/10 (2E); 574444/24655; 102; U10 | 1/10 (9E); 543199/6595; 121; U10 | 2/10 (8E); 569950/25692; 148; U10 |
| code-repair | review | before_history | progressive | 10/10 (0E); 481869/19584; 77; U10 | 3/10 (7E); 802141/6573; 129; U10 | 2/10 (8E); 893111/27384; 154; U10 |
| code-repair | review | omit | stable | 7/10 (3E); 464466/19669; 93; U10 | 4/10 (6E); 644013/5700; 148; U10 | 4/10 (6E); 451869/18127; 142; U10 |


---

## O518 — 2026-12-22

Réparations multilingues, politique adaptative et progressive, exécution partielle.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 3; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history, before_decision ; classement : stable, progressive, objective_adaptive.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261222T211526-e08a1a0aeec22636) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-518.json) · SDK `7c9951c041fb697cb8d8584e12e7d96e7dfe45ea`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 198 | 107 | 73 | blocked=18 | 8940728 (180/198) | 377454 (180/198) | 1356 (198/198) | 180/198 |
| gemma4:31b | 198 | 17 | 160 | indeterminate=15, blocked=6 | 14074272 (177/198) | 93835 (177/198) | 2475 (198/198) | 177/198 |
| gpt-oss:120b | 198 | 72 | 126 | 0 | 11516893 (198/198) | 880750 (198/198) | 2737 (198/198) | 198/198 |
| TOTAL | 594 | 196 | 359 | indeterminate=15, blocked=24 | 34531893 (555/594) | 1352039 (555/594) | 6568 (594/594) | 555/594 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-repair-c-affine | metacognition | before_decision | objective_adaptive | — | 0/3 (3E); 188923/1919; 39; U3 | — |
| code-repair-c-affine | metacognition | before_decision | progressive | — | 0/3 (3E); 219336/1145; 38; U3 | — |
| code-repair-c-affine | metacognition | before_history | objective_adaptive | 2/3 (0E,B1); 65218[2/3]/4200[2/3]; 13; U2 | — | 0/3 (3E); 193884/16608; 48; U3 |
| code-repair-c-affine | metacognition | before_history | progressive | 0/3 (2E,B1); 50903[2/3]/1767[2/3]; 9; U2 | — | 0/3 (3E); 229446/18598; 48; U3 |
| code-repair-c-affine | metacognition | omit | stable | 2/3 (0E,B1); 125637[2/3]/4413[2/3]; 17; U2 | 1/3 (2E); 205744/1453; 42; U3 | 3/3 (0E); 119127/5055; 36; U3 |
| code-repair-c-affine | review | before_decision | objective_adaptive | — | 0/3 (3E); 216647/2166; 43; U3 | — |
| code-repair-c-affine | review | before_decision | progressive | — | 0/3 (3E); 316102/1566; 43; U3 | — |
| code-repair-c-affine | review | before_history | objective_adaptive | 1/3 (1E,B1); 81083[2/3]/4019[2/3]; 14; U2 | — | 1/3 (2E); 120525/11070; 37; U3 |
| code-repair-c-affine | review | before_history | progressive | 1/3 (1E,B1); 73602[2/3]/3631[2/3]; 12; U2 | — | 0/3 (3E); 254623/21278; 48; U3 |
| code-repair-c-affine | review | omit | stable | 0/3 (2E,B1); 133183[2/3]/5117[2/3]; 21; U2 | 0/3 (1E,I2); 87608[1/3]/423[1/3]; 20; U1 | 2/3 (1E); 130423/4431; 34; U3 |
| code-repair-javascript-affine | metacognition | before_decision | objective_adaptive | — | 1/3 (2E); 212295/1929; 42; U3 | — |
| code-repair-javascript-affine | metacognition | before_decision | progressive | — | 1/3 (2E); 212649/1389; 32; U3 | — |
| code-repair-javascript-affine | metacognition | before_history | objective_adaptive | 3/3 (0E); 161633/6671; 24; U3 | — | 0/3 (3E); 178772/17013; 44; U3 |
| code-repair-javascript-affine | metacognition | before_history | progressive | 2/3 (1E); 144313/5443; 20; U3 | — | 0/3 (3E); 242158/18457; 48; U3 |
| code-repair-javascript-affine | metacognition | omit | stable | 1/3 (2E); 73412/3507; 18; U3 | 0/3 (3E); 179365/913; 41; U3 | 3/3 (0E); 113388/4606; 32; U3 |
| code-repair-javascript-affine | review | before_decision | objective_adaptive | — | 1/3 (1E,I1); 135078[2/3]/1271[2/3]; 30; U2 | — |
| code-repair-javascript-affine | review | before_decision | progressive | — | 0/3 (3E); 233626/1870; 38; U3 | — |
| code-repair-javascript-affine | review | before_history | objective_adaptive | 2/3 (1E); 143800/5455; 21; U3 | — | 1/3 (2E); 163772/17011; 44; U3 |
| code-repair-javascript-affine | review | before_history | progressive | 2/3 (1E); 178452/6719; 26; U3 | — | 0/3 (3E); 231861/24933; 48; U3 |
| code-repair-javascript-affine | review | omit | stable | 1/3 (2E); 169489/7231; 28; U3 | 0/3 (2E,I1); 186461[2/3]/901[2/3]; 34; U2 | 3/3 (0E); 130271/5274; 40; U3 |
| code-repair-python-affine | metacognition | before_decision | objective_adaptive | — | 0/3 (3E); 147569/1386; 34; U3 | — |
| code-repair-python-affine | metacognition | before_decision | progressive | — | 1/3 (2E); 273038/1569; 39; U3 | — |
| code-repair-python-affine | metacognition | before_history | objective_adaptive | 2/3 (1E); 135037/6894; 22; U3 | — | 1/3 (2E); 183836/19043; 47; U3 |
| code-repair-python-affine | metacognition | before_history | progressive | 0/3 (3E); 84070/4209; 14; U3 | — | 0/3 (3E); 217085/21646; 41; U3 |
| code-repair-python-affine | metacognition | omit | stable | 1/3 (2E); 179104/5782; 27; U3 | 0/3 (3E); 278716/1378; 48; U3 | 3/3 (0E); 99791/4627; 33; U3 |
| code-repair-python-affine | review | before_decision | objective_adaptive | — | 0/3 (3E); 236543/2651; 48; U3 | — |
| code-repair-python-affine | review | before_decision | progressive | — | 0/3 (3E); 269113/1208; 42; U3 | — |
| code-repair-python-affine | review | before_history | objective_adaptive | 3/3 (0E); 112437/5706; 20; U3 | — | 0/3 (3E); 153007/14459; 43; U3 |
| code-repair-python-affine | review | before_history | progressive | 3/3 (0E); 156037/5728; 20; U3 | — | 0/3 (3E); 241035/26314; 48; U3 |
| code-repair-python-affine | review | omit | stable | 1/3 (2E); 190851/6381; 28; U3 | 0/3 (2E,I1); 201039[2/3]/967[2/3]; 34; U2 | 3/3 (0E); 94621/4123; 32; U3 |
| code-repair-python-clamp | metacognition | before_decision | objective_adaptive | — | 0/3 (3E); 171013/1395; 35; U3 | — |
| code-repair-python-clamp | metacognition | before_decision | progressive | — | 0/3 (3E); 167420/1590; 28; U3 | — |
| code-repair-python-clamp | metacognition | before_history | objective_adaptive | 2/3 (1E); 131190/7599; 21; U3 | — | 0/3 (3E); 164759/20248; 43; U3 |
| code-repair-python-clamp | metacognition | before_history | progressive | 2/3 (1E); 161069/6833; 23; U3 | — | 0/3 (3E); 184410/17928; 39; U3 |
| code-repair-python-clamp | metacognition | omit | stable | 2/3 (1E); 214005/7281; 26; U3 | 0/3 (3E); 183126/1127; 33; U3 | 3/3 (0E); 101284/5119; 34; U3 |
| code-repair-python-clamp | review | before_decision | objective_adaptive | — | 1/3 (2E); 198927/1473; 42; U3 | — |
| code-repair-python-clamp | review | before_decision | progressive | — | 0/3 (3E); 284671/1749; 42; U3 | — |
| code-repair-python-clamp | review | before_history | objective_adaptive | 2/3 (1E); 124574/8361; 21; U3 | — | 0/3 (3E); 207320/20870; 48; U3 |
| code-repair-python-clamp | review | before_history | progressive | 2/3 (1E); 141140/6675; 21; U3 | — | 0/3 (3E); 244660/25589; 48; U3 |
| code-repair-python-clamp | review | omit | stable | 2/3 (1E); 186556/6554; 25; U3 | 0/3 (3E); 277626/1154; 48; U3 | 3/3 (0E); 107035/5004; 37; U3 |
| code-repair-python-divide | metacognition | before_decision | objective_adaptive | — | 1/3 (2E); 110738/1388; 25; U3 | — |
| code-repair-python-divide | metacognition | before_decision | progressive | — | 0/3 (2E,I1); 143678[2/3]/618[2/3]; 25; U2 | — |
| code-repair-python-divide | metacognition | before_history | objective_adaptive | 2/3 (1E); 140400/5413; 22; U3 | — | 1/3 (2E); 178255/10237; 47; U3 |
| code-repair-python-divide | metacognition | before_history | progressive | 2/3 (1E); 115852/5942; 18; U3 | — | 0/3 (3E); 252388/11540; 48; U3 |
| code-repair-python-divide | metacognition | omit | stable | 1/3 (2E); 139155/4906; 21; U3 | 0/3 (3E); 177310/1010; 45; U3 | 2/3 (1E); 134417/6515; 38; U3 |
| code-repair-python-divide | review | before_decision | objective_adaptive | — | 1/3 (2E); 222365/1865; 45; U3 | — |
| code-repair-python-divide | review | before_decision | progressive | — | 0/3 (3E); 387051/1299; 48; U3 | — |
| code-repair-python-divide | review | before_history | objective_adaptive | 1/3 (2E); 197620/7508; 31; U3 | — | 1/3 (2E); 179162/10224; 44; U3 |
| code-repair-python-divide | review | before_history | progressive | 2/3 (1E); 166864/5812; 22; U3 | — | 0/3 (3E); 235656/12636; 48; U3 |
| code-repair-python-divide | review | omit | stable | 2/3 (1E); 170348/5898; 24; U3 | 0/3 (1E,I2); 80646[1/3]/337[1/3]; 20; U1 | 3/3 (0E); 121579/5399; 35; U3 |
| code-repair-python-floor | metacognition | before_decision | objective_adaptive | — | 0/3 (3E); 154472/1644; 33; U3 | — |
| code-repair-python-floor | metacognition | before_decision | progressive | — | 0/3 (3E); 249658/987; 39; U3 | — |
| code-repair-python-floor | metacognition | before_history | objective_adaptive | 2/3 (1E); 185746/6751; 26; U3 | — | 0/3 (3E); 112329/13330; 33; U3 |
| code-repair-python-floor | metacognition | before_history | progressive | 1/3 (2E); 65305/2995; 12; U3 | — | 0/3 (3E); 245098/19174; 48; U3 |
| code-repair-python-floor | metacognition | omit | stable | 2/3 (1E); 142205/6952; 22; U3 | 0/3 (3E); 319152/1541; 48; U3 | 3/3 (0E); 95832/4889; 32; U3 |
| code-repair-python-floor | review | before_decision | objective_adaptive | — | 0/3 (3E); 212202/1785; 44; U3 | — |
| code-repair-python-floor | review | before_decision | progressive | — | 0/3 (3E); 261043/1750; 39; U3 | — |
| code-repair-python-floor | review | before_history | objective_adaptive | 3/3 (0E); 148139/6975; 23; U3 | — | 0/3 (3E); 179197/16520; 43; U3 |
| code-repair-python-floor | review | before_history | progressive | 3/3 (0E); 110673/4577; 17; U3 | — | 1/3 (2E); 210772/22299; 43; U3 |
| code-repair-python-floor | review | omit | stable | 2/3 (1E); 169036/6550; 25; U3 | 0/3 (1E,I2); 73758[1/3]/327[1/3]; 20; U1 | 3/3 (0E); 105593/5106; 35; U3 |
| code-repair-python-modulo | metacognition | before_decision | objective_adaptive | — | 0/3 (3E); 127062/1166; 30; U3 | — |
| code-repair-python-modulo | metacognition | before_decision | progressive | — | 0/3 (3E); 178262/1102; 30; U3 | — |
| code-repair-python-modulo | metacognition | before_history | objective_adaptive | 2/3 (1E); 112699/8355; 21; U3 | — | 0/3 (3E); 132082/20408; 35; U3 |
| code-repair-python-modulo | metacognition | before_history | progressive | 1/3 (2E); 169786/6658; 23; U3 | — | 1/3 (2E); 236770/20034; 48; U3 |
| code-repair-python-modulo | metacognition | omit | stable | 1/3 (2E); 176297/6625; 25; U3 | 0/3 (2E,I1); 167624[2/3]/838[2/3]; 34; U2 | 2/3 (1E); 132774/5435; 38; U3 |
| code-repair-python-modulo | review | before_decision | objective_adaptive | — | 1/3 (2E); 228922/2337; 47; U3 | — |
| code-repair-python-modulo | review | before_decision | progressive | — | 0/3 (3E); 329222/2730; 48; U3 | — |
| code-repair-python-modulo | review | before_history | objective_adaptive | 2/3 (1E); 144586/7212; 24; U3 | — | 0/3 (3E); 168776/22402; 43; U3 |
| code-repair-python-modulo | review | before_history | progressive | 3/3 (0E); 152117/7267; 22; U3 | — | 0/3 (3E); 178709/22990; 37; U3 |
| code-repair-python-modulo | review | omit | stable | 3/3 (0E); 149134/6216; 25; U3 | 0/3 (3E); 315466/1390; 48; U3 | 3/3 (0E); 95792/5147; 33; U3 |
| code-repair-python-threshold | metacognition | before_decision | objective_adaptive | — | 1/3 (2E); 224235/1782; 44; U3 | — |
| code-repair-python-threshold | metacognition | before_decision | progressive | — | 1/3 (2E); 186232/1355; 30; U3 | — |
| code-repair-python-threshold | metacognition | before_history | objective_adaptive | 2/3 (1E); 158726/7157; 24; U3 | — | 0/3 (3E); 191502/11749; 48; U3 |
| code-repair-python-threshold | metacognition | before_history | progressive | 2/3 (1E); 163409/6252; 23; U3 | — | 0/3 (3E); 256779/16693; 48; U3 |
| code-repair-python-threshold | metacognition | omit | stable | 2/3 (1E); 117496/5110; 19; U3 | 0/3 (3E); 144577/848; 34; U3 | 1/3 (2E); 197021/6651; 44; U3 |
| code-repair-python-threshold | review | before_decision | objective_adaptive | — | 0/3 (3E); 244032/1319; 48; U3 | — |
| code-repair-python-threshold | review | before_decision | progressive | — | 0/3 (2E,I1); 219956[2/3]/797[2/3]; 42; U2 | — |
| code-repair-python-threshold | review | before_history | objective_adaptive | 2/3 (1E); 143591/6392; 24; U3 | — | 1/3 (2E); 158219/8779; 40; U3 |
| code-repair-python-threshold | review | before_history | progressive | 3/3 (0E); 162863/5410; 21; U3 | — | 1/3 (2E); 270962/13895; 48; U3 |
| code-repair-python-threshold | review | omit | stable | 2/3 (1E); 168285/6069; 28; U3 | 1/3 (2E); 278949/1603; 48; U3 | 3/3 (0E); 100192/5171; 33; U3 |
| code-repair-rust-affine | metacognition | before_decision | objective_adaptive | — | 1/3 (2E); 188006/1959; 36; U3 | — |
| code-repair-rust-affine | metacognition | before_decision | progressive | — | 0/3 (3E); 299781/1979; 41; U3 | — |
| code-repair-rust-affine | metacognition | before_history | objective_adaptive | 1/3 (1E,B1); 88284[2/3]/4297[2/3]; 14; U2 | — | 0/3 (3E); 166929/14137; 44; U3 |
| code-repair-rust-affine | metacognition | before_history | progressive | 2/3 (0E,B1); 106634[2/3]/5617[2/3]; 16; U2 | — | 0/3 (3E); 318007/21708; 48; U3 |
| code-repair-rust-affine | metacognition | omit | stable | 1/3 (1E,B1); 93396[2/3]/3700[2/3]; 17; U2 | 1/3 (2E); 218745/1584; 41; U3 | 2/3 (1E); 127369/4620; 36; U3 |
| code-repair-rust-affine | review | before_decision | objective_adaptive | — | 1/3 (2E); 235142/1765; 44; U3 | — |
| code-repair-rust-affine | review | before_decision | progressive | — | 0/3 (3E); 318695/1840; 43; U3 | — |
| code-repair-rust-affine | review | before_history | objective_adaptive | 1/3 (1E,B1); 91958[2/3]/4424[2/3]; 14; U2 | — | 1/3 (2E); 159264/15423; 43; U3 |
| code-repair-rust-affine | review | before_history | progressive | 0/3 (2E,B1); 104533[2/3]/5309[2/3]; 14; U2 | — | 0/3 (3E); 238759/21582; 48; U3 |
| code-repair-rust-affine | review | omit | stable | 0/3 (2E,B1); 151485[2/3]/3806[2/3]; 21; U2 | 1/3 (2E); 320525/1682; 48; U3 | 3/3 (0E); 87843/4366; 30; U3 |
| code-repair-sql-affine | metacognition | before_decision | objective_adaptive | — | 0/3 (2E,B1); 146244[2/3]/1103[2/3]; 27; U2 | — |
| code-repair-sql-affine | metacognition | before_decision | progressive | — | 0/3 (2E,B1); 223238[2/3]/1026[2/3]; 32; U2 | — |
| code-repair-sql-affine | metacognition | before_history | objective_adaptive | 1/3 (1E,B1); 98683[2/3]/4797[2/3]; 14; U2 | — | 1/3 (2E); 142322/9363; 38; U3 |
| code-repair-sql-affine | metacognition | before_history | progressive | 1/3 (1E,B1); 62535[2/3]/3869[2/3]; 11; U2 | — | 0/3 (3E); 168468/9729; 36; U3 |
| code-repair-sql-affine | metacognition | omit | stable | 0/3 (2E,B1); 107478[2/3]/3879[2/3]; 17; U2 | 0/3 (1E,I1,B1); 115048[1/3]/597[1/3]; 18; U1 | 2/3 (1E); 152746/7224; 37; U3 |
| code-repair-sql-affine | review | before_decision | objective_adaptive | — | 0/3 (2E,B1); 162445[2/3]/1473[2/3]; 27; U2 | — |
| code-repair-sql-affine | review | before_decision | progressive | — | 0/3 (2E,B1); 209736[2/3]/859[2/3]; 32; U2 | — |
| code-repair-sql-affine | review | before_history | objective_adaptive | 0/3 (2E,B1); 85620[2/3]/6860[2/3]; 15; U2 | — | 1/3 (2E); 167954/15143; 42; U3 |
| code-repair-sql-affine | review | before_history | progressive | 0/3 (2E,B1); 131232[2/3]/4618[2/3]; 18; U2 | — | 0/3 (3E); 275800/18422; 48; U3 |
| code-repair-sql-affine | review | omit | stable | 1/3 (1E,B1); 132729[2/3]/3796[2/3]; 18; U2 | 0/3 (1E,I1,B1); 82167[1/3]/631[1/3]; 18; U1 | 2/3 (1E); 143243/5755; 41; U3 |
| code-repair-typescript-affine | metacognition | before_decision | objective_adaptive | — | 0/3 (3E); 216281/2993; 41; U3 | — |
| code-repair-typescript-affine | metacognition | before_decision | progressive | — | 1/3 (2E); 180965/1357; 28; U3 | — |
| code-repair-typescript-affine | metacognition | before_history | objective_adaptive | 1/3 (2E); 138625/6866; 22; U3 | — | 0/3 (3E); 215667/18063; 48; U3 |
| code-repair-typescript-affine | metacognition | before_history | progressive | 1/3 (2E); 148705/6158; 21; U3 | — | 0/3 (3E); 262738/20213; 48; U3 |
| code-repair-typescript-affine | metacognition | omit | stable | 3/3 (0E); 184537/7256; 23; U3 | 0/3 (2E,I1); 200680[2/3]/868[2/3]; 35; U2 | 3/3 (0E); 93966/4331; 32; U3 |
| code-repair-typescript-affine | review | before_decision | objective_adaptive | — | 0/3 (3E); 232463/1736; 46; U3 | — |
| code-repair-typescript-affine | review | before_decision | progressive | — | 0/3 (3E); 295873/2766; 41; U3 | — |
| code-repair-typescript-affine | review | before_history | objective_adaptive | 2/3 (1E); 103115/4863; 19; U3 | — | 1/3 (2E); 178840/19768; 46; U3 |
| code-repair-typescript-affine | review | before_history | progressive | 3/3 (0E); 130750/6468; 20; U3 | — | 1/3 (2E); 217879/18729; 43; U3 |
| code-repair-typescript-affine | review | omit | stable | 2/3 (1E); 193302/5693; 29; U3 | 0/3 (3E); 308991/1207; 48; U3 | 3/3 (0E); 122150/5647; 40; U3 |


---

## O522 — 2026-12-23

Panel multilingue. Omission, objectif adaptatif, classement relationnel. Placement fonction du modèle.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history, before_decision ; classement : stable, objective_adaptive, relational.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261223T015800-80db6ffe33712287) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-522.json) · SDK `4c7ca7ba98213593ed502cb30b67ae61cbeabde2`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 132 | 86 | 46 | 0 | 6689110 (132/132) | 285578 (132/132) | 1035 (132/132) | 132/132 |
| gemma4:31b | 132 | 9 | 121 | indeterminate=2 | 9351371 (130/132) | 60102 (130/132) | 1805 (132/132) | 130/132 |
| gpt-oss:120b | 132 | 37 | 95 | 0 | 7763604 (132/132) | 555294 (132/132) | 1907 (132/132) | 132/132 |
| TOTAL | 396 | 132 | 262 | indeterminate=2 | 23804085 (394/396) | 900974 (394/396) | 4747 (396/396) | 394/396 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-repair-c-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 84308/859; 19; U2 | — |
| code-repair-c-affine | metacognition | before_decision | relational | — | 0/2 (2E); 134347/1382; 28; U2 | — |
| code-repair-c-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 86710/4083; 15; U2 | — | 0/2 (2E); 109784/7865; 26; U2 |
| code-repair-c-affine | metacognition | before_history | relational | 2/2 (0E); 124504/4748; 18; U2 | — | 0/2 (2E); 121248/9221; 32; U2 |
| code-repair-c-affine | metacognition | omit | stable | 2/2 (0E); 134789/4989; 16; U2 | 0/2 (2E); 164654/783; 32; U2 | 1/2 (1E); 147026/3991; 29; U2 |
| code-repair-c-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 164608/1282; 32; U2 | — |
| code-repair-c-affine | review | before_decision | relational | — | 0/2 (2E); 153263/935; 32; U2 | — |
| code-repair-c-affine | review | before_history | objective_adaptive | 1/2 (1E); 91508/4367; 16; U2 | — | 0/2 (2E); 126151/11993; 32; U2 |
| code-repair-c-affine | review | before_history | relational | 1/2 (1E); 96393/4967; 16; U2 | — | 0/2 (2E); 125194/10543; 32; U2 |
| code-repair-c-affine | review | omit | stable | 2/2 (0E); 118838/4361; 15; U2 | 0/2 (2E); 213290/837; 32; U2 | 1/2 (1E); 109116/3895; 26; U2 |
| code-repair-javascript-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 148818/1497; 30; U2 | — |
| code-repair-javascript-affine | metacognition | before_decision | relational | — | 0/2 (2E); 126366/1172; 27; U2 | — |
| code-repair-javascript-affine | metacognition | before_history | objective_adaptive | 0/2 (2E); 72428/3174; 13; U2 | — | 0/2 (2E); 118439/14945; 32; U2 |
| code-repair-javascript-affine | metacognition | before_history | relational | 1/2 (1E); 110695/3340; 17; U2 | — | 1/2 (1E); 96450/6892; 24; U2 |
| code-repair-javascript-affine | metacognition | omit | stable | 1/2 (1E); 59638/2360; 13; U2 | 1/2 (1E); 151099/1311; 30; U2 | 0/2 (2E); 137463/4201; 27; U2 |
| code-repair-javascript-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 160886/958; 30; U2 | — |
| code-repair-javascript-affine | review | before_decision | relational | — | 0/2 (2E); 159121/844; 32; U2 | — |
| code-repair-javascript-affine | review | before_history | objective_adaptive | 1/2 (1E); 117612/5300; 17; U2 | — | 1/2 (1E); 98984/7206; 26; U2 |
| code-repair-javascript-affine | review | before_history | relational | 2/2 (0E); 124141/5433; 18; U2 | — | 0/2 (2E); 115870/11393; 32; U2 |
| code-repair-javascript-affine | review | omit | stable | 1/2 (1E); 127963/5004; 19; U2 | 0/2 (2E); 198863/736; 32; U2 | 1/2 (1E); 124210/3986; 28; U2 |
| code-repair-python-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 59467/798; 15; U2 | — |
| code-repair-python-affine | metacognition | before_decision | relational | — | 0/2 (2E); 128312/679; 26; U2 | — |
| code-repair-python-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 86611/4665; 15; U2 | — | 2/2 (0E); 92755/5040; 23; U2 |
| code-repair-python-affine | metacognition | before_history | relational | 2/2 (0E); 85064/4315; 14; U2 | — | 0/2 (2E); 138419/14661; 32; U2 |
| code-repair-python-affine | metacognition | omit | stable | 2/2 (0E); 142468/5591; 19; U2 | 0/2 (2E); 186207/816; 32; U2 | 2/2 (0E); 62999/3003; 20; U2 |
| code-repair-python-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 149213/924; 30; U2 | — |
| code-repair-python-affine | review | before_decision | relational | — | 0/2 (2E); 122186/1159; 23; U2 | — |
| code-repair-python-affine | review | before_history | objective_adaptive | 2/2 (0E); 50689/3214; 11; U2 | — | 1/2 (1E); 84997/9802; 24; U2 |
| code-repair-python-affine | review | before_history | relational | 1/2 (1E); 99387/6317; 16; U2 | — | 0/2 (2E); 120748/13896; 30; U2 |
| code-repair-python-affine | review | omit | stable | 1/2 (1E); 146020/4541; 22; U2 | 0/2 (2E); 218144/811; 32; U2 | 2/2 (0E); 65045/2769; 22; U2 |
| code-repair-python-clamp | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 108736/756; 25; U2 | — |
| code-repair-python-clamp | metacognition | before_decision | relational | — | 0/2 (2E); 97321/980; 22; U2 | — |
| code-repair-python-clamp | metacognition | before_history | objective_adaptive | 1/2 (1E); 51199/2260; 10; U2 | — | 1/2 (1E); 89352/3719; 24; U2 |
| code-repair-python-clamp | metacognition | before_history | relational | 2/2 (0E); 108234/7572; 18; U2 | — | 0/2 (2E); 128126/16973; 32; U2 |
| code-repair-python-clamp | metacognition | omit | stable | 1/2 (1E); 50227/2626; 11; U2 | 0/2 (2E); 172091/757; 32; U2 | 2/2 (0E); 63945/2861; 21; U2 |
| code-repair-python-clamp | review | before_decision | objective_adaptive | — | 0/2 (2E); 173547/949; 32; U2 | — |
| code-repair-python-clamp | review | before_decision | relational | — | 0/2 (2E); 163973/1075; 32; U2 | — |
| code-repair-python-clamp | review | before_history | objective_adaptive | 1/2 (1E); 80603/5382; 13; U2 | — | 0/2 (2E); 129622/18314; 32; U2 |
| code-repair-python-clamp | review | before_history | relational | 1/2 (1E); 77574/3991; 12; U2 | — | 0/2 (2E); 81556/9781; 24; U2 |
| code-repair-python-clamp | review | omit | stable | 2/2 (0E); 115675/3601; 18; U2 | 0/2 (2E); 196495/880; 32; U2 | 1/2 (1E); 99401/3919; 25; U2 |
| code-repair-python-divide | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 14088/226; 5; U2 | — |
| code-repair-python-divide | metacognition | before_decision | relational | — | 1/2 (1E); 42413/793; 11; U2 | — |
| code-repair-python-divide | metacognition | before_history | objective_adaptive | 2/2 (0E); 82168/4070; 14; U2 | — | 0/2 (2E); 159647/6394; 32; U2 |
| code-repair-python-divide | metacognition | before_history | relational | 1/2 (1E); 107851/4438; 16; U2 | — | 0/2 (2E); 116444/7028; 32; U2 |
| code-repair-python-divide | metacognition | omit | stable | 1/2 (1E); 113645/3310; 15; U2 | 1/2 (1E); 206699/1194; 32; U2 | 2/2 (0E); 82850/3852; 24; U2 |
| code-repair-python-divide | review | before_decision | objective_adaptive | — | 0/2 (2E); 148026/973; 32; U2 | — |
| code-repair-python-divide | review | before_decision | relational | — | 1/2 (1E); 79694/1062; 19; U2 | — |
| code-repair-python-divide | review | before_history | objective_adaptive | 2/2 (0E); 56984/3705; 12; U2 | — | 0/2 (2E); 136478/6453; 32; U2 |
| code-repair-python-divide | review | before_history | relational | 2/2 (0E); 117604/5328; 16; U2 | — | 0/2 (2E); 118461/6390; 32; U2 |
| code-repair-python-divide | review | omit | stable | 1/2 (1E); 193671/5100; 23; U2 | 0/2 (2E); 203655/786; 32; U2 | 0/2 (2E); 173457/4781; 32; U2 |
| code-repair-python-floor | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 133512/877; 29; U2 | — |
| code-repair-python-floor | metacognition | before_decision | relational | — | 0/2 (2E); 111102/667; 23; U2 | — |
| code-repair-python-floor | metacognition | before_history | objective_adaptive | 2/2 (0E); 67334/3682; 13; U2 | — | 0/2 (2E); 137116/15707; 32; U2 |
| code-repair-python-floor | metacognition | before_history | relational | 1/2 (1E); 98319/4913; 16; U2 | — | 1/2 (1E); 127631/11187; 31; U2 |
| code-repair-python-floor | metacognition | omit | stable | 1/2 (1E); 66492/2742; 12; U2 | 0/2 (2E); 125689/624; 21; U2 | 1/2 (1E); 119682/2964; 25; U2 |
| code-repair-python-floor | review | before_decision | objective_adaptive | — | 0/2 (2E); 167809/846; 32; U2 | — |
| code-repair-python-floor | review | before_decision | relational | — | 0/2 (2E); 151895/897; 32; U2 | — |
| code-repair-python-floor | review | before_history | objective_adaptive | 2/2 (0E); 101280/4306; 16; U2 | — | 0/2 (2E); 117951/13961; 30; U2 |
| code-repair-python-floor | review | before_history | relational | 1/2 (1E); 108876/4134; 17; U2 | — | 0/2 (2E); 132577/14343; 32; U2 |
| code-repair-python-floor | review | omit | stable | 2/2 (0E); 133184/4349; 15; U2 | 0/2 (2E); 210863/898; 32; U2 | 1/2 (1E); 95780/4059; 28; U2 |
| code-repair-python-modulo | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 57516/594; 14; U2 | — |
| code-repair-python-modulo | metacognition | before_decision | relational | — | 0/2 (2E); 116486/1264; 25; U2 | — |
| code-repair-python-modulo | metacognition | before_history | objective_adaptive | 1/2 (1E); 89924/3144; 13; U2 | — | 1/2 (1E); 97229/7033; 26; U2 |
| code-repair-python-modulo | metacognition | before_history | relational | 1/2 (1E); 62885/2917; 12; U2 | — | 0/2 (2E); 119191/16162; 28; U2 |
| code-repair-python-modulo | metacognition | omit | stable | 0/2 (2E); 61257/1809; 11; U2 | 0/2 (2E); 170171/780; 32; U2 | 1/2 (1E); 108314/4654; 26; U2 |
| code-repair-python-modulo | review | before_decision | objective_adaptive | — | 0/2 (2E); 149046/1573; 27; U2 | — |
| code-repair-python-modulo | review | before_decision | relational | — | 0/2 (2E); 150908/871; 29; U2 | — |
| code-repair-python-modulo | review | before_history | objective_adaptive | 2/2 (0E); 90941/5286; 15; U2 | — | 0/2 (2E); 135911/9416; 32; U2 |
| code-repair-python-modulo | review | before_history | relational | 2/2 (0E); 69998/3609; 13; U2 | — | 0/2 (2E); 105545/12824; 28; U2 |
| code-repair-python-modulo | review | omit | stable | 1/2 (1E); 166703/6637; 22; U2 | 0/2 (1E,I1); 91476[1/2]/337[1/2]; 18; U1 | 1/2 (1E); 87754/3932; 27; U2 |
| code-repair-python-threshold | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 96359/670; 23; U2 | — |
| code-repair-python-threshold | metacognition | before_decision | relational | — | 1/2 (1E); 86552/971; 20; U2 | — |
| code-repair-python-threshold | metacognition | before_history | objective_adaptive | 1/2 (1E); 125712/4779; 19; U2 | — | 0/2 (2E); 124329/7809; 32; U2 |
| code-repair-python-threshold | metacognition | before_history | relational | 2/2 (0E); 90207/3697; 13; U2 | — | 0/2 (2E); 129967/9553; 32; U2 |
| code-repair-python-threshold | metacognition | omit | stable | 2/2 (0E); 172063/5939; 20; U2 | 0/2 (2E); 147217/701; 32; U2 | 2/2 (0E); 73984/3470; 23; U2 |
| code-repair-python-threshold | review | before_decision | objective_adaptive | — | 1/2 (1E); 128145/1158; 27; U2 | — |
| code-repair-python-threshold | review | before_decision | relational | — | 0/2 (2E); 153380/819; 32; U2 | — |
| code-repair-python-threshold | review | before_history | objective_adaptive | 0/2 (2E); 117938/4337; 19; U2 | — | 1/2 (1E); 114238/6692; 30; U2 |
| code-repair-python-threshold | review | before_history | relational | 1/2 (1E); 98641/3932; 16; U2 | — | 0/2 (2E); 149243/11117; 32; U2 |
| code-repair-python-threshold | review | omit | stable | 2/2 (0E); 122407/4323; 18; U2 | 0/2 (2E); 203531/816; 32; U2 | 1/2 (1E); 119602/5037; 27; U2 |
| code-repair-rust-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 158810/844; 32; U2 | — |
| code-repair-rust-affine | metacognition | before_decision | relational | — | 0/2 (2E); 109028/968; 23; U2 | — |
| code-repair-rust-affine | metacognition | before_history | objective_adaptive | 2/2 (0E); 146448/6803; 18; U2 | — | 1/2 (1E); 115356/8316; 31; U2 |
| code-repair-rust-affine | metacognition | before_history | relational | 1/2 (1E); 56925/2683; 10; U2 | — | 0/2 (2E); 126409/9622; 32; U2 |
| code-repair-rust-affine | metacognition | omit | stable | 2/2 (0E); 96401/4264; 15; U2 | 0/2 (2E); 189492/702; 32; U2 | 2/2 (0E); 100442/3884; 29; U2 |
| code-repair-rust-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 170697/1104; 32; U2 | — |
| code-repair-rust-affine | review | before_decision | relational | — | 1/2 (1E); 124979/1091; 26; U2 | — |
| code-repair-rust-affine | review | before_history | objective_adaptive | 2/2 (0E); 67058/3718; 12; U2 | — | 0/2 (2E); 159538/7318; 32; U2 |
| code-repair-rust-affine | review | before_history | relational | 1/2 (1E); 132143/5288; 19; U2 | — | 0/2 (2E); 147085/12622; 32; U2 |
| code-repair-rust-affine | review | omit | stable | 0/2 (2E); 150704/4573; 22; U2 | 0/2 (2E); 195417/986; 32; U2 | 1/2 (1E); 126171/3762; 27; U2 |
| code-repair-sql-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 120882/854; 27; U2 | — |
| code-repair-sql-affine | metacognition | before_decision | relational | — | 0/2 (2E); 39168/366; 11; U2 | — |
| code-repair-sql-affine | metacognition | before_history | objective_adaptive | 0/2 (2E); 136086/5878; 19; U2 | — | 0/2 (2E); 132001/13428; 32; U2 |
| code-repair-sql-affine | metacognition | before_history | relational | 0/2 (2E); 65487/2948; 12; U2 | — | 0/2 (2E); 115741/13404; 32; U2 |
| code-repair-sql-affine | metacognition | omit | stable | 2/2 (0E); 80085/3780; 16; U2 | 0/2 (2E); 94429/611; 21; U2 | 1/2 (1E); 104639/3783; 24; U2 |
| code-repair-sql-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 153178/824; 32; U2 | — |
| code-repair-sql-affine | review | before_decision | relational | — | 0/2 (2E); 129488/888; 30; U2 | — |
| code-repair-sql-affine | review | before_history | objective_adaptive | 2/2 (0E); 80184/4354; 15; U2 | — | 0/2 (2E); 135852/14422; 32; U2 |
| code-repair-sql-affine | review | before_history | relational | 1/2 (1E); 85991/4342; 15; U2 | — | 1/2 (1E); 116158/10766; 30; U2 |
| code-repair-sql-affine | review | omit | stable | 0/2 (2E); 160628/4984; 23; U2 | 0/2 (2E); 204390/754; 32; U2 | 1/2 (1E); 151537/4492; 32; U2 |
| code-repair-typescript-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (1E,I1); 68285[1/2]/752[1/2]; 22; U1 | — |
| code-repair-typescript-affine | metacognition | before_decision | relational | — | 0/2 (2E); 114801/1217; 25; U2 | — |
| code-repair-typescript-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 77671/4088; 14; U2 | — | 0/2 (2E); 118981/13569; 32; U2 |
| code-repair-typescript-affine | metacognition | before_history | relational | 2/2 (0E); 61718/4503; 12; U2 | — | 0/2 (2E); 133052/10398; 32; U2 |
| code-repair-typescript-affine | metacognition | omit | stable | 1/2 (1E); 118884/3979; 17; U2 | 0/2 (2E); 187572/956; 32; U2 | 1/2 (1E); 124581/3580; 26; U2 |
| code-repair-typescript-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 157389/1239; 32; U2 | — |
| code-repair-typescript-affine | review | before_decision | relational | — | 0/2 (2E); 160789/852; 32; U2 | — |
| code-repair-typescript-affine | review | before_history | objective_adaptive | 2/2 (0E); 80526/3539; 14; U2 | — | 0/2 (2E); 140550/11482; 32; U2 |
| code-repair-typescript-affine | review | before_history | relational | 1/2 (1E); 93514/4900; 15; U2 | — | 0/2 (2E); 136952/11025; 32; U2 |
| code-repair-typescript-affine | review | omit | stable | 1/2 (1E); 123603/4267; 19; U2 | 2/2 (0E); 191030/1517; 32; U2 | 1/2 (1E); 108278/3734; 28; U2 |


---

## O523 — 2026-12-23

Même SHA que 522, remplacement de la variante relationnelle par coverage.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history, before_decision ; classement : stable, objective_adaptive, coverage.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261223T025122-1252a21ca06f5e7b) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-523.json) · SDK `4c7ca7ba98213593ed502cb30b67ae61cbeabde2`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 132 | 82 | 50 | 0 | 6204008 (132/132) | 256207 (132/132) | 986 (132/132) | 132/132 |
| gemma4:31b | 132 | 12 | 115 | indeterminate=5 | 8988507 (127/132) | 64035 (127/132) | 1719 (132/132) | 127/132 |
| gpt-oss:120b | 132 | 42 | 90 | 0 | 7285383 (132/132) | 591206 (132/132) | 1821 (132/132) | 132/132 |
| TOTAL | 396 | 136 | 255 | indeterminate=5 | 22477898 (391/396) | 911448 (391/396) | 4526 (396/396) | 391/396 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-repair-c-affine | metacognition | before_decision | coverage | — | 0/2 (2E); 120357/1197; 26; U2 | — |
| code-repair-c-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 128347/1099; 28; U2 | — |
| code-repair-c-affine | metacognition | before_history | coverage | 1/2 (1E); 107390/3760; 16; U2 | — | 0/2 (2E); 90791/7298; 25; U2 |
| code-repair-c-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 76434/4057; 14; U2 | — | 0/2 (2E); 71819/8522; 22; U2 |
| code-repair-c-affine | metacognition | omit | stable | 1/2 (1E); 60324/2563; 12; U2 | 0/2 (2E); 210051/930; 32; U2 | 1/2 (1E); 122446/3782; 25; U2 |
| code-repair-c-affine | review | before_decision | coverage | — | 0/2 (2E); 136303/1393; 28; U2 | — |
| code-repair-c-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 151517/995; 32; U2 | — |
| code-repair-c-affine | review | before_history | coverage | 2/2 (0E); 53759/3199; 12; U2 | — | 0/2 (2E); 118592/12817; 32; U2 |
| code-repair-c-affine | review | before_history | objective_adaptive | 2/2 (0E); 83524/3592; 15; U2 | — | 0/2 (2E); 107759/11566; 26; U2 |
| code-repair-c-affine | review | omit | stable | 0/2 (2E); 117063/4727; 18; U2 | 0/2 (1E,I1); 103481[1/2]/406[1/2]; 18; U1 | 2/2 (0E); 76911/3296; 25; U2 |
| code-repair-javascript-affine | metacognition | before_decision | coverage | — | 0/2 (2E); 108119/914; 24; U2 | — |
| code-repair-javascript-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 38160/516; 10; U2 | — |
| code-repair-javascript-affine | metacognition | before_history | coverage | 1/2 (1E); 69261/3520; 14; U2 | — | 0/2 (2E); 148343/12858; 32; U2 |
| code-repair-javascript-affine | metacognition | before_history | objective_adaptive | 2/2 (0E); 89349/4015; 15; U2 | — | 1/2 (1E); 106668/8911; 29; U2 |
| code-repair-javascript-affine | metacognition | omit | stable | 1/2 (1E); 117327/3637; 16; U2 | 1/2 (1E); 96731/976; 25; U2 | 2/2 (0E); 67662/2924; 22; U2 |
| code-repair-javascript-affine | review | before_decision | coverage | — | 0/2 (2E); 152221/972; 30; U2 | — |
| code-repair-javascript-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 172807/1155; 32; U2 | — |
| code-repair-javascript-affine | review | before_history | coverage | 2/2 (0E); 81759/3855; 14; U2 | — | 1/2 (1E); 120744/9767; 29; U2 |
| code-repair-javascript-affine | review | before_history | objective_adaptive | 2/2 (0E); 63450/4008; 12; U2 | — | 0/2 (2E); 120827/14458; 32; U2 |
| code-repair-javascript-affine | review | omit | stable | 1/2 (1E); 130531/3984; 21; U2 | 0/2 (1E,I1); 109065[1/2]/341[1/2]; 18; U1 | 1/2 (1E); 90375/3656; 28; U2 |
| code-repair-python-affine | metacognition | before_decision | coverage | — | 0/2 (2E); 82348/746; 20; U2 | — |
| code-repair-python-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 60203/868; 14; U2 | — |
| code-repair-python-affine | metacognition | before_history | coverage | 2/2 (0E); 105056/5325; 16; U2 | — | 0/2 (2E); 133160/13737; 32; U2 |
| code-repair-python-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 142324/4503; 19; U2 | — | 0/2 (2E); 116506/11587; 27; U2 |
| code-repair-python-affine | metacognition | omit | stable | 1/2 (1E); 93581/2978; 14; U2 | 1/2 (1E); 159794/1027; 26; U2 | 2/2 (0E); 62225/2868; 20; U2 |
| code-repair-python-affine | review | before_decision | coverage | — | 0/2 (2E); 132520/1568; 26; U2 | — |
| code-repair-python-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 118112/977; 25; U2 | — |
| code-repair-python-affine | review | before_history | coverage | 2/2 (0E); 59692/3482; 12; U2 | — | 0/2 (2E); 132048/15445; 32; U2 |
| code-repair-python-affine | review | before_history | objective_adaptive | 2/2 (0E); 116225/4903; 17; U2 | — | 0/2 (2E); 119848/12372; 32; U2 |
| code-repair-python-affine | review | omit | stable | 2/2 (0E); 84817/3730; 14; U2 | 0/2 (2E); 209115/935; 32; U2 | 2/2 (0E); 64395/2820; 22; U2 |
| code-repair-python-clamp | metacognition | before_decision | coverage | — | 0/2 (2E); 100558/1043; 22; U2 | — |
| code-repair-python-clamp | metacognition | before_decision | objective_adaptive | — | 1/2 (1E); 85364/1096; 20; U2 | — |
| code-repair-python-clamp | metacognition | before_history | coverage | 2/2 (0E); 79696/3859; 14; U2 | — | 1/2 (1E); 127603/15176; 31; U2 |
| code-repair-python-clamp | metacognition | before_history | objective_adaptive | 2/2 (0E); 96024/4605; 14; U2 | — | 1/2 (1E); 118425/16081; 32; U2 |
| code-repair-python-clamp | metacognition | omit | stable | 0/2 (2E); 19423/847; 6; U2 | 0/2 (2E); 116920/725; 21; U2 | 1/2 (1E); 125412/6692; 26; U2 |
| code-repair-python-clamp | review | before_decision | coverage | — | 0/2 (2E); 148171/981; 32; U2 | — |
| code-repair-python-clamp | review | before_decision | objective_adaptive | — | 0/2 (2E); 163354/934; 32; U2 | — |
| code-repair-python-clamp | review | before_history | coverage | 2/2 (0E); 66307/4473; 13; U2 | — | 0/2 (2E); 142063/13533; 32; U2 |
| code-repair-python-clamp | review | before_history | objective_adaptive | 1/2 (1E); 109375/4053; 16; U2 | — | 0/2 (2E); 87740/18628; 24; U2 |
| code-repair-python-clamp | review | omit | stable | 0/2 (2E); 138653/4845; 20; U2 | 0/2 (2E); 191598/824; 32; U2 | 1/2 (1E); 121520/3661; 27; U2 |
| code-repair-python-divide | metacognition | before_decision | coverage | — | 1/2 (1E); 141424/1105; 26; U2 | — |
| code-repair-python-divide | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 108955/646; 23; U2 | — |
| code-repair-python-divide | metacognition | before_history | coverage | 2/2 (0E); 63420/3525; 13; U2 | — | 0/2 (2E); 131381/5826; 32; U2 |
| code-repair-python-divide | metacognition | before_history | objective_adaptive | 1/2 (1E); 63714/2448; 11; U2 | — | 0/2 (2E); 133071/5580; 32; U2 |
| code-repair-python-divide | metacognition | omit | stable | 1/2 (1E); 76267/2995; 11; U2 | 0/2 (2E); 192427/982; 32; U2 | 2/2 (0E); 68800/3270; 21; U2 |
| code-repair-python-divide | review | before_decision | coverage | — | 0/2 (2E); 177565/882; 32; U2 | — |
| code-repair-python-divide | review | before_decision | objective_adaptive | — | 0/2 (2E); 162136/732; 32; U2 | — |
| code-repair-python-divide | review | before_history | coverage | 1/2 (1E); 93753/3661; 15; U2 | — | 0/2 (2E); 126622/6857; 32; U2 |
| code-repair-python-divide | review | before_history | objective_adaptive | 1/2 (1E); 110834/4551; 18; U2 | — | 1/2 (1E); 136127/5274; 30; U2 |
| code-repair-python-divide | review | omit | stable | 1/2 (1E); 100446/3223; 14; U2 | 0/2 (2E); 208636/771; 32; U2 | 1/2 (1E); 100928/4263; 29; U2 |
| code-repair-python-floor | metacognition | before_decision | coverage | — | 0/2 (2E); 155984/1091; 30; U2 | — |
| code-repair-python-floor | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 88124/862; 20; U2 | — |
| code-repair-python-floor | metacognition | before_history | coverage | 2/2 (0E); 72227/3692; 13; U2 | — | 0/2 (2E); 128852/18121; 32; U2 |
| code-repair-python-floor | metacognition | before_history | objective_adaptive | 1/2 (1E); 77489/4230; 13; U2 | — | 0/2 (2E); 134261/14780; 32; U2 |
| code-repair-python-floor | metacognition | omit | stable | 1/2 (1E); 70451/2633; 11; U2 | 0/2 (2E); 119502/961; 24; U2 | 0/2 (2E); 164693/5699; 32; U2 |
| code-repair-python-floor | review | before_decision | coverage | — | 0/2 (2E); 127560/1032; 28; U2 | — |
| code-repair-python-floor | review | before_decision | objective_adaptive | — | 0/2 (2E); 130171/904; 25; U2 | — |
| code-repair-python-floor | review | before_history | coverage | 1/2 (1E); 107691/3472; 16; U2 | — | 1/2 (1E); 128371/11460; 32; U2 |
| code-repair-python-floor | review | before_history | objective_adaptive | 2/2 (0E); 77996/3116; 13; U2 | — | 0/2 (2E); 98491/9349; 27; U2 |
| code-repair-python-floor | review | omit | stable | 0/2 (2E); 144422/3949; 22; U2 | 0/2 (2E); 215206/970; 32; U2 | 0/2 (2E); 178529/7420; 32; U2 |
| code-repair-python-modulo | metacognition | before_decision | coverage | — | 0/2 (2E); 107884/1976; 21; U2 | — |
| code-repair-python-modulo | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 40300/410; 11; U2 | — |
| code-repair-python-modulo | metacognition | before_history | coverage | 0/2 (2E); 57986/1789; 11; U2 | — | 0/2 (2E); 40671/8756; 14; U2 |
| code-repair-python-modulo | metacognition | before_history | objective_adaptive | 2/2 (0E); 69927/4055; 13; U2 | — | 0/2 (2E); 167743/13636; 32; U2 |
| code-repair-python-modulo | metacognition | omit | stable | 0/2 (2E); 47018/3338; 10; U2 | 0/2 (2E); 193588/860; 32; U2 | 2/2 (0E); 51937/2634; 18; U2 |
| code-repair-python-modulo | review | before_decision | coverage | — | 1/2 (1E); 117642/1087; 26; U2 | — |
| code-repair-python-modulo | review | before_decision | objective_adaptive | — | 0/2 (2E); 125887/1586; 27; U2 | — |
| code-repair-python-modulo | review | before_history | coverage | 2/2 (0E); 84486/4760; 15; U2 | — | 0/2 (2E); 136212/24518; 32; U2 |
| code-repair-python-modulo | review | before_history | objective_adaptive | 2/2 (0E); 96852/4372; 15; U2 | — | 0/2 (2E); 100289/11098; 26; U2 |
| code-repair-python-modulo | review | omit | stable | 1/2 (1E); 147879/3895; 20; U2 | 0/2 (2E); 212911/663; 32; U2 | 1/2 (1E); 113995/5501; 28; U2 |
| code-repair-python-threshold | metacognition | before_decision | coverage | — | 1/2 (1E); 57970/799; 15; U2 | — |
| code-repair-python-threshold | metacognition | before_decision | objective_adaptive | — | 1/2 (1E); 128381/1030; 27; U2 | — |
| code-repair-python-threshold | metacognition | before_history | coverage | 1/2 (1E); 96593/3391; 13; U2 | — | 1/2 (1E); 126487/9409; 32; U2 |
| code-repair-python-threshold | metacognition | before_history | objective_adaptive | 1/2 (1E); 79206/3955; 13; U2 | — | 0/2 (2E); 154550/8892; 32; U2 |
| code-repair-python-threshold | metacognition | omit | stable | 1/2 (1E); 67671/2801; 14; U2 | 0/2 (2E); 190977/714; 32; U2 | 2/2 (0E); 56015/2821; 19; U2 |
| code-repair-python-threshold | review | before_decision | coverage | — | 1/2 (1E); 130412/1025; 26; U2 | — |
| code-repair-python-threshold | review | before_decision | objective_adaptive | — | 1/2 (1E); 130652/1033; 26; U2 | — |
| code-repair-python-threshold | review | before_history | coverage | 1/2 (1E); 90494/4560; 16; U2 | — | 1/2 (1E); 116740/5387; 27; U2 |
| code-repair-python-threshold | review | before_history | objective_adaptive | 1/2 (1E); 120824/4650; 17; U2 | — | 0/2 (2E); 125456/6652; 32; U2 |
| code-repair-python-threshold | review | omit | stable | 1/2 (1E); 98022/3838; 15; U2 | 0/2 (2E); 214599/1032; 32; U2 | 2/2 (0E); 80725/3189; 25; U2 |
| code-repair-rust-affine | metacognition | before_decision | coverage | — | 0/2 (2E); 96948/1105; 20; U2 | — |
| code-repair-rust-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 71633/592; 14; U2 | — |
| code-repair-rust-affine | metacognition | before_history | coverage | 2/2 (0E); 91819/3294; 14; U2 | — | 0/2 (2E); 137198/14655; 32; U2 |
| code-repair-rust-affine | metacognition | before_history | objective_adaptive | 2/2 (0E); 58400/3124; 12; U2 | — | 0/2 (2E); 96953/8944; 25; U2 |
| code-repair-rust-affine | metacognition | omit | stable | 2/2 (0E); 122548/5895; 19; U2 | 0/2 (1E,I1); 100440[1/2]/399[1/2]; 18; U1 | 1/2 (1E); 129006/3533; 24; U2 |
| code-repair-rust-affine | review | before_decision | coverage | — | 1/2 (1E); 104370/1311; 21; U2 | — |
| code-repair-rust-affine | review | before_decision | objective_adaptive | — | 0/2 (1E,I1); 94382[1/2]/569[1/2]; 24; U1 | — |
| code-repair-rust-affine | review | before_history | coverage | 2/2 (0E); 69221/3748; 13; U2 | — | 0/2 (2E); 120439/11311; 31; U2 |
| code-repair-rust-affine | review | before_history | objective_adaptive | 1/2 (1E); 107764/4247; 17; U2 | — | 0/2 (2E); 127528/12837; 31; U2 |
| code-repair-rust-affine | review | omit | stable | 1/2 (1E); 152338/4213; 20; U2 | 0/2 (2E); 202660/861; 32; U2 | 1/2 (1E); 106014/4355; 27; U2 |
| code-repair-sql-affine | metacognition | before_decision | coverage | — | 0/2 (2E); 132115/1097; 27; U2 | — |
| code-repair-sql-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 150845/1158; 32; U2 | — |
| code-repair-sql-affine | metacognition | before_history | coverage | 2/2 (0E); 119902/5395; 18; U2 | — | 0/2 (2E); 118624/14587; 28; U2 |
| code-repair-sql-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 110418/4559; 16; U2 | — | 1/2 (1E); 94533/8205; 24; U2 |
| code-repair-sql-affine | metacognition | omit | stable | 2/2 (0E); 123348/4681; 16; U2 | 0/2 (2E); 186940/709; 32; U2 | 2/2 (0E); 61480/2770; 20; U2 |
| code-repair-sql-affine | review | before_decision | coverage | — | 0/2 (2E); 130322/983; 30; U2 | — |
| code-repair-sql-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 153366/990; 32; U2 | — |
| code-repair-sql-affine | review | before_history | coverage | 0/2 (2E); 123556/4680; 18; U2 | — | 0/2 (2E); 141335/12672; 30; U2 |
| code-repair-sql-affine | review | before_history | objective_adaptive | 0/2 (2E); 104035/3644; 16; U2 | — | 0/2 (2E); 114142/14656; 27; U2 |
| code-repair-sql-affine | review | omit | stable | 0/2 (2E); 161576/4893; 21; U2 | 0/2 (2E); 196214/839; 32; U2 | 2/2 (0E); 65488/3299; 22; U2 |
| code-repair-typescript-affine | metacognition | before_decision | coverage | — | 1/2 (1E); 115698/1115; 26; U2 | — |
| code-repair-typescript-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 100962/3005; 21; U2 | — |
| code-repair-typescript-affine | metacognition | before_history | coverage | 2/2 (0E); 128349/4625; 18; U2 | — | 0/2 (2E); 111914/11622; 26; U2 |
| code-repair-typescript-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 112385/4580; 17; U2 | — | 0/2 (2E); 103219/10483; 27; U2 |
| code-repair-typescript-affine | metacognition | omit | stable | 1/2 (1E); 69409/2644; 10; U2 | 1/2 (1E); 190997/1102; 32; U2 | 1/2 (1E); 86133/3162; 25; U2 |
| code-repair-typescript-affine | review | before_decision | coverage | — | 0/2 (2E); 148186/982; 29; U2 | — |
| code-repair-typescript-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 148155/1113; 31; U2 | — |
| code-repair-typescript-affine | review | before_history | coverage | 2/2 (0E); 73378/4384; 14; U2 | — | 0/2 (2E); 121325/10890; 32; U2 |
| code-repair-typescript-affine | review | before_history | objective_adaptive | 1/2 (1E); 96400/4216; 15; U2 | — | 2/2 (0E); 90834/7514; 24; U2 |
| code-repair-typescript-affine | review | omit | stable | 0/2 (2E); 102150/3966; 16; U2 | 0/2 (1E,I1); 90165[1/2]/334[1/2]; 18; U1 | 2/2 (0E); 64390/2864; 22; U2 |


---

## O524 — 2026-12-23

Handoff et objectif adaptatif face à omission. Sources de projection modifiées.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history, before_decision ; classement : stable, objective_adaptive, handoff.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261223T051038-199b33b92c106e09) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-524.json) · SDK `96545dc314ca129a91ff6deb3d2dbba1844aceb4`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 132 | 85 | 47 | 0 | 6282444 (132/132) | 273381 (132/132) | 1014 (132/132) | 132/132 |
| gemma4:31b | 132 | 6 | 117 | indeterminate=9 | 8781846 (123/132) | 54620 (123/132) | 1726 (132/132) | 123/132 |
| gpt-oss:120b | 132 | 47 | 85 | 0 | 6519056 (132/132) | 563325 (132/132) | 1830 (132/132) | 132/132 |
| TOTAL | 396 | 138 | 249 | indeterminate=9 | 21583346 (387/396) | 891326 (387/396) | 4570 (396/396) | 387/396 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-repair-c-affine | metacognition | before_decision | handoff | — | 0/2 (2E); 141928/1126; 31; U2 | — |
| code-repair-c-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 126497/822; 29; U2 | — |
| code-repair-c-affine | metacognition | before_history | handoff | 1/2 (1E); 98764/4117; 16; U2 | — | 0/2 (2E); 116930/6709; 32; U2 |
| code-repair-c-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 72993/3864; 13; U2 | — | 1/2 (1E); 130213/14603; 32; U2 |
| code-repair-c-affine | metacognition | omit | stable | 1/2 (1E); 46500/2388; 11; U2 | 0/2 (2E); 193298/837; 32; U2 | 2/2 (0E); 68378/2745; 23; U2 |
| code-repair-c-affine | review | before_decision | handoff | — | 0/2 (2E); 128669/1098; 28; U2 | — |
| code-repair-c-affine | review | before_decision | objective_adaptive | — | 1/2 (1E); 125870/1073; 27; U2 | — |
| code-repair-c-affine | review | before_history | handoff | 2/2 (0E); 79394/2665; 12; U2 | — | 0/2 (2E); 103586/8465; 30; U2 |
| code-repair-c-affine | review | before_history | objective_adaptive | 1/2 (1E); 118922/4855; 19; U2 | — | 0/2 (2E); 126146/13011; 32; U2 |
| code-repair-c-affine | review | omit | stable | 1/2 (1E); 128642/5187; 21; U2 | 0/2 (1E,I1); 96367[1/2]/412[1/2]; 20; U1 | 2/2 (0E); 70097/2966; 23; U2 |
| code-repair-javascript-affine | metacognition | before_decision | handoff | — | 0/2 (2E); 78215/503; 18; U2 | — |
| code-repair-javascript-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 123821/865; 26; U2 | — |
| code-repair-javascript-affine | metacognition | before_history | handoff | 1/2 (1E); 91196/3963; 15; U2 | — | 0/2 (2E); 114816/8552; 31; U2 |
| code-repair-javascript-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 118399/5560; 18; U2 | — | 0/2 (2E); 107717/11442; 30; U2 |
| code-repair-javascript-affine | metacognition | omit | stable | 1/2 (1E); 105568/4066; 16; U2 | 0/2 (2E); 178522/707; 32; U2 | 2/2 (0E); 72103/3099; 24; U2 |
| code-repair-javascript-affine | review | before_decision | handoff | — | 0/2 (2E); 153452/1039; 32; U2 | — |
| code-repair-javascript-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 111792/996; 24; U2 | — |
| code-repair-javascript-affine | review | before_history | handoff | 2/2 (0E); 68254/4191; 14; U2 | — | 0/2 (2E); 102748/13551; 30; U2 |
| code-repair-javascript-affine | review | before_history | objective_adaptive | 2/2 (0E); 96672/5968; 15; U2 | — | 0/2 (2E); 134436/12773; 32; U2 |
| code-repair-javascript-affine | review | omit | stable | 1/2 (1E); 139428/4487; 20; U2 | 0/2 (1E,I1); 90962[1/2]/335[1/2]; 18; U1 | 2/2 (0E); 73051/3251; 25; U2 |
| code-repair-python-affine | metacognition | before_decision | handoff | — | 0/2 (2E); 99522/719; 24; U2 | — |
| code-repair-python-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 63386/674; 17; U2 | — |
| code-repair-python-affine | metacognition | before_history | handoff | 1/2 (1E); 68144/3813; 13; U2 | — | 0/2 (2E); 123032/10982; 32; U2 |
| code-repair-python-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 87212/3706; 14; U2 | — | 0/2 (2E); 125636/12432; 32; U2 |
| code-repair-python-affine | metacognition | omit | stable | 1/2 (1E); 52003/2438; 11; U2 | 0/2 (1E,I1); 110275[1/2]/340[1/2]; 19; U1 | 2/2 (0E); 55513/2605; 19; U2 |
| code-repair-python-affine | review | before_decision | handoff | — | 0/2 (2E); 139158/862; 32; U2 | — |
| code-repair-python-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 158635/1345; 32; U2 | — |
| code-repair-python-affine | review | before_history | handoff | 1/2 (1E); 107787/4891; 18; U2 | — | 0/2 (2E); 115780/15527; 32; U2 |
| code-repair-python-affine | review | before_history | objective_adaptive | 1/2 (1E); 119407/4724; 18; U2 | — | 0/2 (2E); 86871/10821; 24; U2 |
| code-repair-python-affine | review | omit | stable | 0/2 (2E); 162474/4206; 23; U2 | 0/2 (1E,I1); 110514[1/2]/338[1/2]; 18; U1 | 2/2 (0E); 72152/3118; 24; U2 |
| code-repair-python-clamp | metacognition | before_decision | handoff | — | 0/2 (2E); 96922/910; 23; U2 | — |
| code-repair-python-clamp | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 118435/762; 25; U2 | — |
| code-repair-python-clamp | metacognition | before_history | handoff | 0/2 (2E); 89417/3730; 14; U2 | — | 0/2 (2E); 122156/13485; 32; U2 |
| code-repair-python-clamp | metacognition | before_history | objective_adaptive | 2/2 (0E); 98946/5875; 18; U2 | — | 0/2 (2E); 143813/11262; 32; U2 |
| code-repair-python-clamp | metacognition | omit | stable | 1/2 (1E); 57026/2216; 8; U2 | 0/2 (1E,I1); 29868[1/2]/233[1/2]; 10; U1 | 2/2 (0E); 67013/3473; 23; U2 |
| code-repair-python-clamp | review | before_decision | handoff | — | 0/2 (2E); 147740/775; 32; U2 | — |
| code-repair-python-clamp | review | before_decision | objective_adaptive | — | 0/2 (2E); 158383/1037; 32; U2 | — |
| code-repair-python-clamp | review | before_history | handoff | 2/2 (0E); 84943/4303; 15; U2 | — | 0/2 (2E); 123795/16255; 32; U2 |
| code-repair-python-clamp | review | before_history | objective_adaptive | 2/2 (0E); 69363/4058; 14; U2 | — | 0/2 (2E); 109883/13322; 32; U2 |
| code-repair-python-clamp | review | omit | stable | 2/2 (0E); 151550/4664; 21; U2 | 0/2 (2E); 206525/813; 32; U2 | 2/2 (0E); 60907/2920; 21; U2 |
| code-repair-python-divide | metacognition | before_decision | handoff | — | 0/2 (2E); 86743/454; 18; U2 | — |
| code-repair-python-divide | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 55140/549; 15; U2 | — |
| code-repair-python-divide | metacognition | before_history | handoff | 2/2 (0E); 97584/4948; 16; U2 | — | 0/2 (2E); 108090/6279; 32; U2 |
| code-repair-python-divide | metacognition | before_history | objective_adaptive | 1/2 (1E); 72643/3006; 12; U2 | — | 0/2 (2E); 124184/7841; 32; U2 |
| code-repair-python-divide | metacognition | omit | stable | 2/2 (0E); 147029/6621; 19; U2 | 0/2 (1E,I1); 91634[1/2]/332[1/2]; 18; U1 | 2/2 (0E); 57854/2974; 20; U2 |
| code-repair-python-divide | review | before_decision | handoff | — | 1/2 (1E); 134498/1329; 30; U2 | — |
| code-repair-python-divide | review | before_decision | objective_adaptive | — | 0/2 (2E); 147340/664; 32; U2 | — |
| code-repair-python-divide | review | before_history | handoff | 2/2 (0E); 60059/2574; 11; U2 | — | 0/2 (2E); 115668/7806; 32; U2 |
| code-repair-python-divide | review | before_history | objective_adaptive | 2/2 (0E); 64047/3207; 12; U2 | — | 0/2 (2E); 115106/7682; 32; U2 |
| code-repair-python-divide | review | omit | stable | 2/2 (0E); 134011/4850; 20; U2 | 0/2 (2E); 226865/888; 32; U2 | 2/2 (0E); 75156/3573; 24; U2 |
| code-repair-python-floor | metacognition | before_decision | handoff | — | 0/2 (2E); 62929/456; 18; U2 | — |
| code-repair-python-floor | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 98353/710; 23; U2 | — |
| code-repair-python-floor | metacognition | before_history | handoff | 2/2 (0E); 67202/3706; 13; U2 | — | 0/2 (2E); 52987/8699; 19; U2 |
| code-repair-python-floor | metacognition | before_history | objective_adaptive | 1/2 (1E); 71751/4360; 13; U2 | — | 0/2 (2E); 95889/10398; 27; U2 |
| code-repair-python-floor | metacognition | omit | stable | 1/2 (1E); 100076/3540; 14; U2 | 0/2 (2E); 198679/767; 32; U2 | 2/2 (0E); 65676/3309; 22; U2 |
| code-repair-python-floor | review | before_decision | handoff | — | 0/2 (2E); 122186/1109; 26; U2 | — |
| code-repair-python-floor | review | before_decision | objective_adaptive | — | 0/2 (2E); 122459/793; 27; U2 | — |
| code-repair-python-floor | review | before_history | handoff | 2/2 (0E); 71408/4093; 13; U2 | — | 0/2 (2E); 115475/16488; 32; U2 |
| code-repair-python-floor | review | before_history | objective_adaptive | 2/2 (0E); 87070/4010; 13; U2 | — | 0/2 (2E); 128912/10084; 30; U2 |
| code-repair-python-floor | review | omit | stable | 1/2 (1E); 153924/4178; 21; U2 | 0/2 (2E); 209377/727; 32; U2 | 2/2 (0E); 61520/2925; 21; U2 |
| code-repair-python-modulo | metacognition | before_decision | handoff | — | 0/2 (2E); 96106/574; 24; U2 | — |
| code-repair-python-modulo | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 115003/1200; 23; U2 | — |
| code-repair-python-modulo | metacognition | before_history | handoff | 1/2 (1E); 120038/5112; 18; U2 | — | 0/2 (2E); 113523/13837; 32; U2 |
| code-repair-python-modulo | metacognition | before_history | objective_adaptive | 0/2 (2E); 42638/4357; 10; U2 | — | 0/2 (2E); 100260/16964; 26; U2 |
| code-repair-python-modulo | metacognition | omit | stable | 2/2 (0E); 133354/6140; 20; U2 | 0/2 (2E); 199799/719; 32; U2 | 2/2 (0E); 68884/3386; 23; U2 |
| code-repair-python-modulo | review | before_decision | handoff | — | 0/2 (2E); 140507/639; 32; U2 | — |
| code-repair-python-modulo | review | before_decision | objective_adaptive | — | 0/2 (2E); 138100/1304; 29; U2 | — |
| code-repair-python-modulo | review | before_history | handoff | 2/2 (0E); 80841/4267; 13; U2 | — | 0/2 (2E); 86277/10956; 26; U2 |
| code-repair-python-modulo | review | before_history | objective_adaptive | 2/2 (0E); 79231/4275; 14; U2 | — | 1/2 (1E); 42748/5701; 14; U2 |
| code-repair-python-modulo | review | omit | stable | 0/2 (2E); 167708/4769; 22; U2 | 0/2 (2E); 213347/826; 32; U2 | 2/2 (0E); 65541/3022; 22; U2 |
| code-repair-python-threshold | metacognition | before_decision | handoff | — | 0/2 (2E); 32685/339; 10; U2 | — |
| code-repair-python-threshold | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 104105/731; 22; U2 | — |
| code-repair-python-threshold | metacognition | before_history | handoff | 0/2 (2E); 55444/2688; 11; U2 | — | 0/2 (2E); 127027/7612; 32; U2 |
| code-repair-python-threshold | metacognition | before_history | objective_adaptive | 2/2 (0E); 83542/3308; 13; U2 | — | 0/2 (2E); 131499/7831; 32; U2 |
| code-repair-python-threshold | metacognition | omit | stable | 1/2 (1E); 124682/4950; 17; U2 | 0/2 (1E,I1); 110197[1/2]/371[1/2]; 18; U1 | 2/2 (0E); 79069/3342; 25; U2 |
| code-repair-python-threshold | review | before_decision | handoff | — | 0/2 (2E); 137620/890; 29; U2 | — |
| code-repair-python-threshold | review | before_decision | objective_adaptive | — | 1/2 (1E); 124208/1051; 26; U2 | — |
| code-repair-python-threshold | review | before_history | handoff | 2/2 (0E); 48048/2648; 11; U2 | — | 1/2 (1E); 110689/6988; 31; U2 |
| code-repair-python-threshold | review | before_history | objective_adaptive | 2/2 (0E); 93219/4023; 15; U2 | — | 0/2 (2E); 139091/8074; 32; U2 |
| code-repair-python-threshold | review | omit | stable | 1/2 (1E); 139357/4686; 20; U2 | 0/2 (2E); 216431/749; 32; U2 | 1/2 (1E); 86338/3500; 26; U2 |
| code-repair-rust-affine | metacognition | before_decision | handoff | — | 1/2 (1E); 116312/1225; 25; U2 | — |
| code-repair-rust-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 119227/1039; 24; U2 | — |
| code-repair-rust-affine | metacognition | before_history | handoff | 2/2 (0E); 92866/3876; 14; U2 | — | 0/2 (2E); 116343/12249; 32; U2 |
| code-repair-rust-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 54257/2569; 11; U2 | — | 0/2 (2E); 113263/7441; 25; U2 |
| code-repair-rust-affine | metacognition | omit | stable | 1/2 (1E); 97691/3784; 15; U2 | 0/2 (2E); 186013/734; 32; U2 | 2/2 (0E); 75900/3387; 25; U2 |
| code-repair-rust-affine | review | before_decision | handoff | — | 0/2 (2E); 171284/973; 32; U2 | — |
| code-repair-rust-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 151143/910; 32; U2 | — |
| code-repair-rust-affine | review | before_history | handoff | 2/2 (0E); 74398/3494; 12; U2 | — | 0/2 (2E); 120256/9034; 32; U2 |
| code-repair-rust-affine | review | before_history | objective_adaptive | 2/2 (0E); 78739/3788; 14; U2 | — | 0/2 (2E); 124489/13393; 32; U2 |
| code-repair-rust-affine | review | omit | stable | 1/2 (1E); 127657/4329; 18; U2 | 0/2 (2E); 189207/790; 32; U2 | 2/2 (0E); 63322/2950; 22; U2 |
| code-repair-sql-affine | metacognition | before_decision | handoff | — | 0/2 (2E); 124890/1106; 26; U2 | — |
| code-repair-sql-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 135775/1280; 27; U2 | — |
| code-repair-sql-affine | metacognition | before_history | handoff | 0/2 (2E); 103909/5472; 17; U2 | — | 0/2 (2E); 106422/17840; 32; U2 |
| code-repair-sql-affine | metacognition | before_history | objective_adaptive | 1/2 (1E); 81179/6517; 15; U2 | — | 0/2 (2E); 127312/9443; 32; U2 |
| code-repair-sql-affine | metacognition | omit | stable | 1/2 (1E); 111252/4203; 16; U2 | 0/2 (1E,I1); 104465[1/2]/597[1/2]; 18; U1 | 2/2 (0E); 65229/3024; 22; U2 |
| code-repair-sql-affine | review | before_decision | handoff | — | 0/2 (2E); 134409/1148; 28; U2 | — |
| code-repair-sql-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 146957/948; 32; U2 | — |
| code-repair-sql-affine | review | before_history | handoff | 1/2 (1E); 126337/6360; 19; U2 | — | 0/2 (2E); 107631/16687; 32; U2 |
| code-repair-sql-affine | review | before_history | objective_adaptive | 1/2 (1E); 128700/4831; 18; U2 | — | 0/2 (2E); 128122/13802; 32; U2 |
| code-repair-sql-affine | review | omit | stable | 0/2 (2E); 137987/4040; 21; U2 | 0/2 (1E,I1); 115883[1/2]/362[1/2]; 18; U1 | 2/2 (0E); 69043/3362; 23; U2 |
| code-repair-typescript-affine | metacognition | before_decision | handoff | — | 1/2 (1E); 151776/1445; 32; U2 | — |
| code-repair-typescript-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 148747/1548; 28; U2 | — |
| code-repair-typescript-affine | metacognition | before_history | handoff | 2/2 (0E); 60358/3475; 13; U2 | — | 0/2 (2E); 138928/10356; 32; U2 |
| code-repair-typescript-affine | metacognition | before_history | objective_adaptive | 2/2 (0E); 86418/4135; 16; U2 | — | 1/2 (1E); 119335/10684; 30; U2 |
| code-repair-typescript-affine | metacognition | omit | stable | 0/2 (2E); 54739/1717; 11; U2 | 0/2 (2E); 166841/675; 32; U2 | 2/2 (0E); 63105/2562; 20; U2 |
| code-repair-typescript-affine | review | before_decision | handoff | — | 1/2 (1E); 113936/1164; 23; U2 | — |
| code-repair-typescript-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 134700/1061; 28; U2 | — |
| code-repair-typescript-affine | review | before_history | handoff | 2/2 (0E); 51308/2545; 11; U2 | — | 0/2 (2E); 105053/14964; 31; U2 |
| code-repair-typescript-affine | review | before_history | objective_adaptive | 2/2 (0E); 71526/3822; 14; U2 | — | 0/2 (2E); 118996/12639; 32; U2 |
| code-repair-typescript-affine | review | omit | stable | 0/2 (2E); 135213/4173; 21; U2 | 0/2 (2E); 197214/823; 32; U2 | 2/2 (0E); 62072/2868; 21; U2 |


---

## O525 — 2026-12-24

Ajout de action_silent et coexistence de plusieurs classements. Dispatch et sélection à séparer.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history, before_decision ; classement : stable, objective_adaptive, coverage, handoff, action_silent.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261224T102615-38da6e7d46be101e) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-525.json) · SDK `3adfe5b1eaa604a257377894392d052ad960f998`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 220 | 113 | 61 | blocked=46 | 8502382 (186/220) | 355426 (186/220) | 1351 (220/220) | 186/220 |
| gemma4:31b | 220 | 17 | 197 | indeterminate=6 | 13988800 (214/220) | 104214 (214/220) | 2903 (220/220) | 214/220 |
| gpt-oss:120b | 220 | 53 | 166 | blocked=1 | 11526014 (219/220) | 987083 (219/220) | 3135 (220/220) | 219/220 |
| TOTAL | 660 | 183 | 424 | indeterminate=6, blocked=47 | 34017196 (619/660) | 1446723 (619/660) | 7389 (660/660) | 619/660 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | G | O |
| --- | --- | --- | --- | --- | --- | --- |
| code-repair-c-affine | metacognition | before_decision | action_silent | — | 0/2 (2E); 113723/1211; 29; U2 | — |
| code-repair-c-affine | metacognition | before_decision | coverage | — | 0/2 (2E); 144258/1302; 28; U2 | — |
| code-repair-c-affine | metacognition | before_decision | handoff | — | 0/2 (2E); 65820/754; 17; U2 | — |
| code-repair-c-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 86275/794; 21; U2 | — |
| code-repair-c-affine | metacognition | before_history | action_silent | 0/2 (1E,B1); 44799[1/2]/1523[1/2]; 8; U1 | — | 0/2 (2E); 117399/10896; 32; U2 |
| code-repair-c-affine | metacognition | before_history | coverage | 0/2 (1E,B1); 27465[1/2]/1170[1/2]; 5; U1 | — | 0/2 (2E); 86498/7507; 25; U2 |
| code-repair-c-affine | metacognition | before_history | handoff | 1/2 (0E,B1); 26757[1/2]/1824[1/2]; 6; U1 | — | 0/2 (2E); 109220/14940; 31; U2 |
| code-repair-c-affine | metacognition | before_history | objective_adaptive | 0/2 (1E,B1); 50652[1/2]/1716[1/2]; 7; U1 | — | 0/2 (2E); 94562/8913; 26; U2 |
| code-repair-c-affine | metacognition | omit | stable | 1/2 (1E); 75629/2897; 11; U2 | 0/2 (2E); 75742/746; 19; U2 | 2/2 (0E); 53613/2501; 19; U2 |
| code-repair-c-affine | review | before_decision | action_silent | — | 0/2 (1E,I1); 74147[1/2]/644[1/2]; 25; U1 | — |
| code-repair-c-affine | review | before_decision | coverage | — | 0/2 (2E); 151982/1888; 31; U2 | — |
| code-repair-c-affine | review | before_decision | handoff | — | 0/2 (2E); 147648/864; 32; U2 | — |
| code-repair-c-affine | review | before_decision | objective_adaptive | — | 1/2 (1E); 111009/1420; 23; U2 | — |
| code-repair-c-affine | review | before_history | action_silent | 1/2 (0E,B1); 33785[1/2]/1215[1/2]; 7; U1 | — | 0/2 (2E); 102544/9751; 32; U2 |
| code-repair-c-affine | review | before_history | coverage | 1/2 (0E,B1); 29177[1/2]/2105[1/2]; 6; U1 | — | 0/2 (2E); 119882/13700; 32; U2 |
| code-repair-c-affine | review | before_history | handoff | 2/2 (0E); 55078/2980; 12; U2 | — | 0/2 (2E); 110445/15676; 32; U2 |
| code-repair-c-affine | review | before_history | objective_adaptive | 1/2 (0E,B1); 22377[1/2]/1219[1/2]; 5; U1 | — | 1/2 (1E); 86892/7812; 24; U2 |
| code-repair-c-affine | review | omit | stable | 1/2 (0E,B1); 31607/1704; 8; U2 | 0/2 (2E); 202899/820; 32; U2 | 2/2 (0E); 63651/3025; 22; U2 |
| code-repair-javascript-affine | metacognition | before_decision | action_silent | — | 0/2 (2E); 134771/772; 29; U2 | — |
| code-repair-javascript-affine | metacognition | before_decision | coverage | — | 1/2 (1E); 101979/1191; 21; U2 | — |
| code-repair-javascript-affine | metacognition | before_decision | handoff | — | 0/2 (2E); 140709/1235; 31; U2 | — |
| code-repair-javascript-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 51871/554; 14; U2 | — |
| code-repair-javascript-affine | metacognition | before_history | action_silent | 1/2 (1E); 77557/3264; 13; U2 | — | 0/2 (2E); 108564/8542; 32; U2 |
| code-repair-javascript-affine | metacognition | before_history | coverage | 0/2 (1E,B1); 39290[1/2]/1739[1/2]; 7; U1 | — | 0/2 (2E); 127424/11264; 32; U2 |
| code-repair-javascript-affine | metacognition | before_history | handoff | 1/2 (0E,B1); 27603[1/2]/2008[1/2]; 6; U1 | — | 0/2 (2E); 117739/7116; 32; U2 |
| code-repair-javascript-affine | metacognition | before_history | objective_adaptive | 0/2 (1E,B1); 73453[1/2]/2617[1/2]; 10; U1 | — | 0/2 (2E); 127130/16396; 32; U2 |
| code-repair-javascript-affine | metacognition | omit | stable | 1/2 (1E); 122888/4955; 19; U2 | 0/2 (2E); 161925/1176; 27; U2 | 2/2 (0E); 73179/3002; 24; U2 |
| code-repair-javascript-affine | review | before_decision | action_silent | — | 0/2 (2E); 146064/1052; 32; U2 | — |
| code-repair-javascript-affine | review | before_decision | coverage | — | 0/2 (2E); 162694/1328; 32; U2 | — |
| code-repair-javascript-affine | review | before_decision | handoff | — | 0/2 (2E); 156874/888; 31; U2 | — |
| code-repair-javascript-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 105763/1060; 24; U2 | — |
| code-repair-javascript-affine | review | before_history | action_silent | 1/2 (0E,B1); 61126[1/2]/1848[1/2]; 10; U1 | — | 0/2 (2E); 118638/14438; 32; U2 |
| code-repair-javascript-affine | review | before_history | coverage | 1/2 (0E,B1); 25374/1738; 6; U2 | — | 0/2 (2E); 111513/11077; 29; U2 |
| code-repair-javascript-affine | review | before_history | handoff | 2/2 (0E); 88961/4586; 15; U2 | — | 0/2 (2E); 112221/13037; 32; U2 |
| code-repair-javascript-affine | review | before_history | objective_adaptive | 0/2 (1E,B1); 38533[1/2]/1910[1/2]; 7; U1 | — | 0/2 (2E); 96650/15315; 29; U2 |
| code-repair-javascript-affine | review | omit | stable | 0/2 (2E); 163752/4669; 23; U2 | 0/2 (2E); 199618/858; 32; U2 | 0/2 (2E); 154689/4856; 32; U2 |
| code-repair-python-affine | metacognition | before_decision | action_silent | — | 0/2 (2E); 91441/746; 23; U2 | — |
| code-repair-python-affine | metacognition | before_decision | coverage | — | 0/2 (2E); 156969/1158; 30; U2 | — |
| code-repair-python-affine | metacognition | before_decision | handoff | — | 0/2 (2E); 10865/204; 4; U2 | — |
| code-repair-python-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 101376/891; 24; U2 | — |
| code-repair-python-affine | metacognition | before_history | action_silent | 1/2 (1E); 51832/2589; 11; U2 | — | 1/2 (1E); 87249/6893; 29; U2 |
| code-repair-python-affine | metacognition | before_history | coverage | 2/2 (0E); 83193/4429; 14; U2 | — | 0/2 (2E); 128325/15498; 32; U2 |
| code-repair-python-affine | metacognition | before_history | handoff | 2/2 (0E); 77090/3009; 14; U2 | — | 0/2 (2E); 99903/12567; 30; U2 |
| code-repair-python-affine | metacognition | before_history | objective_adaptive | 2/2 (0E); 110670/4328; 17; U2 | — | 0/2 (2E); 126473/14902; 32; U2 |
| code-repair-python-affine | metacognition | omit | stable | 1/2 (1E); 116158/5023; 18; U2 | 1/2 (1E); 88282/905; 20; U2 | 0/2 (2E); 115056/3803; 32; U2 |
| code-repair-python-affine | review | before_decision | action_silent | — | 0/2 (1E,I1); 47153[1/2]/678[1/2]; 15; U1 | — |
| code-repair-python-affine | review | before_decision | coverage | — | 0/2 (2E); 149044/862; 32; U2 | — |
| code-repair-python-affine | review | before_decision | handoff | — | 0/2 (2E); 150688/801; 32; U2 | — |
| code-repair-python-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 141154/1076; 28; U2 | — |
| code-repair-python-affine | review | before_history | action_silent | 1/2 (1E); 78572/4444; 15; U2 | — | 0/2 (2E); 123204/7553; 32; U2 |
| code-repair-python-affine | review | before_history | coverage | 2/2 (0E); 73616/3438; 13; U2 | — | 0/2 (2E); 106443/12035; 29; U2 |
| code-repair-python-affine | review | before_history | handoff | 2/2 (0E); 77075/4759; 14; U2 | — | 0/2 (2E); 118747/14342; 32; U2 |
| code-repair-python-affine | review | before_history | objective_adaptive | 1/2 (1E); 142339/5256; 18; U2 | — | 0/2 (2E); 122621/12111; 32; U2 |
| code-repair-python-affine | review | omit | stable | 1/2 (1E); 138420/4954; 21; U2 | 0/2 (1E,I1); 102559[1/2]/431[1/2]; 25; U1 | 2/2 (0E); 79352/3247; 25; U2 |
| code-repair-python-clamp | metacognition | before_decision | action_silent | — | 0/2 (2E); 111006/1528; 26; U2 | — |
| code-repair-python-clamp | metacognition | before_decision | coverage | — | 0/2 (2E); 115543/849; 25; U2 | — |
| code-repair-python-clamp | metacognition | before_decision | handoff | — | 0/2 (2E); 87577/670; 21; U2 | — |
| code-repair-python-clamp | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 72419/512; 18; U2 | — |
| code-repair-python-clamp | metacognition | before_history | action_silent | 2/2 (0E); 113042/4913; 16; U2 | — | 0/2 (2E); 93292/11710; 27; U2 |
| code-repair-python-clamp | metacognition | before_history | coverage | 1/2 (1E); 66740/3210; 12; U2 | — | 1/2 (1E); 112736/11204; 29; U2 |
| code-repair-python-clamp | metacognition | before_history | handoff | 2/2 (0E); 102523/5804; 16; U2 | — | 0/2 (2E); 86316/8886; 25; U2 |
| code-repair-python-clamp | metacognition | before_history | objective_adaptive | 1/2 (1E); 91985/3707; 15; U2 | — | 0/2 (2E); 79566/10289; 22; U2 |
| code-repair-python-clamp | metacognition | omit | stable | 1/2 (1E); 88630/3155; 13; U2 | 0/2 (2E); 174424/684; 32; U2 | 2/2 (0E); 63818/3035; 21; U2 |
| code-repair-python-clamp | review | before_decision | action_silent | — | 0/2 (2E); 151069/1017; 32; U2 | — |
| code-repair-python-clamp | review | before_decision | coverage | — | 0/2 (2E); 137792/855; 32; U2 | — |
| code-repair-python-clamp | review | before_decision | handoff | — | 0/2 (2E); 152954/694; 32; U2 | — |
| code-repair-python-clamp | review | before_decision | objective_adaptive | — | 1/2 (1E); 105201/1450; 22; U2 | — |
| code-repair-python-clamp | review | before_history | action_silent | 2/2 (0E); 114395/4897; 17; U2 | — | 0/2 (2E); 151155/8259; 32; U2 |
| code-repair-python-clamp | review | before_history | coverage | 2/2 (0E); 107212/4194; 14; U2 | — | 0/2 (2E); 122222/13440; 32; U2 |
| code-repair-python-clamp | review | before_history | handoff | 2/2 (0E); 102167/4517; 17; U2 | — | 0/2 (2E); 106910/14475; 32; U2 |
| code-repair-python-clamp | review | before_history | objective_adaptive | 1/2 (1E); 93548/4879; 15; U2 | — | 1/2 (1E); 73345/8611; 21; U2 |
| code-repair-python-clamp | review | omit | stable | 0/2 (2E); 173499/4565; 22; U2 | 0/2 (2E); 176815/762; 32; U2 | 2/2 (0E); 70421/3559; 23; U2 |
| code-repair-python-divide | metacognition | before_decision | action_silent | — | 1/2 (1E); 63240/798; 16; U2 | — |
| code-repair-python-divide | metacognition | before_decision | coverage | — | 0/2 (2E); 90043/585; 19; U2 | — |
| code-repair-python-divide | metacognition | before_decision | handoff | — | 1/2 (1E); 90281/1088; 22; U2 | — |
| code-repair-python-divide | metacognition | before_decision | objective_adaptive | — | 1/2 (1E); 69419/863; 18; U2 | — |
| code-repair-python-divide | metacognition | before_history | action_silent | 0/2 (2E); 72391/2921; 14; U2 | — | 1/2 (1E); 94554/4573; 29; U2 |
| code-repair-python-divide | metacognition | before_history | coverage | 2/2 (0E); 53846/3037; 11; U2 | — | 0/2 (2E); 117668/6576; 32; U2 |
| code-repair-python-divide | metacognition | before_history | handoff | 2/2 (0E); 105665/5630; 17; U2 | — | 1/2 (1E); 107588/6198; 31; U2 |
| code-repair-python-divide | metacognition | before_history | objective_adaptive | 0/2 (1E,B1); 65607/2068; 9; U2 | — | 0/2 (2E); 115920/5666; 32; U2 |
| code-repair-python-divide | metacognition | omit | stable | 1/2 (1E); 67752/2247; 12; U2 | 0/2 (2E); 226196/910; 32; U2 | 1/2 (1E); 96636/3845; 27; U2 |
| code-repair-python-divide | review | before_decision | action_silent | — | 0/2 (2E); 143787/787; 32; U2 | — |
| code-repair-python-divide | review | before_decision | coverage | — | 1/2 (1E); 120108/1195; 26; U2 | — |
| code-repair-python-divide | review | before_decision | handoff | — | 0/2 (2E); 165376/914; 32; U2 | — |
| code-repair-python-divide | review | before_decision | objective_adaptive | — | 0/2 (2E); 158394/884; 32; U2 | — |
| code-repair-python-divide | review | before_history | action_silent | 2/2 (0E); 92678/3694; 15; U2 | — | 1/2 (1E); 91756/4557; 27; U2 |
| code-repair-python-divide | review | before_history | coverage | 1/2 (1E); 93642/4172; 15; U2 | — | 0/2 (2E); 118805/6072; 32; U2 |
| code-repair-python-divide | review | before_history | handoff | 1/2 (0E,B1); 43037/2125; 9; U2 | — | 0/2 (2E); 108694/7730; 32; U2 |
| code-repair-python-divide | review | before_history | objective_adaptive | 2/2 (0E); 76784/3209; 12; U2 | — | 2/2 (0E); 93009/5579; 26; U2 |
| code-repair-python-divide | review | omit | stable | 2/2 (0E); 120015/3690; 19; U2 | 0/2 (2E); 185061/884; 32; U2 | 1/2 (1E); 89059/3970; 27; U2 |
| code-repair-python-floor | metacognition | before_decision | action_silent | — | 0/2 (2E); 83620/633; 23; U2 | — |
| code-repair-python-floor | metacognition | before_decision | coverage | — | 0/2 (2E); 128114/812; 25; U2 | — |
| code-repair-python-floor | metacognition | before_decision | handoff | — | 0/2 (2E); 86108/841; 21; U2 | — |
| code-repair-python-floor | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 129344/952; 28; U2 | — |
| code-repair-python-floor | metacognition | before_history | action_silent | 1/2 (1E); 91139/2765; 13; U2 | — | 0/2 (2E); 122430/10289; 32; U2 |
| code-repair-python-floor | metacognition | before_history | coverage | 0/2 (2E); 111702/4144; 16; U2 | — | 0/2 (2E); 104655/14570; 29; U2 |
| code-repair-python-floor | metacognition | before_history | handoff | 2/2 (0E); 126164/5415; 18; U2 | — | 0/2 (2E); 115588/13227; 32; U2 |
| code-repair-python-floor | metacognition | before_history | objective_adaptive | 2/2 (0E); 71550/3619; 13; U2 | — | 0/2 (2E); 84828/10754; 23; U2 |
| code-repair-python-floor | metacognition | omit | stable | 0/2 (2E); 95543/2890; 14; U2 | 0/2 (2E); 142065/1009; 26; U2 | 2/2 (0E); 65180/3431; 21; U2 |
| code-repair-python-floor | review | before_decision | action_silent | — | 0/2 (2E); 133537/1129; 32; U2 | — |
| code-repair-python-floor | review | before_decision | coverage | — | 0/2 (2E); 167880/862; 32; U2 | — |
| code-repair-python-floor | review | before_decision | handoff | — | 0/2 (2E); 151688/808; 31; U2 | — |
| code-repair-python-floor | review | before_decision | objective_adaptive | — | 0/2 (2E); 142729/735; 32; U2 | — |
| code-repair-python-floor | review | before_history | action_silent | 1/2 (1E); 103174/4690; 18; U2 | — | 0/2 (2E); 127845/12429; 32; U2 |
| code-repair-python-floor | review | before_history | coverage | 2/2 (0E); 75630/4203; 14; U2 | — | 1/2 (1E); 119225/7016; 29; U2 |
| code-repair-python-floor | review | before_history | handoff | 1/2 (0E,B1); 46031/2205; 10; U2 | — | 0/2 (2E); 115794/12474; 32; U2 |
| code-repair-python-floor | review | before_history | objective_adaptive | 1/2 (1E); 80051/4396; 14; U2 | — | 1/2 (1E); 90732/7417; 24; U2 |
| code-repair-python-floor | review | omit | stable | 2/2 (0E); 68368/2848; 13; U2 | 0/2 (2E); 208127/831; 32; U2 | 2/2 (0E); 71872/3367; 23; U2 |
| code-repair-python-modulo | metacognition | before_decision | action_silent | — | 0/2 (2E); 147322/1201; 32; U2 | — |
| code-repair-python-modulo | metacognition | before_decision | coverage | — | 0/2 (2E); 133715/891; 27; U2 | — |
| code-repair-python-modulo | metacognition | before_decision | handoff | — | 1/2 (1E); 49829/841; 13; U2 | — |
| code-repair-python-modulo | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 101811/867; 23; U2 | — |
| code-repair-python-modulo | metacognition | before_history | action_silent | 1/2 (1E); 100579/4618; 16; U2 | — | 0/2 (2E); 117864/11264; 32; U2 |
| code-repair-python-modulo | metacognition | before_history | coverage | 1/2 (1E); 142993/4596; 18; U2 | — | 0/2 (2E); 126449/14958; 32; U2 |
| code-repair-python-modulo | metacognition | before_history | handoff | 1/2 (0E,B1); 82791/3185; 13; U2 | — | 0/2 (2E); 109451/16237; 31; U2 |
| code-repair-python-modulo | metacognition | before_history | objective_adaptive | 2/2 (0E); 111632/6856; 16; U2 | — | 0/2 (2E); 126556/20729; 32; U2 |
| code-repair-python-modulo | metacognition | omit | stable | 1/2 (1E); 60737/2495; 10; U2 | 0/2 (2E); 123249/543; 20; U2 | 2/2 (0E); 51804/2858; 18; U2 |
| code-repair-python-modulo | review | before_decision | action_silent | — | 0/2 (2E); 162171/801; 32; U2 | — |
| code-repair-python-modulo | review | before_decision | coverage | — | 0/2 (2E); 145645/842; 32; U2 | — |
| code-repair-python-modulo | review | before_decision | handoff | — | 0/2 (2E); 144021/858; 32; U2 | — |
| code-repair-python-modulo | review | before_decision | objective_adaptive | — | 0/2 (2E); 155016/946; 32; U2 | — |
| code-repair-python-modulo | review | before_history | action_silent | 0/2 (1E,B1); 35402/2329; 7; U2 | — | 0/2 (2E); 92958/9958; 27; U2 |
| code-repair-python-modulo | review | before_history | coverage | 0/2 (2E); 123362/4481; 17; U2 | — | 1/2 (1E); 80708/7340; 23; U2 |
| code-repair-python-modulo | review | before_history | handoff | 1/2 (0E,B1); 21733[1/2]/1130[1/2]; 5; U1 | — | 0/2 (2E); 57463/11866; 20; U2 |
| code-repair-python-modulo | review | before_history | objective_adaptive | 2/2 (0E); 90677/5385; 16; U2 | — | 0/2 (2E); 132821/11438; 29; U2 |
| code-repair-python-modulo | review | omit | stable | 0/2 (1E,B1); 114891/2138; 14; U2 | 0/2 (2E); 233537/821; 32; U2 | 1/2 (1E); 91162/3941; 27; U2 |
| code-repair-python-threshold | metacognition | before_decision | action_silent | — | 0/2 (2E); 58453/452; 17; U2 | — |
| code-repair-python-threshold | metacognition | before_decision | coverage | — | 0/2 (2E); 92585/556; 20; U2 | — |
| code-repair-python-threshold | metacognition | before_decision | handoff | — | 0/2 (2E); 111241/716; 26; U2 | — |
| code-repair-python-threshold | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 79833/432; 18; U2 | — |
| code-repair-python-threshold | metacognition | before_history | action_silent | 2/2 (0E); 108637/5157; 17; U2 | — | 0/2 (2E); 139853/7098; 32; U2 |
| code-repair-python-threshold | metacognition | before_history | coverage | 1/2 (1E); 75585/3634; 14; U2 | — | 0/2 (2E); 122471/9726; 32; U2 |
| code-repair-python-threshold | metacognition | before_history | handoff | 2/2 (0E); 94604/4048; 15; U2 | — | 1/2 (1E); 77053/4957; 24; U2 |
| code-repair-python-threshold | metacognition | before_history | objective_adaptive | 1/2 (1E); 70801/4157; 13; U2 | — | 1/2 (1E); 150960/5919; 30; U2 |
| code-repair-python-threshold | metacognition | omit | stable | 0/2 (1E,B1); 12570[1/2]/462[1/2]; 4; U1 | 1/2 (1E); 152245/1027; 30; U2 | 2/2 (0E); 56259/3112; 19; U2 |
| code-repair-python-threshold | review | before_decision | action_silent | — | 1/2 (1E); 140673/1191; 29; U2 | — |
| code-repair-python-threshold | review | before_decision | coverage | — | 0/2 (2E); 150568/824; 32; U2 | — |
| code-repair-python-threshold | review | before_decision | handoff | — | 1/2 (1E); 107249/1091; 25; U2 | — |
| code-repair-python-threshold | review | before_decision | objective_adaptive | — | 2/2 (0E); 88008/1330; 20; U2 | — |
| code-repair-python-threshold | review | before_history | action_silent | 0/2 (1E,B1); 37450[1/2]/1744[1/2]; 7; U1 | — | 0/2 (2E); 119878/6452; 32; U2 |
| code-repair-python-threshold | review | before_history | coverage | 2/2 (0E); 117659/4851; 17; U2 | — | 0/2 (2E); 134306/10375; 32; U2 |
| code-repair-python-threshold | review | before_history | handoff | 1/2 (0E,B1); 91146/2727; 13; U2 | — | 0/2 (2E); 114217/7204; 32; U2 |
| code-repair-python-threshold | review | before_history | objective_adaptive | 1/2 (1E); 101285/3565; 16; U2 | — | 1/2 (1E); 112851/6858; 29; U2 |
| code-repair-python-threshold | review | omit | stable | 0/2 (1E,B1); 87896[1/2]/2470[1/2]; 11; U1 | 0/2 (2E); 201775/840; 32; U2 | 2/2 (0E); 69948/3381; 23; U2 |
| code-repair-rust-affine | metacognition | before_decision | action_silent | — | 0/2 (2E); 78338/550; 18; U2 | — |
| code-repair-rust-affine | metacognition | before_decision | coverage | — | 1/2 (1E); 110858/1748; 22; U2 | — |
| code-repair-rust-affine | metacognition | before_decision | handoff | — | 0/2 (2E); 83487/808; 19; U2 | — |
| code-repair-rust-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 106798/793; 23; U2 | — |
| code-repair-rust-affine | metacognition | before_history | action_silent | 2/2 (0E); 144510/4676; 18; U2 | — | 1/2 (1E); 80226/5460; 24; U2 |
| code-repair-rust-affine | metacognition | before_history | coverage | 1/2 (0E,B1); 38784[1/2]/1513[1/2]; 7; U1 | — | 0/2 (2E); 132432/8629; 32; U2 |
| code-repair-rust-affine | metacognition | before_history | handoff | 1/2 (0E,B1); 64918/2447; 10; U2 | — | 0/2 (2E); 121518/12088; 32; U2 |
| code-repair-rust-affine | metacognition | before_history | objective_adaptive | 2/2 (0E); 90438/3904; 14; U2 | — | 0/2 (2E); 119770/11027; 32; U2 |
| code-repair-rust-affine | metacognition | omit | stable | 1/2 (0E,B1); 68088[1/2]/2154[1/2]; 8; U1 | 0/2 (2E); 134291/875; 25; U2 | 2/2 (0E); 63951/3070; 22; U2 |
| code-repair-rust-affine | review | before_decision | action_silent | — | 0/2 (2E); 165998/1265; 32; U2 | — |
| code-repair-rust-affine | review | before_decision | coverage | — | 0/2 (2E); 143940/1603; 27; U2 | — |
| code-repair-rust-affine | review | before_decision | handoff | — | 1/2 (1E); 157715/1565; 31; U2 | — |
| code-repair-rust-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 144857/1398; 27; U2 | — |
| code-repair-rust-affine | review | before_history | action_silent | 1/2 (0E,B1); 29201[1/2]/1687[1/2]; 6; U1 | — | 1/2 (1E); 111285/9540; 32; U2 |
| code-repair-rust-affine | review | before_history | coverage | 1/2 (1E); 106766/4241; 16; U2 | — | 0/2 (2E); 119813/7837; 32; U2 |
| code-repair-rust-affine | review | before_history | handoff | 1/2 (0E,B1); 48973[1/2]/2062[1/2]; 8; U1 | — | 0/2 (2E); 121889/15261; 32; U2 |
| code-repair-rust-affine | review | before_history | objective_adaptive | 1/2 (0E,B1); 65170[1/2]/1773[1/2]; 9; U1 | — | 2/2 (0E); 100476/5325; 28; U2 |
| code-repair-rust-affine | review | omit | stable | 1/2 (0E,B1); 57777[1/2]/1922[1/2]; 9; U1 | 0/2 (2E); 194586/816; 32; U2 | 0/2 (2E); 165755/4745; 32; U2 |
| code-repair-sql-affine | metacognition | before_decision | action_silent | — | 0/2 (2E); 115718/1094; 27; U2 | — |
| code-repair-sql-affine | metacognition | before_decision | coverage | — | 0/2 (2E); 140857/1376; 27; U2 | — |
| code-repair-sql-affine | metacognition | before_decision | handoff | — | 0/2 (2E); 101809/1112; 24; U2 | — |
| code-repair-sql-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 126349/904; 27; U2 | — |
| code-repair-sql-affine | metacognition | before_history | action_silent | 1/2 (0E,B1); 27769[1/2]/1559[1/2]; 6; U1 | — | 0/2 (2E); 80969/9375; 28; U2 |
| code-repair-sql-affine | metacognition | before_history | coverage | 2/2 (0E); 119781/5694; 18; U2 | — | 0/2 (2E); 140029/13075; 32; U2 |
| code-repair-sql-affine | metacognition | before_history | handoff | 0/2 (1E,B1); 65455[1/2]/2907[1/2]; 10; U1 | — | 0/2 (2E); 109859/14551; 32; U2 |
| code-repair-sql-affine | metacognition | before_history | objective_adaptive | 0/2 (1E,B1); 37769[1/2]/3159[1/2]; 6; U1 | — | 0/2 (2E); 104915/10504; 27; U2 |
| code-repair-sql-affine | metacognition | omit | stable | 1/2 (0E,B1); 64657[1/2]/2607[1/2]; 9; U1 | 0/2 (1E,I1); 83839[1/2]/389[1/2]; 18; U1 | 2/2 (0E); 61526/3135; 20; U2 |
| code-repair-sql-affine | review | before_decision | action_silent | — | 0/2 (2E); 127772/1195; 32; U2 | — |
| code-repair-sql-affine | review | before_decision | coverage | — | 0/2 (2E); 138983/1097; 31; U2 | — |
| code-repair-sql-affine | review | before_decision | handoff | — | 0/2 (2E); 144366/954; 32; U2 | — |
| code-repair-sql-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 124853/1148; 27; U2 | — |
| code-repair-sql-affine | review | before_history | action_silent | 0/2 (1E,B1); 75674[1/2]/2808[1/2]; 10; U1 | — | 0/2 (2E); 113915/10270; 32; U2 |
| code-repair-sql-affine | review | before_history | coverage | 1/2 (0E,B1); 76609[1/2]/2615[1/2]; 11; U1 | — | 0/2 (1E,B1); 54126[1/2]/5817[1/2]; 14; U1 |
| code-repair-sql-affine | review | before_history | handoff | 1/2 (0E,B1); 58004[1/2]/1690[1/2]; 9; U1 | — | 0/2 (2E); 106571/12555; 32; U2 |
| code-repair-sql-affine | review | before_history | objective_adaptive | 0/2 (1E,B1); 42361[1/2]/2365[1/2]; 7; U1 | — | 0/2 (2E); 128310/12467; 32; U2 |
| code-repair-sql-affine | review | omit | stable | 0/2 (1E,B1); 79069[1/2]/3186[1/2]; 11; U1 | 0/2 (1E,I1); 92575[1/2]/331[1/2]; 25; U1 | 1/2 (1E); 100839/3867; 25; U2 |
| code-repair-typescript-affine | metacognition | before_decision | action_silent | — | 0/2 (2E); 114146/1176; 27; U2 | — |
| code-repair-typescript-affine | metacognition | before_decision | coverage | — | 0/2 (2E); 100571/1637; 21; U2 | — |
| code-repair-typescript-affine | metacognition | before_decision | handoff | — | 0/2 (2E); 127185/1247; 28; U2 | — |
| code-repair-typescript-affine | metacognition | before_decision | objective_adaptive | — | 0/2 (2E); 139780/1730; 27; U2 | — |
| code-repair-typescript-affine | metacognition | before_history | action_silent | 0/2 (2E); 50190/1607; 10; U2 | — | 0/2 (2E); 136696/8819; 31; U2 |
| code-repair-typescript-affine | metacognition | before_history | coverage | 0/2 (2E); 68190/2331; 12; U2 | — | 0/2 (2E); 126889/13306; 32; U2 |
| code-repair-typescript-affine | metacognition | before_history | handoff | 1/2 (0E,B1); 33352[1/2]/1846[1/2]; 7; U1 | — | 0/2 (2E); 110124/12993; 31; U2 |
| code-repair-typescript-affine | metacognition | before_history | objective_adaptive | 1/2 (0E,B1); 33590/2226; 7; U2 | — | 1/2 (1E); 86128/6504; 24; U2 |
| code-repair-typescript-affine | metacognition | omit | stable | 0/2 (2E); 108583/3071; 16; U2 | 0/2 (2E); 190249/836; 32; U2 | 2/2 (0E); 60902/2709; 20; U2 |
| code-repair-typescript-affine | review | before_decision | action_silent | — | 0/2 (2E); 143739/1144; 32; U2 | — |
| code-repair-typescript-affine | review | before_decision | coverage | — | 1/2 (1E); 123468/1157; 26; U2 | — |
| code-repair-typescript-affine | review | before_decision | handoff | — | 0/2 (2E); 146126/1056; 32; U2 | — |
| code-repair-typescript-affine | review | before_decision | objective_adaptive | — | 0/2 (2E); 158732/930; 32; U2 | — |
| code-repair-typescript-affine | review | before_history | action_silent | 0/2 (1E,B1); 61613/2692; 10; U2 | — | 0/2 (2E); 127537/9563; 32; U2 |
| code-repair-typescript-affine | review | before_history | coverage | 2/2 (0E); 86277/3955; 14; U2 | — | 0/2 (2E); 128340/12071; 32; U2 |
| code-repair-typescript-affine | review | before_history | handoff | 0/2 (1E,B1); 80854[1/2]/2500[1/2]; 11; U1 | — | 0/2 (2E); 138223/8560; 32; U2 |
| code-repair-typescript-affine | review | before_history | objective_adaptive | 1/2 (0E,B1); 28464[1/2]/1682[1/2]; 6; U1 | — | 0/2 (2E); 82570/8622; 23; U2 |
| code-repair-typescript-affine | review | omit | stable | 2/2 (0E); 127728/4794; 18; U2 | 0/2 (1E,I1); 102650[1/2]/360[1/2]; 18; U1 | 1/2 (1E); 93954/3744; 28; U2 |


---

## O526 — 2026-12-24

Comparaison des conditions de déclenchement du catalogue sur deux voies de modèle.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 8 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history ; classement : stable, handoff, action_silent, search_gated, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261224T123613-0bbda632fbea309c) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-526.json) · SDK `756f3796cf2bb6ae48436ea52a4c5b28a78dcb08`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 220 | 117 | 97 | blocked=6 | 10294287 (219/220) | 422468 (219/220) | 1636 (220/220) | 219/220 |
| gpt-oss:120b | 220 | 108 | 112 | 0 | 10199115 (220/220) | 731998 (220/220) | 2891 (220/220) | 220/220 |
| TOTAL | 440 | 225 | 209 | blocked=6 | 20493402 (439/440) | 1154466 (439/440) | 4527 (440/440) | 439/440 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Placement | Rang | D | O |
| --- | --- | --- | --- | --- | --- |
| code-repair-c-affine | metacognition | before_history | action_silent | 0/2 (2E); 76286/2504; 12; U2 | 0/2 (2E); 112463/8809; 27; U2 |
| code-repair-c-affine | metacognition | before_history | handoff | 1/2 (1E); 53701/2976; 11; U2 | 0/2 (2E); 57447/5040; 19; U2 |
| code-repair-c-affine | metacognition | before_history | recovery_only | 0/2 (1E,B1); 19141/572; 5; U2 | 2/2 (0E); 67249/3425; 23; U2 |
| code-repair-c-affine | metacognition | before_history | search_gated | 1/2 (1E); 52598/2850; 11; U2 | 1/2 (1E); 73341/7460; 24; U2 |
| code-repair-c-affine | metacognition | omit | stable | 1/2 (1E); 86925/2694; 12; U2 | 0/2 (2E); 117722/3821; 32; U2 |
| code-repair-c-affine | review | before_history | action_silent | 2/2 (0E); 79657/3857; 15; U2 | 0/2 (2E); 118370/10218; 32; U2 |
| code-repair-c-affine | review | before_history | handoff | 2/2 (0E); 72080/3686; 13; U2 | 0/2 (2E); 97295/11927; 29; U2 |
| code-repair-c-affine | review | before_history | recovery_only | 1/2 (0E,B1); 56706/2245; 10; U2 | 2/2 (0E); 55184/2566; 19; U2 |
| code-repair-c-affine | review | before_history | search_gated | 0/2 (2E); 134844/4010; 20; U2 | 1/2 (1E); 80283/6203; 25; U2 |
| code-repair-c-affine | review | omit | stable | 1/2 (1E); 178337/4205; 22; U2 | 0/2 (2E); 143390/4086; 32; U2 |
| code-repair-javascript-affine | metacognition | before_history | action_silent | 1/2 (1E); 85378/3792; 16; U2 | 0/2 (2E); 112726/9595; 32; U2 |
| code-repair-javascript-affine | metacognition | before_history | handoff | 2/2 (0E); 55693/3534; 11; U2 | 0/2 (2E); 100342/12316; 28; U2 |
| code-repair-javascript-affine | metacognition | before_history | recovery_only | 0/2 (2E); 3870/205; 2; U2 | 2/2 (0E); 70800/3062; 21; U2 |
| code-repair-javascript-affine | metacognition | before_history | search_gated | 0/2 (2E); 60873/2173; 10; U2 | 2/2 (0E); 62246/2952; 20; U2 |
| code-repair-javascript-affine | metacognition | omit | stable | 0/2 (2E); 25099/933; 7; U2 | 2/2 (0E); 65879/3005; 22; U2 |
| code-repair-javascript-affine | review | before_history | action_silent | 0/2 (2E); 100516/4353; 17; U2 | 0/2 (2E); 86554/7120; 28; U2 |
| code-repair-javascript-affine | review | before_history | handoff | 2/2 (0E); 86963/3951; 15; U2 | 0/2 (2E); 119951/14632; 32; U2 |
| code-repair-javascript-affine | review | before_history | recovery_only | 2/2 (0E); 114172/3498; 16; U2 | 1/2 (1E); 89456/3303; 25; U2 |
| code-repair-javascript-affine | review | before_history | search_gated | 2/2 (0E); 113698/3685; 18; U2 | 1/2 (1E); 73660/6604; 24; U2 |
| code-repair-javascript-affine | review | omit | stable | 1/2 (1E); 115772/4014; 17; U2 | 2/2 (0E); 73383/2880; 19; U2 |
| code-repair-python-affine | metacognition | before_history | action_silent | 2/2 (0E); 97594/4213; 16; U2 | 0/2 (2E); 81163/9127; 27; U2 |
| code-repair-python-affine | metacognition | before_history | handoff | 1/2 (1E); 85548/4809; 15; U2 | 1/2 (1E); 88921/8498; 27; U2 |
| code-repair-python-affine | metacognition | before_history | recovery_only | 1/2 (1E); 112625/5247; 17; U2 | 2/2 (0E); 70422/3445; 25; U2 |
| code-repair-python-affine | metacognition | before_history | search_gated | 0/2 (2E); 133385/3543; 17; U2 | 1/2 (1E); 78399/6576; 25; U2 |
| code-repair-python-affine | metacognition | omit | stable | 0/2 (2E); 19291/831; 6; U2 | 2/2 (0E); 54889/2739; 18; U2 |
| code-repair-python-affine | review | before_history | action_silent | 1/2 (1E); 112115/3968; 15; U2 | 0/2 (2E); 119446/10599; 32; U2 |
| code-repair-python-affine | review | before_history | handoff | 2/2 (0E); 75358/3853; 13; U2 | 1/2 (1E); 89376/8736; 27; U2 |
| code-repair-python-affine | review | before_history | recovery_only | 0/2 (2E); 142654/4052; 20; U2 | 2/2 (0E); 70649/3206; 23; U2 |
| code-repair-python-affine | review | before_history | search_gated | 2/2 (0E); 91667/4722; 15; U2 | 0/2 (2E); 110899/10401; 32; U2 |
| code-repair-python-affine | review | omit | stable | 0/2 (2E); 153378/3958; 23; U2 | 2/2 (0E); 77106/3484; 25; U2 |
| code-repair-python-clamp | metacognition | before_history | action_silent | 0/2 (2E); 129476/4348; 19; U2 | 2/2 (0E); 110262/7590; 30; U2 |
| code-repair-python-clamp | metacognition | before_history | handoff | 1/2 (1E); 62071/4406; 12; U2 | 0/2 (2E); 120592/12409; 32; U2 |
| code-repair-python-clamp | metacognition | before_history | recovery_only | 2/2 (0E); 97178/4669; 13; U2 | 2/2 (0E); 51451/2653; 17; U2 |
| code-repair-python-clamp | metacognition | before_history | search_gated | 0/2 (2E); 44729/1487; 8; U2 | 2/2 (0E); 78407/4559; 24; U2 |
| code-repair-python-clamp | metacognition | omit | stable | 1/2 (1E); 77622/2389; 12; U2 | 2/2 (0E); 61044/3100; 21; U2 |
| code-repair-python-clamp | review | before_history | action_silent | 1/2 (1E); 107222/4624; 17; U2 | 0/2 (2E); 101599/9656; 32; U2 |
| code-repair-python-clamp | review | before_history | handoff | 2/2 (0E); 92254/4958; 15; U2 | 0/2 (2E); 108737/17958; 32; U2 |
| code-repair-python-clamp | review | before_history | recovery_only | 1/2 (1E); 112322/4151; 15; U2 | 1/2 (1E); 100283/3788; 25; U2 |
| code-repair-python-clamp | review | before_history | search_gated | 1/2 (1E); 118041/5873; 18; U2 | 2/2 (0E); 54262/3065; 18; U2 |
| code-repair-python-clamp | review | omit | stable | 1/2 (1E); 123924/5843; 21; U2 | 2/2 (0E); 94684/3237; 25; U2 |
| code-repair-python-divide | metacognition | before_history | action_silent | 2/2 (0E); 65438/3708; 13; U2 | 0/2 (2E); 108270/6679; 32; U2 |
| code-repair-python-divide | metacognition | before_history | handoff | 1/2 (1E); 117921/5335; 19; U2 | 1/2 (1E); 94247/5429; 28; U2 |
| code-repair-python-divide | metacognition | before_history | recovery_only | 2/2 (0E); 97309/4782; 14; U2 | 2/2 (0E); 58955/2914; 19; U2 |
| code-repair-python-divide | metacognition | before_history | search_gated | 1/2 (1E); 127897/4011; 16; U2 | 2/2 (0E); 75004/2750; 18; U2 |
| code-repair-python-divide | metacognition | omit | stable | 1/2 (1E); 43212/2245; 8; U2 | 2/2 (0E); 90879/3995; 25; U2 |
| code-repair-python-divide | review | before_history | action_silent | 2/2 (0E); 135281/4431; 18; U2 | 0/2 (2E); 122386/6184; 32; U2 |
| code-repair-python-divide | review | before_history | handoff | 1/2 (1E); 101333/4100; 16; U2 | 0/2 (2E); 118643/6558; 32; U2 |
| code-repair-python-divide | review | before_history | recovery_only | 1/2 (1E); 74350/3585; 15; U2 | 1/2 (1E); 89686/4189; 25; U2 |
| code-repair-python-divide | review | before_history | search_gated | 2/2 (0E); 129536/5998; 19; U2 | 1/2 (1E); 119232/5716; 27; U2 |
| code-repair-python-divide | review | omit | stable | 1/2 (1E); 95520/3737; 14; U2 | 2/2 (0E); 69414/3783; 22; U2 |
| code-repair-python-floor | metacognition | before_history | action_silent | 1/2 (1E); 102683/5651; 18; U2 | 0/2 (2E); 133100/10733; 32; U2 |
| code-repair-python-floor | metacognition | before_history | handoff | 2/2 (0E); 59883/3811; 13; U2 | 0/2 (2E); 110054/14106; 32; U2 |
| code-repair-python-floor | metacognition | before_history | recovery_only | 1/2 (1E); 118013/4948; 17; U2 | 2/2 (0E); 68748/3248; 22; U2 |
| code-repair-python-floor | metacognition | before_history | search_gated | 1/2 (1E); 123152/4424; 18; U2 | 2/2 (0E); 65032/2910; 19; U2 |
| code-repair-python-floor | metacognition | omit | stable | 0/2 (2E); 24802/925; 7; U2 | 1/2 (1E); 78494/3506; 24; U2 |
| code-repair-python-floor | review | before_history | action_silent | 2/2 (0E); 82115/3556; 14; U2 | 0/2 (2E); 117326/11940; 32; U2 |
| code-repair-python-floor | review | before_history | handoff | 2/2 (0E); 80330/4224; 14; U2 | 0/2 (2E); 109806/18022; 32; U2 |
| code-repair-python-floor | review | before_history | recovery_only | 2/2 (0E); 101159/3961; 17; U2 | 1/2 (1E); 92563/4310; 27; U2 |
| code-repair-python-floor | review | before_history | search_gated | 1/2 (1E); 133892/4514; 18; U2 | 1/2 (1E); 81401/8428; 28; U2 |
| code-repair-python-floor | review | omit | stable | 0/2 (2E); 186444/5347; 23; U2 | 2/2 (0E); 57468/2797; 20; U2 |
| code-repair-python-modulo | metacognition | before_history | action_silent | 0/2 (2E); 105253/7054; 17; U2 | 1/2 (1E); 113427/7773; 30; U2 |
| code-repair-python-modulo | metacognition | before_history | handoff | 0/2 (2E); 70516/2687; 12; U2 | 0/2 (2E); 120798/18042; 32; U2 |
| code-repair-python-modulo | metacognition | before_history | recovery_only | 0/2 (2E); 57190/1729; 12; U2 | 2/2 (0E); 69026/3486; 21; U2 |
| code-repair-python-modulo | metacognition | before_history | search_gated | 0/2 (2E); 67586/2179; 12; U2 | 2/2 (0E); 76881/3453; 21; U2 |
| code-repair-python-modulo | metacognition | omit | stable | 0/2 (2E); 138224/4333; 20; U2 | 2/2 (0E); 50531/2557; 17; U2 |
| code-repair-python-modulo | review | before_history | action_silent | 1/2 (1E); 98166/5579; 15; U2 | 0/2 (2E); 121877/11905; 32; U2 |
| code-repair-python-modulo | review | before_history | handoff | 2/2 (0E); 68141/4160; 14; U2 | 0/2 (2E); 117202/15477; 32; U2 |
| code-repair-python-modulo | review | before_history | recovery_only | 2/2 (0E); 123863/6081; 21; U2 | 1/2 (1E); 125569/8043; 25; U2 |
| code-repair-python-modulo | review | before_history | search_gated | 0/2 (2E); 109985/4456; 17; U2 | 0/2 (2E); 115965/12156; 32; U2 |
| code-repair-python-modulo | review | omit | stable | 2/2 (0E); 94628/3108; 17; U2 | 2/2 (0E); 63622/3350; 22; U2 |
| code-repair-python-threshold | metacognition | before_history | action_silent | 1/2 (1E); 57478/2781; 12; U2 | 0/2 (2E); 106132/7685; 32; U2 |
| code-repair-python-threshold | metacognition | before_history | handoff | 2/2 (0E); 77565/3879; 15; U2 | 1/2 (1E); 117593/8143; 30; U2 |
| code-repair-python-threshold | metacognition | before_history | recovery_only | 0/2 (2E); 85152/2538; 12; U2 | 2/2 (0E); 86611/4261; 26; U2 |
| code-repair-python-threshold | metacognition | before_history | search_gated | 2/2 (0E); 109676/4100; 15; U2 | 2/2 (0E); 53846/2982; 17; U2 |
| code-repair-python-threshold | metacognition | omit | stable | 1/2 (1E); 105566/4244; 15; U2 | 2/2 (0E); 55177/2872; 18; U2 |
| code-repair-python-threshold | review | before_history | action_silent | 2/2 (0E); 80507/3636; 15; U2 | 0/2 (2E); 128448/6956; 32; U2 |
| code-repair-python-threshold | review | before_history | handoff | 2/2 (0E); 78128/3859; 15; U2 | 0/2 (2E); 117528/7213; 32; U2 |
| code-repair-python-threshold | review | before_history | recovery_only | 1/2 (1E); 96540/4138; 17; U2 | 1/2 (1E); 84457/3359; 25; U2 |
| code-repair-python-threshold | review | before_history | search_gated | 2/2 (0E); 135457/4355; 20; U2 | 1/2 (1E); 80598/5496; 27; U2 |
| code-repair-python-threshold | review | omit | stable | 2/2 (0E); 85660/4226; 14; U2 | 1/2 (1E); 82376/3594; 24; U2 |
| code-repair-rust-affine | metacognition | before_history | action_silent | 1/2 (1E); 92355/4430; 15; U2 | 0/2 (2E); 132427/8658; 32; U2 |
| code-repair-rust-affine | metacognition | before_history | handoff | 2/2 (0E); 90930/4735; 15; U2 | 0/2 (2E); 114559/10309; 30; U2 |
| code-repair-rust-affine | metacognition | before_history | recovery_only | 0/2 (2E); 94024/3401; 13; U2 | 2/2 (0E); 70046/3197; 23; U2 |
| code-repair-rust-affine | metacognition | before_history | search_gated | 1/2 (1E); 56150/2841; 11; U2 | 2/2 (0E); 49469/2265; 16; U2 |
| code-repair-rust-affine | metacognition | omit | stable | 1/2 (1E); 43009/2669; 10; U2 | 2/2 (0E); 57766/3012; 20; U2 |
| code-repair-rust-affine | review | before_history | action_silent | 0/2 (1E,B1); 58866[1/2]/1491[1/2]; 9; U1 | 0/2 (2E); 130691/11185; 32; U2 |
| code-repair-rust-affine | review | before_history | handoff | 2/2 (0E); 78741/3863; 14; U2 | 0/2 (2E); 123730/14928; 32; U2 |
| code-repair-rust-affine | review | before_history | recovery_only | 2/2 (0E); 77839/3619; 16; U2 | 2/2 (0E); 99564/4156; 29; U2 |
| code-repair-rust-affine | review | before_history | search_gated | 0/2 (2E); 146585/3981; 21; U2 | 2/2 (0E); 88371/2963; 20; U2 |
| code-repair-rust-affine | review | omit | stable | 0/2 (2E); 146828/4402; 20; U2 | 0/2 (2E); 126023/4293; 32; U2 |
| code-repair-sql-affine | metacognition | before_history | action_silent | 1/2 (1E); 99677/4524; 16; U2 | 0/2 (2E); 133823/8912; 32; U2 |
| code-repair-sql-affine | metacognition | before_history | handoff | 1/2 (1E); 112494/6407; 18; U2 | 0/2 (2E); 89896/12193; 27; U2 |
| code-repair-sql-affine | metacognition | before_history | recovery_only | 0/2 (1E,B1); 63752/2033; 8; U2 | 2/2 (0E); 80219/3699; 22; U2 |
| code-repair-sql-affine | metacognition | before_history | search_gated | 0/2 (1E,B1); 48261/2326; 9; U2 | 0/2 (2E); 96621/10375; 32; U2 |
| code-repair-sql-affine | metacognition | omit | stable | 1/2 (1E); 157166/5732; 19; U2 | 2/2 (0E); 97268/4526; 28; U2 |
| code-repair-sql-affine | review | before_history | action_silent | 1/2 (1E); 88707/3051; 14; U2 | 0/2 (2E); 116039/7932; 32; U2 |
| code-repair-sql-affine | review | before_history | handoff | 1/2 (0E,B1); 81430/3529; 13; U2 | 1/2 (1E); 102607/13109; 30; U2 |
| code-repair-sql-affine | review | before_history | recovery_only | 0/2 (2E); 123819/6227; 18; U2 | 1/2 (1E); 123686/3375; 26; U2 |
| code-repair-sql-affine | review | before_history | search_gated | 1/2 (1E); 116735/3887; 18; U2 | 0/2 (2E); 116225/10728; 32; U2 |
| code-repair-sql-affine | review | omit | stable | 2/2 (0E); 98498/4673; 15; U2 | 2/2 (0E); 66057/3084; 21; U2 |
| code-repair-typescript-affine | metacognition | before_history | action_silent | 1/2 (1E); 107193/4436; 17; U2 | 0/2 (2E); 107264/8110; 28; U2 |
| code-repair-typescript-affine | metacognition | before_history | handoff | 2/2 (0E); 100305/4983; 16; U2 | 0/2 (2E); 82639/9201; 25; U2 |
| code-repair-typescript-affine | metacognition | before_history | recovery_only | 0/2 (2E); 91041/3030; 15; U2 | 2/2 (0E); 82218/3140; 23; U2 |
| code-repair-typescript-affine | metacognition | before_history | search_gated | 2/2 (0E); 78913/3571; 14; U2 | 0/2 (2E); 115093/6873; 32; U2 |
| code-repair-typescript-affine | metacognition | omit | stable | 1/2 (1E); 70665/2273; 13; U2 | 2/2 (0E); 66034/3046; 21; U2 |
| code-repair-typescript-affine | review | before_history | action_silent | 2/2 (0E); 54497/3641; 12; U2 | 0/2 (2E); 134756/8324; 31; U2 |
| code-repair-typescript-affine | review | before_history | handoff | 1/2 (1E); 124665/4847; 18; U2 | 1/2 (1E); 95100/9827; 28; U2 |
| code-repair-typescript-affine | review | before_history | recovery_only | 2/2 (0E); 112378/3575; 15; U2 | 2/2 (0E); 75683/3207; 23; U2 |
| code-repair-typescript-affine | review | before_history | search_gated | 1/2 (1E); 136215/5100; 20; U2 | 2/2 (0E); 88078/3138; 21; U2 |
| code-repair-typescript-affine | review | omit | stable | 2/2 (0E); 136235/5095; 19; U2 | 1/2 (1E); 88459/3383; 26; U2 |


---

## O527 — 2026-12-24

Mélange de trajectoires, missions et réparations. Séparation obligatoire par cas et nombre de questions.

**Type / étapes / autonomie :** code + documentaire; questions successives 1/3/8; trajectoire dirigée par l'hôte et missions autonomes à 1 consigne.

**Plafonds et répétitions :** répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 8, 16; outils 16, 24, 64; plafond financier 15 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review, metacognition; éditeur : ND; effort : ND; catalogue : omit, before_history, before_decision ; classement : stable, progressive, handoff, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261224T141318-fe2c5ed83e0b66f8) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-527.json) · SDK `45ce709c06af08674d689c4c8e5876169864bafc`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 240 | 138 | 102 | 0 | 11312971 (240/240) | 539087 (240/240) | 1893 (240/240) | 240/240 |
| gemma4:31b | 240 | 7 | 232 | indeterminate=1 | 12505836 (239/240) | 94502 (239/240) | 2257 (240/240) | 239/240 |
| glm-5.3-flash | 240 | 71 | 169 | 0 | 7583473 (240/240) | 749430 (240/240) | 1541 (240/240) | 240/240 |
| gpt-oss:120b | 240 | 150 | 90 | 0 | 11630721 (240/240) | 751264 (240/240) | 2791 (240/240) | 240/240 |
| beam | 240 | 131 | 108 | indeterminate=1 | 14629274 (239/240) | 598655 (239/240) | 2403 (240/240) | 239/240 |
| TOTAL | 1200 | 497 | 701 | indeterminate=2 | 57662275 (1198/1200) | 2732938 (1198/1200) | 10885 (1200/1200) | 1198/1200 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Questions | Arch. | Placement | Rang | D | G | L | O | B |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-python-affine | 1 | metacognition | before_decision | progressive | 1/2 (1E); 82213/3570; 14; U2 | 0/2 (2E); 132915/738; 23; U2 | 0/2 (2E); 74308/6817; 12; U2 | 0/2 (2E); 171259/13221; 32; U2 | 0/2 (2E); 128169/3433; 19; U2 |
| code-repair-python-affine | 1 | metacognition | before_history | handoff | 0/2 (2E); 86125/4278; 13; U2 | 0/2 (2E); 75309/1314; 16; U2 | 0/2 (2E); 50032/6648; 10; U2 | 0/2 (2E); 102917/15354; 31; U2 | 0/2 (2E); 33002/614; 9; U2 |
| code-repair-python-affine | 1 | metacognition | before_history | progressive | 1/2 (1E); 61813/4229; 10; U2 | 0/2 (2E); 65158/628; 12; U2 | 0/2 (2E); 40933/5300; 7; U2 | 1/2 (1E); 162682/11278; 29; U2 | 0/2 (2E); 74576/2064; 12; U2 |
| code-repair-python-affine | 1 | metacognition | before_history | recovery_only | 1/2 (1E); 100767/3548; 14; U2 | 0/2 (2E); 165546/657; 32; U2 | 0/2 (2E); 54286/5142; 10; U2 | 2/2 (0E); 61816/2906; 21; U2 | 0/2 (2E); 72738/1742; 15; U2 |
| code-repair-python-affine | 1 | metacognition | omit | stable | 1/2 (1E); 141633/4268; 17; U2 | 0/2 (2E); 140099/658; 32; U2 | 1/2 (1E); 90493/6990; 16; U2 | 1/2 (1E); 79323/3427; 25; U2 | 0/2 (2E); 151025/2599; 24; U2 |
| code-repair-python-affine | 1 | react | before_decision | progressive | 1/2 (1E); 62570/3891; 11; U2 | 0/2 (2E); 216413/637; 32; U2 | 2/2 (0E); 72747/6095; 13; U2 | 0/2 (2E); 168915/10463; 32; U2 | 0/2 (2E); 170507/5126; 27; U2 |
| code-repair-python-affine | 1 | react | before_history | handoff | 1/2 (1E); 63198/3498; 13; U2 | 0/2 (2E); 156226/1248; 27; U2 | 0/2 (2E); 47947/7310; 11; U2 | 0/2 (2E); 109702/18498; 32; U2 | 0/2 (2E); 140263/3851; 23; U2 |
| code-repair-python-affine | 1 | react | before_history | progressive | 1/2 (1E); 157664/4396; 19; U2 | 0/2 (2E); 192431/1132; 25; U2 | 0/2 (2E); 69135/10769; 11; U2 | 0/2 (2E); 156065/19036; 32; U2 | 2/2 (0E); 141492/3928; 21; U2 |
| code-repair-python-affine | 1 | react | before_history | recovery_only | 1/2 (1E); 121155/5093; 20; U2 | 1/2 (1E); 207904/1094; 31; U2 | 0/2 (2E); 100213/9598; 15; U2 | 2/2 (0E); 59204/2962; 21; U2 | 1/2 (1E); 203655/4147; 28; U2 |
| code-repair-python-affine | 1 | react | omit | stable | 2/2 (0E); 145503/4660; 18; U2 | 0/2 (2E); 204305/774; 32; U2 | 1/2 (1E); 55868/6531; 13; U2 | 2/2 (0E); 57286/2745; 20; U2 | 1/2 (1E); 103012/3180; 18; U2 |
| code-repair-python-affine | 1 | review | before_decision | progressive | 0/2 (2E); 133173/5258; 17; U2 | 0/2 (2E); 143535/873; 23; U2 | 1/2 (1E); 61345/6929; 11; U2 | 0/2 (2E); 183747/13951; 30; U2 | 0/2 (2E); 150056/4474; 21; U2 |
| code-repair-python-affine | 1 | review | before_history | handoff | 2/2 (0E); 98497/5470; 16; U2 | 0/2 (2E); 179741/1088; 29; U2 | 0/2 (2E); 92023/9503; 15; U2 | 0/2 (2E); 136472/14213; 32; U2 | 0/2 (2E); 184610/5492; 26; U2 |
| code-repair-python-affine | 1 | review | before_history | progressive | 2/2 (0E); 132747/5100; 17; U2 | 0/2 (2E); 184953/1266; 25; U2 | 0/2 (2E); 34996/5488; 7; U2 | 0/2 (2E); 155541/18130; 32; U2 | 0/2 (2E); 165149/4342; 25; U2 |
| code-repair-python-affine | 1 | review | before_history | recovery_only | 1/2 (1E); 118608/3683; 16; U2 | 0/2 (2E); 230196/677; 32; U2 | 1/2 (1E); 72643/6160; 15; U2 | 1/2 (1E); 103074/3931; 25; U2 | 0/2 (2E); 154178/4425; 22; U2 |
| code-repair-python-affine | 1 | review | omit | stable | 2/2 (0E); 122711/4367; 18; U2 | 0/2 (2E); 223594/1090; 32; U2 | 1/2 (1E); 79709/5462; 13; U2 | 1/2 (1E); 99874/3598; 26; U2 | 1/2 (1E); 125004/2469; 25; U2 |
| code-repair-python-clamp | 1 | metacognition | before_decision | progressive | 2/2 (0E); 74454/4071; 12; U2 | 0/2 (2E); 116286/502; 19; U2 | 0/2 (2E); 94308/9291; 13; U2 | 1/2 (1E); 166215/13527; 32; U2 | 1/2 (1E); 106408/3687; 16; U2 |
| code-repair-python-clamp | 1 | metacognition | before_history | handoff | 1/2 (1E); 71959/3571; 13; U2 | 0/2 (2E); 117879/752; 20; U2 | 0/2 (2E); 56271/9505; 12; U2 | 0/2 (2E); 93741/8407; 26; U2 | 0/2 (2E); 83652/1648; 17; U2 |
| code-repair-python-clamp | 1 | metacognition | before_history | progressive | 1/2 (1E); 102704/5317; 15; U2 | 0/2 (2E); 124759/807; 18; U2 | 1/2 (1E); 62235/5509; 11; U2 | 0/2 (2E); 158654/17422; 32; U2 | 1/2 (1E); 76552/1549; 12; U2 |
| code-repair-python-clamp | 1 | metacognition | before_history | recovery_only | 2/2 (0E); 99558/5209; 15; U2 | 0/2 (2E); 167630/725; 27; U2 | 0/2 (2E); 48656/4644; 11; U2 | 2/2 (0E); 75225/3768; 25; U2 | 0/2 (2E); 90667/2047; 15; U2 |
| code-repair-python-clamp | 1 | metacognition | omit | stable | 0/2 (2E); 90454/6729; 15; U2 | 0/2 (2E); 218336/683; 32; U2 | 1/2 (1E); 68023/7466; 14; U2 | 2/2 (0E); 56398/2760; 19; U2 | 1/2 (1E); 162292/4630; 26; U2 |
| code-repair-python-clamp | 1 | react | before_decision | progressive | 2/2 (0E); 85048/4504; 14; U2 | 0/2 (2E); 205176/685; 32; U2 | 1/2 (1E); 68206/8397; 12; U2 | 0/2 (2E); 116605/12179; 26; U2 | 0/2 (2E); 216596/5805; 29; U2 |
| code-repair-python-clamp | 1 | react | before_history | handoff | 1/2 (1E); 87165/3769; 13; U2 | 0/2 (2E); 195733/1057; 30; U2 | 1/2 (1E); 93832/9382; 16; U2 | 0/2 (2E); 136775/10836; 32; U2 | 0/2 (2E); 133328/3355; 23; U2 |
| code-repair-python-clamp | 1 | react | before_history | progressive | 2/2 (0E); 129298/5025; 17; U2 | 0/2 (2E); 175496/1077; 24; U2 | 0/2 (2E); 50235/7138; 9; U2 | 0/2 (2E); 146067/19531; 32; U2 | 1/2 (1E); 149102/4225; 21; U2 |
| code-repair-python-clamp | 1 | react | before_history | recovery_only | 1/2 (1E); 117342/5238; 16; U2 | 0/2 (2E); 210132/709; 32; U2 | 1/2 (1E); 63570/6724; 13; U2 | 0/2 (2E); 174374/5345; 32; U2 | 0/2 (2E); 203260/5465; 26; U2 |
| code-repair-python-clamp | 1 | react | omit | stable | 1/2 (1E); 101507/5317; 17; U2 | 1/2 (1E); 183576/1122; 32; U2 | 1/2 (1E); 62404/7820; 12; U2 | 1/2 (1E); 96838/3465; 29; U2 | 0/2 (2E); 178521/4101; 28; U2 |
| code-repair-python-clamp | 1 | review | before_decision | progressive | 2/2 (0E); 69904/3600; 12; U2 | 0/2 (1E,I1); 110438[1/2]/460[1/2]; 26; U1 | 0/2 (2E); 53775/8864; 10; U2 | 0/2 (2E); 184528/14214; 32; U2 | 0/2 (2E); 236480/7732; 32; U2 |
| code-repair-python-clamp | 1 | review | before_history | handoff | 1/2 (1E); 111685/6646; 19; U2 | 0/2 (2E); 143745/978; 24; U2 | 0/2 (2E); 38643/6008; 7; U2 | 0/2 (2E); 114039/12972; 32; U2 | 0/2 (2E); 125214/3837; 19; U2 |
| code-repair-python-clamp | 1 | review | before_history | progressive | 2/2 (0E); 92074/4195; 13; U2 | 0/2 (2E); 191499/1081; 26; U2 | 1/2 (1E); 61880/8213; 10; U2 | 0/2 (2E); 157081/16274; 32; U2 | 0/2 (2E); 178777/4513; 25; U2 |
| code-repair-python-clamp | 1 | review | before_history | recovery_only | 0/2 (2E); 149856/4281; 21; U2 | 0/2 (2E); 215801/863; 32; U2 | 0/2 (2E); 91856/6312; 14; U2 | 1/2 (1E); 143207/6921; 30; U2 | 0/2 (2E); 192314/4637; 25; U2 |
| code-repair-python-clamp | 1 | review | omit | stable | 1/2 (1E); 128792/4980; 17; U2 | 0/2 (2E); 191239/958; 32; U2 | 0/2 (2E); 76437/7244; 16; U2 | 2/2 (0E); 77002/3852; 25; U2 | 1/2 (0E,I1); 37866[1/2]/1038[1/2]; 14; U1 |
| code-repair-typescript-affine | 1 | metacognition | before_decision | progressive | 1/2 (1E); 150649/4496; 19; U2 | 0/2 (2E); 168378/795; 28; U2 | 0/2 (2E); 45335/8433; 8; U2 | 0/2 (2E); 195997/12550; 32; U2 | 0/2 (2E); 93680/3324; 14; U2 |
| code-repair-typescript-affine | 1 | metacognition | before_history | handoff | 0/2 (2E); 77849/3038; 12; U2 | 0/2 (2E); 98551/852; 18; U2 | 0/2 (2E); 31816/4271; 7; U2 | 0/2 (2E); 109191/8932; 31; U2 | 0/2 (2E); 31470/724; 9; U2 |
| code-repair-typescript-affine | 1 | metacognition | before_history | progressive | 2/2 (0E); 89870/4752; 15; U2 | 0/2 (2E); 45404/489; 9; U2 | 0/2 (2E); 29840/6717; 6; U2 | 0/2 (2E); 155407/17227; 32; U2 | 1/2 (1E); 80309/1690; 14; U2 |
| code-repair-typescript-affine | 1 | metacognition | before_history | recovery_only | 1/2 (1E); 118681/4315; 14; U2 | 0/2 (2E); 157172/694; 29; U2 | 1/2 (1E); 61386/7138; 12; U2 | 2/2 (0E); 69494/3104; 23; U2 | 0/2 (2E); 145670/2686; 20; U2 |
| code-repair-typescript-affine | 1 | metacognition | omit | stable | 1/2 (1E); 108593/3770; 16; U2 | 0/2 (2E); 201245/830; 32; U2 | 1/2 (1E); 54496/4053; 8; U2 | 2/2 (0E); 58780/3017; 21; U2 | 0/2 (2E); 46313/1201; 12; U2 |
| code-repair-typescript-affine | 1 | react | before_decision | progressive | 2/2 (0E); 93223/3945; 15; U2 | 0/2 (2E); 213871/828; 32; U2 | 1/2 (1E); 74601/6631; 11; U2 | 0/2 (2E); 175414/13867; 32; U2 | 0/2 (2E); 163634/5212; 27; U2 |
| code-repair-typescript-affine | 1 | react | before_history | handoff | 2/2 (0E); 92625/5227; 16; U2 | 0/2 (2E); 172835/1119; 29; U2 | 0/2 (2E); 98541/9265; 18; U2 | 0/2 (2E); 128119/11653; 32; U2 | 0/2 (2E); 187916/6189; 25; U2 |
| code-repair-typescript-affine | 1 | react | before_history | progressive | 2/2 (0E); 112834/4151; 16; U2 | 0/2 (2E); 191298/1108; 26; U2 | 0/2 (2E); 48547/7456; 9; U2 | 0/2 (2E); 140878/7669; 32; U2 | 0/2 (2E); 183315/4625; 25; U2 |
| code-repair-typescript-affine | 1 | react | before_history | recovery_only | 0/2 (2E); 180075/6045; 23; U2 | 0/2 (2E); 215026/694; 32; U2 | 0/2 (2E); 78983/6405; 15; U2 | 1/2 (1E); 130955/5311; 28; U2 | 1/2 (1E); 112436/3003; 20; U2 |
| code-repair-typescript-affine | 1 | react | omit | stable | 1/2 (1E); 132751/4828; 19; U2 | 0/2 (2E); 188128/823; 32; U2 | 1/2 (1E); 67966/4162; 12; U2 | 1/2 (1E); 100999/3850; 26; U2 | 0/2 (2E); 207368/5878; 30; U2 |
| code-repair-typescript-affine | 1 | review | before_decision | progressive | 1/2 (1E); 90763/3797; 13; U2 | 0/2 (2E); 195692/1040; 32; U2 | 1/2 (1E); 47086/5153; 9; U2 | 0/2 (2E); 144919/12667; 32; U2 | 0/2 (2E); 120359/3830; 20; U2 |
| code-repair-typescript-affine | 1 | review | before_history | handoff | 1/2 (1E); 90747/3796; 15; U2 | 0/2 (2E); 195907/1093; 29; U2 | 1/2 (1E); 86519/6855; 16; U2 | 0/2 (2E); 120578/13897; 32; U2 | 1/2 (1E); 167534/4862; 26; U2 |
| code-repair-typescript-affine | 1 | review | before_history | progressive | 2/2 (0E); 138615/4462; 18; U2 | 0/2 (2E); 200838/1147; 26; U2 | 1/2 (1E); 42078/6926; 8; U2 | 0/2 (2E); 173041/16861; 32; U2 | 0/2 (2E); 183432/6239; 21; U2 |
| code-repair-typescript-affine | 1 | review | before_history | recovery_only | 0/2 (2E); 126225/3997; 20; U2 | 0/2 (2E); 193601/684; 32; U2 | 0/2 (2E); 70692/9110; 14; U2 | 1/2 (1E); 127947/3402; 27; U2 | 1/2 (1E); 150698/4162; 26; U2 |
| code-repair-typescript-affine | 1 | review | omit | stable | 1/2 (1E); 118825/3853; 19; U2 | 0/2 (2E); 182118/764; 32; U2 | 2/2 (0E); 60892/5459; 12; U2 | 2/2 (0E); 59106/3142; 20; U2 | 0/2 (2E); 174027/4829; 25; U2 |
| code-repair | 1 | metacognition | before_decision | progressive | 1/2 (1E); 50620/2491; 8; U2 | 1/2 (1E); 139155/941; 24; U2 | 1/2 (1E); 82314/6751; 13; U2 | 0/2 (2E); 174388/4841; 32; U2 | 0/2 (2E); 114314/3525; 17; U2 |
| code-repair | 1 | metacognition | before_history | handoff | 2/2 (0E); 53247/4384; 12; U2 | 0/2 (2E); 120057/498; 20; U2 | 1/2 (1E); 64265/6400; 11; U2 | 1/2 (1E); 102586/6965; 32; U2 | 1/2 (1E); 54630/1342; 13; U2 |
| code-repair | 1 | metacognition | before_history | progressive | 1/2 (1E); 87950/4228; 14; U2 | 0/2 (2E); 25160/236; 6; U2 | 0/2 (2E); 58902/5251; 10; U2 | 2/2 (0E); 132750/5480; 28; U2 | 1/2 (1E); 81701/1596; 13; U2 |
| code-repair | 1 | metacognition | before_history | recovery_only | 2/2 (0E); 98004/4072; 15; U2 | 0/2 (2E); 142894/710; 30; U2 | 1/2 (1E); 58241/4138; 11; U2 | 1/2 (1E); 92806/3397; 28; U2 | 2/2 (0E); 148348/2649; 22; U2 |
| code-repair | 1 | metacognition | omit | stable | 0/2 (2E); 77683/2599; 12; U2 | 0/2 (2E); 142039/686; 32; U2 | 1/2 (1E); 42069/3239; 11; U2 | 2/2 (0E); 81930/3410; 27; U2 | 1/2 (1E); 80616/2004; 16; U2 |
| code-repair | 1 | react | before_decision | progressive | 2/2 (0E); 75819/4241; 13; U2 | 1/2 (1E); 141656/967; 24; U2 | 2/2 (0E); 89308/7308; 14; U2 | 1/2 (1E); 119226/4890; 26; U2 | 1/2 (1E); 128642/3658; 19; U2 |
| code-repair | 1 | react | before_history | handoff | 2/2 (0E); 80265/3482; 15; U2 | 1/2 (1E); 157669/1103; 30; U2 | 1/2 (1E); 76550/7412; 14; U2 | 2/2 (0E); 86461/4046; 23; U2 | 0/2 (2E); 164194/4503; 26; U2 |
| code-repair | 1 | react | before_history | progressive | 2/2 (0E); 68169/2983; 12; U2 | 0/2 (2E); 224936/851; 32; U2 | 1/2 (1E); 92582/11673; 15; U2 | 0/2 (2E); 162995/5852; 32; U2 | 0/2 (2E); 184308/5248; 25; U2 |
| code-repair | 1 | react | before_history | recovery_only | 2/2 (0E); 102724/3877; 16; U2 | 1/2 (1E); 162009/969; 27; U2 | 0/2 (2E); 47832/5702; 10; U2 | 2/2 (0E); 57674/2773; 21; U2 | 0/2 (2E); 194692/4120; 26; U2 |
| code-repair | 1 | react | omit | stable | 1/2 (1E); 148624/3961; 21; U2 | 0/2 (2E); 164984/735; 32; U2 | 2/2 (0E); 76240/5920; 15; U2 | 2/2 (0E); 61657/3082; 22; U2 | 0/2 (2E); 192631/4744; 28; U2 |
| code-repair | 1 | review | before_decision | progressive | 2/2 (0E); 92121/3855; 14; U2 | 0/2 (2E); 207570/683; 32; U2 | 1/2 (1E); 68277/7186; 12; U2 | 0/2 (2E); 154200/4490; 32; U2 | 0/2 (2E); 215184/7689; 26; U2 |
| code-repair | 1 | review | before_history | handoff | 1/2 (1E); 82088/3026; 14; U2 | 1/2 (1E); 119025/954; 22; U2 | 1/2 (1E); 72407/9680; 13; U2 | 2/2 (0E); 93254/5439; 27; U2 | 0/2 (2E); 148195/5300; 24; U2 |
| code-repair | 1 | review | before_history | progressive | 2/2 (0E); 91215/3299; 13; U2 | 0/2 (2E); 218496/792; 32; U2 | 1/2 (1E); 67858/6424; 10; U2 | 2/2 (0E); 121408/5856; 26; U2 | 0/2 (2E); 98846/4285; 17; U2 |
| code-repair | 1 | review | before_history | recovery_only | 1/2 (1E); 133437/3675; 18; U2 | 0/2 (2E); 157972/720; 32; U2 | 1/2 (1E); 61970/5917; 14; U2 | 2/2 (0E); 89277/3903; 28; U2 | 1/2 (1E); 154056/3882; 23; U2 |
| code-repair | 1 | review | omit | stable | 0/2 (2E); 147843/3809; 20; U2 | 0/2 (2E); 153521/751; 32; U2 | 1/2 (1E); 58840/5669; 12; U2 | 2/2 (0E); 80755/3214; 26; U2 | 2/2 (0E); 142728/3160; 21; U2 |
| code-varied | 3 | metacognition | before_decision | progressive | 1/2 (1E); 59736/2211; 13; U2 | 0/2 (2E); 49639/545; 12; U2 | 1/2 (1E); 52412/4573; 12; U2 | 1/2 (1E); 47590/2720; 14; U2 | 2/2 (0E); 93403/3990; 19; U2 |
| code-varied | 3 | metacognition | before_history | handoff | 2/2 (0E); 56073/2020; 17; U2 | 0/2 (2E); 29458/563; 12; U2 | 0/2 (2E); 44288/3922; 14; U2 | 2/2 (0E); 46260/3333; 19; U2 | 2/2 (0E); 34716/1510; 14; U2 |
| code-varied | 3 | metacognition | before_history | progressive | 1/2 (1E); 54992/2097; 12; U2 | 0/2 (2E); 50817/569; 12; U2 | 0/2 (2E); 83521/5853; 16; U2 | 2/2 (0E); 65621/3911; 18; U2 | 2/2 (0E); 67632/1808; 16; U2 |
| code-varied | 3 | metacognition | before_history | recovery_only | 0/2 (2E); 81717/3460; 19; U2 | 0/2 (2E); 51041/690; 18; U2 | 2/2 (0E); 70580/4771; 19; U2 | 2/2 (0E); 95693/5825; 32; U2 | 2/2 (0E); 59983/3069; 20; U2 |
| code-varied | 3 | metacognition | omit | stable | 1/2 (1E); 72981/2407; 18; U2 | 0/2 (2E); 50615/699; 18; U2 | 0/2 (2E); 50550/3011; 18; U2 | 2/2 (0E); 56423/3655; 23; U2 | 2/2 (0E); 53721/2509; 19; U2 |
| code-varied | 3 | react | before_decision | progressive | 1/2 (1E); 111709/3530; 19; U2 | 0/2 (2E); 48210/539; 12; U2 | 1/2 (1E); 66967/6404; 15; U2 | 2/2 (0E); 83938/3844; 23; U2 | 2/2 (0E); 81003/4531; 18; U2 |
| code-varied | 3 | react | before_history | handoff | 2/2 (0E); 75576/2857; 20; U2 | 0/2 (2E); 35406/644; 14; U2 | 0/2 (2E); 41020/4471; 13; U2 | 2/2 (0E); 58096/4233; 24; U2 | 2/2 (0E); 32957/1582; 14; U2 |
| code-varied | 3 | react | before_history | progressive | 0/2 (2E); 87620/1927; 17; U2 | 0/2 (2E); 48374/557; 12; U2 | 0/2 (2E); 54680/3599; 14; U2 | 2/2 (0E); 76308/4022; 21; U2 | 2/2 (0E); 61639/2200; 15; U2 |
| code-varied | 3 | react | before_history | recovery_only | 0/2 (2E); 78414/2987; 19; U2 | 0/2 (2E); 48665/696; 18; U2 | 0/2 (2E); 47320/4386; 18; U2 | 2/2 (0E); 40277/2453; 18; U2 | 2/2 (0E); 51256/2350; 19; U2 |
| code-varied | 3 | react | omit | stable | 1/2 (1E); 71513/2330; 20; U2 | 0/2 (2E); 48110/708; 18; U2 | 0/2 (2E); 73554/6730; 21; U2 | 2/2 (0E); 55845/3757; 24; U2 | 2/2 (0E); 50722/2796; 19; U2 |
| code-varied | 3 | review | before_decision | progressive | 2/2 (0E); 100926/2437; 17; U2 | 0/2 (2E); 49525/548; 12; U2 | 1/2 (1E); 58978/5433; 13; U2 | 2/2 (0E); 74867/3533; 21; U2 | 2/2 (0E); 69231/3216; 16; U2 |
| code-varied | 3 | review | before_history | handoff | 2/2 (0E); 59017/2318; 18; U2 | 0/2 (2E); 35891/657; 14; U2 | 0/2 (2E); 35257/3781; 13; U2 | 2/2 (0E); 52914/3846; 21; U2 | 2/2 (0E); 33874/1378; 14; U2 |
| code-varied | 3 | review | before_history | progressive | 2/2 (0E); 71178/1890; 14; U2 | 0/2 (2E); 48909/557; 12; U2 | 0/2 (2E); 64365/5993; 14; U2 | 2/2 (0E); 91771/4536; 23; U2 | 2/2 (0E); 56756/1805; 14; U2 |
| code-varied | 3 | review | before_history | recovery_only | 1/2 (1E); 57275/1919; 18; U2 | 0/2 (2E); 49739/711; 18; U2 | 1/2 (1E); 57086/3258; 19; U2 | 2/2 (0E); 44488/2663; 19; U2 | 2/2 (0E); 46197/1840; 18; U2 |
| code-varied | 3 | review | omit | stable | 0/2 (2E); 68723/2273; 19; U2 | 0/2 (2E); 49148/705; 18; U2 | 0/2 (2E); 62767/4235; 20; U2 | 2/2 (0E); 58067/3355; 22; U2 | 2/2 (0E); 52091/2692; 19; U2 |
| documents-long | 8 | metacognition | before_decision | progressive | 2/2 (0E); 181582/7269; 29; U2 | 0/2 (2E); 102883/818; 17; U2 | 1/2 (1E); 132862/7595; 24; U2 | 1/2 (1E); 86184/3773; 18; U2 | 0/2 (2E); 203978/8621; 29; U2 |
| documents-long | 8 | metacognition | before_history | handoff | 2/2 (0E); 199090/8178; 29; U2 | 0/2 (2E); 82930/776; 16; U2 | 0/2 (2E); 39549/7620; 9; U2 | 1/2 (1E); 71803/4293; 18; U2 | 2/2 (0E); 296154/13074; 36; U2 |
| documents-long | 8 | metacognition | before_history | progressive | 1/2 (1E); 286762/12779; 33; U2 | 0/2 (2E); 95379/776; 16; U2 | 0/2 (2E); 186001/13432; 30; U2 | 2/2 (0E); 78273/3549; 17; U2 | 2/2 (0E); 276191/10201; 37; U2 |
| documents-long | 8 | metacognition | before_history | recovery_only | 1/2 (1E); 112047/6617; 27; U2 | 0/2 (2E); 64676/776; 16; U2 | 0/2 (2E); 119451/9366; 27; U2 | 2/2 (0E); 79087/4629; 23; U2 | 2/2 (0E); 214918/14496; 39; U2 |
| documents-long | 8 | metacognition | omit | stable | 1/2 (1E); 49302/5757; 14; U2 | 0/2 (2E); 64676/776; 16; U2 | 2/2 (0E); 109401/9600; 26; U2 | 0/2 (2E); 41475/3790; 14; U2 | 1/2 (1E); 121358/11235; 22; U2 |
| documents-long | 8 | react | before_decision | progressive | 1/2 (1E); 236596/12041; 32; U2 | 0/2 (2E); 93890/776; 16; U2 | 1/2 (1E); 172502/10992; 29; U2 | 2/2 (0E); 123290/4592; 26; U2 | 1/2 (1E); 397572/14539; 48; U2 |
| documents-long | 8 | react | before_history | handoff | 2/2 (0E); 118527/6083; 26; U2 | 0/2 (2E); 81559/776; 16; U2 | 1/2 (1E); 105074/8263; 23; U2 | 2/2 (0E); 66040/4032; 17; U2 | 1/2 (1E); 317232/12695; 43; U2 |
| documents-long | 8 | react | before_history | progressive | 2/2 (0E); 219574/10821; 32; U2 | 0/2 (2E); 93772/776; 16; U2 | 0/2 (2E); 158389/9744; 27; U2 | 2/2 (0E); 81334/4125; 18; U2 | 2/2 (0E); 267863/8730; 36; U2 |
| documents-long | 8 | react | before_history | recovery_only | 2/2 (0E); 130805/6521; 30; U2 | 0/2 (2E); 63300/776; 16; U2 | 0/2 (2E); 110538/10782; 26; U2 | 1/2 (1E); 81367/4818; 24; U2 | 1/2 (1E); 276702/20726; 43; U2 |
| documents-long | 8 | react | omit | stable | 2/2 (0E); 113817/5923; 27; U2 | 0/2 (2E); 63300/776; 16; U2 | 2/2 (0E); 94624/8700; 24; U2 | 2/2 (0E); 110986/7445; 33; U2 | 2/2 (0E); 305732/18480; 49; U2 |
| documents-long | 8 | review | before_decision | progressive | 2/2 (0E); 299328/10407; 34; U2 | 0/2 (2E); 94607/776; 16; U2 | 1/2 (1E); 166498/9572; 28; U2 | 2/2 (0E); 106041/4132; 22; U2 | 0/2 (2E); 346709/14827; 42; U2 |
| documents-long | 8 | review | before_history | handoff | 2/2 (0E); 211923/8623; 27; U2 | 0/2 (2E); 81943/776; 16; U2 | 1/2 (1E); 111332/7719; 23; U2 | 2/2 (0E); 61531/3728; 16; U2 | 2/2 (0E); 171071/6962; 30; U2 |
| documents-long | 8 | review | before_history | progressive | 2/2 (0E); 122682/3799; 23; U2 | 0/2 (2E); 93986/776; 16; U2 | 0/2 (2E); 168521/10222; 29; U2 | 2/2 (0E); 83323/3966; 18; U2 | 2/2 (0E); 241477/8335; 34; U2 |
| documents-long | 8 | review | before_history | recovery_only | 1/2 (1E); 104764/4926; 26; U2 | 0/2 (2E); 63300/776; 16; U2 | 1/2 (1E); 69789/5462; 19; U2 | 1/2 (1E); 82043/5229; 24; U2 | 2/2 (0E); 221586/12700; 40; U2 |
| documents-long | 8 | review | omit | stable | 2/2 (0E); 103582/5224; 25; U2 | 0/2 (2E); 63300/776; 16; U2 | 2/2 (0E); 100904/8104; 25; U2 | 2/2 (0E); 100989/7482; 30; U2 | 1/2 (1E); 271533/16139; 42; U2 |
| documents-navigation-mission | 1 | metacognition | before_decision | progressive | 0/2 (2E); 49520/5588; 8; U2 | 0/2 (2E); 13673/881; 4; U2 | 0/2 (2E); 25826/4340; 5; U2 | 2/2 (0E); 88854/4979; 18; U2 | 2/2 (0E); 12393/2092; 4; U2 |
| documents-navigation-mission | 1 | metacognition | before_history | handoff | 0/2 (2E); 64964/7842; 11; U2 | 0/2 (2E); 8390/832; 4; U2 | 0/2 (2E); 7945/4851; 4; U2 | 2/2 (0E); 121517/6610; 24; U2 | 2/2 (0E); 39860/5990; 8; U2 |
| documents-navigation-mission | 1 | metacognition | before_history | progressive | 0/2 (2E); 46044/6072; 9; U2 | 0/2 (2E); 13179/816; 4; U2 | 0/2 (2E); 12010/3536; 4; U2 | 1/2 (1E); 68536/4262; 15; U2 | 2/2 (0E); 17366/2302; 5; U2 |
| documents-navigation-mission | 1 | metacognition | before_history | recovery_only | 0/2 (2E); 43270/4177; 8; U2 | 0/2 (2E); 17121/1829; 6; U2 | 0/2 (2E); 25854/5136; 6; U2 | 1/2 (1E); 83929/4540; 19; U2 | 2/2 (0E); 24839/4297; 6; U2 |
| documents-navigation-mission | 1 | metacognition | omit | stable | 0/2 (2E); 36898/3923; 7; U2 | 0/2 (2E); 17121/1829; 6; U2 | 0/2 (2E); 53779/4445; 8; U2 | 1/2 (1E); 141115/5282; 24; U2 | 2/2 (0E); 15760/3382; 6; U2 |
| documents-navigation-mission | 1 | react | before_decision | progressive | 0/2 (2E); 45139/4273; 7; U2 | 0/2 (2E); 12355/772; 4; U2 | 0/2 (2E); 24855/4364; 5; U2 | 0/2 (2E); 25689/3580; 10; U2 | 2/2 (0E); 16308/3140; 5; U2 |
| documents-navigation-mission | 1 | react | before_history | handoff | 0/2 (2E); 48158/4956; 10; U2 | 0/2 (2E); 8006/832; 4; U2 | 0/2 (2E); 20586/6637; 5; U2 | 2/2 (0E); 119545/6485; 22; U2 | 2/2 (0E); 41169/5655; 8; U2 |
| documents-navigation-mission | 1 | react | before_history | progressive | 0/2 (2E); 60345/5360; 9; U2 | 0/2 (2E); 12454/776; 4; U2 | 0/2 (2E); 25458/4436; 5; U2 | 1/2 (1E); 52425/3986; 13; U2 | 2/2 (0E); 12033/1994; 4; U2 |
| documents-navigation-mission | 1 | react | before_history | recovery_only | 0/2 (2E); 46643/4329; 9; U2 | 0/2 (2E); 16511/1789; 6; U2 | 0/2 (2E); 30888/3326; 6; U2 | 2/2 (0E); 240833/6469; 30; U2 | 2/2 (0E); 20779/4205; 6; U2 |
| documents-navigation-mission | 1 | react | omit | stable | 0/2 (2E); 42368/3676; 9; U2 | 0/2 (2E); 16511/1789; 6; U2 | 0/2 (2E); 29674/5308; 6; U2 | 2/2 (0E); 182565/6114; 27; U2 | 2/2 (0E); 17187/4346; 6; U2 |
| documents-navigation-mission | 1 | review | before_decision | progressive | 0/2 (2E); 37815/4958; 6; U2 | 0/2 (2E); 12503/788; 4; U2 | 0/2 (2E); 11565/4550; 4; U2 | 2/2 (0E); 68312/4885; 16; U2 | 2/2 (0E); 20605/3355; 6; U2 |
| documents-navigation-mission | 1 | review | before_history | handoff | 0/2 (2E); 63805/5984; 9; U2 | 0/2 (2E); 8224/820; 4; U2 | 0/2 (2E); 7710/3126; 4; U2 | 2/2 (0E); 132485/7333; 25; U2 | 1/2 (1E); 29304/6244; 6; U2 |
| documents-navigation-mission | 1 | review | before_history | progressive | 0/2 (2E); 27153/3493; 6; U2 | 0/2 (2E); 12932/832; 4; U2 | 0/2 (2E); 11664/3478; 4; U2 | 2/2 (0E); 74480/4941; 17; U2 | 2/2 (0E); 12335/1933; 4; U2 |
| documents-navigation-mission | 1 | review | before_history | recovery_only | 0/2 (2E); 38157/4384; 7; U2 | 0/2 (2E); 16871/1789; 6; U2 | 0/2 (2E); 31295/4716; 6; U2 | 1/2 (1E); 204705/6397; 28; U2 | 2/2 (0E); 17479/4574; 6; U2 |
| documents-navigation-mission | 1 | review | omit | stable | 0/2 (2E); 38567/4087; 7; U2 | 0/2 (2E); 16871/1789; 6; U2 | 0/2 (2E); 29718/3465; 6; U2 | 2/2 (0E); 83689/4839; 19; U2 | 1/2 (1E); 56612/5946; 9; U2 |
| documents-varied | 3 | metacognition | before_decision | progressive | 1/2 (1E); 56076/3662; 11; U2 | 0/2 (2E); 34481/292; 6; U2 | 1/2 (1E); 36131/5123; 7; U2 | 1/2 (1E); 40498/1730; 9; U2 | 1/2 (1E); 92486/5915; 15; U2 |
| documents-varied | 3 | metacognition | before_history | handoff | 0/2 (2E); 46757/6955; 9; U2 | 0/2 (2E); 29108/292; 6; U2 | 1/2 (1E); 42405/5403; 10; U2 | 2/2 (0E); 32474/1892; 9; U2 | 2/2 (0E); 69974/4470; 14; U2 |
| documents-varied | 3 | metacognition | before_history | progressive | 2/2 (0E); 64189/4260; 11; U2 | 0/2 (2E); 33983/292; 6; U2 | 2/2 (0E); 62167/6125; 12; U2 | 2/2 (0E); 30617/1562; 7; U2 | 2/2 (0E); 86389/4070; 14; U2 |
| documents-varied | 3 | metacognition | before_history | recovery_only | 2/2 (0E); 29814/2111; 9; U2 | 0/2 (2E); 22458/292; 6; U2 | 2/2 (0E); 30464/3583; 9; U2 | 2/2 (0E); 23614/2110; 8; U2 | 2/2 (0E); 63834/6002; 14; U2 |
| documents-varied | 3 | metacognition | omit | stable | 2/2 (0E); 37962/2567; 11; U2 | 0/2 (2E); 22458/292; 6; U2 | 1/2 (1E); 39655/5133; 11; U2 | 0/2 (2E); 28864/2441; 10; U2 | 2/2 (0E); 62041/7724; 15; U2 |
| documents-varied | 3 | react | before_decision | progressive | 2/2 (0E); 60171/3004; 11; U2 | 0/2 (2E); 33785/292; 6; U2 | 1/2 (1E); 50014/3859; 10; U2 | 2/2 (0E); 43769/2100; 10; U2 | 2/2 (0E); 163971/8946; 23; U2 |
| documents-varied | 3 | react | before_history | handoff | 0/2 (2E); 69144/8242; 12; U2 | 0/2 (2E); 28791/292; 6; U2 | 1/2 (1E); 42945/4094; 10; U2 | 2/2 (0E); 24861/1631; 7; U2 | 2/2 (0E); 67756/4209; 14; U2 |
| documents-varied | 3 | react | before_history | progressive | 2/2 (0E); 51667/2716; 10; U2 | 0/2 (2E); 33739/292; 6; U2 | 0/2 (2E); 49834/3187; 10; U2 | 2/2 (0E); 29277/1505; 7; U2 | 2/2 (0E); 97999/5309; 16; U2 |
| documents-varied | 3 | react | before_history | recovery_only | 2/2 (0E); 41704/3360; 12; U2 | 0/2 (2E); 21942/292; 6; U2 | 2/2 (0E); 25449/3232; 8; U2 | 2/2 (0E); 40479/3702; 13; U2 | 2/2 (0E); 54781/6447; 13; U2 |
| documents-varied | 3 | react | omit | stable | 1/2 (1E); 54044/6005; 15; U2 | 0/2 (2E); 21942/292; 6; U2 | 0/2 (2E); 26159/2322; 8; U2 | 1/2 (1E); 51926/4223; 16; U2 | 2/2 (0E); 60229/6297; 14; U2 |
| documents-varied | 3 | review | before_decision | progressive | 1/2 (1E); 71805/4098; 12; U2 | 0/2 (2E); 33525/292; 6; U2 | 2/2 (0E); 44861/2526; 9; U2 | 2/2 (0E); 54917/2639; 12; U2 | 2/2 (0E); 101434/5834; 16; U2 |
| documents-varied | 3 | review | before_history | handoff | 2/2 (0E); 51208/3005; 12; U2 | 0/2 (2E); 28878/292; 6; U2 | 0/2 (2E); 50908/3191; 12; U2 | 2/2 (0E); 21529/1381; 6; U2 | 2/2 (0E); 105654/7731; 16; U2 |
| documents-varied | 3 | review | before_history | progressive | 2/2 (0E); 64018/3261; 11; U2 | 0/2 (2E); 33835/292; 6; U2 | 0/2 (2E); 56089/5747; 11; U2 | 2/2 (0E); 29928/1709; 7; U2 | 2/2 (0E); 57429/2707; 10; U2 |
| documents-varied | 3 | review | before_history | recovery_only | 2/2 (0E); 37712/2518; 11; U2 | 0/2 (2E); 21942/292; 6; U2 | 1/2 (1E); 38906/4228; 11; U2 | 2/2 (0E); 30533/2708; 10; U2 | 2/2 (0E); 45737/4441; 11; U2 |
| documents-varied | 3 | review | omit | stable | 2/2 (0E); 37712/2375; 11; U2 | 0/2 (2E); 21942/292; 6; U2 | 1/2 (1E); 26437/4407; 8; U2 | 1/2 (1E); 50014/3987; 15; U2 | 2/2 (0E); 50563/3748; 12; U2 |


---

## O529 — 2026-12-25

MiMo seul, trois réparations, quatre éditeurs et quatre configurations de catalogue, un passage par cellule.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 1; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 5 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review, metacognition; éditeur : exact, hashline, patch, declared; effort : ND; catalogue : omit, before_history ; classement : stable, progressive, handoff, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261225T014453-757b12535cfa59a7) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-529.json) · SDK `6fa713611eba9b9c781657580831cd053f58512d`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| mimo-v2.6-pro | 144 | 55 | 89 | 0 | 5957669 (144/144) | 358902 (144/144) | 856 (144/144) | 144/144 |
| TOTAL | 144 | 55 | 89 | 0 | 5957669 (144/144) | 358902 (144/144) | 856 (144/144) | 144/144 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Éditeur | Placement | Rang | M |
| --- | --- | --- | --- | --- | --- |
| code-repair-python-affine | metacognition | declared | before_history | handoff | 0/1 (1E); 34015/3923; 5; U1 |
| code-repair-python-affine | metacognition | declared | before_history | progressive | 0/1 (1E); 19008/986; 3; U1 |
| code-repair-python-affine | metacognition | declared | before_history | recovery_only | 1/1 (0E); 40531/1083; 6; U1 |
| code-repair-python-affine | metacognition | declared | omit | stable | 1/1 (0E); 51417/1294; 6; U1 |
| code-repair-python-affine | metacognition | exact | before_history | handoff | 0/1 (1E); 44539/4950; 6; U1 |
| code-repair-python-affine | metacognition | exact | before_history | progressive | 0/1 (1E); 27520/3322; 4; U1 |
| code-repair-python-affine | metacognition | exact | before_history | recovery_only | 1/1 (0E); 45436/1863; 6; U1 |
| code-repair-python-affine | metacognition | exact | omit | stable | 1/1 (0E); 86844/3093; 9; U1 |
| code-repair-python-affine | metacognition | hashline | before_history | handoff | 0/1 (1E); 43542/4258; 7; U1 |
| code-repair-python-affine | metacognition | hashline | before_history | progressive | 0/1 (1E); 18747/2811; 3; U1 |
| code-repair-python-affine | metacognition | hashline | before_history | recovery_only | 0/1 (1E); 67132/1464; 7; U1 |
| code-repair-python-affine | metacognition | hashline | omit | stable | 0/1 (1E); 64057/1953; 7; U1 |
| code-repair-python-affine | metacognition | patch | before_history | handoff | 0/1 (1E); 22273/4045; 4; U1 |
| code-repair-python-affine | metacognition | patch | before_history | progressive | 0/1 (1E); 20194/2041; 3; U1 |
| code-repair-python-affine | metacognition | patch | before_history | recovery_only | 1/1 (0E); 51511/1349; 6; U1 |
| code-repair-python-affine | metacognition | patch | omit | stable | 1/1 (0E); 37881/1523; 6; U1 |
| code-repair-python-affine | react | declared | before_history | handoff | 0/1 (1E); 34091/2849; 5; U1 |
| code-repair-python-affine | react | declared | before_history | progressive | 1/1 (0E); 45254/3298; 6; U1 |
| code-repair-python-affine | react | declared | before_history | recovery_only | 1/1 (0E); 50544/2211; 7; U1 |
| code-repair-python-affine | react | declared | omit | stable | 1/1 (0E); 38382/1483; 6; U1 |
| code-repair-python-affine | react | exact | before_history | handoff | 0/1 (1E); 37680/2016; 6; U1 |
| code-repair-python-affine | react | exact | before_history | progressive | 0/1 (1E); 36159/1577; 5; U1 |
| code-repair-python-affine | react | exact | before_history | recovery_only | 0/1 (1E); 38113/3359; 6; U1 |
| code-repair-python-affine | react | exact | omit | stable | 0/1 (1E); 25803/2403; 5; U1 |
| code-repair-python-affine | react | hashline | before_history | handoff | 0/1 (1E); 38082/2401; 6; U1 |
| code-repair-python-affine | react | hashline | before_history | progressive | 0/1 (1E); 44352/4949; 6; U1 |
| code-repair-python-affine | react | hashline | before_history | recovery_only | 0/1 (1E); 27464/853; 4; U1 |
| code-repair-python-affine | react | hashline | omit | stable | 0/1 (1E); 55407/3909; 8; U1 |
| code-repair-python-affine | react | patch | before_history | handoff | 0/1 (1E); 20365/1310; 4; U1 |
| code-repair-python-affine | react | patch | before_history | progressive | 1/1 (0E); 31019/1972; 5; U1 |
| code-repair-python-affine | react | patch | before_history | recovery_only | 1/1 (0E); 57674/2114; 7; U1 |
| code-repair-python-affine | react | patch | omit | stable | 0/1 (1E); 24394/1877; 5; U1 |
| code-repair-python-affine | review | declared | before_history | handoff | 1/1 (0E); 27527/1669; 5; U1 |
| code-repair-python-affine | review | declared | before_history | progressive | 1/1 (0E); 45422/1901; 6; U1 |
| code-repair-python-affine | review | declared | before_history | recovery_only | 1/1 (0E); 40823/1588; 6; U1 |
| code-repair-python-affine | review | declared | omit | stable | 1/1 (0E); 36671/1078; 6; U1 |
| code-repair-python-affine | review | exact | before_history | handoff | 1/1 (0E); 42548/2261; 7; U1 |
| code-repair-python-affine | review | exact | before_history | progressive | 1/1 (0E); 44297/2077; 6; U1 |
| code-repair-python-affine | review | exact | before_history | recovery_only | 0/1 (1E); 40018/2346; 6; U1 |
| code-repair-python-affine | review | exact | omit | stable | 1/1 (0E); 80464/2526; 9; U1 |
| code-repair-python-affine | review | hashline | before_history | handoff | 0/1 (1E); 30224/3004; 5; U1 |
| code-repair-python-affine | review | hashline | before_history | progressive | 0/1 (1E); 55525/3865; 7; U1 |
| code-repair-python-affine | review | hashline | before_history | recovery_only | 0/1 (1E); 48902/2542; 7; U1 |
| code-repair-python-affine | review | hashline | omit | stable | 0/1 (1E); 46543/3787; 8; U1 |
| code-repair-python-affine | review | patch | before_history | handoff | 0/1 (1E); 37985/3771; 6; U1 |
| code-repair-python-affine | review | patch | before_history | progressive | 0/1 (1E); 55057/2006; 7; U1 |
| code-repair-python-affine | review | patch | before_history | recovery_only | 0/1 (1E); 24879/2204; 5; U1 |
| code-repair-python-affine | review | patch | omit | stable | 0/1 (1E); 41566/2284; 7; U1 |
| code-repair-python-clamp | metacognition | declared | before_history | handoff | 0/1 (1E); 20918/3341; 4; U1 |
| code-repair-python-clamp | metacognition | declared | before_history | progressive | 0/1 (1E); 19810/3119; 3; U1 |
| code-repair-python-clamp | metacognition | declared | before_history | recovery_only | 1/1 (0E); 51210/1965; 7; U1 |
| code-repair-python-clamp | metacognition | declared | omit | stable | 1/1 (0E); 52223/1214; 6; U1 |
| code-repair-python-clamp | metacognition | exact | before_history | handoff | 1/1 (0E); 27001/2637; 5; U1 |
| code-repair-python-clamp | metacognition | exact | before_history | progressive | 0/1 (1E); 18547/3183; 3; U1 |
| code-repair-python-clamp | metacognition | exact | before_history | recovery_only | 1/1 (0E); 53232/1694; 6; U1 |
| code-repair-python-clamp | metacognition | exact | omit | stable | 1/1 (0E); 61034/1909; 9; U1 |
| code-repair-python-clamp | metacognition | hashline | before_history | handoff | 0/1 (1E); 45801/4998; 6; U1 |
| code-repair-python-clamp | metacognition | hashline | before_history | progressive | 0/1 (1E); 18286/2846; 3; U1 |
| code-repair-python-clamp | metacognition | hashline | before_history | recovery_only | 0/1 (1E); 54964/1360; 7; U1 |
| code-repair-python-clamp | metacognition | hashline | omit | stable | 0/1 (1E); 39326/1042; 6; U1 |
| code-repair-python-clamp | metacognition | patch | before_history | handoff | 0/1 (1E); 36535/3016; 6; U1 |
| code-repair-python-clamp | metacognition | patch | before_history | progressive | 0/1 (1E); 17951/2947; 3; U1 |
| code-repair-python-clamp | metacognition | patch | before_history | recovery_only | 1/1 (0E); 36235/2184; 6; U1 |
| code-repair-python-clamp | metacognition | patch | omit | stable | 1/1 (0E); 36220/1583; 6; U1 |
| code-repair-python-clamp | react | declared | before_history | handoff | 1/1 (0E); 27401/1481; 5; U1 |
| code-repair-python-clamp | react | declared | before_history | progressive | 1/1 (0E); 34815/3251; 5; U1 |
| code-repair-python-clamp | react | declared | before_history | recovery_only | 1/1 (0E); 65327/1686; 7; U1 |
| code-repair-python-clamp | react | declared | omit | stable | 1/1 (0E); 38010/1371; 6; U1 |
| code-repair-python-clamp | react | exact | before_history | handoff | 0/1 (1E); 27852/2483; 5; U1 |
| code-repair-python-clamp | react | exact | before_history | progressive | 0/1 (1E); 61185/2518; 8; U1 |
| code-repair-python-clamp | react | exact | before_history | recovery_only | 0/1 (1E); 29328/2053; 5; U1 |
| code-repair-python-clamp | react | exact | omit | stable | 0/1 (1E); 24605/2726; 5; U1 |
| code-repair-python-clamp | react | hashline | before_history | handoff | 0/1 (1E); 23657/2161; 4; U1 |
| code-repair-python-clamp | react | hashline | before_history | progressive | 0/1 (1E); 54376/3659; 7; U1 |
| code-repair-python-clamp | react | hashline | before_history | recovery_only | 0/1 (1E); 49003/5031; 7; U1 |
| code-repair-python-clamp | react | hashline | omit | stable | 0/1 (1E); 16105/2334; 4; U1 |
| code-repair-python-clamp | react | patch | before_history | handoff | 0/1 (1E); 44834/1885; 7; U1 |
| code-repair-python-clamp | react | patch | before_history | progressive | 0/1 (1E); 48463/2644; 6; U1 |
| code-repair-python-clamp | react | patch | before_history | recovery_only | 0/1 (1E); 40441/3541; 7; U1 |
| code-repair-python-clamp | react | patch | omit | stable | 0/1 (1E); 62004/5256; 8; U1 |
| code-repair-python-clamp | review | declared | before_history | handoff | 1/1 (0E); 38305/2945; 6; U1 |
| code-repair-python-clamp | review | declared | before_history | progressive | 0/1 (1E); 17528/673; 3; U1 |
| code-repair-python-clamp | review | declared | before_history | recovery_only | 1/1 (0E); 40738/1313; 6; U1 |
| code-repair-python-clamp | review | declared | omit | stable | 1/1 (0E); 39079/1233; 6; U1 |
| code-repair-python-clamp | review | exact | before_history | handoff | 1/1 (0E); 53009/1857; 8; U1 |
| code-repair-python-clamp | review | exact | before_history | progressive | 0/1 (1E); 30976/2491; 5; U1 |
| code-repair-python-clamp | review | exact | before_history | recovery_only | 0/1 (1E); 42664/1497; 6; U1 |
| code-repair-python-clamp | review | exact | omit | stable | 1/1 (0E); 56448/2032; 8; U1 |
| code-repair-python-clamp | review | hashline | before_history | handoff | 0/1 (1E); 36202/2504; 6; U1 |
| code-repair-python-clamp | review | hashline | before_history | progressive | 0/1 (1E); 43560/3504; 6; U1 |
| code-repair-python-clamp | review | hashline | before_history | recovery_only | 0/1 (1E); 43088/3986; 7; U1 |
| code-repair-python-clamp | review | hashline | omit | stable | 0/1 (1E); 59337/3032; 7; U1 |
| code-repair-python-clamp | review | patch | before_history | handoff | 0/1 (1E); 36560/2907; 6; U1 |
| code-repair-python-clamp | review | patch | before_history | progressive | 1/1 (0E); 43346/2200; 6; U1 |
| code-repair-python-clamp | review | patch | before_history | recovery_only | 0/1 (1E); 29427/2060; 6; U1 |
| code-repair-python-clamp | review | patch | omit | stable | 0/1 (1E); 51899/2811; 9; U1 |
| code-repair-typescript-affine | metacognition | declared | before_history | handoff | 0/1 (1E); 50542/4111; 7; U1 |
| code-repair-typescript-affine | metacognition | declared | before_history | progressive | 1/1 (0E); 47463/2963; 6; U1 |
| code-repair-typescript-affine | metacognition | declared | before_history | recovery_only | 1/1 (0E); 53024/1105; 6; U1 |
| code-repair-typescript-affine | metacognition | declared | omit | stable | 1/1 (0E); 51329/1894; 6; U1 |
| code-repair-typescript-affine | metacognition | exact | before_history | handoff | 0/1 (1E); 41178/4159; 6; U1 |
| code-repair-typescript-affine | metacognition | exact | before_history | progressive | 1/1 (0E); 34942/2650; 5; U1 |
| code-repair-typescript-affine | metacognition | exact | before_history | recovery_only | 1/1 (0E); 72425/2025; 9; U1 |
| code-repair-typescript-affine | metacognition | exact | omit | stable | 1/1 (0E); 57649/1657; 7; U1 |
| code-repair-typescript-affine | metacognition | hashline | before_history | handoff | 0/1 (1E); 36233/3129; 5; U1 |
| code-repair-typescript-affine | metacognition | hashline | before_history | progressive | 0/1 (1E); 19238/3606; 3; U1 |
| code-repair-typescript-affine | metacognition | hashline | before_history | recovery_only | 0/1 (1E); 63299/2453; 7; U1 |
| code-repair-typescript-affine | metacognition | hashline | omit | stable | 0/1 (1E); 38655/3054; 6; U1 |
| code-repair-typescript-affine | metacognition | patch | before_history | handoff | 0/1 (1E); 49828/2208; 7; U1 |
| code-repair-typescript-affine | metacognition | patch | before_history | progressive | 0/1 (1E); 18486/2659; 3; U1 |
| code-repair-typescript-affine | metacognition | patch | before_history | recovery_only | 1/1 (0E); 52734/1658; 6; U1 |
| code-repair-typescript-affine | metacognition | patch | omit | stable | 1/1 (0E); 50082/1549; 6; U1 |
| code-repair-typescript-affine | react | declared | before_history | handoff | 0/1 (1E); 23016/1400; 4; U1 |
| code-repair-typescript-affine | react | declared | before_history | progressive | 1/1 (0E); 35541/2648; 5; U1 |
| code-repair-typescript-affine | react | declared | before_history | recovery_only | 1/1 (0E); 54059/1683; 6; U1 |
| code-repair-typescript-affine | react | declared | omit | stable | 1/1 (0E); 37865/1063; 6; U1 |
| code-repair-typescript-affine | react | exact | before_history | handoff | 0/1 (1E); 28771/1194; 5; U1 |
| code-repair-typescript-affine | react | exact | before_history | progressive | 1/1 (0E); 50444/1716; 6; U1 |
| code-repair-typescript-affine | react | exact | before_history | recovery_only | 0/1 (1E); 38806/2061; 6; U1 |
| code-repair-typescript-affine | react | exact | omit | stable | 0/1 (1E); 49365/1669; 8; U1 |
| code-repair-typescript-affine | react | hashline | before_history | handoff | 0/1 (1E); 29467/3862; 5; U1 |
| code-repair-typescript-affine | react | hashline | before_history | progressive | 0/1 (1E); 54506/4224; 7; U1 |
| code-repair-typescript-affine | react | hashline | before_history | recovery_only | 0/1 (1E); 43818/5243; 7; U1 |
| code-repair-typescript-affine | react | hashline | omit | stable | 0/1 (1E); 23324/3874; 5; U1 |
| code-repair-typescript-affine | react | patch | before_history | handoff | 0/1 (1E); 37342/3138; 6; U1 |
| code-repair-typescript-affine | react | patch | before_history | progressive | 0/1 (1E); 42249/3330; 6; U1 |
| code-repair-typescript-affine | react | patch | before_history | recovery_only | 0/1 (1E); 37941/1951; 6; U1 |
| code-repair-typescript-affine | react | patch | omit | stable | 1/1 (0E); 40114/3566; 7; U1 |
| code-repair-typescript-affine | review | declared | before_history | handoff | 0/1 (1E); 45787/2571; 7; U1 |
| code-repair-typescript-affine | review | declared | before_history | progressive | 1/1 (0E); 34201/1427; 5; U1 |
| code-repair-typescript-affine | review | declared | before_history | recovery_only | 1/1 (0E); 48330/1409; 6; U1 |
| code-repair-typescript-affine | review | declared | omit | stable | 1/1 (0E); 47070/1123; 6; U1 |
| code-repair-typescript-affine | review | exact | before_history | handoff | 1/1 (0E); 65883/2333; 8; U1 |
| code-repair-typescript-affine | review | exact | before_history | progressive | 0/1 (1E); 38616/1686; 5; U1 |
| code-repair-typescript-affine | review | exact | before_history | recovery_only | 1/1 (0E); 54517/2511; 8; U1 |
| code-repair-typescript-affine | review | exact | omit | stable | 1/1 (0E); 59580/3645; 9; U1 |
| code-repair-typescript-affine | review | hashline | before_history | handoff | 0/1 (1E); 40112/3145; 6; U1 |
| code-repair-typescript-affine | review | hashline | before_history | progressive | 0/1 (1E); 44747/3117; 6; U1 |
| code-repair-typescript-affine | review | hashline | before_history | recovery_only | 0/1 (1E); 63145/2421; 7; U1 |
| code-repair-typescript-affine | review | hashline | omit | stable | 0/1 (1E); 59570/3023; 7; U1 |
| code-repair-typescript-affine | review | patch | before_history | handoff | 1/1 (0E); 27509/1872; 5; U1 |
| code-repair-typescript-affine | review | patch | before_history | progressive | 0/1 (1E); 24191/2539; 4; U1 |
| code-repair-typescript-affine | review | patch | before_history | recovery_only | 0/1 (1E); 32608/2473; 6; U1 |
| code-repair-typescript-affine | review | patch | omit | stable | 0/1 (1E); 31322/2494; 6; U1 |


---

## O530 — 2026-12-25

Sources d’éditeur séparées, contrat Hashline modifié. Répétition supplémentaire spécifique à Hashline.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; exceptions ["hashline=2"]; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review, metacognition; éditeur : exact, hashline, patch, declared; effort : ND; catalogue : omit, before_history, before_decision ; classement : stable, progressive, handoff, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261225T053341-f29567e1a9d0e527) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-530.json) · SDK `54e0df96d961222bf98f58bfb2cdcfbc588e88b7`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 225 | 112 | 113 | 0 | 13731028 (225/225) | 498952 (225/225) | 1819 (225/225) | 225/225 |
| gemma4:31b | 225 | 12 | 206 | indeterminate=7 | 18643647 (218/225) | 137560 (218/225) | 2886 (225/225) | 218/225 |
| mimo-v2.6-pro | 225 | 123 | 102 | 0 | 8135255 (225/225) | 512757 (225/225) | 1187 (225/225) | 225/225 |
| gpt-oss:120b | 225 | 34 | 191 | 0 | 17207363 (225/225) | 1207371 (225/225) | 3460 (225/225) | 225/225 |
| TOTAL | 900 | 281 | 612 | indeterminate=7 | 57717293 (893/900) | 2356640 (893/900) | 9352 (900/900) | 893/900 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Effort=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Éditeur | Placement | Rang | Harnais source | D | G | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-python-affine | metacognition | declared | before_decision | progressive | metacognition_declared_before_decision_progressive | 0/1 (1E); 38482/2016; 6; U1 | 0/1 (1E); 47291/543; 7; U1 | 0/1 (1E); 24844/677; 4; U1 | 0/1 (1E); 92819/5689; 16; U1 |
| code-repair-python-affine | metacognition | declared | before_history | handoff | metacognition_declared_before_history_handoff | 1/1 (0E); 65059/2110; 7; U1 | 0/1 (1E); 50329/765; 9; U1 | 1/1 (0E); 28990/2710; 5; U1 | 0/1 (1E); 66209/5314; 14; U1 |
| code-repair-python-affine | metacognition | declared | before_history | progressive | metacognition_declared_before_history_progressive | 1/1 (0E); 42025/1733; 6; U1 | 0/1 (1E); 19116/149; 4; U1 | 0/1 (1E); 17895/3085; 3; U1 | 0/1 (1E); 97729/7448; 16; U1 |
| code-repair-python-affine | metacognition | declared | before_history | recovery_only | metacognition_declared_before_history_recovery_only | 1/1 (0E); 76298/3517; 8; U1 | 0/1 (1E); 119959/318; 16; U1 | 1/1 (0E); 41161/1349; 6; U1 | 0/1 (1E); 71836/4741; 16; U1 |
| code-repair-python-affine | metacognition | declared | omit | stable | metacognition_declared_omit_stable | 1/1 (0E); 60289/1656; 7; U1 | 0/1 (0E,I1); —/—; 4; U0 | 1/1 (0E); 36579/1503; 6; U1 | 0/1 (1E); 59701/4273; 16; U1 |
| code-repair-python-affine | metacognition | exact | before_decision | progressive | metacognition_exact_before_decision_progressive | 1/1 (0E); 53069/1853; 8; U1 | 0/1 (1E); 66223/278; 11; U1 | 0/1 (1E); 17683/679; 3; U1 | 0/1 (1E); 86004/9910; 16; U1 |
| code-repair-python-affine | metacognition | exact | before_history | handoff | metacognition_exact_before_history_handoff | 1/1 (0E); 72801/2616; 9; U1 | 0/1 (1E); 28268/185; 6; U1 | 0/1 (1E); 29564/1226; 5; U1 | 0/1 (1E); 63371/6619; 16; U1 |
| code-repair-python-affine | metacognition | exact | before_history | progressive | metacognition_exact_before_history_progressive | 0/1 (1E); 31833/877; 5; U1 | 0/1 (1E); 33665/322; 6; U1 | 0/1 (1E); 10307/1142; 2; U1 | 0/1 (1E); 59005/4833; 12; U1 |
| code-repair-python-affine | metacognition | exact | before_history | recovery_only | metacognition_exact_before_history_recovery_only | 0/1 (1E); 85336/2465; 9; U1 | 0/1 (1E); 89155/343; 16; U1 | 1/1 (0E); 52060/3498; 6; U1 | 0/1 (1E); 103931/5330; 16; U1 |
| code-repair-python-affine | metacognition | exact | omit | stable | metacognition_exact_omit_stable | 1/1 (0E); 79207/2475; 10; U1 | 0/1 (1E); 94068/583; 16; U1 | 1/1 (0E); 37701/1322; 6; U1 | 1/1 (0E); 70414/1848; 13; U1 |
| code-repair-python-affine | metacognition | hashline | before_decision | progressive | metacognition_hashline_before_decision_progressive | 1/2 (1E); 144426/3950; 16; U2 | 0/2 (2E); 130172/1466; 18; U2 | 1/2 (1E); 71625/3675; 10; U2 | 0/2 (2E); 167437/14123; 32; U2 |
| code-repair-python-affine | metacognition | hashline | before_history | handoff | metacognition_hashline_before_history_handoff | 1/2 (1E); 132760/5329; 18; U2 | 0/2 (2E); 112441/2418; 20; U2 | 1/2 (1E); 69153/6938; 11; U2 | 0/2 (2E); 134211/17278; 32; U2 |
| code-repair-python-affine | metacognition | hashline | before_history | progressive | metacognition_hashline_before_history_progressive | 0/2 (2E); 136975/4375; 16; U2 | 0/2 (2E); 123162/2579; 19; U2 | 0/2 (2E); 39532/4860; 6; U2 | 0/2 (2E); 169558/15412; 32; U2 |
| code-repair-python-affine | metacognition | hashline | before_history | recovery_only | metacognition_hashline_before_history_recovery_only | 0/2 (2E); 101428/3912; 16; U2 | 1/2 (1E); 207269/1315; 31; U2 | 2/2 (0E); 104829/5135; 13; U2 | 0/2 (2E); 180653/6342; 32; U2 |
| code-repair-python-affine | metacognition | hashline | omit | stable | metacognition_hashline_omit_stable | 1/2 (1E); 84879/2937; 13; U2 | 0/2 (2E); 190018/852; 32; U2 | 1/2 (1E); 77765/2707; 10; U2 | 1/2 (1E); 107108/4053; 31; U2 |
| code-repair-python-affine | metacognition | patch | before_decision | progressive | metacognition_patch_before_decision_progressive | 1/1 (0E); 44423/1490; 7; U1 | 0/1 (1E); 35852/917; 6; U1 | 1/1 (0E); 48014/1769; 6; U1 | 0/1 (1E); 82156/5998; 16; U1 |
| code-repair-python-affine | metacognition | patch | before_history | handoff | metacognition_patch_before_history_handoff | 1/1 (0E); 80068/3012; 8; U1 | 0/1 (1E); 55423/870; 10; U1 | 0/1 (1E); 24964/1412; 4; U1 | 0/1 (1E); 68526/8439; 16; U1 |
| code-repair-python-affine | metacognition | patch | before_history | progressive | metacognition_patch_before_history_progressive | 1/1 (0E); 30530/1500; 5; U1 | 0/1 (1E); 38786/212; 7; U1 | 0/1 (1E); 20404/3981; 3; U1 | 0/1 (1E); 85475/8498; 16; U1 |
| code-repair-python-affine | metacognition | patch | before_history | recovery_only | metacognition_patch_before_history_recovery_only | 1/1 (0E); 57156/2044; 7; U1 | 0/1 (1E); 110602/313; 16; U1 | 1/1 (0E); 51504/1586; 6; U1 | 0/1 (1E); 60673/3635; 16; U1 |
| code-repair-python-affine | metacognition | patch | omit | stable | metacognition_patch_omit_stable | 0/1 (1E); 67363/2571; 9; U1 | 1/1 (0E); 97539/882; 16; U1 | 0/1 (1E); 28138/789; 5; U1 | 1/1 (0E); 51990/3020; 15; U1 |
| code-repair-python-affine | react | declared | before_decision | progressive | react_declared_before_decision_progressive | 0/1 (1E); 55879/2750; 8; U1 | 0/1 (1E); 109967/569; 16; U1 | 1/1 (0E); 33496/1393; 5; U1 | 0/1 (1E); 93236/8404; 16; U1 |
| code-repair-python-affine | react | declared | before_history | handoff | react_declared_before_history_handoff | 1/1 (0E); 53392/2636; 8; U1 | 0/1 (1E); 57574/795; 10; U1 | 1/1 (0E); 52197/4847; 7; U1 | 1/1 (0E); 54891/2432; 13; U1 |
| code-repair-python-affine | react | declared | before_history | progressive | react_declared_before_history_progressive | 1/1 (0E); 66077/2847; 9; U1 | 0/1 (1E); 119707/342; 16; U1 | 0/1 (1E); 26637/2963; 4; U1 | 0/1 (1E); 86724/7492; 16; U1 |
| code-repair-python-affine | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only | 1/1 (0E); 75540/3151; 10; U1 | 0/1 (1E); 116985/316; 16; U1 | 1/1 (0E); 41046/1877; 6; U1 | 0/1 (1E); 103939/2567; 16; U1 |
| code-repair-python-affine | react | declared | omit | stable | react_declared_omit_stable | 1/1 (0E); 90204/3294; 11; U1 | 0/1 (1E); 111550/572; 16; U1 | 0/1 (1E); 25921/1004; 4; U1 | 1/1 (0E); 25288/1035; 9; U1 |
| code-repair-python-affine | react | exact | before_decision | progressive | react_exact_before_decision_progressive | 1/1 (0E); 37557/1873; 6; U1 | 0/1 (1E); 78487/366; 11; U1 | 0/1 (1E); 34896/1899; 5; U1 | 0/1 (1E); 82095/7402; 16; U1 |
| code-repair-python-affine | react | exact | before_history | handoff | react_exact_before_history_handoff | 1/1 (0E); 24080/1456; 5; U1 | 0/1 (1E); 63573/1030; 11; U1 | 0/1 (1E); 31702/1809; 5; U1 | 0/1 (1E); 103803/6722; 16; U1 |
| code-repair-python-affine | react | exact | before_history | progressive | react_exact_before_history_progressive | 0/1 (1E); 87765/2795; 10; U1 | 0/1 (1E); 99895/514; 13; U1 | 0/1 (1E); 44951/2834; 6; U1 | 0/1 (1E); 83564/6897; 16; U1 |
| code-repair-python-affine | react | exact | before_history | recovery_only | react_exact_before_history_recovery_only | 1/1 (0E); 62747/2451; 7; U1 | 0/1 (1E); 118136/351; 16; U1 | 0/1 (1E); 45191/2244; 6; U1 | 0/1 (1E); 60094/4182; 16; U1 |
| code-repair-python-affine | react | exact | omit | stable | react_exact_omit_stable | 0/1 (1E); 64793/2685; 10; U1 | 0/1 (1E); 110961/589; 16; U1 | 1/1 (0E); 40029/2683; 7; U1 | 0/1 (1E); 109471/2884; 16; U1 |
| code-repair-python-affine | react | hashline | before_decision | progressive | react_hashline_before_decision_progressive | 2/2 (0E); 127845/5121; 17; U2 | 0/2 (2E); 205258/1232; 29; U2 | 1/2 (1E); 73699/6230; 10; U2 | 0/2 (2E); 164311/15283; 32; U2 |
| code-repair-python-affine | react | hashline | before_history | handoff | react_hashline_before_history_handoff | 1/2 (1E); 147710/4480; 18; U2 | 0/2 (2E); 98910/2870; 18; U2 | 1/2 (1E); 65025/4006; 10; U2 | 0/2 (2E); 134799/14327; 32; U2 |
| code-repair-python-affine | react | hashline | before_history | progressive | react_hashline_before_history_progressive | 2/2 (0E); 148141/4910; 16; U2 | 0/2 (2E); 182220/2027; 25; U2 | 1/2 (1E); 52019/2985; 8; U2 | 0/2 (2E); 162043/20120; 32; U2 |
| code-repair-python-affine | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only | 1/2 (1E); 179590/5652; 20; U2 | 0/2 (2E); 213210/1097; 32; U2 | 1/2 (1E); 103523/5623; 13; U2 | 1/2 (1E); 154386/5774; 31; U2 |
| code-repair-python-affine | react | hashline | omit | stable | react_hashline_omit_stable | 0/2 (2E); 126142/3095; 17; U2 | 0/2 (2E); 188388/854; 32; U2 | 0/2 (2E); 36124/3366; 7; U2 | 2/2 (0E); 102880/3665; 27; U2 |
| code-repair-python-affine | react | patch | before_decision | progressive | react_patch_before_decision_progressive | 0/1 (1E); 58254/2454; 7; U1 | 0/1 (1E); 110058/350; 16; U1 | 0/1 (1E); 23327/2253; 4; U1 | 0/1 (1E); 78168/5438; 16; U1 |
| code-repair-python-affine | react | patch | before_history | handoff | react_patch_before_history_handoff | 0/1 (1E); 70152/2022; 10; U1 | 0/1 (1E); 54368/870; 10; U1 | 1/1 (0E); 38513/2885; 6; U1 | 0/1 (1E); 67132/8227; 16; U1 |
| code-repair-python-affine | react | patch | before_history | progressive | react_patch_before_history_progressive | 0/1 (1E); 80483/3297; 9; U1 | 0/1 (1E); 115159/410; 16; U1 | 0/1 (1E); 49517/2137; 7; U1 | 0/1 (1E); 83924/10115; 16; U1 |
| code-repair-python-affine | react | patch | before_history | recovery_only | react_patch_before_history_recovery_only | 0/1 (1E); 87350/2767; 12; U1 | 0/1 (1E); 99132/796; 16; U1 | 0/1 (1E); 27504/2632; 4; U1 | 0/1 (1E); 93972/2322; 16; U1 |
| code-repair-python-affine | react | patch | omit | stable | react_patch_omit_stable | 0/1 (1E); 68134/2947; 9; U1 | 0/1 (1E); 89276/404; 16; U1 | 0/1 (1E); 33401/4201; 7; U1 | 0/1 (1E); 57267/3424; 16; U1 |
| code-repair-python-affine | review | declared | before_decision | progressive | review_declared_before_decision_progressive | 1/1 (0E); 94271/2590; 11; U1 | 0/1 (1E); 109244/746; 16; U1 | 1/1 (0E); 44600/2727; 6; U1 | 0/1 (1E); 101297/2569; 16; U1 |
| code-repair-python-affine | review | declared | before_history | handoff | review_declared_before_history_handoff | 1/1 (0E); 32674/1866; 6; U1 | 0/1 (1E); 56662/835; 10; U1 | 1/1 (0E); 27656/1502; 5; U1 | 0/1 (1E); 88602/5658; 16; U1 |
| code-repair-python-affine | review | declared | before_history | progressive | review_declared_before_history_progressive | 0/1 (1E); 55795/2105; 8; U1 | 0/1 (1E); 115900/408; 16; U1 | 1/1 (0E); 34456/1731; 5; U1 | 0/1 (1E); 89051/9758; 16; U1 |
| code-repair-python-affine | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only | 1/1 (0E); 78021/2952; 9; U1 | 0/1 (1E); 83260/687; 11; U1 | 1/1 (0E); 54006/2725; 6; U1 | 1/1 (0E); 37857/1688; 11; U1 |
| code-repair-python-affine | review | declared | omit | stable | review_declared_omit_stable | 0/1 (1E); 63770/2480; 9; U1 | 0/1 (1E); 114486/338; 16; U1 | 1/1 (0E); 51057/1489; 6; U1 | 0/1 (1E); 65698/2304; 16; U1 |
| code-repair-python-affine | review | exact | before_decision | progressive | review_exact_before_decision_progressive | 1/1 (0E); 47407/2988; 7; U1 | 0/1 (1E); 107059/340; 16; U1 | 1/1 (0E); 47454/2282; 6; U1 | 0/1 (1E); 86939/7025; 16; U1 |
| code-repair-python-affine | review | exact | before_history | handoff | review_exact_before_history_handoff | 1/1 (0E); 29053/1183; 6; U1 | 0/1 (1E); 94125/404; 16; U1 | 1/1 (0E); 26148/1731; 5; U1 | 0/1 (1E); 80810/7107; 16; U1 |
| code-repair-python-affine | review | exact | before_history | progressive | review_exact_before_history_progressive | 1/1 (0E); 87211/3137; 10; U1 | 0/1 (1E); 90585/748; 12; U1 | 1/1 (0E); 43870/1820; 6; U1 | 0/1 (1E); 89044/6971; 16; U1 |
| code-repair-python-affine | review | exact | before_history | recovery_only | review_exact_before_history_recovery_only | 0/1 (1E); 66244/2077; 9; U1 | 0/1 (1E); 98662/431; 16; U1 | 0/1 (1E); 33534/1963; 5; U1 | 0/1 (1E); 97912/4254; 16; U1 |
| code-repair-python-affine | review | exact | omit | stable | review_exact_omit_stable | 0/1 (1E); 77843/2275; 10; U1 | 0/1 (1E); 93370/582; 16; U1 | 0/1 (1E); 55168/2142; 7; U1 | 0/1 (1E); 52840/2217; 16; U1 |
| code-repair-python-affine | review | hashline | before_decision | progressive | review_hashline_before_decision_progressive | 0/2 (2E); 141285/4077; 16; U2 | 0/2 (2E); 222512/1526; 30; U2 | 1/2 (1E); 67379/3385; 9; U2 | 0/2 (2E); 170505/12307; 32; U2 |
| code-repair-python-affine | review | hashline | before_history | handoff | review_hashline_before_history_handoff | 2/2 (0E); 143726/4074; 18; U2 | 0/2 (2E); 119493/2143; 21; U2 | 1/2 (1E); 60837/5383; 10; U2 | 0/2 (2E); 148285/17982; 32; U2 |
| code-repair-python-affine | review | hashline | before_history | progressive | review_hashline_before_history_progressive | 0/2 (2E); 149483/6127; 18; U2 | 0/2 (2E); 138434/2065; 19; U2 | 0/2 (2E); 77089/2700; 10; U2 | 0/2 (2E); 166179/16902; 32; U2 |
| code-repair-python-affine | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only | 1/2 (1E); 137651/3641; 18; U2 | 1/2 (1E); 241538/1310; 31; U2 | 2/2 (0E); 63264/3076; 11; U2 | 1/2 (1E); 166503/6282; 32; U2 |
| code-repair-python-affine | review | hashline | omit | stable | review_hashline_omit_stable | 1/2 (1E); 120153/3563; 18; U2 | 0/2 (2E); 201545/817; 32; U2 | 1/2 (1E); 43118/2434; 9; U2 | 1/2 (1E); 157630/4382; 31; U2 |
| code-repair-python-affine | review | patch | before_decision | progressive | review_patch_before_decision_progressive | 0/1 (1E); 60729/2237; 8; U1 | 0/1 (1E); 107517/342; 16; U1 | 0/1 (1E); 21161/2576; 3; U1 | 0/1 (1E); 82106/7295; 16; U1 |
| code-repair-python-affine | review | patch | before_history | handoff | review_patch_before_history_handoff | 1/1 (0E); 64032/1930; 7; U1 | 0/1 (1E); 65688/1181; 11; U1 | 1/1 (0E); 26579/1692; 5; U1 | 0/1 (1E); 63607/9504; 16; U1 |
| code-repair-python-affine | review | patch | before_history | progressive | review_patch_before_history_progressive | 1/1 (0E); 55604/2313; 7; U1 | 0/1 (1E); 82341/1188; 11; U1 | 1/1 (0E); 33326/1868; 5; U1 | 0/1 (1E); 85406/11034; 16; U1 |
| code-repair-python-affine | review | patch | before_history | recovery_only | review_patch_before_history_recovery_only | 1/1 (0E); 69569/2147; 9; U1 | 0/1 (1E); 111181/312; 16; U1 | 1/1 (0E); 37751/2091; 6; U1 | 0/1 (1E); 69741/3935; 16; U1 |
| code-repair-python-affine | review | patch | omit | stable | review_patch_omit_stable | 1/1 (0E); 94968/3026; 12; U1 | 0/1 (1E); 91929/419; 16; U1 | 1/1 (0E); 44970/2485; 6; U1 | 1/1 (0E); 42023/2598; 13; U1 |
| code-repair-python-clamp | metacognition | declared | before_decision | progressive | metacognition_declared_before_decision_progressive | 0/1 (1E); 38543/1034; 6; U1 | 0/1 (0E,I1); —/—; 6; U0 | 0/1 (1E); 27411/2254; 4; U1 | 0/1 (1E); 104429/7868; 16; U1 |
| code-repair-python-clamp | metacognition | declared | before_history | handoff | metacognition_declared_before_history_handoff | 1/1 (0E); 81156/2655; 8; U1 | 0/1 (1E); 66007/830; 11; U1 | 0/1 (1E); 35164/5354; 5; U1 | 0/1 (1E); 79949/7347; 16; U1 |
| code-repair-python-clamp | metacognition | declared | before_history | progressive | metacognition_declared_before_history_progressive | 0/1 (1E); 72219/2970; 7; U1 | 0/1 (1E); 119465/332; 16; U1 | 0/1 (1E); 19300/2862; 3; U1 | 0/1 (1E); 107391/7777; 16; U1 |
| code-repair-python-clamp | metacognition | declared | before_history | recovery_only | metacognition_declared_before_history_recovery_only | 1/1 (0E); 50175/2211; 6; U1 | 0/1 (1E); 62859/263; 11; U1 | 1/1 (0E); 42604/1398; 6; U1 | 0/1 (1E); 74131/4928; 16; U1 |
| code-repair-python-clamp | metacognition | declared | omit | stable | metacognition_declared_omit_stable | 0/1 (1E); 24351/717; 6; U1 | 0/1 (1E); 64558/475; 11; U1 | 1/1 (0E); 36772/1466; 6; U1 | 1/1 (0E); 35219/1917; 11; U1 |
| code-repair-python-clamp | metacognition | exact | before_decision | progressive | metacognition_exact_before_decision_progressive | 1/1 (0E); 67383/2729; 9; U1 | 0/1 (1E); 60021/484; 10; U1 | 0/1 (1E); 17721/1943; 3; U1 | 0/1 (1E); 107643/6584; 16; U1 |
| code-repair-python-clamp | metacognition | exact | before_history | handoff | metacognition_exact_before_history_handoff | 1/1 (0E); 44977/1624; 7; U1 | 0/1 (1E); 32942/461; 7; U1 | 0/1 (1E); 33037/4033; 5; U1 | 0/1 (1E); 74493/6122; 16; U1 |
| code-repair-python-clamp | metacognition | exact | before_history | progressive | metacognition_exact_before_history_progressive | 0/1 (1E); 20958/2462; 4; U1 | 0/1 (1E); 13426/126; 3; U1 | 0/1 (1E); 18694/3105; 3; U1 | 0/1 (1E); 110231/6906; 16; U1 |
| code-repair-python-clamp | metacognition | exact | before_history | recovery_only | metacognition_exact_before_history_recovery_only | 0/1 (1E); 35248/1043; 6; U1 | 1/1 (0E); 88580/775; 15; U1 | 1/1 (0E); 39533/1352; 6; U1 | 0/1 (1E); 73164/2383; 16; U1 |
| code-repair-python-clamp | metacognition | exact | omit | stable | metacognition_exact_omit_stable | 0/1 (1E); 63530/2830; 8; U1 | 0/1 (1E); 95980/450; 16; U1 | 0/1 (1E); 10689/495; 3; U1 | 1/1 (0E); 29349/1536; 10; U1 |
| code-repair-python-clamp | metacognition | hashline | before_decision | progressive | metacognition_hashline_before_decision_progressive | 0/2 (2E); 113652/4404; 14; U2 | 0/2 (1E,I1); 91369[1/2]/719[1/2]; 21; U1 | 1/2 (1E); 61405/2709; 9; U2 | 0/2 (2E); 191018/10697; 32; U2 |
| code-repair-python-clamp | metacognition | hashline | before_history | handoff | metacognition_hashline_before_history_handoff | 1/2 (1E); 81719/3332; 11; U2 | 0/2 (2E); 122829/2770; 22; U2 | 1/2 (1E); 67346/6271; 11; U2 | 0/2 (2E); 135933/15485; 32; U2 |
| code-repair-python-clamp | metacognition | hashline | before_history | progressive | metacognition_hashline_before_history_progressive | 1/2 (1E); 89269/2711; 13; U2 | 0/2 (2E); 130249/1230; 18; U2 | 1/2 (1E); 55272/6509; 8; U2 | 0/2 (2E); 152577/19383; 30; U2 |
| code-repair-python-clamp | metacognition | hashline | before_history | recovery_only | metacognition_hashline_before_history_recovery_only | 0/2 (2E); 78180/3084; 12; U2 | 0/2 (2E); 221263/1093; 32; U2 | 1/2 (1E); 91500/3374; 12; U2 | 1/2 (1E); 124848/6706; 31; U2 |
| code-repair-python-clamp | metacognition | hashline | omit | stable | metacognition_hashline_omit_stable | 0/2 (2E); 78458/3026; 14; U2 | 0/2 (2E); 119196/573; 22; U2 | 1/2 (1E); 39549/4277; 8; U2 | 0/2 (2E); 167357/6060; 32; U2 |
| code-repair-python-clamp | metacognition | patch | before_decision | progressive | metacognition_patch_before_decision_progressive | 0/1 (1E); 3946/164; 1; U1 | 0/1 (1E); 58589/363; 10; U1 | 0/1 (1E); 27268/687; 4; U1 | 0/1 (1E); 82142/8076; 16; U1 |
| code-repair-python-clamp | metacognition | patch | before_history | handoff | metacognition_patch_before_history_handoff | 1/1 (0E); 47304/2715; 8; U1 | 0/1 (1E); 40617/835; 8; U1 | 1/1 (0E); 27177/2542; 5; U1 | 0/1 (1E); 76212/8952; 16; U1 |
| code-repair-python-clamp | metacognition | patch | before_history | progressive | metacognition_patch_before_history_progressive | 1/1 (0E); 51171/3950; 7; U1 | 0/1 (1E); 98961/1131; 13; U1 | 0/1 (1E); 18730/2778; 3; U1 | 0/1 (1E); 89875/9463; 16; U1 |
| code-repair-python-clamp | metacognition | patch | before_history | recovery_only | metacognition_patch_before_history_recovery_only | 0/1 (1E); 26549/864; 5; U1 | 1/1 (0E); 72480/923; 15; U1 | 1/1 (0E); 39603/1361; 6; U1 | 0/1 (1E); 71604/5007; 16; U1 |
| code-repair-python-clamp | metacognition | patch | omit | stable | metacognition_patch_omit_stable | 1/1 (0E); 92131/3610; 10; U1 | 0/1 (1E); 86395/389; 14; U1 | 1/1 (0E); 37380/1449; 6; U1 | 0/1 (1E); 64062/1825; 16; U1 |
| code-repair-python-clamp | react | declared | before_decision | progressive | react_declared_before_decision_progressive | 1/1 (0E); 76607/2770; 9; U1 | 1/1 (0E); 121170/957; 16; U1 | 0/1 (1E); 25953/2982; 4; U1 | 0/1 (1E); 97321/10238; 16; U1 |
| code-repair-python-clamp | react | declared | before_history | handoff | react_declared_before_history_handoff | 1/1 (0E); 37934/1692; 7; U1 | 0/1 (1E); 54907/584; 10; U1 | 1/1 (0E); 35139/2021; 6; U1 | 0/1 (1E); 87776/4987; 16; U1 |
| code-repair-python-clamp | react | declared | before_history | progressive | react_declared_before_history_progressive | 1/1 (0E); 39418/2406; 6; U1 | 0/1 (1E); 122501/346; 16; U1 | 1/1 (0E); 34287/2221; 5; U1 | 0/1 (1E); 118867/9109; 16; U1 |
| code-repair-python-clamp | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only | 0/1 (1E); 86151/2797; 9; U1 | 0/1 (1E); 105677/411; 16; U1 | 1/1 (0E); 53285/3260; 7; U1 | 1/1 (0E); 30294/1318; 10; U1 |
| code-repair-python-clamp | react | declared | omit | stable | react_declared_omit_stable | 0/1 (1E); 123569/2253; 14; U1 | 0/1 (1E); 112677/340; 16; U1 | 0/1 (1E); 25729/1859; 4; U1 | 1/1 (0E); 34577/1804; 11; U1 |
| code-repair-python-clamp | react | exact | before_decision | progressive | react_exact_before_decision_progressive | 1/1 (0E); 36317/1798; 6; U1 | 0/1 (1E); 116188/371; 16; U1 | 0/1 (1E); 35009/2330; 5; U1 | 0/1 (1E); 87776/8652; 16; U1 |
| code-repair-python-clamp | react | exact | before_history | handoff | react_exact_before_history_handoff | 1/1 (0E); 44972/2433; 8; U1 | 0/1 (1E); 95219/537; 13; U1 | 1/1 (0E); 25971/1474; 5; U1 | 0/1 (1E); 79320/3983; 16; U1 |
| code-repair-python-clamp | react | exact | before_history | progressive | react_exact_before_history_progressive | 1/1 (0E); 62471/2261; 7; U1 | 0/1 (1E); 104321/523; 13; U1 | 0/1 (1E); 19567/2263; 3; U1 | 0/1 (1E); 65021/6929; 13; U1 |
| code-repair-python-clamp | react | exact | before_history | recovery_only | react_exact_before_history_recovery_only | 0/1 (1E); 54636/1686; 9; U1 | 0/1 (1E); 81108/582; 16; U1 | 0/1 (1E); 43256/4026; 6; U1 | 1/1 (0E); 39237/1995; 13; U1 |
| code-repair-python-clamp | react | exact | omit | stable | react_exact_omit_stable | 0/1 (1E); 80598/2085; 10; U1 | 0/1 (1E); 100598/342; 16; U1 | 0/1 (1E); 42137/2604; 7; U1 | 1/1 (0E); 31164/1709; 11; U1 |
| code-repair-python-clamp | react | hashline | before_decision | progressive | react_hashline_before_decision_progressive | 1/2 (1E); 138726/5448; 17; U2 | 1/2 (1E); 221127/1409; 31; U2 | 0/2 (2E); 37536/4639; 6; U2 | 0/2 (2E); 170531/17656; 32; U2 |
| code-repair-python-clamp | react | hashline | before_history | handoff | react_hashline_before_history_handoff | 1/2 (1E); 84622/3679; 13; U2 | 0/2 (2E); 113022/2324; 20; U2 | 2/2 (0E); 65987/6547; 11; U2 | 0/2 (2E); 146208/13326; 32; U2 |
| code-repair-python-clamp | react | hashline | before_history | progressive | react_hashline_before_history_progressive | 0/2 (2E); 142261/6161; 18; U2 | 0/2 (2E); 131192/1937; 19; U2 | 0/2 (2E); 61740/4461; 9; U2 | 0/2 (2E); 173573/15433; 32; U2 |
| code-repair-python-clamp | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 131924/4658; 17; U2 | 0/2 (2E); 199413/1362; 30; U2 | 2/2 (0E); 76353/5124; 11; U2 | 1/2 (1E); 102785/5365; 30; U2 |
| code-repair-python-clamp | react | hashline | omit | stable | react_hashline_omit_stable | 0/2 (2E); 174836/4122; 23; U2 | 0/2 (2E); 199751/1000; 32; U2 | 1/2 (1E); 88076/6632; 12; U2 | 1/2 (1E); 152720/8125; 32; U2 |
| code-repair-python-clamp | react | patch | before_decision | progressive | react_patch_before_decision_progressive | 0/1 (1E); 90068/2861; 11; U1 | 1/1 (0E); 105808/990; 15; U1 | 0/1 (1E); 33564/3023; 5; U1 | 0/1 (1E); 81487/8309; 16; U1 |
| code-repair-python-clamp | react | patch | before_history | handoff | react_patch_before_history_handoff | 0/1 (1E); 79958/2682; 11; U1 | 0/1 (1E); 53952/892; 10; U1 | 1/1 (0E); 26847/2849; 5; U1 | 0/1 (1E); 73141/6766; 16; U1 |
| code-repair-python-clamp | react | patch | before_history | progressive | react_patch_before_history_progressive | 1/1 (0E); 52469/2289; 8; U1 | 0/1 (1E); 111736/519; 13; U1 | 1/1 (0E); 42629/3575; 6; U1 | 0/1 (1E); 79108/5875; 16; U1 |
| code-repair-python-clamp | react | patch | before_history | recovery_only | react_patch_before_history_recovery_only | 1/1 (0E); 74111/2300; 9; U1 | 0/1 (1E); 101684/435; 16; U1 | 0/1 (1E); 14624/578; 3; U1 | 0/1 (1E); 68439/3476; 16; U1 |
| code-repair-python-clamp | react | patch | omit | stable | react_patch_omit_stable | 1/1 (0E); 84296/2093; 12; U1 | 0/1 (1E); 89203/416; 16; U1 | 0/1 (1E); 50019/2826; 7; U1 | 1/1 (0E); 47118/2779; 14; U1 |
| code-repair-python-clamp | review | declared | before_decision | progressive | review_declared_before_decision_progressive | 0/1 (1E); 90919/2468; 10; U1 | 0/1 (1E); 68946/1243; 9; U1 | 0/1 (1E); 25200/1672; 4; U1 | 0/1 (1E); 87790/8348; 16; U1 |
| code-repair-python-clamp | review | declared | before_history | handoff | review_declared_before_history_handoff | 1/1 (0E); 38186/1799; 7; U1 | 0/1 (1E); 73565/1063; 12; U1 | 1/1 (0E); 35356/2360; 6; U1 | 0/1 (1E); 85005/7987; 16; U1 |
| code-repair-python-clamp | review | declared | before_history | progressive | review_declared_before_history_progressive | 0/1 (1E); 91930/2348; 11; U1 | 0/1 (1E); 130690/642; 16; U1 | 0/1 (1E); 25931/848; 4; U1 | 0/1 (1E); 92394/9566; 16; U1 |
| code-repair-python-clamp | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only | 0/1 (1E); 92747/2301; 11; U1 | 1/1 (0E); 87744/748; 14; U1 | 1/1 (0E); 51743/2107; 7; U1 | 0/1 (1E); 99108/2407; 16; U1 |
| code-repair-python-clamp | review | declared | omit | stable | review_declared_omit_stable | 1/1 (0E); 60560/2208; 10; U1 | 0/1 (1E); 111047/374; 16; U1 | 1/1 (0E); 57595/2528; 7; U1 | 0/1 (1E); 104704/3194; 16; U1 |
| code-repair-python-clamp | review | exact | before_decision | progressive | review_exact_before_decision_progressive | 1/1 (0E); 58097/2494; 7; U1 | 0/1 (1E); 113258/425; 16; U1 | 0/1 (1E); 21347/2787; 3; U1 | 0/1 (1E); 95895/8245; 16; U1 |
| code-repair-python-clamp | review | exact | before_history | handoff | review_exact_before_history_handoff | 1/1 (0E); 48461/1790; 6; U1 | 0/1 (1E); 112036/534; 16; U1 | 1/1 (0E); 26749/1832; 5; U1 | 0/1 (1E); 66792/5184; 14; U1 |
| code-repair-python-clamp | review | exact | before_history | progressive | review_exact_before_history_progressive | 1/1 (0E); 81962/2571; 10; U1 | 0/1 (1E); 104761/785; 13; U1 | 1/1 (0E); 47879/2608; 6; U1 | 0/1 (1E); 84877/8573; 16; U1 |
| code-repair-python-clamp | review | exact | before_history | recovery_only | review_exact_before_history_recovery_only | 0/1 (1E); 52697/2585; 8; U1 | 0/1 (1E); 116301/345; 16; U1 | 0/1 (1E); 40804/1985; 6; U1 | 0/1 (1E); 62299/2367; 16; U1 |
| code-repair-python-clamp | review | exact | omit | stable | review_exact_omit_stable | 0/1 (1E); 63922/2994; 10; U1 | 0/1 (1E); 99279/418; 16; U1 | 0/1 (1E); 47184/1360; 7; U1 | 1/1 (0E); 34606/1575; 12; U1 |
| code-repair-python-clamp | review | hashline | before_decision | progressive | review_hashline_before_decision_progressive | 1/2 (1E); 177624/4637; 19; U2 | 0/2 (2E); 183334/1102; 25; U2 | 1/2 (1E); 62022/4810; 9; U2 | 0/2 (2E); 174883/17679; 32; U2 |
| code-repair-python-clamp | review | hashline | before_history | handoff | review_hashline_before_history_handoff | 2/2 (0E); 61690/3595; 11; U2 | 0/2 (2E); 99864/2834; 18; U2 | 0/2 (2E); 54201/2882; 9; U2 | 0/2 (2E); 145305/16733; 32; U2 |
| code-repair-python-clamp | review | hashline | before_history | progressive | review_hashline_before_history_progressive | 2/2 (0E); 81660/3611; 12; U2 | 0/2 (2E); 123010/2727; 19; U2 | 2/2 (0E); 69299/4207; 10; U2 | 0/2 (2E); 163300/19373; 32; U2 |
| code-repair-python-clamp | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 161948/4786; 21; U2 | 0/2 (2E); 228035/731; 32; U2 | 2/2 (0E); 91765/5734; 12; U2 | 0/2 (2E); 142339/4320; 32; U2 |
| code-repair-python-clamp | review | hashline | omit | stable | review_hashline_omit_stable | 0/2 (2E); 164284/5462; 20; U2 | 0/2 (2E); 186477/752; 32; U2 | 2/2 (0E); 84671/4414; 12; U2 | 0/2 (2E); 147646/4945; 32; U2 |
| code-repair-python-clamp | review | patch | before_decision | progressive | review_patch_before_decision_progressive | 1/1 (0E); 39798/2156; 6; U1 | 0/1 (1E); 22668/308; 4; U1 | 0/1 (1E); 39556/2855; 6; U1 | 0/1 (1E); 82981/8308; 16; U1 |
| code-repair-python-clamp | review | patch | before_history | handoff | review_patch_before_history_handoff | 0/1 (1E); 40173/2384; 7; U1 | 0/1 (1E); 54596/909; 10; U1 | 1/1 (0E); 33607/2521; 6; U1 | 0/1 (1E); 68781/5413; 16; U1 |
| code-repair-python-clamp | review | patch | before_history | progressive | review_patch_before_history_progressive | 0/1 (1E); 44756/1682; 5; U1 | 0/1 (1E); 119401/410; 16; U1 | 1/1 (0E); 41963/2825; 6; U1 | 0/1 (1E); 82084/7274; 16; U1 |
| code-repair-python-clamp | review | patch | before_history | recovery_only | review_patch_before_history_recovery_only | 0/1 (1E); 76800/3023; 10; U1 | 0/1 (1E); 116318/351; 16; U1 | 1/1 (0E); 47567/2727; 6; U1 | 1/1 (0E); 62583/2837; 16; U1 |
| code-repair-python-clamp | review | patch | omit | stable | review_patch_omit_stable | 0/1 (1E); 92239/2211; 12; U1 | 0/1 (1E); 88546/407; 16; U1 | 0/1 (1E); 65807/1840; 8; U1 | 1/1 (0E); 53072/3329; 16; U1 |
| code-repair-typescript-affine | metacognition | declared | before_decision | progressive | metacognition_declared_before_decision_progressive | 0/1 (1E); 24290/449; 4; U1 | 0/1 (1E); 78656/486; 10; U1 | 1/1 (0E); 48908/3713; 6; U1 | 0/1 (1E); 111335/5543; 16; U1 |
| code-repair-typescript-affine | metacognition | declared | before_history | handoff | metacognition_declared_before_history_handoff | 1/1 (0E); 46837/2190; 8; U1 | 0/1 (1E); 65874/1421; 11; U1 | 1/1 (0E); 40047/3162; 6; U1 | 0/1 (1E); 94551/6813; 16; U1 |
| code-repair-typescript-affine | metacognition | declared | before_history | progressive | metacognition_declared_before_history_progressive | 0/1 (1E); 32289/755; 5; U1 | 0/1 (1E); 14132/126; 3; U1 | 0/1 (1E); 53532/3978; 6; U1 | 0/1 (1E); 37817/2260; 8; U1 |
| code-repair-typescript-affine | metacognition | declared | before_history | recovery_only | metacognition_declared_before_history_recovery_only | 1/1 (0E); 76401/2474; 9; U1 | 1/1 (0E); 106175/777; 16; U1 | 1/1 (0E); 41707/1404; 6; U1 | 1/1 (0E); 47495/2633; 13; U1 |
| code-repair-typescript-affine | metacognition | declared | omit | stable | metacognition_declared_omit_stable | 0/1 (1E); 61046/1662; 9; U1 | 0/1 (0E,I1); —/—; 2; U0 | 1/1 (0E); 38919/1127; 6; U1 | 1/1 (0E); 39470/1974; 12; U1 |
| code-repair-typescript-affine | metacognition | exact | before_decision | progressive | metacognition_exact_before_decision_progressive | 1/1 (0E); 77661/2599; 8; U1 | 0/1 (1E); 118320/351; 16; U1 | 1/1 (0E); 43459/2945; 6; U1 | 0/1 (1E); 77068/4370; 14; U1 |
| code-repair-typescript-affine | metacognition | exact | before_history | handoff | metacognition_exact_before_history_handoff | 1/1 (0E); 39313/2407; 7; U1 | 0/1 (1E); 10844/127; 3; U1 | 0/1 (1E); 23790/1077; 4; U1 | 0/1 (1E); 78329/7245; 16; U1 |
| code-repair-typescript-affine | metacognition | exact | before_history | progressive | metacognition_exact_before_history_progressive | 1/1 (0E); 52919/2967; 8; U1 | 0/1 (1E); 18056/148; 4; U1 | 0/1 (1E); 18987/1330; 3; U1 | 0/1 (1E); 97719/4679; 16; U1 |
| code-repair-typescript-affine | metacognition | exact | before_history | recovery_only | metacognition_exact_before_history_recovery_only | 0/1 (1E); 28902/969; 5; U1 | 0/1 (1E); 91279/557; 16; U1 | 1/1 (0E); 39435/1550; 6; U1 | 1/1 (0E); 23789/1045; 8; U1 |
| code-repair-typescript-affine | metacognition | exact | omit | stable | metacognition_exact_omit_stable | 0/1 (1E); 40088/1547; 7; U1 | 0/1 (1E); 95353/535; 16; U1 | 1/1 (0E); 45612/1443; 6; U1 | 1/1 (0E); 28229/1202; 9; U1 |
| code-repair-typescript-affine | metacognition | hashline | before_decision | progressive | metacognition_hashline_before_decision_progressive | 2/2 (0E); 100316/4282; 14; U2 | 0/2 (1E,I1); 69443[1/2]/211[1/2]; 18; U1 | 0/2 (2E); 71057/4540; 9; U2 | 0/2 (2E); 191462/11655; 32; U2 |
| code-repair-typescript-affine | metacognition | hashline | before_history | handoff | metacognition_hashline_before_history_handoff | 0/2 (2E); 27008/754; 5; U2 | 0/2 (2E); 16142/214; 4; U2 | 1/2 (1E); 66002/5030; 10; U2 | 0/2 (2E); 143278/11729; 31; U2 |
| code-repair-typescript-affine | metacognition | hashline | before_history | progressive | metacognition_hashline_before_history_progressive | 1/2 (1E); 82580/5118; 12; U2 | 0/2 (2E); 85801/1247; 13; U2 | 0/2 (2E); 59429/4229; 8; U2 | 0/2 (2E); 157675/16540; 28; U2 |
| code-repair-typescript-affine | metacognition | hashline | before_history | recovery_only | metacognition_hashline_before_history_recovery_only | 1/2 (1E); 139695/5448; 20; U2 | 0/2 (2E); 146751/564; 24; U2 | 2/2 (0E); 94467/5655; 13; U2 | 1/2 (1E); 122899/5960; 29; U2 |
| code-repair-typescript-affine | metacognition | hashline | omit | stable | metacognition_hashline_omit_stable | 1/2 (1E); 101827/3287; 14; U2 | 0/2 (2E); 174953/1307; 29; U2 | 0/2 (2E); 109364/2855; 14; U2 | 0/2 (2E); 155697/3871; 32; U2 |
| code-repair-typescript-affine | metacognition | patch | before_decision | progressive | metacognition_patch_before_decision_progressive | 0/1 (1E); 28802/1306; 5; U1 | 0/1 (1E); 118025/918; 16; U1 | 1/1 (0E); 42925/1435; 6; U1 | 0/1 (1E); 83960/7506; 16; U1 |
| code-repair-typescript-affine | metacognition | patch | before_history | handoff | metacognition_patch_before_history_handoff | 1/1 (0E); 65597/2708; 7; U1 | 0/1 (1E); 90977/920; 15; U1 | 1/1 (0E); 29870/1684; 5; U1 | 0/1 (1E); 68774/4279; 16; U1 |
| code-repair-typescript-affine | metacognition | patch | before_history | progressive | metacognition_patch_before_history_progressive | 0/1 (1E); 50691/4165; 7; U1 | 0/1 (1E); 8857/105; 2; U1 | 1/1 (0E); 33407/1759; 5; U1 | 0/1 (1E); 85163/8362; 16; U1 |
| code-repair-typescript-affine | metacognition | patch | before_history | recovery_only | metacognition_patch_before_history_recovery_only | 1/1 (0E); 82824/2111; 10; U1 | 0/1 (1E); 116288/345; 16; U1 | 0/1 (1E); 56365/1629; 8; U1 | 0/1 (1E); 66123/3774; 16; U1 |
| code-repair-typescript-affine | metacognition | patch | omit | stable | metacognition_patch_omit_stable | 1/1 (0E); 71038/2695; 8; U1 | 0/1 (1E); 86050/387; 14; U1 | 1/1 (0E); 69115/2987; 8; U1 | 1/1 (0E); 46676/2503; 14; U1 |
| code-repair-typescript-affine | react | declared | before_decision | progressive | react_declared_before_decision_progressive | 1/1 (0E); 54396/2143; 7; U1 | 0/1 (1E); 97210/1035; 14; U1 | 1/1 (0E); 56573/3248; 7; U1 | 0/1 (1E); 83198/5668; 16; U1 |
| code-repair-typescript-affine | react | declared | before_history | handoff | react_declared_before_history_handoff | 1/1 (0E); 80195/2463; 10; U1 | 1/1 (0E); 46594/641; 10; U1 | 1/1 (0E); 44027/1931; 6; U1 | 0/1 (1E); 80499/4723; 16; U1 |
| code-repair-typescript-affine | react | declared | before_history | progressive | react_declared_before_history_progressive | 0/1 (1E); 87887/1972; 9; U1 | 0/1 (1E); 101219/529; 13; U1 | 1/1 (0E); 45181/3038; 6; U1 | 0/1 (1E); 122279/4375; 16; U1 |
| code-repair-typescript-affine | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only | 0/1 (1E); 65632/3760; 10; U1 | 0/1 (1E); 57692/507; 10; U1 | 1/1 (0E); 51562/3230; 7; U1 | 0/1 (1E); 75993/2203; 16; U1 |
| code-repair-typescript-affine | react | declared | omit | stable | react_declared_omit_stable | 1/1 (0E); 50831/1427; 8; U1 | 0/1 (1E); 103255/528; 16; U1 | 0/1 (1E); 46054/3037; 6; U1 | 0/1 (1E); 89647/2610; 16; U1 |
| code-repair-typescript-affine | react | exact | before_decision | progressive | react_exact_before_decision_progressive | 1/1 (0E); 39875/1777; 6; U1 | 0/1 (1E); 61418/683; 9; U1 | 0/1 (1E); 16918/2461; 3; U1 | 0/1 (1E); 86114/5817; 16; U1 |
| code-repair-typescript-affine | react | exact | before_history | handoff | react_exact_before_history_handoff | 1/1 (0E); 53046/1776; 8; U1 | 1/1 (0E); 101409/746; 16; U1 | 1/1 (0E); 27026/2614; 5; U1 | 0/1 (1E); 84119/8597; 16; U1 |
| code-repair-typescript-affine | react | exact | before_history | progressive | react_exact_before_history_progressive | 0/1 (1E); 29849/2020; 5; U1 | 0/1 (1E); 106988/573; 13; U1 | 1/1 (0E); 42399/2495; 6; U1 | 0/1 (1E); 100393/5514; 16; U1 |
| code-repair-typescript-affine | react | exact | before_history | recovery_only | react_exact_before_history_recovery_only | 1/1 (0E); 70203/1906; 10; U1 | 0/1 (1E); 104932/400; 16; U1 | 1/1 (0E); 41165/2599; 7; U1 | 0/1 (1E); 66090/2094; 16; U1 |
| code-repair-typescript-affine | react | exact | omit | stable | react_exact_omit_stable | 0/1 (1E); 72976/2196; 11; U1 | 0/1 (1E); 93187/589; 16; U1 | 0/1 (1E); 31447/2252; 6; U1 | 1/1 (0E); 57562/1759; 13; U1 |
| code-repair-typescript-affine | react | hashline | before_decision | progressive | react_hashline_before_decision_progressive | 2/2 (0E); 74894/3453; 11; U2 | 0/2 (2E); 237802/612; 32; U2 | 0/2 (2E); 55177/4148; 8; U2 | 0/2 (2E); 169741/15378; 32; U2 |
| code-repair-typescript-affine | react | hashline | before_history | handoff | react_hashline_before_history_handoff | 1/2 (1E); 130192/4005; 17; U2 | 0/2 (2E); 127125/1879; 22; U2 | 2/2 (0E); 76117/6746; 12; U2 | 0/2 (2E); 148688/12048; 32; U2 |
| code-repair-typescript-affine | react | hashline | before_history | progressive | react_hashline_before_history_progressive | 1/2 (1E); 74364/2952; 11; U2 | 0/2 (2E); 232946/976; 30; U2 | 0/2 (2E); 74086/6535; 10; U2 | 0/2 (2E); 176741/16461; 32; U2 |
| code-repair-typescript-affine | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 140088/4576; 17; U2 | 0/2 (2E); 197132/1139; 30; U2 | 2/2 (0E); 74918/2827; 11; U2 | 0/2 (2E); 163502/4666; 32; U2 |
| code-repair-typescript-affine | react | hashline | omit | stable | react_hashline_omit_stable | 1/2 (1E); 139468/3701; 19; U2 | 0/2 (2E); 199098/802; 32; U2 | 2/2 (0E); 83424/4803; 12; U2 | 0/2 (2E); 183748/5124; 32; U2 |
| code-repair-typescript-affine | react | patch | before_decision | progressive | react_patch_before_decision_progressive | 0/1 (1E); 72480/2356; 9; U1 | 0/1 (1E); 105826/339; 16; U1 | 0/1 (1E); 29728/3479; 4; U1 | 0/1 (1E); 81498/6909; 16; U1 |
| code-repair-typescript-affine | react | patch | before_history | handoff | react_patch_before_history_handoff | 1/1 (0E); 36353/2166; 7; U1 | 0/1 (1E); 104377/824; 16; U1 | 0/1 (1E); 35183/2182; 5; U1 | 0/1 (1E); 63928/7320; 16; U1 |
| code-repair-typescript-affine | react | patch | before_history | progressive | react_patch_before_history_progressive | 1/1 (0E); 53249/2812; 8; U1 | 0/1 (1E); 108510/1016; 16; U1 | 0/1 (1E); 16866/1758; 3; U1 | 0/1 (1E); 88607/3881; 16; U1 |
| code-repair-typescript-affine | react | patch | before_history | recovery_only | react_patch_before_history_recovery_only | 0/1 (1E); 89166/2637; 11; U1 | 0/1 (1E); 109206/369; 16; U1 | 1/1 (0E); 38986/1470; 6; U1 | 0/1 (1E); 58217/1429; 16; U1 |
| code-repair-typescript-affine | react | patch | omit | stable | react_patch_omit_stable | 0/1 (1E); 86600/2151; 10; U1 | 0/1 (1E); 100506/440; 16; U1 | 0/1 (1E); 26285/3252; 5; U1 | 1/1 (0E); 32276/1615; 11; U1 |
| code-repair-typescript-affine | review | declared | before_decision | progressive | review_declared_before_decision_progressive | 0/1 (1E); 95539/2901; 10; U1 | 0/1 (1E); 68959/1647; 11; U1 | 1/1 (0E); 61896/3701; 7; U1 | 0/1 (1E); 80871/5815; 16; U1 |
| code-repair-typescript-affine | review | declared | before_history | handoff | review_declared_before_history_handoff | 1/1 (0E); 67952/1774; 7; U1 | 0/1 (1E); 96700/396; 16; U1 | 1/1 (0E); 28343/1744; 5; U1 | 0/1 (1E); 81755/5769; 16; U1 |
| code-repair-typescript-affine | review | declared | before_history | progressive | review_declared_before_history_progressive | 1/1 (0E); 65665/3009; 8; U1 | 0/1 (1E); 113622/403; 16; U1 | 1/1 (0E); 35330/1575; 5; U1 | 0/1 (1E); 105745/9098; 16; U1 |
| code-repair-typescript-affine | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only | 0/1 (1E); 86525/2816; 11; U1 | 0/1 (1E); 107788/430; 16; U1 | 1/1 (0E); 51938/2764; 7; U1 | 0/1 (1E); 68859/1714; 16; U1 |
| code-repair-typescript-affine | review | declared | omit | stable | review_declared_omit_stable | 0/1 (1E); 67973/2083; 11; U1 | 0/1 (1E); 104813/541; 16; U1 | 1/1 (0E); 36866/1896; 6; U1 | 1/1 (0E); 33033/2151; 11; U1 |
| code-repair-typescript-affine | review | exact | before_decision | progressive | review_exact_before_decision_progressive | 1/1 (0E); 63662/2880; 9; U1 | 0/1 (1E); 65753/669; 9; U1 | 0/1 (1E); 19537/3722; 3; U1 | 0/1 (1E); 88383/5748; 16; U1 |
| code-repair-typescript-affine | review | exact | before_history | handoff | review_exact_before_history_handoff | 1/1 (0E); 41491/2161; 6; U1 | 0/1 (1E); 95627/526; 13; U1 | 1/1 (0E); 43865/2468; 7; U1 | 0/1 (1E); 77613/6376; 16; U1 |
| code-repair-typescript-affine | review | exact | before_history | progressive | review_exact_before_history_progressive | 1/1 (0E); 55546/2557; 8; U1 | 0/1 (1E); 110917/531; 14; U1 | 1/1 (0E); 33982/1987; 5; U1 | 0/1 (1E); 99644/4893; 16; U1 |
| code-repair-typescript-affine | review | exact | before_history | recovery_only | review_exact_before_history_recovery_only | 1/1 (0E); 57917/1805; 7; U1 | 0/1 (1E); 110234/367; 16; U1 | 0/1 (1E); 41926/1634; 6; U1 | 0/1 (1E); 63839/2285; 16; U1 |
| code-repair-typescript-affine | review | exact | omit | stable | review_exact_omit_stable | 0/1 (1E); 79346/1970; 11; U1 | 0/1 (1E); 99108/470; 16; U1 | 1/1 (0E); 82585/2228; 9; U1 | 0/1 (1E); 91897/1933; 16; U1 |
| code-repair-typescript-affine | review | hashline | before_decision | progressive | review_hashline_before_decision_progressive | 2/2 (0E); 133807/5525; 17; U2 | 0/2 (1E,I1); 109078[1/2]/337[1/2]; 21; U1 | 1/2 (1E); 72927/6810; 10; U2 | 0/2 (2E); 170674/10844; 32; U2 |
| code-repair-typescript-affine | review | hashline | before_history | handoff | review_hashline_before_history_handoff | 1/2 (1E); 105164/4489; 15; U2 | 0/2 (2E); 156929/1922; 26; U2 | 1/2 (1E); 85867/5802; 13; U2 | 0/2 (2E); 153575/14058; 32; U2 |
| code-repair-typescript-affine | review | hashline | before_history | progressive | review_hashline_before_history_progressive | 1/2 (1E); 91650/4390; 14; U2 | 0/2 (1E,I1); 64553[1/2]/1535[1/2]; 21; U1 | 1/2 (1E); 102596/6960; 13; U2 | 0/2 (2E); 174396/13566; 32; U2 |
| code-repair-typescript-affine | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only | 2/2 (0E); 200811/7241; 21; U2 | 0/2 (2E); 186682/1970; 29; U2 | 2/2 (0E); 84614/3959; 12; U2 | 0/2 (2E); 191764/5405; 32; U2 |
| code-repair-typescript-affine | review | hashline | omit | stable | review_hashline_omit_stable | 0/2 (2E); 163926/4327; 22; U2 | 0/2 (2E); 176749/818; 32; U2 | 2/2 (0E); 65855/2643; 11; U2 | 0/2 (2E); 194870/6041; 32; U2 |
| code-repair-typescript-affine | review | patch | before_decision | progressive | review_patch_before_decision_progressive | 0/1 (1E); 49464/2231; 8; U1 | 0/1 (1E); 109781/987; 16; U1 | 1/1 (0E); 43362/2360; 6; U1 | 0/1 (1E); 82422/5786; 16; U1 |
| code-repair-typescript-affine | review | patch | before_history | handoff | review_patch_before_history_handoff | 1/1 (0E); 50663/2460; 7; U1 | 0/1 (1E); 88757/1211; 14; U1 | 1/1 (0E); 26980/1222; 5; U1 | 0/1 (1E); 55749/6404; 13; U1 |
| code-repair-typescript-affine | review | patch | before_history | progressive | review_patch_before_history_progressive | 0/1 (1E); 28461/1693; 5; U1 | 0/1 (1E); 104159/536; 13; U1 | 1/1 (0E); 33930/1903; 5; U1 | 0/1 (1E); 89159/7185; 16; U1 |
| code-repair-typescript-affine | review | patch | before_history | recovery_only | review_patch_before_history_recovery_only | 1/1 (0E); 77073/2263; 11; U1 | 0/1 (1E); 108714/387; 16; U1 | 1/1 (0E); 40096/3450; 6; U1 | 0/1 (1E); 62142/2987; 16; U1 |
| code-repair-typescript-affine | review | patch | omit | stable | review_patch_omit_stable | 0/1 (1E); 73478/2612; 11; U1 | 0/1 (1E); 91717/411; 16; U1 | 1/1 (0E); 44279/2161; 6; U1 | 0/1 (1E); 93262/3379; 16; U1 |


---

## O531 — 2026-12-25

Deux éditeurs, deux architectures, effort standard ou budget_aware. Ne pas réduire ce dernier aux seuls rappels.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 3; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review; éditeur : hashline, declared; effort : budget_aware, standard; catalogue : omit, before_history ; classement : stable, handoff, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261225T064745-57d2372120fcb00a) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-531.json) · SDK `1f037438e0ec8f04e2006e47ae8defeedf0ebf45`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 216 | 132 | 84 | 0 | 11876313 (216/216) | 424526 (216/216) | 1705 (216/216) | 216/216 |
| gemma4:31b | 216 | 18 | 190 | indeterminate=8 | 16053436 (208/216) | 141607 (208/216) | 2683 (216/216) | 208/216 |
| mimo-v2.6-pro | 216 | 152 | 64 | 0 | 8681280 (216/216) | 499793 (216/216) | 1282 (216/216) | 216/216 |
| gpt-oss:120b | 216 | 61 | 154 | blocked=1 | 15525367 (216/216) | 785675 (216/216) | 3245 (216/216) | 216/216 |
| TOTAL | 864 | 363 | 492 | indeterminate=8, blocked=1 | 52136396 (856/864) | 1851601 (856/864) | 8915 (864/864) | 856/864 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Éditeur | Effort | Placement | Rang | Harnais source | D | G | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-python-clamp | react | declared | budget_aware | before_history | handoff | react_declared_before_history_handoff_budget_aware | 2/3 (1E); 95577/5109; 16; U3 | 0/3 (3E); 138669/2571; 25; U3 | 1/3 (2E); 114593/10046; 16; U3 | 3/3 (0E); 152640/9070; 35; U3 |
| code-repair-python-clamp | react | declared | budget_aware | before_history | recovery_only | react_declared_before_history_recovery_only_budget_aware | 3/3 (0E); 185801/5084; 25; U3 | 0/3 (3E); 121200/1246; 24; U3 | 3/3 (0E); 125015/5768; 18; U3 | 1/3 (2E); 212266/6819; 46; U3 |
| code-repair-python-clamp | react | declared | budget_aware | omit | stable | react_declared_omit_stable_budget_aware | 2/3 (1E); 111241/5190; 19; U3 | 1/3 (2E); 130264/1506; 27; U3 | 3/3 (0E); 106285/4726; 17; U3 | 3/3 (0E); 140877/5854; 39; U3 |
| code-repair-python-clamp | react | declared | standard | before_history | handoff | react_declared_before_history_handoff | 3/3 (0E); 189837/8073; 26; U3 | 1/3 (2E); 231372/2484; 38; U3 | 3/3 (0E); 134157/9172; 20; U3 | 0/3 (3E); 250071/16975; 48; U3 |
| code-repair-python-clamp | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 2/3 (1E); 231644/8100; 29; U3 | 1/3 (2E); 332231/1386; 48; U3 | 1/3 (2E); 119093/9932; 15; U3 | 1/3 (2E); 228738/13529; 41; U3 |
| code-repair-python-clamp | react | declared | standard | omit | stable | react_declared_omit_stable | 1/3 (2E); 200775/6511; 30; U3 | 0/3 (3E); 297379/1259; 48; U3 | 1/3 (2E); 120504/7517; 16; U3 | 1/3 (2E); 253387/12687; 47; U3 |
| code-repair-python-clamp | react | hashline | budget_aware | before_history | handoff | react_hashline_before_history_handoff_budget_aware | 2/3 (1E); 80784/3830; 15; U3 | 0/3 (3E); 181471/3801; 32; U3 | 2/3 (1E); 106831/11241; 17; U3 | 0/3 (3E); 190704/24260; 44; U3 |
| code-repair-python-clamp | react | hashline | budget_aware | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_aware | 1/3 (2E); 94745/4400; 16; U3 | 0/3 (3E); 240313/2207; 39; U3 | 2/3 (1E); 136167/6206; 20; U3 | 2/3 (1E); 174571/8978; 45; U3 |
| code-repair-python-clamp | react | hashline | budget_aware | omit | stable | react_hashline_omit_stable_budget_aware | 2/3 (1E); 129522/4297; 21; U3 | 0/3 (3E); 310403/1599; 47; U3 | 3/3 (0E); 120709/7074; 20; U3 | 3/3 (0E); 144610/6528; 41; U3 |
| code-repair-python-clamp | react | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 3/3 (0E); 154852/7117; 23; U3 | 0/3 (3E); 157645/3773; 29; U3 | 1/3 (2E); 78755/7397; 14; U3 | 0/3 (3E); 233505/20493; 48; U3 |
| code-repair-python-clamp | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/3 (3E); 267764/6517; 33; U3 | 0/3 (3E); 268997/1345; 41; U3 | 2/3 (1E); 150793/8492; 19; U3 | 0/3 (3E); 289731/11400; 48; U3 |
| code-repair-python-clamp | react | hashline | standard | omit | stable | react_hashline_omit_stable | 2/3 (1E); 222399/7332; 30; U3 | 0/3 (3E); 286478/1799; 46; U3 | 2/3 (1E); 168060/8645; 20; U3 | 0/3 (3E); 246280/9849; 48; U3 |
| code-repair-python-clamp | review | declared | budget_aware | before_history | handoff | review_declared_before_history_handoff_budget_aware | 3/3 (0E); 132233/5992; 20; U3 | 0/3 (3E); 166139/2431; 27; U3 | 3/3 (0E); 110164/6327; 18; U3 | 0/3 (3E); 233652/23751; 48; U3 |
| code-repair-python-clamp | review | declared | budget_aware | before_history | recovery_only | review_declared_before_history_recovery_only_budget_aware | 1/3 (2E); 88070/2645; 14; U3 | 0/3 (3E); 289130/1580; 44; U3 | 3/3 (0E); 113352/4026; 17; U3 | 1/3 (2E); 263541/9294; 47; U3 |
| code-repair-python-clamp | review | declared | budget_aware | omit | stable | review_declared_omit_stable_budget_aware | 2/3 (1E); 109464/4622; 20; U3 | 0/3 (3E); 205419/1395; 35; U3 | 3/3 (0E); 114037/4399; 18; U3 | 1/3 (2E); 163338/7336; 43; U3 |
| code-repair-python-clamp | review | declared | standard | before_history | handoff | review_declared_before_history_handoff | 3/3 (0E); 177601/9813; 24; U3 | 0/3 (3E); 235117/3330; 37; U3 | 2/3 (1E); 83511/6605; 14; U3 | 2/3 (1E); 228719/13153; 43; U3 |
| code-repair-python-clamp | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 2/3 (1E); 231781/6376; 31; U3 | 1/3 (1E,I1); 150556[2/3]/1260[2/3]; 30; U2 | 3/3 (0E); 142960/6841; 19; U3 | 1/3 (2E); 253558/14933; 45; U3 |
| code-repair-python-clamp | review | declared | standard | omit | stable | review_declared_omit_stable | 3/3 (0E); 181462/5757; 26; U3 | 0/3 (3E); 265515/1144; 48; U3 | 3/3 (0E); 122630/6928; 18; U3 | 0/3 (3E); 261464/8250; 48; U3 |
| code-repair-python-clamp | review | hashline | budget_aware | before_history | handoff | review_hashline_before_history_handoff_budget_aware | 3/3 (0E); 100862/5367; 17; U3 | 0/3 (3E); 181097/3395; 31; U3 | 1/3 (2E); 78537/8577; 14; U3 | 0/3 (3E); 209287/30752; 48; U3 |
| code-repair-python-clamp | review | hashline | budget_aware | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_aware | 2/3 (1E); 75840/3434; 15; U3 | 0/3 (3E); 283813/1602; 44; U3 | 2/3 (1E); 130146/5124; 19; U3 | 1/3 (2E); 221900/11095; 47; U3 |
| code-repair-python-clamp | review | hashline | budget_aware | omit | stable | review_hashline_omit_stable_budget_aware | 1/3 (2E); 123508/4504; 19; U3 | 0/3 (3E); 111969/981; 26; U3 | 2/3 (1E); 189979/6529; 25; U3 | 3/3 (0E); 164629/7116; 41; U3 |
| code-repair-python-clamp | review | hashline | standard | before_history | handoff | review_hashline_before_history_handoff | 3/3 (0E); 127700/7037; 21; U3 | 0/3 (3E); 157109/3424; 28; U3 | 3/3 (0E); 83892/5689; 15; U3 | 1/3 (2E); 228486/19663; 48; U3 |
| code-repair-python-clamp | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 2/3 (1E); 217101/7721; 31; U3 | 0/3 (3E); 329688/1349; 48; U3 | 2/3 (1E); 153361/5698; 20; U3 | 0/3 (3E); 275424/17207; 48; U3 |
| code-repair-python-clamp | review | hashline | standard | omit | stable | review_hashline_omit_stable | 1/3 (2E); 216899/7632; 28; U3 | 0/3 (3E); 322673/1609; 48; U3 | 3/3 (0E); 159600/7566; 20; U3 | 0/3 (3E); 239872/12311; 48; U3 |
| code-repair-python-threshold | react | declared | budget_aware | before_history | handoff | react_declared_before_history_handoff_budget_aware | 2/3 (1E); 153772/6399; 22; U3 | 0/3 (3E); 101965/1411; 19; U3 | 1/3 (2E); 112914/8554; 16; U3 | 1/3 (1E,B1); 125389/5514; 28; U3 |
| code-repair-python-threshold | react | declared | budget_aware | before_history | recovery_only | react_declared_before_history_recovery_only_budget_aware | 2/3 (1E); 210711/7007; 26; U3 | 0/3 (3E); 283034/2364; 44; U3 | 3/3 (0E); 124474/5589; 18; U3 | 2/3 (1E); 160410/6819; 40; U3 |
| code-repair-python-threshold | react | declared | budget_aware | omit | stable | react_declared_omit_stable_budget_aware | 1/3 (2E); 67635/2615; 11; U3 | 1/3 (2E); 263379/1699; 43; U3 | 3/3 (0E); 133135/5681; 20; U3 | 1/3 (2E); 224817/8938; 47; U3 |
| code-repair-python-threshold | react | declared | standard | before_history | handoff | react_declared_before_history_handoff | 2/3 (1E); 157117/6346; 24; U3 | 1/3 (2E); 268074/1433; 41; U3 | 2/3 (1E); 91046/5947; 16; U3 | 1/3 (2E); 208515/9427; 44; U3 |
| code-repair-python-threshold | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/3 (3E); 269044/7510; 34; U3 | 0/3 (3E); 241544/1290; 41; U3 | 1/3 (2E); 152294/6759; 18; U3 | 1/3 (2E); 233356/7432; 43; U3 |
| code-repair-python-threshold | react | declared | standard | omit | stable | react_declared_omit_stable | 1/3 (2E); 210507/6346; 30; U3 | 0/3 (3E); 290341/1274; 48; U3 | 2/3 (1E); 153546/9516; 20; U3 | 0/3 (3E); 235283/6361; 48; U3 |
| code-repair-python-threshold | react | hashline | budget_aware | before_history | handoff | react_hashline_before_history_handoff_budget_aware | 0/3 (3E); 121176/3792; 18; U3 | 0/3 (3E); 123495/870; 24; U3 | 3/3 (0E); 97310/6089; 17; U3 | 0/3 (3E); 224847/12714; 48; U3 |
| code-repair-python-threshold | react | hashline | budget_aware | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_aware | 1/3 (2E); 166241/6009; 25; U3 | 0/3 (3E); 241899/1795; 39; U3 | 2/3 (1E); 120148/5558; 18; U3 | 2/3 (1E); 216699/7913; 45; U3 |
| code-repair-python-threshold | react | hashline | budget_aware | omit | stable | react_hashline_omit_stable_budget_aware | 2/3 (1E); 157472/5260; 24; U3 | 0/3 (3E); 299385/1335; 48; U3 | 3/3 (0E); 141306/7668; 21; U3 | 0/3 (3E); 208667/9214; 48; U3 |
| code-repair-python-threshold | react | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 1/3 (2E); 219946/7013; 27; U3 | 0/3 (3E); 178860/3283; 31; U3 | 1/3 (2E); 123939/10146; 18; U3 | 1/3 (2E); 208555/9265; 48; U3 |
| code-repair-python-threshold | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 2/3 (1E); 211733/6142; 27; U3 | 0/3 (3E); 301585/1517; 47; U3 | 1/3 (2E); 170463/7326; 21; U3 | 0/3 (3E); 311432/7349; 48; U3 |
| code-repair-python-threshold | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/3 (3E); 281714/7428; 37; U3 | 0/3 (3E); 314100/1177; 48; U3 | 1/3 (2E); 125202/7738; 19; U3 | 0/3 (3E); 256634/7228; 48; U3 |
| code-repair-python-threshold | review | declared | budget_aware | before_history | handoff | review_declared_before_history_handoff_budget_aware | 3/3 (0E); 113133/4713; 18; U3 | 0/3 (3E); 111184/1513; 21; U3 | 3/3 (0E); 119139/6606; 18; U3 | 1/3 (2E); 245698/12093; 46; U3 |
| code-repair-python-threshold | review | declared | budget_aware | before_history | recovery_only | review_declared_before_history_recovery_only_budget_aware | 1/3 (2E); 172525/5914; 25; U3 | 0/3 (3E); 204138/1258; 34; U3 | 3/3 (0E); 125371/5486; 18; U3 | 2/3 (1E); 139037/6298; 39; U3 |
| code-repair-python-threshold | review | declared | budget_aware | omit | stable | review_declared_omit_stable_budget_aware | 1/3 (2E); 184071/5374; 27; U3 | 0/3 (2E,I1); 127859[2/3]/1299[2/3]; 28; U2 | 3/3 (0E); 110584/4770; 18; U3 | 1/3 (2E); 189601/6432; 43; U3 |
| code-repair-python-threshold | review | declared | standard | before_history | handoff | review_declared_before_history_handoff | 3/3 (0E); 143781/5623; 19; U3 | 0/3 (3E); 269951/3454; 38; U3 | 2/3 (1E); 72187/5751; 13; U3 | 1/3 (2E); 201714/10043; 42; U3 |
| code-repair-python-threshold | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 3/3 (0E); 185282/5921; 26; U3 | 2/3 (1E); 261072/2366; 42; U3 | 3/3 (0E); 122922/8677; 19; U3 | 0/3 (3E); 266216/7366; 48; U3 |
| code-repair-python-threshold | review | declared | standard | omit | stable | review_declared_omit_stable | 0/3 (3E); 195550/6051; 30; U3 | 2/3 (1E); 268464/2023; 45; U3 | 2/3 (1E); 114595/5543; 18; U3 | 0/3 (3E); 254347/7162; 48; U3 |
| code-repair-python-threshold | review | hashline | budget_aware | before_history | handoff | review_hashline_before_history_handoff_budget_aware | 3/3 (0E); 125155/5352; 20; U3 | 0/3 (3E); 167640/2228; 29; U3 | 3/3 (0E); 111356/9799; 18; U3 | 0/3 (3E); 219990/14235; 48; U3 |
| code-repair-python-threshold | review | hashline | budget_aware | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_aware | 3/3 (0E); 117550/4579; 19; U3 | 0/3 (3E); 214975/1085; 34; U3 | 2/3 (1E); 127965/4782; 18; U3 | 1/3 (2E); 210284/7534; 45; U3 |
| code-repair-python-threshold | review | hashline | budget_aware | omit | stable | review_hashline_omit_stable_budget_aware | 3/3 (0E); 163699/5533; 25; U3 | 0/3 (3E); 264052/1842; 45; U3 | 3/3 (0E); 138222/5826; 22; U3 | 2/3 (1E); 148807/8991; 43; U3 |
| code-repair-python-threshold | review | hashline | standard | before_history | handoff | review_hashline_before_history_handoff | 3/3 (0E); 164603/7231; 23; U3 | 0/3 (3E); 151186/4530; 27; U3 | 2/3 (1E); 99551/3808; 16; U3 | 0/3 (3E); 228517/11867; 48; U3 |
| code-repair-python-threshold | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/3 (3E); 286163/7449; 34; U3 | 0/3 (3E); 324618/1762; 46; U3 | 2/3 (1E); 138483/6293; 20; U3 | 1/3 (2E); 230529/9914; 47; U3 |
| code-repair-python-threshold | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/3 (3E); 225773/6208; 33; U3 | 0/3 (3E); 283620/1602; 48; U3 | 2/3 (1E); 125626/6414; 18; U3 | 0/3 (3E); 276756/6653; 48; U3 |
| code-repair-typescript-affine | react | declared | budget_aware | before_history | handoff | react_declared_before_history_handoff_budget_aware | 3/3 (0E); 119569/5681; 20; U3 | 0/3 (3E); 202756/2859; 31; U3 | 2/3 (1E); 100186/9721; 16; U3 | 1/3 (2E); 185732/15792; 41; U3 |
| code-repair-typescript-affine | react | declared | budget_aware | before_history | recovery_only | react_declared_before_history_recovery_only_budget_aware | 1/3 (2E); 122049/5048; 18; U3 | 0/3 (3E); 295279/1505; 48; U3 | 3/3 (0E); 125764/5465; 18; U3 | 2/3 (1E); 160212/6677; 38; U3 |
| code-repair-typescript-affine | react | declared | budget_aware | omit | stable | react_declared_omit_stable_budget_aware | 3/3 (0E); 140969/6274; 23; U3 | 2/3 (1E); 207079/1684; 39; U3 | 2/3 (1E); 104883/6093; 17; U3 | 0/3 (3E); 253580/7606; 48; U3 |
| code-repair-typescript-affine | react | declared | standard | before_history | handoff | react_declared_before_history_handoff | 3/3 (0E); 209478/8024; 26; U3 | 1/3 (2E); 189439/2379; 34; U3 | 0/3 (3E); 72036/5577; 12; U3 | 0/3 (3E); 262185/15042; 48; U3 |
| code-repair-typescript-affine | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/3 (3E); 237058/6763; 29; U3 | 2/3 (0E,I1); 165910[2/3]/1447[2/3]; 32; U2 | 1/3 (2E); 107575/6665; 16; U3 | 0/3 (3E); 233063/5962; 48; U3 |
| code-repair-typescript-affine | react | declared | standard | omit | stable | react_declared_omit_stable | 2/3 (1E); 182509/6052; 29; U3 | 1/3 (1E,I1); 151995[2/3]/1050[2/3]; 32; U2 | 3/3 (0E); 123393/6947; 18; U3 | 1/3 (2E); 227128/7899; 44; U3 |
| code-repair-typescript-affine | react | hashline | budget_aware | before_history | handoff | react_hashline_before_history_handoff_budget_aware | 2/3 (1E); 132755/5854; 19; U3 | 0/3 (3E); 194870/3345; 33; U3 | 1/3 (2E); 107634/9917; 16; U3 | 0/3 (3E); 213830/19105; 48; U3 |
| code-repair-typescript-affine | react | hashline | budget_aware | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_aware | 0/3 (3E); 76725/2459; 14; U3 | 0/3 (3E); 184504/1241; 34; U3 | 3/3 (0E); 126696/5654; 20; U3 | 3/3 (0E); 127876/5533; 37; U3 |
| code-repair-typescript-affine | react | hashline | budget_aware | omit | stable | react_hashline_omit_stable_budget_aware | 2/3 (1E); 120541/4448; 21; U3 | 0/3 (3E); 277143/1264; 43; U3 | 1/3 (2E); 83358/3390; 16; U3 | 2/3 (1E); 166305/7134; 45; U3 |
| code-repair-typescript-affine | react | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 3/3 (0E); 172294/7178; 24; U3 | 0/3 (3E); 170426/4128; 30; U3 | 2/3 (1E); 112933/9126; 16; U3 | 0/3 (3E); 260561/18261; 48; U3 |
| code-repair-typescript-affine | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 2/3 (1E); 215297/9379; 27; U3 | 0/3 (3E); 327523/1560; 47; U3 | 1/3 (2E); 140197/9693; 19; U3 | 0/3 (3E); 273077/7552; 48; U3 |
| code-repair-typescript-affine | react | hashline | standard | omit | stable | react_hashline_omit_stable | 1/3 (2E); 241082/6964; 31; U3 | 0/3 (3E); 317569/1265; 48; U3 | 0/3 (3E); 109879/8425; 17; U3 | 0/3 (3E); 205487/6449; 48; U3 |
| code-repair-typescript-affine | review | declared | budget_aware | before_history | handoff | review_declared_before_history_handoff_budget_aware | 2/3 (1E); 113152/4578; 17; U3 | 0/3 (3E); 188483/3116; 32; U3 | 1/3 (2E); 128587/10610; 17; U3 | 0/3 (3E); 231789/21057; 48; U3 |
| code-repair-typescript-affine | review | declared | budget_aware | before_history | recovery_only | review_declared_before_history_recovery_only_budget_aware | 1/3 (2E); 120878/4321; 18; U3 | 0/3 (3E); 254364/1411; 39; U3 | 2/3 (1E); 108273/3455; 16; U3 | 2/3 (1E); 157322/5731; 36; U3 |
| code-repair-typescript-affine | review | declared | budget_aware | omit | stable | review_declared_omit_stable_budget_aware | 1/3 (2E); 102683/3001; 16; U3 | 2/3 (1E); 169780/1941; 32; U3 | 3/3 (0E); 113593/4704; 18; U3 | 1/3 (2E); 184302/6336; 44; U3 |
| code-repair-typescript-affine | review | declared | standard | before_history | handoff | review_declared_before_history_handoff | 3/3 (0E); 151980/6280; 22; U3 | 0/3 (3E); 241774/2647; 39; U3 | 2/3 (1E); 154065/8245; 19; U3 | 1/3 (2E); 229097/15311; 47; U3 |
| code-repair-typescript-affine | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 3/3 (0E); 243713/7657; 32; U3 | 0/3 (3E); 347062/1083; 48; U3 | 3/3 (0E); 110738/6644; 17; U3 | 0/3 (3E); 235674/7061; 48; U3 |
| code-repair-typescript-affine | review | declared | standard | omit | stable | review_declared_omit_stable | 0/3 (3E); 252134/6052; 33; U3 | 0/3 (1E,I2); 77053[1/3]/348[1/3]; 20; U1 | 3/3 (0E); 122555/6796; 19; U3 | 1/3 (2E); 202281/6742; 44; U3 |
| code-repair-typescript-affine | review | hashline | budget_aware | before_history | handoff | review_hashline_before_history_handoff_budget_aware | 3/3 (0E); 113465/7150; 18; U3 | 0/3 (3E); 199834/3691; 33; U3 | 0/3 (3E); 102102/10314; 15; U3 | 0/3 (3E); 213270/22206; 45; U3 |
| code-repair-typescript-affine | review | hashline | budget_aware | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_aware | 2/3 (1E); 138786/4973; 20; U3 | 0/3 (1E,I2); 44396[1/3]/590[1/3]; 35; U1 | 2/3 (1E); 114380/6966; 17; U3 | 1/3 (2E); 154380/7480; 45; U3 |
| code-repair-typescript-affine | review | hashline | budget_aware | omit | stable | review_hashline_omit_stable_budget_aware | 2/3 (1E); 114373/4711; 19; U3 | 0/3 (3E); 161265/1925; 33; U3 | 2/3 (1E); 164089/5314; 23; U3 | 2/3 (1E); 140642/5938; 41; U3 |
| code-repair-typescript-affine | review | hashline | standard | before_history | handoff | review_hashline_before_history_handoff | 3/3 (0E); 115982/5264; 19; U3 | 0/3 (3E); 168192/4587; 30; U3 | 3/3 (0E); 91785/6462; 16; U3 | 0/3 (3E); 228138/21455; 48; U3 |
| code-repair-typescript-affine | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 2/3 (1E); 190261/5622; 26; U3 | 0/3 (3E); 293844/1861; 44; U3 | 3/3 (0E); 111528/6573; 18; U3 | 0/3 (3E); 298349/8102; 48; U3 |
| code-repair-typescript-affine | review | hashline | standard | omit | stable | review_hashline_omit_stable | 2/3 (1E); 196765/6518; 31; U3 | 0/3 (3E); 271829/1794; 47; U3 | 2/3 (1E); 130142/6186; 19; U3 | 2/3 (1E); 193737/7179; 46; U3 |


---

## O533 — 2026-12-25

ReAct, six variantes d’effort, édition et classement croisés.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react; éditeur : hashline, declared; effort : budget_hints, read_guidance, reserve_report, guarded_report, budget_aware, standard; catalogue : omit, before_history ; classement : stable, handoff, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261225T135848-52b86816fa2f7e2e) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-533.json) · SDK `3c35a28df3a1b148248ee6a2c1bb48f1ba24b94d`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 288 | 224 | 64 | 0 | 15639210 (288/288) | 588119 (288/288) | 2224 (288/288) | 288/288 |
| gemma4:31b | 288 | 28 | 254 | indeterminate=6 | 22133907 (282/288) | 208650 (282/288) | 3683 (288/288) | 282/288 |
| mimo-v2.6-pro | 288 | 200 | 88 | 0 | 10869712 (288/288) | 686109 (288/288) | 1653 (288/288) | 288/288 |
| gpt-oss:120b | 288 | 115 | 171 | blocked=1, indeterminate=1 | 18604548 (286/288) | 1102337 (286/288) | 4171 (288/288) | 286/288 |
| TOTAL | 1152 | 567 | 577 | blocked=1, indeterminate=7 | 67247377 (1144/1152) | 2585215 (1144/1152) | 11731 (1152/1152) | 1144/1152 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Arch.=react; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Éditeur | Effort | Placement | Rang | Harnais source | D | G | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-python-clamp | declared | budget_aware | before_history | handoff | react_declared_before_history_handoff_budget_aware | 1/2 (1E); 58144/3166; 10; U2 | 0/2 (2E); 173744/1458; 27; U2 | 0/2 (2E); 36194/5669; 7; U2 | 1/2 (1E); 155225/13678; 30; U2 |
| code-repair-python-clamp | declared | budget_aware | before_history | recovery_only | react_declared_before_history_recovery_only_budget_aware | 2/2 (0E); 114884/5821; 14; U2 | 1/2 (1E); 191736/993; 29; U2 | 2/2 (0E); 81362/3727; 12; U2 | 2/2 (0E); 110396/4676; 27; U2 |
| code-repair-python-clamp | declared | budget_aware | omit | stable | react_declared_omit_stable_budget_aware | 1/2 (1E); 68979/2974; 12; U2 | 0/2 (2E); 147607/1244; 26; U2 | 2/2 (0E); 76541/3877; 12; U2 | 1/2 (1E); 95640/4086; 27; U2 |
| code-repair-python-clamp | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 2/2 (0E); 105598/4845; 16; U2 | 0/2 (2E); 116702/1906; 20; U2 | 1/2 (1E); 49137/5879; 9; U2 | 0/2 (2E); 164988/12168; 32; U2 |
| code-repair-python-clamp | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 2/2 (0E); 171844/7429; 22; U2 | 1/2 (1E); 172772/964; 27; U2 | 2/2 (0E); 90136/4053; 12; U2 | 2/2 (0E); 107647/4171; 26; U2 |
| code-repair-python-clamp | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 2/2 (0E); 85238/3970; 14; U2 | 0/2 (2E); 162155/1349; 27; U2 | 2/2 (0E); 76298/4443; 12; U2 | 1/2 (1E); 111329/4060; 26; U2 |
| code-repair-python-clamp | declared | guarded_report | before_history | handoff | react_declared_before_history_handoff_guarded_report | 2/2 (0E); 71587/3377; 12; U2 | 0/2 (2E); 141105/2984; 23; U2 | 1/2 (1E); 66118/4532; 11; U2 | 0/2 (2E); 121351/13473; 26; U2 |
| code-repair-python-clamp | declared | guarded_report | before_history | recovery_only | react_declared_before_history_recovery_only_guarded_report | 1/2 (1E); 132049/4512; 17; U2 | 1/2 (1E); 134383/1235; 23; U2 | 2/2 (0E); 84012/4629; 12; U2 | 1/2 (1E); 124314/5045; 26; U2 |
| code-repair-python-clamp | declared | guarded_report | omit | stable | react_declared_omit_stable_guarded_report | 1/2 (1E); 82248/2814; 14; U2 | 0/2 (2E); 171352/1228; 28; U2 | 2/2 (0E); 83366/4814; 12; U2 | 2/2 (0E); 76991/2894; 22; U2 |
| code-repair-python-clamp | declared | read_guidance | before_history | handoff | react_declared_before_history_handoff_read_guidance | 2/2 (0E); 65761/3771; 12; U2 | 0/2 (2E); 135004/2414; 22; U2 | 1/2 (1E); 60214/7665; 10; U2 | 0/2 (2E); 163744/12493; 32; U2 |
| code-repair-python-clamp | declared | read_guidance | before_history | recovery_only | react_declared_before_history_recovery_only_read_guidance | 2/2 (0E); 129863/3854; 17; U2 | 1/2 (1E); 173587/1382; 28; U2 | 2/2 (0E); 88012/5050; 12; U2 | 1/2 (1E); 132405/4050; 26; U2 |
| code-repair-python-clamp | declared | read_guidance | omit | stable | react_declared_omit_stable_read_guidance | 2/2 (0E); 115871/4427; 17; U2 | 0/2 (2E); 185579/1088; 27; U2 | 2/2 (0E); 70564/3469; 12; U2 | 2/2 (0E); 99003/5574; 28; U2 |
| code-repair-python-clamp | declared | reserve_report | before_history | handoff | react_declared_before_history_handoff_reserve_report | 2/2 (0E); 76267/4023; 12; U2 | 0/2 (2E); 113732/1823; 20; U2 | 2/2 (0E); 86224/6754; 13; U2 | 1/2 (1E); 147026/14459; 30; U2 |
| code-repair-python-clamp | declared | reserve_report | before_history | recovery_only | react_declared_before_history_recovery_only_reserve_report | 2/2 (0E); 129628/4492; 18; U2 | 0/2 (2E); 157229/843; 26; U2 | 2/2 (0E); 84637/5798; 12; U2 | 1/2 (1E); 92401/3576; 25; U2 |
| code-repair-python-clamp | declared | reserve_report | omit | stable | react_declared_omit_stable_reserve_report | 2/2 (0E); 103276/4828; 17; U2 | 0/2 (2E); 201065/1179; 32; U2 | 1/2 (1E); 48756/3010; 9; U2 | 1/2 (1E); 107892/4588; 30; U2 |
| code-repair-python-clamp | declared | standard | before_history | handoff | react_declared_before_history_handoff | 2/2 (0E); 113706/6517; 15; U2 | 0/2 (2E); 133138/1927; 22; U2 | 1/2 (1E); 74440/9551; 12; U2 | 0/2 (2E); 146394/12591; 32; U2 |
| code-repair-python-clamp | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 2/2 (0E); 157590/4040; 21; U2 | 0/2 (2E); 218043/799; 32; U2 | 1/2 (1E); 86431/5751; 11; U2 | 2/2 (0E); 85790/4355; 24; U2 |
| code-repair-python-clamp | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 157713/4565; 22; U2 | 0/2 (2E); 195668/858; 32; U2 | 2/2 (0E); 91870/4745; 12; U2 | 2/2 (0E); 112925/6241; 27; U2 |
| code-repair-python-clamp | hashline | budget_aware | before_history | handoff | react_hashline_before_history_handoff_budget_aware | 1/2 (1E); 49779/2968; 9; U2 | 0/2 (2E); 118627/2734; 21; U2 | 1/2 (1E); 64263/6945; 10; U2 | 0/2 (2E); 147306/12924; 32; U2 |
| code-repair-python-clamp | hashline | budget_aware | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_aware | 1/2 (1E); 65670/3286; 12; U2 | 1/2 (1E); 146220/1138; 25; U2 | 1/2 (1E); 51446/3457; 10; U2 | 1/2 (1E); 149470/7200; 30; U2 |
| code-repair-python-clamp | hashline | budget_aware | omit | stable | react_hashline_omit_stable_budget_aware | 1/2 (1E); 43230/1760; 7; U2 | 0/2 (2E); 106943/569; 20; U2 | 1/2 (1E); 52106/2027; 10; U2 | 2/2 (0E); 75593/3634; 24; U2 |
| code-repair-python-clamp | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 2/2 (0E); 98235/4183; 15; U2 | 0/2 (2E); 111778/2060; 20; U2 | 0/2 (2E); 47508/6114; 8; U2 | 0/2 (2E); 142306/11792; 32; U2 |
| code-repair-python-clamp | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 89454/4075; 15; U2 | 0/2 (2E); 181363/1771; 28; U2 | 1/2 (1E); 68388/5085; 11; U2 | 2/2 (0E); 105258/6015; 28; U2 |
| code-repair-python-clamp | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 2/2 (0E); 136287/4188; 21; U2 | 0/2 (2E); 176663/1050; 32; U2 | 2/2 (0E); 69223/4153; 12; U2 | 2/2 (0E); 95094/4601; 28; U2 |
| code-repair-python-clamp | hashline | guarded_report | before_history | handoff | react_hashline_before_history_handoff_guarded_report | 2/2 (0E); 92837/3073; 14; U2 | 0/2 (2E); 129056/2896; 22; U2 | 2/2 (0E); 77653/3674; 12; U2 | 0/2 (2E); 116029/13267; 26; U2 |
| code-repair-python-clamp | hashline | guarded_report | before_history | recovery_only | react_hashline_before_history_recovery_only_guarded_report | 2/2 (0E); 113311/4151; 15; U2 | 0/2 (2E); 172919/1968; 28; U2 | 1/2 (1E); 55946/4542; 10; U2 | 1/2 (1E); 143319/8363; 28; U2 |
| code-repair-python-clamp | hashline | guarded_report | omit | stable | react_hashline_omit_stable_guarded_report | 2/2 (0E); 68530/4305; 11; U2 | 0/2 (2E); 167825/1415; 30; U2 | 2/2 (0E); 87449/4689; 13; U2 | 0/2 (2E); 119660/6237; 32; U2 |
| code-repair-python-clamp | hashline | read_guidance | before_history | handoff | react_hashline_before_history_handoff_read_guidance | 2/2 (0E); 63109/2792; 11; U2 | 0/2 (2E); 122808/2112; 21; U2 | 2/2 (0E); 74673/4573; 12; U2 | 0/2 (2E); 158434/21089; 32; U2 |
| code-repair-python-clamp | hashline | read_guidance | before_history | recovery_only | react_hashline_before_history_recovery_only_read_guidance | 1/2 (1E); 109420/4666; 16; U2 | 0/2 (2E); 184002/1436; 29; U2 | 2/2 (0E); 60172/3206; 11; U2 | 1/2 (1E); 132919/5927; 32; U2 |
| code-repair-python-clamp | hashline | read_guidance | omit | stable | react_hashline_omit_stable_read_guidance | 1/2 (1E); 128871/5115; 19; U2 | 0/2 (2E); 146405/780; 26; U2 | 2/2 (0E); 72172/4499; 13; U2 | 0/2 (2E); 177729/7789; 32; U2 |
| code-repair-python-clamp | hashline | reserve_report | before_history | handoff | react_hashline_before_history_handoff_reserve_report | 2/2 (0E); 84087/3594; 12; U2 | 0/2 (2E); 199846/1491; 32; U2 | 1/2 (1E); 71950/4825; 11; U2 | 0/2 (2E); 147687/20920; 32; U2 |
| code-repair-python-clamp | hashline | reserve_report | before_history | recovery_only | react_hashline_before_history_recovery_only_reserve_report | 1/2 (1E); 159848/4909; 21; U2 | 0/2 (2E); 150329/1285; 25; U2 | 2/2 (0E); 95992/4848; 15; U2 | 0/2 (2E); 124760/7559; 32; U2 |
| code-repair-python-clamp | hashline | reserve_report | omit | stable | react_hashline_omit_stable_reserve_report | 2/2 (0E); 69572/3281; 12; U2 | 0/2 (2E); 214627/1008; 32; U2 | 1/2 (1E); 95945/6925; 14; U2 | 2/2 (0E); 80451/4002; 25; U2 |
| code-repair-python-clamp | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 1/2 (1E); 129557/5793; 18; U2 | 0/2 (2E); 121196/2435; 21; U2 | 1/2 (1E); 72363/5759; 11; U2 | 0/2 (2E); 146718/15566; 29; U2 |
| code-repair-python-clamp | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 1/2 (1E); 153818/5880; 21; U2 | 0/2 (2E); 215048/804; 32; U2 | 0/2 (2E); 75441/7034; 12; U2 | 0/2 (2E); 165263/5316; 32; U2 |
| code-repair-python-clamp | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 153985/4654; 20; U2 | 0/2 (2E); 213886/785; 32; U2 | 1/2 (1E); 66001/4425; 10; U2 | 0/2 (2E); 191650/9601; 32; U2 |
| code-repair-python-floor | declared | budget_aware | before_history | handoff | react_declared_before_history_handoff_budget_aware | 2/2 (0E); 128300/4359; 15; U2 | 0/2 (2E); 126474/2762; 21; U2 | 1/2 (1E); 78804/8219; 11; U2 | 1/2 (1E); 150614/10933; 31; U2 |
| code-repair-python-floor | declared | budget_aware | before_history | recovery_only | react_declared_before_history_recovery_only_budget_aware | 1/2 (1E); 83720/2285; 11; U2 | 0/2 (2E); 124364/979; 20; U2 | 2/2 (0E); 83907/3335; 12; U2 | 1/2 (1E); 125967/6553; 31; U2 |
| code-repair-python-floor | declared | budget_aware | omit | stable | react_declared_omit_stable_budget_aware | 1/2 (1E); 59300/2899; 11; U2 | 1/2 (1E); 131734/1234; 25; U2 | 2/2 (0E); 76290/4801; 12; U2 | 2/2 (0E); 88055/4525; 26; U2 |
| code-repair-python-floor | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 2/2 (0E); 72404/3106; 12; U2 | 0/2 (2E); 110247/2074; 18; U2 | 1/2 (1E); 63837/7264; 10; U2 | 0/2 (2E); 153586/13315; 32; U2 |
| code-repair-python-floor | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 2/2 (0E); 107277/4581; 17; U2 | 1/2 (1E); 145775/1459; 23; U2 | 2/2 (0E); 88817/3559; 12; U2 | 1/2 (1E); 101162/3638; 28; U2 |
| code-repair-python-floor | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 2/2 (0E); 167148/6190; 19; U2 | 0/2 (2E); 197160/1766; 31; U2 | 2/2 (0E); 76768/5082; 12; U2 | 0/2 (2E); 149416/3782; 32; U2 |
| code-repair-python-floor | declared | guarded_report | before_history | handoff | react_declared_before_history_handoff_guarded_report | 2/2 (0E); 86805/3264; 12; U2 | 0/2 (2E); 80064/1979; 15; U2 | 0/2 (2E); 51638/4703; 9; U2 | 0/2 (2E); 157296/13283; 32; U2 |
| code-repair-python-floor | declared | guarded_report | before_history | recovery_only | react_declared_before_history_recovery_only_guarded_report | 2/2 (0E); 82357/3388; 12; U2 | 0/2 (2E); 128741/920; 22; U2 | 2/2 (0E); 79742/3615; 12; U2 | 1/2 (1E); 149088/5013; 27; U2 |
| code-repair-python-floor | declared | guarded_report | omit | stable | react_declared_omit_stable_guarded_report | 1/2 (1E); 32414/1671; 7; U2 | 0/2 (2E); 129718/997; 24; U2 | 2/2 (0E); 74586/4543; 12; U2 | 1/2 (1E); 88855/3416; 26; U2 |
| code-repair-python-floor | declared | read_guidance | before_history | handoff | react_declared_before_history_handoff_read_guidance | 2/2 (0E); 69010/3891; 12; U2 | 1/2 (1E); 161996/2010; 26; U2 | 1/2 (1E); 52705/4262; 9; U2 | 0/2 (2E); 146594/17503; 32; U2 |
| code-repair-python-floor | declared | read_guidance | before_history | recovery_only | react_declared_before_history_recovery_only_read_guidance | 1/2 (1E); 129011/4281; 17; U2 | 1/2 (1E); 155742/1225; 25; U2 | 2/2 (0E); 82435/3620; 12; U2 | 1/2 (1E); 112459/3513; 30; U2 |
| code-repair-python-floor | declared | read_guidance | omit | stable | react_declared_omit_stable_read_guidance | 2/2 (0E); 121355/4228; 18; U2 | 2/2 (0E); 114537/1364; 23; U2 | 1/2 (1E); 56793/3051; 9; U2 | 2/2 (0E); 66308/3004; 20; U2 |
| code-repair-python-floor | declared | reserve_report | before_history | handoff | react_declared_before_history_handoff_reserve_report | 1/2 (1E); 75940/5083; 12; U2 | 0/2 (2E); 124844/2441; 20; U2 | 1/2 (1E); 88400/6632; 12; U2 | 0/2 (2E); 140570/14620; 29; U2 |
| code-repair-python-floor | declared | reserve_report | before_history | recovery_only | react_declared_before_history_recovery_only_reserve_report | 2/2 (0E); 78256/3108; 14; U2 | 1/2 (1E); 168788/1632; 28; U2 | 2/2 (0E); 95573/4909; 13; U2 | 0/2 (2E); 198775/7589; 32; U2 |
| code-repair-python-floor | declared | reserve_report | omit | stable | react_declared_omit_stable_reserve_report | 2/2 (0E); 112702/5038; 15; U2 | 0/2 (2E); 180338/1609; 31; U2 | 2/2 (0E); 85942/4028; 12; U2 | 1/2 (1E); 105883/4944; 29; U2 |
| code-repair-python-floor | declared | standard | before_history | handoff | react_declared_before_history_handoff | 2/2 (0E); 111384/4072; 15; U2 | 0/2 (2E); 161688/1572; 26; U2 | 1/2 (1E); 90545/5567; 13; U2 | 0/2 (2E); 145100/15566; 32; U2 |
| code-repair-python-floor | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 172882/4342; 21; U2 | 0/2 (2E); 190549/839; 26; U2 | 1/2 (1E); 117203/5667; 14; U2 | 0/2 (2E); 199007/9034; 32; U2 |
| code-repair-python-floor | declared | standard | omit | stable | react_declared_omit_stable | 1/2 (1E); 165530/4935; 22; U2 | 0/2 (2E); 248999/802; 32; U2 | 0/2 (2E); 90160/4983; 13; U2 | 1/2 (1E); 153444/5237; 27; U2 |
| code-repair-python-floor | hashline | budget_aware | before_history | handoff | react_hashline_before_history_handoff_budget_aware | 2/2 (0E); 61316/2942; 11; U2 | 0/2 (2E); 123335/2904; 21; U2 | 1/2 (1E); 54628/4373; 9; U2 | 0/2 (2E); 138575/16911; 32; U2 |
| code-repair-python-floor | hashline | budget_aware | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_aware | 2/2 (0E); 104315/3546; 13; U2 | 0/2 (2E); 114639/981; 21; U2 | 2/2 (0E); 68587/3499; 12; U2 | 1/2 (1E); 155771/5843; 30; U2 |
| code-repair-python-floor | hashline | budget_aware | omit | stable | react_hashline_omit_stable_budget_aware | 2/2 (0E); 134224/3541; 19; U2 | 0/2 (2E); 179962/1726; 30; U2 | 1/2 (1E); 58711/4521; 11; U2 | 1/2 (1E); 103603/6272; 30; U2 |
| code-repair-python-floor | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 2/2 (0E); 83217/3146; 13; U2 | 0/2 (2E); 122323/2092; 21; U2 | 0/2 (2E); 57486/8019; 9; U2 | 0/2 (2E); 147447/15551; 32; U2 |
| code-repair-python-floor | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 133076/3946; 19; U2 | 0/2 (2E); 180085/1350; 29; U2 | 2/2 (0E); 73347/3251; 12; U2 | 1/2 (1E); 166898/7097; 30; U2 |
| code-repair-python-floor | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 2/2 (0E); 83717/2833; 13; U2 | 0/2 (2E); 199351/870; 32; U2 | 2/2 (0E); 83439/3523; 14; U2 | 1/2 (1E); 105857/6521; 29; U2 |
| code-repair-python-floor | hashline | guarded_report | before_history | handoff | react_hashline_before_history_handoff_guarded_report | 2/2 (0E); 65355/2863; 12; U2 | 0/2 (2E); 112236/3151; 20; U2 | 0/2 (2E); 38553/6152; 7; U2 | 0/2 (2E); 153176/20182; 32; U2 |
| code-repair-python-floor | hashline | guarded_report | before_history | recovery_only | react_hashline_before_history_recovery_only_guarded_report | 1/2 (1E); 147293/4991; 18; U2 | 0/2 (2E); 148450/1158; 24; U2 | 2/2 (0E); 65339/3112; 11; U2 | 2/2 (0E); 105065/5009; 28; U2 |
| code-repair-python-floor | hashline | guarded_report | omit | stable | react_hashline_omit_stable_guarded_report | 1/2 (1E); 53407/2049; 8; U2 | 0/2 (2E); 206799/832; 32; U2 | 1/2 (1E); 50263/3679; 10; U2 | 2/2 (0E); 88760/4383; 27; U2 |
| code-repair-python-floor | hashline | read_guidance | before_history | handoff | react_hashline_before_history_handoff_read_guidance | 2/2 (0E); 69594/3072; 12; U2 | 0/2 (2E); 114723/2109; 20; U2 | 0/2 (2E); 39885/6566; 7; U2 | 0/2 (2E); 135615/19561; 32; U2 |
| code-repair-python-floor | hashline | read_guidance | before_history | recovery_only | react_hashline_before_history_recovery_only_read_guidance | 2/2 (0E); 136672/4398; 18; U2 | 0/2 (2E); 137171/1456; 23; U2 | 1/2 (1E); 111634/5233; 14; U2 | 1/2 (1E); 186658/8532; 30; U2 |
| code-repair-python-floor | hashline | read_guidance | omit | stable | react_hashline_omit_stable_read_guidance | 2/2 (0E); 121582/3856; 14; U2 | 0/2 (2E); 211490/985; 32; U2 | 2/2 (0E); 91339/3890; 14; U2 | 1/2 (1E); 137257/6453; 29; U2 |
| code-repair-python-floor | hashline | reserve_report | before_history | handoff | react_hashline_before_history_handoff_reserve_report | 2/2 (0E); 106676/4016; 15; U2 | 0/2 (2E); 112127/2810; 20; U2 | 1/2 (1E); 73255/7374; 10; U2 | 0/2 (2E); 131003/15874; 30; U2 |
| code-repair-python-floor | hashline | reserve_report | before_history | recovery_only | react_hashline_before_history_recovery_only_reserve_report | 2/2 (0E); 105386/3895; 16; U2 | 0/2 (2E); 211795/1794; 31; U2 | 2/2 (0E); 84235/4571; 13; U2 | 1/2 (1E); 143495/7170; 28; U2 |
| code-repair-python-floor | hashline | reserve_report | omit | stable | react_hashline_omit_stable_reserve_report | 2/2 (0E); 93647/2757; 12; U2 | 0/2 (2E); 184941/1080; 31; U2 | 2/2 (0E); 71175/3526; 12; U2 | 0/2 (2E); 153689/6419; 32; U2 |
| code-repair-python-floor | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 2/2 (0E); 75800/3295; 13; U2 | 0/2 (2E); 100765/2453; 18; U2 | 1/2 (1E); 65501/3515; 10; U2 | 0/2 (2E); 145918/15921; 32; U2 |
| code-repair-python-floor | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 2/2 (0E); 124124/3368; 15; U2 | 0/2 (2E); 179064/849; 27; U2 | 0/2 (2E); 51109/2900; 8; U2 | 0/2 (2E); 190451/8548; 32; U2 |
| code-repair-python-floor | hashline | standard | omit | stable | react_hashline_omit_stable | 1/2 (1E); 170149/4647; 22; U2 | 0/2 (2E); 222158/740; 32; U2 | 0/2 (2E); 103134/7028; 13; U2 | 0/2 (2E); 153805/5158; 32; U2 |
| code-repair-python-threshold | declared | budget_aware | before_history | handoff | react_declared_before_history_handoff_budget_aware | 2/2 (0E); 85344/3314; 14; U2 | 0/2 (2E); 109063/2242; 19; U2 | 1/2 (1E); 68649/4254; 10; U2 | 1/2 (1E); 165551/6216; 31; U2 |
| code-repair-python-threshold | declared | budget_aware | before_history | recovery_only | react_declared_before_history_recovery_only_budget_aware | 2/2 (0E); 91031/3107; 15; U2 | 1/2 (1E); 125252/1063; 22; U2 | 2/2 (0E); 89154/4596; 12; U2 | 1/2 (1E); 162528/7234; 31; U2 |
| code-repair-python-threshold | declared | budget_aware | omit | stable | react_declared_omit_stable_budget_aware | 2/2 (0E); 106730/4455; 16; U2 | 0/2 (2E); 166368/1075; 29; U2 | 2/2 (0E); 81037/4435; 12; U2 | 1/2 (1E); 115237/3301; 25; U2 |
| code-repair-python-threshold | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 2/2 (0E); 67938/3067; 12; U2 | 0/2 (2E); 170591/1842; 25; U2 | 1/2 (1E); 51981/5245; 9; U2 | 0/2 (2E); 188576/8944; 32; U2 |
| code-repair-python-threshold | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 128233/4257; 17; U2 | 0/2 (2E); 193540/813; 28; U2 | 2/2 (0E); 82322/4349; 12; U2 | 2/2 (0E); 87606/4079; 23; U2 |
| code-repair-python-threshold | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 1/2 (1E); 108954/4590; 18; U2 | 0/2 (2E); 168568/1152; 27; U2 | 2/2 (0E); 79728/4354; 12; U2 | 1/2 (1E); 112430/2984; 24; U2 |
| code-repair-python-threshold | declared | guarded_report | before_history | handoff | react_declared_before_history_handoff_guarded_report | 1/2 (1E); 42332/2726; 8; U2 | 0/2 (2E); 89693/1309; 15; U2 | 1/2 (1E); 42615/4831; 8; U2 | 0/2 (2E); 156709/6910; 32; U2 |
| code-repair-python-threshold | declared | guarded_report | before_history | recovery_only | react_declared_before_history_recovery_only_guarded_report | 1/2 (1E); 75142/3103; 13; U2 | 0/2 (2E); 127727/551; 20; U2 | 2/2 (0E); 89568/4147; 12; U2 | 1/2 (1E); 139690/3798; 30; U2 |
| code-repair-python-threshold | declared | guarded_report | omit | stable | react_declared_omit_stable_guarded_report | 2/2 (0E); 94836/3021; 15; U2 | 0/2 (2E); 209525/962; 32; U2 | 2/2 (0E); 77366/5071; 12; U2 | 2/2 (0E); 81691/4697; 24; U2 |
| code-repair-python-threshold | declared | read_guidance | before_history | handoff | react_declared_before_history_handoff_read_guidance | 2/2 (0E); 59527/3173; 11; U2 | 0/2 (2E); 155002/2174; 23; U2 | 1/2 (1E); 56127/4950; 9; U2 | 1/2 (1E); 137147/6398; 29; U2 |
| code-repair-python-threshold | declared | read_guidance | before_history | recovery_only | react_declared_before_history_recovery_only_read_guidance | 1/2 (1E); 135949/6114; 19; U2 | 2/2 (0E); 188923/1679; 30; U2 | 2/2 (0E); 83674/4732; 12; U2 | 1/2 (1E); 114037/3553; 27; U2 |
| code-repair-python-threshold | declared | read_guidance | omit | stable | react_declared_omit_stable_read_guidance | 2/2 (0E); 117566/3820; 16; U2 | 0/2 (2E); 166461/1150; 27; U2 | 2/2 (0E); 76598/4205; 12; U2 | 2/2 (0E); 99084/4806; 26; U2 |
| code-repair-python-threshold | declared | reserve_report | before_history | handoff | react_declared_before_history_handoff_reserve_report | 2/2 (0E); 119141/3654; 15; U2 | 0/2 (2E); 158859/2304; 24; U2 | 1/2 (1E); 81361/5395; 11; U2 | 0/2 (2E); 162493/12739; 32; U2 |
| code-repair-python-threshold | declared | reserve_report | before_history | recovery_only | react_declared_before_history_recovery_only_reserve_report | 2/2 (0E); 103591/3998; 16; U2 | 2/2 (0E); 153273/1502; 26; U2 | 2/2 (0E); 81935/3735; 12; U2 | 1/2 (1E); 128176/8550; 30; U2 |
| code-repair-python-threshold | declared | reserve_report | omit | stable | react_declared_omit_stable_reserve_report | 1/2 (1E); 155116/5796; 20; U2 | 0/2 (2E); 165541/1203; 27; U2 | 2/2 (0E); 74646/4408; 12; U2 | 2/2 (0E); 77396/4010; 23; U2 |
| code-repair-python-threshold | declared | standard | before_history | handoff | react_declared_before_history_handoff | 0/2 (2E); 152195/4776; 20; U2 | 0/2 (2E); 175011/1260; 28; U2 | 1/2 (1E); 52134/3974; 9; U2 | 0/2 (2E); 142843/5697; 32; U2 |
| code-repair-python-threshold | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 1/2 (1E); 168876/5107; 22; U2 | 1/2 (1E); 145045/1176; 24; U2 | 2/2 (0E); 103232/4197; 14; U2 | 1/2 (1E); 145794/5739; 29; U2 |
| code-repair-python-threshold | declared | standard | omit | stable | react_declared_omit_stable | 2/2 (0E); 141493/4513; 19; U2 | 0/2 (2E); 171860/864; 32; U2 | 0/2 (2E); 79811/4128; 11; U2 | 0/2 (2E); 163276/3563; 32; U2 |
| code-repair-python-threshold | hashline | budget_aware | before_history | handoff | react_hashline_before_history_handoff_budget_aware | 2/2 (0E); 93745/4208; 13; U2 | 0/2 (2E); 143015/1899; 24; U2 | 2/2 (0E); 93722/7194; 13; U2 | 0/2 (2E); 140054/7996; 32; U2 |
| code-repair-python-threshold | hashline | budget_aware | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_aware | 2/2 (0E); 94719/2925; 12; U2 | 0/2 (2E); 174395/769; 28; U2 | 2/2 (0E); 65517/3370; 11; U2 | 1/2 (1E); 107563/4446; 29; U2 |
| code-repair-python-threshold | hashline | budget_aware | omit | stable | react_hashline_omit_stable_budget_aware | 2/2 (0E); 109823/3425; 16; U2 | 0/2 (2E); 168096/1226; 28; U2 | 2/2 (0E); 74016/5720; 13; U2 | 0/2 (2E); 181518/3829; 32; U2 |
| code-repair-python-threshold | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 2/2 (0E); 110756/3744; 15; U2 | 0/2 (2E); 134849/2148; 22; U2 | 1/2 (1E); 62987/4466; 9; U2 | 0/2 (2E); 147348/8805; 32; U2 |
| code-repair-python-threshold | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 164622/4795; 22; U2 | 0/2 (2E); 149498/1269; 24; U2 | 1/2 (1E); 88866/4673; 12; U2 | 0/2 (1E,B1); 70161[1/2]/1717[1/2]; 16; U1 |
| code-repair-python-threshold | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 2/2 (0E); 104207/3749; 17; U2 | 0/2 (2E); 187272/870; 32; U2 | 2/2 (0E); 86233/3884; 13; U2 | 2/2 (0E); 97389/4761; 28; U2 |
| code-repair-python-threshold | hashline | guarded_report | before_history | handoff | react_hashline_before_history_handoff_guarded_report | 2/2 (0E); 118728/4155; 15; U2 | 0/2 (2E); 112203/3135; 20; U2 | 0/2 (2E); 42552/5578; 7; U2 | 0/2 (2E); 147858/8241; 32; U2 |
| code-repair-python-threshold | hashline | guarded_report | before_history | recovery_only | react_hashline_before_history_recovery_only_guarded_report | 1/2 (1E); 69516/2470; 10; U2 | 0/2 (2E); 177256/770; 27; U2 | 1/2 (1E); 55927/4393; 11; U2 | 2/2 (0E); 108974/5605; 29; U2 |
| code-repair-python-threshold | hashline | guarded_report | omit | stable | react_hashline_omit_stable_guarded_report | 1/2 (1E); 59031/2254; 10; U2 | 0/2 (2E); 170786/1245; 28; U2 | 1/2 (1E); 110357/5507; 16; U2 | 2/2 (0E); 90982/4775; 27; U2 |
| code-repair-python-threshold | hashline | read_guidance | before_history | handoff | react_hashline_before_history_handoff_read_guidance | 2/2 (0E); 109886/3785; 16; U2 | 0/2 (2E); 159466/1762; 24; U2 | 1/2 (1E); 72352/3298; 10; U2 | 0/2 (2E); 140150/8955; 32; U2 |
| code-repair-python-threshold | hashline | read_guidance | before_history | recovery_only | react_hashline_before_history_recovery_only_read_guidance | 2/2 (0E); 122767/3509; 16; U2 | 0/2 (2E); 215956/947; 31; U2 | 2/2 (0E); 93447/5336; 15; U2 | 1/2 (1E); 146763/5107; 32; U2 |
| code-repair-python-threshold | hashline | read_guidance | omit | stable | react_hashline_omit_stable_read_guidance | 1/2 (1E); 139727/4076; 21; U2 | 0/2 (2E); 166658/1363; 29; U2 | 2/2 (0E); 86667/3874; 14; U2 | 2/2 (0E); 85293/4385; 26; U2 |
| code-repair-python-threshold | hashline | reserve_report | before_history | handoff | react_hashline_before_history_handoff_reserve_report | 2/2 (0E); 54896/3887; 10; U2 | 0/2 (2E); 162532/1765; 27; U2 | 0/2 (2E); 24119/4869; 5; U2 | 0/2 (1E,I1); 79502[1/2]/3628[1/2]; 21; U1 |
| code-repair-python-threshold | hashline | reserve_report | before_history | recovery_only | react_hashline_before_history_recovery_only_reserve_report | 1/2 (1E); 138010/7510; 19; U2 | 0/2 (2E); 206942/1419; 31; U2 | 1/2 (1E); 76853/6058; 13; U2 | 1/2 (1E); 124758/5966; 30; U2 |
| code-repair-python-threshold | hashline | reserve_report | omit | stable | react_hashline_omit_stable_reserve_report | 0/2 (2E); 161332/7162; 21; U2 | 0/2 (2E); 154297/1660; 28; U2 | 2/2 (0E); 78991/3677; 13; U2 | 2/2 (0E); 84142/4719; 26; U2 |
| code-repair-python-threshold | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 2/2 (0E); 102842/3503; 15; U2 | 0/2 (2E); 112584/2445; 20; U2 | 0/2 (2E); 69283/4895; 10; U2 | 0/2 (2E); 157321/6997; 32; U2 |
| code-repair-python-threshold | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 1/2 (1E); 164601/4684; 21; U2 | 0/2 (2E); 184198/1595; 30; U2 | 2/2 (0E); 90044/5600; 13; U2 | 1/2 (1E); 118115/4376; 31; U2 |
| code-repair-python-threshold | hashline | standard | omit | stable | react_hashline_omit_stable | 1/2 (1E); 161559/4836; 23; U2 | 0/2 (2E); 200671/994; 32; U2 | 0/2 (2E); 71440/3771; 11; U2 | 1/2 (1E); 128501/4466; 27; U2 |
| code-repair-typescript-affine | declared | budget_aware | before_history | handoff | react_declared_before_history_handoff_budget_aware | 2/2 (0E); 75638/4056; 13; U2 | 0/2 (2E); 30708/299; 8; U2 | 1/2 (1E); 82664/5309; 12; U2 | 0/2 (2E); 155055/14199; 32; U2 |
| code-repair-typescript-affine | declared | budget_aware | before_history | recovery_only | react_declared_before_history_recovery_only_budget_aware | 1/2 (1E); 65793/2333; 11; U2 | 1/2 (1E); 154195/1010; 27; U2 | 2/2 (0E); 89798/4257; 12; U2 | 2/2 (0E); 61433/2339; 19; U2 |
| code-repair-typescript-affine | declared | budget_aware | omit | stable | react_declared_omit_stable_budget_aware | 1/2 (1E); 86042/3244; 13; U2 | 1/2 (1E); 151486/1453; 27; U2 | 2/2 (0E); 91462/4556; 12; U2 | 1/2 (1E); 90199/3296; 26; U2 |
| code-repair-typescript-affine | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 2/2 (0E); 93476/3862; 14; U2 | 1/2 (1E); 103365/1890; 19; U2 | 1/2 (1E); 53830/3919; 9; U2 | 1/2 (1E); 141532/13754; 31; U2 |
| code-repair-typescript-affine | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 166494/5352; 21; U2 | 2/2 (0E); 184744/1669; 29; U2 | 2/2 (0E); 90937/3954; 12; U2 | 1/2 (1E); 121774/4558; 25; U2 |
| code-repair-typescript-affine | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 2/2 (0E); 125035/4305; 17; U2 | 0/2 (2E); 187708/1070; 32; U2 | 2/2 (0E); 75084/3521; 12; U2 | 2/2 (0E); 88955/5344; 25; U2 |
| code-repair-typescript-affine | declared | guarded_report | before_history | handoff | react_declared_before_history_handoff_guarded_report | 2/2 (0E); 86679/4348; 13; U2 | 1/2 (1E); 117530/2377; 20; U2 | 2/2 (0E); 93203/6404; 13; U2 | 0/2 (2E); 147349/13508; 32; U2 |
| code-repair-typescript-affine | declared | guarded_report | before_history | recovery_only | react_declared_before_history_recovery_only_guarded_report | 1/2 (1E); 127058/5189; 18; U2 | 1/2 (1E); 133642/1325; 23; U2 | 1/2 (1E); 62418/3508; 10; U2 | 1/2 (1E); 103194/4296; 26; U2 |
| code-repair-typescript-affine | declared | guarded_report | omit | stable | react_declared_omit_stable_guarded_report | 1/2 (1E); 79199/2701; 12; U2 | 0/2 (2E); 185749/1313; 30; U2 | 1/2 (1E); 58570/4062; 10; U2 | 1/2 (1E); 113141/6503; 29; U2 |
| code-repair-typescript-affine | declared | read_guidance | before_history | handoff | react_declared_before_history_handoff_read_guidance | 1/2 (1E); 117376/5029; 14; U2 | 0/2 (2E); 208000/1103; 32; U2 | 1/2 (1E); 54061/4764; 9; U2 | 0/2 (2E); 149611/9364; 32; U2 |
| code-repair-typescript-affine | declared | read_guidance | before_history | recovery_only | react_declared_before_history_recovery_only_read_guidance | 2/2 (0E); 115602/3637; 14; U2 | 0/2 (2E); 125325/1189; 21; U2 | 2/2 (0E); 87226/3551; 12; U2 | 1/2 (1E); 100270/3652; 26; U2 |
| code-repair-typescript-affine | declared | read_guidance | omit | stable | react_declared_omit_stable_read_guidance | 2/2 (0E); 119622/4041; 17; U2 | 0/2 (1E,I1); 97921[1/2]/681[1/2]; 19; U1 | 2/2 (0E); 76804/4710; 12; U2 | 1/2 (1E); 88680/3333; 25; U2 |
| code-repair-typescript-affine | declared | reserve_report | before_history | handoff | react_declared_before_history_handoff_reserve_report | 2/2 (0E); 92359/3127; 14; U2 | 0/2 (2E); 167871/1461; 26; U2 | 2/2 (0E); 72725/5498; 12; U2 | 0/2 (2E); 158503/13973; 32; U2 |
| code-repair-typescript-affine | declared | reserve_report | before_history | recovery_only | react_declared_before_history_recovery_only_reserve_report | 1/2 (1E); 115690/4754; 17; U2 | 0/2 (2E); 194300/917; 32; U2 | 2/2 (0E); 94416/3537; 14; U2 | 1/2 (1E); 130012/4747; 30; U2 |
| code-repair-typescript-affine | declared | reserve_report | omit | stable | react_declared_omit_stable_reserve_report | 1/2 (1E); 130348/4987; 18; U2 | 1/2 (1E); 110127/1428; 22; U2 | 2/2 (0E); 82695/4039; 12; U2 | 1/2 (1E); 88862/3939; 26; U2 |
| code-repair-typescript-affine | declared | standard | before_history | handoff | react_declared_before_history_handoff | 2/2 (0E); 104705/5143; 14; U2 | 0/2 (2E); 123721/1659; 20; U2 | 0/2 (2E); 43862/5249; 8; U2 | 0/2 (2E); 172955/10754; 32; U2 |
| code-repair-typescript-affine | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 169635/4518; 21; U2 | 0/2 (2E); 173233/817; 26; U2 | 2/2 (0E); 99193/5503; 14; U2 | 0/2 (2E); 175290/6269; 32; U2 |
| code-repair-typescript-affine | declared | standard | omit | stable | react_declared_omit_stable | 2/2 (0E); 165787/4924; 17; U2 | 0/2 (2E); 204759/802; 32; U2 | 1/2 (1E); 61756/3470; 10; U2 | 1/2 (1E); 94691/3862; 29; U2 |
| code-repair-typescript-affine | hashline | budget_aware | before_history | handoff | react_hashline_before_history_handoff_budget_aware | 2/2 (0E); 73800/3271; 13; U2 | 0/2 (2E); 73228/1522; 14; U2 | 2/2 (0E); 71246/4904; 11; U2 | 0/2 (2E); 147268/13609; 32; U2 |
| code-repair-typescript-affine | hashline | budget_aware | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_aware | 2/2 (0E); 94716/3300; 13; U2 | 0/2 (1E,I1); 71805[1/2]/302[1/2]; 24; U1 | 2/2 (0E); 73435/6622; 13; U2 | 2/2 (0E); 94051/4249; 27; U2 |
| code-repair-typescript-affine | hashline | budget_aware | omit | stable | react_hashline_omit_stable_budget_aware | 1/2 (1E); 81768/2424; 13; U2 | 0/2 (2E); 156858/795; 29; U2 | 1/2 (1E); 80100/3446; 12; U2 | 2/2 (0E); 81561/3717; 25; U2 |
| code-repair-typescript-affine | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 2/2 (0E); 139233/4907; 17; U2 | 0/2 (2E); 122030/2681; 20; U2 | 2/2 (0E); 91483/5354; 12; U2 | 0/2 (2E); 159365/12419; 32; U2 |
| code-repair-typescript-affine | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 139902/5131; 18; U2 | 0/2 (2E); 199730/1133; 30; U2 | 0/2 (2E); 67547/3731; 12; U2 | 1/2 (1E); 174355/4905; 30; U2 |
| code-repair-typescript-affine | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 2/2 (0E); 99387/4121; 16; U2 | 0/2 (2E); 182865/843; 32; U2 | 2/2 (0E); 127588/4777; 16; U2 | 1/2 (1E); 132372/3319; 28; U2 |
| code-repair-typescript-affine | hashline | guarded_report | before_history | handoff | react_hashline_before_history_handoff_guarded_report | 1/2 (1E); 110829/6112; 16; U2 | 0/2 (2E); 125438/3202; 21; U2 | 1/2 (1E); 54568/4664; 9; U2 | 0/2 (2E); 156649/13494; 31; U2 |
| code-repair-typescript-affine | hashline | guarded_report | before_history | recovery_only | react_hashline_before_history_recovery_only_guarded_report | 1/2 (1E); 107942/3741; 17; U2 | 0/2 (1E,I1); 87243[1/2]/1221[1/2]; 24; U1 | 2/2 (0E); 91223/3538; 15; U2 | 1/2 (1E); 94704/4422; 28; U2 |
| code-repair-typescript-affine | hashline | guarded_report | omit | stable | react_hashline_omit_stable_guarded_report | 2/2 (0E); 105239/5120; 17; U2 | 0/2 (2E); 113416/602; 22; U2 | 2/2 (0E); 76424/4491; 13; U2 | 1/2 (1E); 97282/6333; 29; U2 |
| code-repair-typescript-affine | hashline | read_guidance | before_history | handoff | react_hashline_before_history_handoff_read_guidance | 2/2 (0E); 116760/4486; 15; U2 | 1/2 (1E); 118585/2073; 21; U2 | 2/2 (0E); 86334/4415; 13; U2 | 0/2 (2E); 151144/14777; 32; U2 |
| code-repair-typescript-affine | hashline | read_guidance | before_history | recovery_only | react_hashline_before_history_recovery_only_read_guidance | 2/2 (0E); 127420/5582; 16; U2 | 1/2 (0E,I1); 76215[1/2]/832[1/2]; 25; U1 | 1/2 (1E); 74132/3111; 12; U2 | 2/2 (0E); 77062/3347; 24; U2 |
| code-repair-typescript-affine | hashline | read_guidance | omit | stable | react_hashline_omit_stable_read_guidance | 2/2 (0E); 117340/3987; 17; U2 | 0/2 (1E,I1); 102019[1/2]/644[1/2]; 26; U1 | 1/2 (1E); 76640/3973; 12; U2 | 1/2 (1E); 136730/4694; 29; U2 |
| code-repair-typescript-affine | hashline | reserve_report | before_history | handoff | react_hashline_before_history_handoff_reserve_report | 2/2 (0E); 64848/2787; 11; U2 | 0/2 (2E); 124615/2319; 21; U2 | 2/2 (0E); 95202/6350; 12; U2 | 0/2 (2E); 150158/18550; 32; U2 |
| code-repair-typescript-affine | hashline | reserve_report | before_history | recovery_only | react_hashline_before_history_recovery_only_reserve_report | 1/2 (1E); 134583/6104; 19; U2 | 0/2 (1E,I1); 108750[1/2]/399[1/2]; 31; U1 | 2/2 (0E); 78473/3997; 13; U2 | 2/2 (0E); 94443/4580; 27; U2 |
| code-repair-typescript-affine | hashline | reserve_report | omit | stable | react_hashline_omit_stable_reserve_report | 2/2 (0E); 160872/4627; 19; U2 | 0/2 (2E); 171772/783; 32; U2 | 2/2 (0E); 112591/4523; 15; U2 | 1/2 (1E); 95987/6474; 29; U2 |
| code-repair-typescript-affine | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 1/2 (1E); 116950/4471; 16; U2 | 0/2 (2E); 103911/3092; 18; U2 | 1/2 (1E); 78942/7245; 10; U2 | 0/2 (2E); 178414/12668; 32; U2 |
| code-repair-typescript-affine | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 123300/5232; 17; U2 | 0/2 (2E); 165313/889; 26; U2 | 0/2 (2E); 86865/5560; 12; U2 | 0/2 (2E); 171537/5690; 32; U2 |
| code-repair-typescript-affine | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 177831/3918; 22; U2 | 0/2 (2E); 207440/838; 32; U2 | 1/2 (1E); 112136/5660; 14; U2 | 1/2 (1E); 142975/4555; 28; U2 |


---

## O534 — 2026-12-25

Graphe avant et après. Croisement des indications de budget avec architecture, éditeur et catalogue.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 16; outils 16; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review; éditeur : hashline, declared; effort : budget_hints, standard; catalogue : omit, before_history ; classement : stable, handoff, recovery_only, action_silent.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261225T170501-c70110c35bd5ce03) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-534.json) · SDK `80e3aecdb9a82fed99fba2693950d7bc8080b482`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 256 | 184 | 72 | 0 | 15629611 (256/256) | 578759 (256/256) | 2163 (256/256) | 256/256 |
| gemma4:31b | 256 | 14 | 229 | indeterminate=12, blocked=1 | 20827505 (244/256) | 173925 (244/256) | 3478 (256/256) | 244/256 |
| mimo-v2.6-pro | 256 | 179 | 76 | blocked=1 | 9561509 (255/256) | 622967 (255/256) | 1452 (256/256) | 255/256 |
| gpt-oss:120b | 256 | 69 | 186 | blocked=1 | 17982298 (256/256) | 1080371 (256/256) | 3849 (256/256) | 256/256 |
| TOTAL | 1024 | 446 | 563 | indeterminate=12, blocked=3 | 64000923 (1011/1024) | 2456022 (1011/1024) | 10942 (1024/1024) | 1011/1024 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Éditeur | Effort | Placement | Rang | Harnais source | D | G | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-python-clamp | react | declared | budget_hints | before_history | action_silent | react_declared_before_history_action_silent_budget_hints | 2/2 (0E); 94539/5164; 15; U2 | 0/2 (2E); 182298/1932; 31; U2 | 0/2 (2E); 49737/9666; 9; U2 | 1/2 (1E); 169012/13144; 32; U2 |
| code-repair-python-clamp | react | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 2/2 (0E); 94380/4160; 13; U2 | 0/2 (2E); 128554/2347; 21; U2 | 0/2 (2E); 47360/5933; 8; U2 | 0/2 (2E); 99527/12508; 23; U2 |
| code-repair-python-clamp | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 120496/5023; 15; U2 | 1/2 (1E); 172192/1411; 27; U2 | 2/2 (0E); 91783/3707; 12; U2 | 0/2 (2E); 160711/5897; 32; U2 |
| code-repair-python-clamp | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 1/2 (1E); 207391/7564; 25; U2 | 0/2 (2E); 194913/1097; 32; U2 | 2/2 (0E); 76613/4360; 12; U2 | 1/2 (1E); 98452/6515; 28; U2 |
| code-repair-python-clamp | react | declared | standard | before_history | action_silent | react_declared_before_history_action_silent | 1/2 (1E); 107365/5261; 15; U2 | 0/2 (2E); 172948/1059; 32; U2 | 0/2 (2E); 68957/4657; 11; U2 | 0/2 (2E); 122611/12864; 27; U2 |
| code-repair-python-clamp | react | declared | standard | before_history | handoff | react_declared_before_history_handoff | 1/2 (1E); 123375/4535; 17; U2 | 0/2 (2E); 114064/1672; 20; U2 | 0/2 (2E); 72136/5555; 10; U2 | 0/2 (2E); 179394/14359; 32; U2 |
| code-repair-python-clamp | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 1/2 (1E); 152522/3888; 19; U2 | 0/2 (2E); 220066/740; 32; U2 | 2/2 (0E); 73191/6800; 11; U2 | 1/2 (1E); 105806/4157; 28; U2 |
| code-repair-python-clamp | react | declared | standard | omit | stable | react_declared_omit_stable | 1/2 (1E); 100677/3920; 14; U2 | 0/2 (2E); 210383/769; 32; U2 | 0/2 (2E); 55906/3030; 10; U2 | 2/2 (0E); 78340/3085; 20; U2 |
| code-repair-python-clamp | react | hashline | budget_hints | before_history | action_silent | react_hashline_before_history_action_silent_budget_hints | 2/2 (0E); 107561/4261; 16; U2 | 0/2 (2E); 129796/1720; 23; U2 | 1/2 (1E); 50198/4759; 9; U2 | 0/2 (2E); 148330/12596; 32; U2 |
| code-repair-python-clamp | react | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 2/2 (0E); 135775/5576; 19; U2 | 0/2 (2E); 114406/2535; 20; U2 | 1/2 (1E); 49095/4777; 9; U2 | 0/2 (2E); 155055/19769; 32; U2 |
| code-repair-python-clamp | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 128103/6487; 18; U2 | 0/2 (2E); 166966/1691; 26; U2 | 1/2 (1E); 93806/4369; 12; U2 | 1/2 (1E); 144675/4611; 28; U2 |
| code-repair-python-clamp | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 2/2 (0E); 119870/4328; 17; U2 | 0/2 (2E); 153422/1574; 29; U2 | 2/2 (0E); 90238/3340; 14; U2 | 1/2 (1E); 129955/4635; 30; U2 |
| code-repair-python-clamp | react | hashline | standard | before_history | action_silent | react_hashline_before_history_action_silent | 2/2 (0E); 172895/6136; 22; U2 | 0/2 (2E); 162486/1724; 30; U2 | 1/2 (1E); 62848/4189; 11; U2 | 0/2 (2E); 154685/18165; 32; U2 |
| code-repair-python-clamp | react | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 2/2 (0E); 106506/5323; 15; U2 | 0/2 (2E); 159403/1338; 26; U2 | 1/2 (1E); 74730/6655; 11; U2 | 0/2 (2E); 195369/14177; 32; U2 |
| code-repair-python-clamp | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 199240/5967; 25; U2 | 1/2 (1E); 209008/1351; 31; U2 | 1/2 (1E); 90457/4862; 12; U2 | 0/2 (2E); 164889/12017; 32; U2 |
| code-repair-python-clamp | react | hashline | standard | omit | stable | react_hashline_omit_stable | 1/2 (1E); 172996/5278; 21; U2 | 0/2 (2E); 185408/852; 32; U2 | 0/2 (2E); 68333/5245; 10; U2 | 1/2 (1E); 115057/4320; 31; U2 |
| code-repair-python-clamp | review | declared | budget_hints | before_history | action_silent | review_declared_before_history_action_silent_budget_hints | 2/2 (0E); 143783/6410; 19; U2 | 0/2 (2E); 176471/1972; 29; U2 | 2/2 (0E); 69742/5336; 12; U2 | 0/2 (2E); 161436/12905; 31; U2 |
| code-repair-python-clamp | review | declared | budget_hints | before_history | handoff | review_declared_before_history_handoff_budget_hints | 2/2 (0E); 55115/3609; 10; U2 | 0/2 (2E); 133853/2253; 21; U2 | 1/2 (1E); 52218/4881; 9; U2 | 1/2 (1E); 102107/8951; 24; U2 |
| code-repair-python-clamp | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 2/2 (0E); 126349/4056; 16; U2 | 1/2 (1E); 225484/1178; 32; U2 | 2/2 (0E); 82917/3293; 12; U2 | 2/2 (0E); 81828/4168; 23; U2 |
| code-repair-python-clamp | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 2/2 (0E); 129736/5011; 19; U2 | 0/2 (2E); 189430/1714; 30; U2 | 2/2 (0E); 76786/3088; 12; U2 | 1/2 (1E); 129097/5129; 27; U2 |
| code-repair-python-clamp | review | declared | standard | before_history | action_silent | review_declared_before_history_action_silent | 1/2 (1E); 129062/4343; 18; U2 | 0/2 (2E); 188338/930; 32; U2 | 1/2 (1E); 45188/5516; 8; U2 | 0/2 (2E); 144864/10853; 30; U2 |
| code-repair-python-clamp | review | declared | standard | before_history | handoff | review_declared_before_history_handoff | 2/2 (0E); 135615/6168; 17; U2 | 0/2 (2E); 137880/2264; 22; U2 | 2/2 (0E); 76058/4777; 12; U2 | 0/2 (2E); 157778/19140; 32; U2 |
| code-repair-python-clamp | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 2/2 (0E); 152363/4980; 18; U2 | 1/2 (1E); 136814/1364; 23; U2 | 2/2 (0E); 78420/4762; 13; U2 | 0/2 (2E); 205019/6891; 32; U2 |
| code-repair-python-clamp | review | declared | standard | omit | stable | review_declared_omit_stable | 1/2 (1E); 146205/4197; 21; U2 | 0/2 (2E); 197735/1232; 32; U2 | 2/2 (0E); 73792/3494; 12; U2 | 0/2 (2E); 168868/9986; 32; U2 |
| code-repair-python-clamp | review | hashline | budget_hints | before_history | action_silent | review_hashline_before_history_action_silent_budget_hints | 2/2 (0E); 79903/4361; 13; U2 | 0/2 (2E); 139667/2140; 25; U2 | 1/2 (1E); 59661/6385; 10; U2 | 0/2 (2E); 103944/7081; 25; U2 |
| code-repair-python-clamp | review | hashline | budget_hints | before_history | handoff | review_hashline_before_history_handoff_budget_hints | 2/2 (0E); 100663/3472; 15; U2 | 0/2 (2E); 106246/2401; 18; U2 | 0/2 (2E); 38105/6518; 7; U2 | 0/2 (2E); 140167/20480; 32; U2 |
| code-repair-python-clamp | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 125554/4845; 19; U2 | 0/2 (2E); 190697/1154; 30; U2 | 1/2 (1E); 67149/4615; 11; U2 | 1/2 (1E); 125064/7060; 30; U2 |
| code-repair-python-clamp | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 2/2 (0E); 69821/2793; 13; U2 | 0/2 (2E); 172862/1278; 30; U2 | 2/2 (0E); 74936/3110; 12; U2 | 1/2 (1E); 97944/5238; 28; U2 |
| code-repair-python-clamp | review | hashline | standard | before_history | action_silent | review_hashline_before_history_action_silent | 2/2 (0E); 108351/4566; 15; U2 | 0/2 (2E); 142786/2536; 26; U2 | 1/2 (1E); 47953/4611; 9; U2 | 1/2 (1E); 140715/8088; 32; U2 |
| code-repair-python-clamp | review | hashline | standard | before_history | handoff | review_hashline_before_history_handoff | 2/2 (0E); 78004/3823; 13; U2 | 0/2 (2E); 112358/1886; 20; U2 | 0/2 (2E); 35358/3310; 7; U2 | 0/2 (2E); 148216/15018; 31; U2 |
| code-repair-python-clamp | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 1/2 (1E); 169881/4715; 22; U2 | 0/2 (2E); 189113/1123; 30; U2 | 1/2 (1E); 95473/4925; 13; U2 | 0/2 (2E); 166835/6677; 32; U2 |
| code-repair-python-clamp | review | hashline | standard | omit | stable | review_hashline_omit_stable | 1/2 (1E); 120873/3611; 19; U2 | 0/2 (2E); 227736/787; 32; U2 | 2/2 (0E); 93421/5578; 13; U2 | 0/2 (2E); 160201/6714; 32; U2 |
| code-repair-python-floor | react | declared | budget_hints | before_history | action_silent | react_declared_before_history_action_silent_budget_hints | 2/2 (0E); 75041/4102; 13; U2 | 0/2 (2E); 138975/1213; 24; U2 | 1/2 (1E); 70756/4953; 11; U2 | 0/2 (2E); 156233/15165; 32; U2 |
| code-repair-python-floor | react | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 2/2 (0E); 134513/4525; 18; U2 | 0/2 (2E); 122815/1979; 20; U2 | 0/2 (2E); 38618/5478; 7; U2 | 1/2 (1E); 161277/13073; 31; U2 |
| code-repair-python-floor | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 2/2 (0E); 106862/3342; 15; U2 | 0/2 (2E); 206799/789; 32; U2 | 2/2 (0E); 84496/4271; 12; U2 | 1/2 (1E); 152991/6170; 30; U2 |
| code-repair-python-floor | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 1/2 (1E); 145804/5285; 21; U2 | 0/2 (2E); 159047/872; 27; U2 | 2/2 (0E); 77691/4626; 12; U2 | 1/2 (1E); 137350/6438; 32; U2 |
| code-repair-python-floor | react | declared | standard | before_history | action_silent | react_declared_before_history_action_silent | 0/2 (2E); 124589/4949; 17; U2 | 0/2 (2E); 172132/723; 32; U2 | 0/2 (2E); 57704/4107; 10; U2 | 0/2 (2E); 154663/10223; 32; U2 |
| code-repair-python-floor | react | declared | standard | before_history | handoff | react_declared_before_history_handoff | 1/2 (1E); 83875/4499; 13; U2 | 0/2 (2E); 132659/1932; 22; U2 | 2/2 (0E); 56963/4049; 10; U2 | 0/2 (2E); 149332/13626; 32; U2 |
| code-repair-python-floor | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 1/2 (1E); 146827/3638; 20; U2 | 0/2 (2E); 215579/1063; 32; U2 | 1/2 (1E); 77141/4704; 11; U2 | 2/2 (0E); 120184/4089; 25; U2 |
| code-repair-python-floor | react | declared | standard | omit | stable | react_declared_omit_stable | 1/2 (1E); 152821/4779; 21; U2 | 0/2 (2E); 205250/750; 32; U2 | 2/2 (0E); 80706/5078; 13; U2 | 0/2 (2E); 173939/4045; 32; U2 |
| code-repair-python-floor | react | hashline | budget_hints | before_history | action_silent | react_hashline_before_history_action_silent_budget_hints | 2/2 (0E); 128188/3654; 16; U2 | 0/2 (2E); 175237/1054; 32; U2 | 0/2 (2E); 47353/7227; 8; U2 | 0/2 (2E); 154193/11982; 32; U2 |
| code-repair-python-floor | react | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 2/2 (0E); 53137/3002; 10; U2 | 0/2 (2E); 101686/2910; 18; U2 | 1/2 (1E); 90404/8123; 11; U2 | 0/2 (2E); 156280/14102; 32; U2 |
| code-repair-python-floor | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 99333/4027; 13; U2 | 0/2 (2E); 198953/1143; 30; U2 | 2/2 (0E); 83588/4190; 12; U2 | 0/2 (2E); 172096/4703; 32; U2 |
| code-repair-python-floor | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 2/2 (0E); 83650/3021; 13; U2 | 0/2 (1E,I1); 79204[1/2]/567[1/2]; 29; U1 | 2/2 (0E); 76442/3856; 12; U2 | 2/2 (0E); 97961/4210; 25; U2 |
| code-repair-python-floor | react | hashline | standard | before_history | action_silent | react_hashline_before_history_action_silent | 2/2 (0E); 120812/4829; 17; U2 | 0/2 (2E); 175296/1349; 32; U2 | 0/2 (2E); 62831/4285; 10; U2 | 0/2 (2E); 142193/11320; 32; U2 |
| code-repair-python-floor | react | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 1/2 (1E); 84174/2850; 13; U2 | 0/2 (2E); 99443/2906; 18; U2 | 0/2 (2E); 67543/7032; 11; U2 | 0/2 (2E); 148517/15572; 32; U2 |
| code-repair-python-floor | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 1/2 (1E); 179741/5661; 22; U2 | 0/2 (2E); 198579/1194; 31; U2 | 1/2 (1E); 106313/5762; 13; U2 | 0/2 (2E); 163451/5510; 32; U2 |
| code-repair-python-floor | react | hashline | standard | omit | stable | react_hashline_omit_stable | 1/2 (1E); 150021/4330; 22; U2 | 0/2 (2E); 134551/1395; 25; U2 | 2/2 (0E); 86564/4446; 12; U2 | 1/2 (1E); 128788/6431; 30; U2 |
| code-repair-python-floor | review | declared | budget_hints | before_history | action_silent | review_declared_before_history_action_silent_budget_hints | 2/2 (0E); 104691/4221; 15; U2 | 0/2 (2E); 180393/1404; 32; U2 | 1/2 (1E); 57118/6780; 10; U2 | 0/2 (2E); 169297/16128; 32; U2 |
| code-repair-python-floor | review | declared | budget_hints | before_history | handoff | review_declared_before_history_handoff_budget_hints | 2/2 (0E); 76741/3011; 12; U2 | 0/2 (2E); 130935/2549; 20; U2 | 2/2 (0E); 105251/5839; 13; U2 | 0/2 (2E); 157476/17138; 31; U2 |
| code-repair-python-floor | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 2/2 (0E); 121862/4535; 18; U2 | 1/2 (1E); 185985/1207; 31; U2 | 2/2 (0E); 81501/3371; 12; U2 | 1/2 (1E); 122484/6407; 27; U2 |
| code-repair-python-floor | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 1/2 (1E); 148650/6782; 20; U2 | 1/2 (1E); 170188/1003; 27; U2 | 2/2 (0E); 78361/3025; 12; U2 | 1/2 (1E); 112566/4905; 27; U2 |
| code-repair-python-floor | review | declared | standard | before_history | action_silent | review_declared_before_history_action_silent | 2/2 (0E); 93544/4529; 15; U2 | 0/2 (2E); 170088/750; 32; U2 | 1/2 (1E); 66266/4792; 11; U2 | 0/2 (2E); 157015/12862; 32; U2 |
| code-repair-python-floor | review | declared | standard | before_history | handoff | review_declared_before_history_handoff | 2/2 (0E); 130064/4695; 17; U2 | 0/2 (2E); 152892/2504; 25; U2 | 1/2 (1E); 81273/5599; 13; U2 | 0/2 (2E); 143636/8276; 29; U2 |
| code-repair-python-floor | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 1/2 (1E); 136758/5086; 18; U2 | 0/2 (2E); 227703/1126; 32; U2 | 2/2 (0E); 80376/4781; 13; U2 | 1/2 (1E); 103828/4774; 28; U2 |
| code-repair-python-floor | review | declared | standard | omit | stable | review_declared_omit_stable | 1/2 (1E); 92914/3652; 16; U2 | 0/2 (2E); 156070/907; 27; U2 | 2/2 (0E); 97629/4354; 13; U2 | 1/2 (1E); 111908/4767; 29; U2 |
| code-repair-python-floor | review | hashline | budget_hints | before_history | action_silent | review_hashline_before_history_action_silent_budget_hints | 2/2 (0E); 89756/3639; 14; U2 | 0/2 (2E); 183402/1265; 32; U2 | 2/2 (0E); 75649/3963; 12; U2 | 0/2 (2E); 148851/14100; 32; U2 |
| code-repair-python-floor | review | hashline | budget_hints | before_history | handoff | review_hashline_before_history_handoff_budget_hints | 2/2 (0E); 101034/3519; 13; U2 | 0/2 (2E); 109116/2625; 19; U2 | 1/2 (1E); 66127/6906; 10; U2 | 0/2 (2E); 147951/17391; 32; U2 |
| code-repair-python-floor | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 142791/5151; 20; U2 | 0/2 (2E); 223077/1302; 32; U2 | 1/2 (1E); 60417/4557; 11; U2 | 1/2 (1E); 90759/3695; 27; U2 |
| code-repair-python-floor | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 2/2 (0E); 107011/3472; 16; U2 | 0/2 (2E); 164104/1058; 27; U2 | 2/2 (0E); 88589/3451; 13; U2 | 2/2 (0E); 100258/4648; 28; U2 |
| code-repair-python-floor | review | hashline | standard | before_history | action_silent | review_hashline_before_history_action_silent | 1/2 (1E); 127313/3674; 19; U2 | 0/2 (2E); 191205/1673; 32; U2 | 0/2 (2E); 87062/4608; 12; U2 | 0/2 (2E); 138887/13328; 32; U2 |
| code-repair-python-floor | review | hashline | standard | before_history | handoff | review_hashline_before_history_handoff | 1/2 (1E); 138765/4831; 17; U2 | 0/2 (2E); 106304/2635; 19; U2 | 1/2 (1E); 67181/4524; 11; U2 | 0/2 (2E); 144363/19252; 32; U2 |
| code-repair-python-floor | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 2/2 (0E); 124723/4123; 16; U2 | 0/2 (2E); 200219/1221; 30; U2 | 2/2 (0E); 112007/4775; 13; U2 | 0/2 (1E,B1); 100970/5065; 27; U2 |
| code-repair-python-floor | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 189186/5097; 26; U2 | 0/2 (2E); 195215/852; 32; U2 | 1/2 (1E); 89785/3669; 13; U2 | 1/2 (1E); 103600/5174; 30; U2 |
| code-repair-python-threshold | react | declared | budget_hints | before_history | action_silent | react_declared_before_history_action_silent_budget_hints | 2/2 (0E); 111377/4818; 16; U2 | 0/2 (2E); 119968/1232; 19; U2 | 1/2 (1E); 58659/5763; 10; U2 | 0/2 (2E); 150489/8618; 32; U2 |
| code-repair-python-threshold | react | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 2/2 (0E); 91540/4222; 14; U2 | 0/2 (2E); 153203/1902; 24; U2 | 2/2 (0E); 87499/7872; 12; U2 | 1/2 (1E); 175463/9954; 31; U2 |
| code-repair-python-threshold | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 153661/6522; 18; U2 | 1/2 (0E,B1); 120912/952; 22; U2 | 2/2 (0E); 81570/3597; 12; U2 | 2/2 (0E); 93927/4191; 25; U2 |
| code-repair-python-threshold | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 2/2 (0E); 122167/4137; 18; U2 | 0/2 (2E); 205624/806; 32; U2 | 2/2 (0E); 86678/4424; 12; U2 | 1/2 (1E); 115881/3568; 25; U2 |
| code-repair-python-threshold | react | declared | standard | before_history | action_silent | react_declared_before_history_action_silent | 2/2 (0E); 115598/4415; 16; U2 | 1/2 (1E); 186279/1313; 31; U2 | 0/2 (2E); 63627/4441; 11; U2 | 1/2 (1E); 116994/5220; 27; U2 |
| code-repair-python-threshold | react | declared | standard | before_history | handoff | react_declared_before_history_handoff | 2/2 (0E); 135481/5505; 16; U2 | 0/2 (2E); 219418/744; 32; U2 | 2/2 (0E); 78481/4067; 12; U2 | 1/2 (1E); 152124/6966; 30; U2 |
| code-repair-python-threshold | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 171182/4381; 21; U2 | 0/2 (2E); 199145/680; 32; U2 | 2/2 (0E); 94662/5533; 13; U2 | 1/2 (1E); 123855/4593; 27; U2 |
| code-repair-python-threshold | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 134301/4435; 18; U2 | 1/2 (1E); 160603/1079; 28; U2 | 1/2 (1E); 75480/4154; 11; U2 | 1/2 (1E); 122259/5456; 27; U2 |
| code-repair-python-threshold | react | hashline | budget_hints | before_history | action_silent | react_hashline_before_history_action_silent_budget_hints | 2/2 (0E); 117900/4575; 16; U2 | 0/2 (2E); 156769/1562; 28; U2 | 1/2 (1E); 53094/5991; 9; U2 | 1/2 (1E); 131443/5447; 30; U2 |
| code-repair-python-threshold | react | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 2/2 (0E); 58983/2755; 11; U2 | 0/2 (2E); 114228/2537; 20; U2 | 2/2 (0E); 120217/7740; 16; U2 | 0/2 (2E); 149159/9560; 32; U2 |
| code-repair-python-threshold | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 139746/4686; 19; U2 | 0/2 (2E); 175844/908; 27; U2 | 2/2 (0E); 88584/3419; 13; U2 | 2/2 (0E); 95584/4897; 26; U2 |
| code-repair-python-threshold | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 2/2 (0E); 125035/4667; 18; U2 | 0/2 (2E); 179325/1240; 30; U2 | 2/2 (0E); 85794/4382; 13; U2 | 1/2 (1E); 125820/4958; 30; U2 |
| code-repair-python-threshold | react | hashline | standard | before_history | action_silent | react_hashline_before_history_action_silent | 1/2 (1E); 128420/4568; 19; U2 | 0/2 (2E); 199054/851; 32; U2 | 1/2 (1E); 78185/4907; 12; U2 | 0/2 (2E); 130177/5588; 32; U2 |
| code-repair-python-threshold | react | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 1/2 (1E); 114632/4078; 16; U2 | 0/2 (2E); 106488/2947; 19; U2 | 2/2 (0E); 87612/5314; 13; U2 | 0/2 (2E); 163182/7414; 32; U2 |
| code-repair-python-threshold | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 1/2 (1E); 122944/3575; 17; U2 | 0/2 (2E); 198023/1166; 30; U2 | 1/2 (0E,B1); 54197[1/2]/2528[1/2]; 6; U1 | 0/2 (2E); 200348/3994; 32; U2 |
| code-repair-python-threshold | react | hashline | standard | omit | stable | react_hashline_omit_stable | 1/2 (1E); 183021/5526; 26; U2 | 0/2 (2E); 229243/1219; 32; U2 | 1/2 (1E); 90671/4946; 12; U2 | 0/2 (2E); 168277/4218; 32; U2 |
| code-repair-python-threshold | review | declared | budget_hints | before_history | action_silent | review_declared_before_history_action_silent_budget_hints | 2/2 (0E); 126322/5160; 17; U2 | 0/2 (2E); 217261/750; 32; U2 | 1/2 (1E); 73905/6416; 11; U2 | 0/2 (2E); 158040/8734; 32; U2 |
| code-repair-python-threshold | review | declared | budget_hints | before_history | handoff | review_declared_before_history_handoff_budget_hints | 2/2 (0E); 69703/3234; 12; U2 | 0/2 (2E); 120344/2011; 20; U2 | 2/2 (0E); 77052/4266; 12; U2 | 0/2 (2E); 158361/8521; 32; U2 |
| code-repair-python-threshold | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 2/2 (0E); 125625/4709; 18; U2 | 1/2 (1E); 156480/1442; 24; U2 | 2/2 (0E); 83646/4228; 12; U2 | 0/2 (2E); 137800/3521; 32; U2 |
| code-repair-python-threshold | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 2/2 (0E); 118742/3463; 17; U2 | 0/2 (1E,I1); 74685[1/2]/325[1/2]; 20; U1 | 2/2 (0E); 76823/4056; 12; U2 | 0/2 (2E); 155545/6263; 32; U2 |
| code-repair-python-threshold | review | declared | standard | before_history | action_silent | review_declared_before_history_action_silent | 1/2 (1E); 143580/4759; 18; U2 | 0/2 (2E); 197679/700; 32; U2 | 2/2 (0E); 63759/4819; 11; U2 | 0/2 (2E); 153492/6989; 32; U2 |
| code-repair-python-threshold | review | declared | standard | before_history | handoff | review_declared_before_history_handoff | 2/2 (0E); 86856/4475; 13; U2 | 0/2 (2E); 205237/726; 32; U2 | 2/2 (0E); 64936/4191; 11; U2 | 0/2 (2E); 171268/6345; 32; U2 |
| code-repair-python-threshold | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 1/2 (1E); 152571/4944; 21; U2 | 1/2 (1E); 201714/1066; 30; U2 | 1/2 (1E); 49996/3329; 9; U2 | 1/2 (1E); 118177/3376; 26; U2 |
| code-repair-python-threshold | review | declared | standard | omit | stable | review_declared_omit_stable | 2/2 (0E); 69362/3307; 12; U2 | 0/2 (1E,I1); 90089[1/2]/398[1/2]; 18; U1 | 2/2 (0E); 72617/5218; 12; U2 | 0/2 (2E); 185246/4362; 32; U2 |
| code-repair-python-threshold | review | hashline | budget_hints | before_history | action_silent | review_hashline_before_history_action_silent_budget_hints | 2/2 (0E); 92894/3377; 14; U2 | 0/2 (2E); 192839/1088; 32; U2 | 0/2 (2E); 15596/4598; 4; U2 | 0/2 (2E); 142381/7637; 32; U2 |
| code-repair-python-threshold | review | hashline | budget_hints | before_history | handoff | review_hashline_before_history_handoff_budget_hints | 2/2 (0E); 130798/4606; 17; U2 | 0/2 (2E); 130315/2294; 21; U2 | 1/2 (1E); 87508/4259; 12; U2 | 0/2 (2E); 159606/9592; 32; U2 |
| code-repair-python-threshold | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 159691/5647; 21; U2 | 0/2 (2E); 193883/1531; 30; U2 | 2/2 (0E); 77792/3152; 12; U2 | 2/2 (0E); 109373/6461; 28; U2 |
| code-repair-python-threshold | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 2/2 (0E); 100236/3600; 13; U2 | 0/2 (2E); 188737/851; 32; U2 | 2/2 (0E); 96136/3336; 15; U2 | 1/2 (1E); 125991/6512; 29; U2 |
| code-repair-python-threshold | review | hashline | standard | before_history | action_silent | review_hashline_before_history_action_silent | 1/2 (1E); 135686/5145; 17; U2 | 0/2 (2E); 186132/1205; 31; U2 | 2/2 (0E); 90315/5442; 13; U2 | 0/2 (2E); 143543/5478; 32; U2 |
| code-repair-python-threshold | review | hashline | standard | before_history | handoff | review_hashline_before_history_handoff | 1/2 (1E); 57646/3441; 10; U2 | 0/2 (2E); 116568/2602; 21; U2 | 2/2 (0E); 62558/4056; 11; U2 | 0/2 (2E); 146627/7259; 32; U2 |
| code-repair-python-threshold | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 196577/4952; 24; U2 | 0/2 (2E); 200176/1238; 30; U2 | 2/2 (0E); 87517/3546; 12; U2 | 0/2 (2E); 163740/5625; 32; U2 |
| code-repair-python-threshold | review | hashline | standard | omit | stable | review_hashline_omit_stable | 2/2 (0E); 159095/4563; 19; U2 | 0/2 (2E); 187829/845; 32; U2 | 2/2 (0E); 102914/4105; 13; U2 | 1/2 (1E); 152321/5420; 31; U2 |
| code-repair-typescript-affine | react | declared | budget_hints | before_history | action_silent | react_declared_before_history_action_silent_budget_hints | 2/2 (0E); 71902/4253; 12; U2 | 0/2 (2E); 191657/1409; 30; U2 | 2/2 (0E); 87163/5942; 14; U2 | 0/2 (2E); 140335/8818; 32; U2 |
| code-repair-typescript-affine | react | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 2/2 (0E); 72923/3338; 12; U2 | 0/2 (2E); 166105/1254; 25; U2 | 1/2 (1E); 59900/5328; 10; U2 | 1/2 (1E); 171021/9259; 32; U2 |
| code-repair-typescript-affine | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 177551/7870; 22; U2 | 0/2 (2E); 158422/1064; 25; U2 | 2/2 (0E); 90257/3859; 12; U2 | 1/2 (1E); 176814/5631; 31; U2 |
| code-repair-typescript-affine | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 1/2 (1E); 124806/4469; 21; U2 | 0/2 (1E,I1); 93447[1/2]/422[1/2]; 19; U1 | 2/2 (0E); 75581/3510; 12; U2 | 2/2 (0E); 89027/3861; 25; U2 |
| code-repair-typescript-affine | react | declared | standard | before_history | action_silent | react_declared_before_history_action_silent | 1/2 (1E); 120802/4149; 17; U2 | 0/2 (2E); 186491/1187; 32; U2 | 1/2 (1E); 54172/5156; 10; U2 | 0/2 (2E); 162130/8687; 32; U2 |
| code-repair-typescript-affine | react | declared | standard | before_history | handoff | react_declared_before_history_handoff | 1/2 (1E); 78755/4013; 12; U2 | 0/2 (2E); 166666/1433; 28; U2 | 0/2 (2E); 67029/5735; 10; U2 | 0/2 (2E); 160012/11913; 32; U2 |
| code-repair-typescript-affine | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 1/2 (1E); 164510/5450; 22; U2 | 0/2 (2E); 226828/793; 32; U2 | 2/2 (0E); 99453/5105; 13; U2 | 1/2 (1E); 120149/3849; 27; U2 |
| code-repair-typescript-affine | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 129638/3839; 17; U2 | 0/2 (2E); 169024/752; 32; U2 | 2/2 (0E); 119097/10794; 16; U2 | 1/2 (1E); 86492/3329; 26; U2 |
| code-repair-typescript-affine | react | hashline | budget_hints | before_history | action_silent | react_hashline_before_history_action_silent_budget_hints | 1/2 (1E); 107543/4467; 15; U2 | 0/2 (1E,I1); 77248[1/2]/980[1/2]; 20; U1 | 1/2 (1E); 45977/4228; 8; U2 | 0/2 (2E); 146878/11323; 32; U2 |
| code-repair-typescript-affine | react | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 2/2 (0E); 75494/3327; 13; U2 | 0/2 (2E); 121908/2681; 20; U2 | 1/2 (1E); 80926/7503; 12; U2 | 0/2 (2E); 154308/16686; 32; U2 |
| code-repair-typescript-affine | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 122525/5131; 19; U2 | 0/2 (2E); 191761/1316; 30; U2 | 1/2 (1E); 65191/2762; 11; U2 | 2/2 (0E); 107600/4630; 28; U2 |
| code-repair-typescript-affine | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 1/2 (1E); 130715/4955; 19; U2 | 0/2 (2E); 185647/837; 32; U2 | 2/2 (0E); 77432/2820; 13; U2 | 1/2 (1E); 158802/5005; 29; U2 |
| code-repair-typescript-affine | react | hashline | standard | before_history | action_silent | react_hashline_before_history_action_silent | 1/2 (1E); 95337/4284; 14; U2 | 0/2 (0E,I2); —/—; 14; U0 | 1/2 (1E); 82306/7180; 12; U2 | 0/2 (2E); 137742/10557; 32; U2 |
| code-repair-typescript-affine | react | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 1/2 (1E); 120181/5482; 16; U2 | 0/2 (2E); 111623/3130; 20; U2 | 1/2 (1E); 43193/5132; 8; U2 | 0/2 (2E); 156064/16512; 32; U2 |
| code-repair-typescript-affine | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 1/2 (1E); 146102/6749; 18; U2 | 0/2 (2E); 204528/759; 32; U2 | 1/2 (1E); 70314/4761; 11; U2 | 1/2 (1E); 140878/3848; 28; U2 |
| code-repair-typescript-affine | react | hashline | standard | omit | stable | react_hashline_omit_stable | 1/2 (1E); 194399/6384; 25; U2 | 0/2 (2E); 190505/1186; 31; U2 | 2/2 (0E); 90657/5620; 12; U2 | 2/2 (0E); 90883/3951; 27; U2 |
| code-repair-typescript-affine | review | declared | budget_hints | before_history | action_silent | review_declared_before_history_action_silent_budget_hints | 2/2 (0E); 63251/3119; 11; U2 | 0/2 (2E); 202909/807; 32; U2 | 2/2 (0E); 68892/4731; 11; U2 | 0/2 (2E); 162795/7236; 32; U2 |
| code-repair-typescript-affine | review | declared | budget_hints | before_history | handoff | review_declared_before_history_handoff_budget_hints | 1/2 (1E); 162854/5590; 20; U2 | 0/2 (2E); 118836/2484; 18; U2 | 1/2 (1E); 45776/5317; 8; U2 | 0/2 (2E); 172263/14351; 32; U2 |
| code-repair-typescript-affine | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 127441/4306; 16; U2 | 1/2 (1E); 169188/1151; 28; U2 | 2/2 (0E); 83819/3104; 12; U2 | 2/2 (0E); 111755/5278; 30; U2 |
| code-repair-typescript-affine | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 2/2 (0E); 94717/3422; 16; U2 | 0/2 (2E); 185864/1669; 29; U2 | 2/2 (0E); 74382/3480; 12; U2 | 1/2 (1E); 102901/3986; 28; U2 |
| code-repair-typescript-affine | review | declared | standard | before_history | action_silent | review_declared_before_history_action_silent | 1/2 (1E); 166829/4847; 18; U2 | 0/2 (2E); 189587/1164; 32; U2 | 1/2 (1E); 63094/4376; 10; U2 | 0/2 (2E); 158086/6348; 32; U2 |
| code-repair-typescript-affine | review | declared | standard | before_history | handoff | review_declared_before_history_handoff | 1/2 (1E); 151075/4822; 17; U2 | 1/2 (1E); 207143/1369; 30; U2 | 2/2 (0E); 92875/7957; 14; U2 | 0/2 (2E); 157146/16109; 32; U2 |
| code-repair-typescript-affine | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 205235/5098; 21; U2 | 0/2 (1E,I1); 114060[1/2]/310[1/2]; 18; U1 | 2/2 (0E); 76658/6039; 12; U2 | 0/2 (2E); 201240/6566; 32; U2 |
| code-repair-typescript-affine | review | declared | standard | omit | stable | review_declared_omit_stable | 1/2 (1E); 121272/3944; 16; U2 | 1/2 (1E); 161745/1094; 28; U2 | 2/2 (0E); 68255/4817; 12; U2 | 2/2 (0E); 112138/5020; 30; U2 |
| code-repair-typescript-affine | review | hashline | budget_hints | before_history | action_silent | review_hashline_before_history_action_silent_budget_hints | 2/2 (0E); 71517/3531; 12; U2 | 0/2 (1E,I1); 92022[1/2]/753[1/2]; 22; U1 | 2/2 (0E); 103938/5123; 13; U2 | 0/2 (2E); 168546/11699; 32; U2 |
| code-repair-typescript-affine | review | hashline | budget_hints | before_history | handoff | review_hashline_before_history_handoff_budget_hints | 2/2 (0E); 102280/3765; 14; U2 | 0/2 (2E); 133626/2186; 22; U2 | 1/2 (1E); 50914/4789; 9; U2 | 0/2 (2E); 136337/18702; 30; U2 |
| code-repair-typescript-affine | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 98137/3649; 15; U2 | 0/2 (2E); 184020/1517; 29; U2 | 2/2 (0E); 86475/3499; 13; U2 | 1/2 (1E); 139702/3660; 27; U2 |
| code-repair-typescript-affine | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 1/2 (1E); 114249/3184; 16; U2 | 0/2 (2E); 207903/774; 32; U2 | 2/2 (0E); 98284/2977; 14; U2 | 2/2 (0E); 94599/4189; 27; U2 |
| code-repair-typescript-affine | review | hashline | standard | before_history | action_silent | review_hashline_before_history_action_silent | 1/2 (1E); 97230/5618; 14; U2 | 0/2 (0E,I2); —/—; 14; U0 | 2/2 (0E); 58521/3767; 11; U2 | 0/2 (2E); 140309/9218; 32; U2 |
| code-repair-typescript-affine | review | hashline | standard | before_history | handoff | review_hashline_before_history_handoff | 2/2 (0E); 93655/4952; 14; U2 | 0/2 (2E); 135042/1969; 23; U2 | 2/2 (0E); 105512/6790; 14; U2 | 0/2 (2E); 144041/12897; 32; U2 |
| code-repair-typescript-affine | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 1/2 (1E); 150700/4616; 19; U2 | 0/2 (1E,I1); 74010[1/2]/533[1/2]; 31; U1 | 2/2 (0E); 83724/4832; 12; U2 | 0/2 (2E); 170251/4152; 32; U2 |
| code-repair-typescript-affine | review | hashline | standard | omit | stable | review_hashline_omit_stable | 1/2 (1E); 114454/3548; 19; U2 | 0/2 (2E); 218712/788; 32; U2 | 2/2 (0E); 81392/4555; 12; U2 | 1/2 (1E); 135313/4597; 32; U2 |


---

## O535 — 2026-12-25

Réparations longues, plafonds relevés, panel de modèles renouvelé.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 2048 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review; éditeur : hashline, declared; effort : budget_hints, standard; catalogue : omit, before_history ; classement : stable, handoff, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261225T183049-93279d013c48c604) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-535.json) · SDK `b516dacb5675e258125f6097674aa9a0a62fcec5`

Sortie 2048 vérifiée dans la version archivée du lanceur. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 144 | 50 | 94 | 0 | 12868359 (144/144) | 493963 (144/144) | 1503 (144/144) | 144/144 |
| glm-5.3-flash | 144 | 26 | 118 | 0 | 6885423 (144/144) | 562574 (144/144) | 1032 (144/144) | 144/144 |
| mimo-v2.6-pro | 144 | 46 | 98 | 0 | 6840503 (144/144) | 441519 (144/144) | 914 (144/144) | 144/144 |
| gpt-oss:120b | 144 | 14 | 130 | 0 | 18329265 (144/144) | 721396 (144/144) | 3301 (144/144) | 144/144 |
| TOTAL | 576 | 136 | 440 | 0 | 44923550 (576/576) | 2219452 (576/576) | 6750 (576/576) | 576/576 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Éditeur | Effort | Placement | Rang | Harnais source | D | L | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-javascript-affine-mission | react | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 1/2 (1E); 172698/8234; 20; U2 | 0/2 (2E); 50871/6400; 9; U2 | 0/2 (2E); 61933/3995; 10; U2 | 0/2 (2E); 247204/12917; 48; U2 |
| code-repair-javascript-affine-mission | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 169333/8947; 18; U2 | 0/2 (2E); 52938/5264; 10; U2 | 0/2 (2E); 99209/7327; 14; U2 | 0/2 (2E); 217730/6147; 48; U2 |
| code-repair-javascript-affine-mission | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 0/2 (2E); 276092/10768; 29; U2 | 0/2 (2E); 150110/11205; 21; U2 | 0/2 (2E); 117527/11558; 16; U2 | 1/2 (1E); 239104/9682; 48; U2 |
| code-repair-javascript-affine-mission | react | declared | standard | before_history | handoff | react_declared_before_history_handoff | 0/2 (2E); 221684/8700; 23; U2 | 0/2 (2E); 191680/11397; 22; U2 | 0/2 (2E); 117646/8052; 15; U2 | 0/2 (2E); 239880/10264; 48; U2 |
| code-repair-javascript-affine-mission | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 152143/5044; 20; U2 | 0/2 (2E); 90633/6321; 16; U2 | 0/2 (2E); 99411/5561; 11; U2 | 0/2 (2E); 301904/4783; 48; U2 |
| code-repair-javascript-affine-mission | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 211577/6259; 23; U2 | 0/2 (2E); 80512/5574; 13; U2 | 1/2 (1E); 97893/5563; 11; U2 | 0/2 (2E); 309569/7526; 48; U2 |
| code-repair-javascript-affine-mission | react | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 0/2 (2E); 129794/6301; 16; U2 | 0/2 (2E); 81838/10414; 12; U2 | 0/2 (2E); 103371/5651; 14; U2 | 0/2 (2E); 244971/13707; 48; U2 |
| code-repair-javascript-affine-mission | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 251819/13858; 28; U2 | 0/2 (2E); 131151/8334; 15; U2 | 0/2 (2E); 93036/5110; 13; U2 | 0/2 (2E); 231958/8491; 46; U2 |
| code-repair-javascript-affine-mission | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 0/2 (2E); 107773/8156; 14; U2 | 0/2 (2E); 92446/7955; 14; U2 | 0/2 (2E); 138492/7986; 16; U2 | 0/2 (2E); 310726/7072; 48; U2 |
| code-repair-javascript-affine-mission | react | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 0/2 (2E); 238499/7203; 24; U2 | 0/2 (2E); 50182/6761; 9; U2 | 0/2 (2E); 124170/8463; 14; U2 | 0/2 (2E); 257887/11265; 48; U2 |
| code-repair-javascript-affine-mission | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 158327/5519; 19; U2 | 0/2 (2E); 52392/5941; 11; U2 | 0/2 (2E); 88084/6356; 10; U2 | 0/2 (2E); 194031/4870; 48; U2 |
| code-repair-javascript-affine-mission | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 195559/9384; 19; U2 | 0/2 (2E); 121264/9284; 19; U2 | 0/2 (2E); 112572/7538; 12; U2 | 0/2 (2E); 300032/6371; 48; U2 |
| code-repair-javascript-affine-mission | review | declared | budget_hints | before_history | handoff | review_declared_before_history_handoff_budget_hints | 1/2 (1E); 151971/9271; 19; U2 | 0/2 (2E); 50729/5918; 9; U2 | 0/2 (2E); 112433/7278; 14; U2 | 0/2 (2E); 283857/10159; 48; U2 |
| code-repair-javascript-affine-mission | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 217688/12477; 21; U2 | 0/2 (2E); 94392/6574; 16; U2 | 1/2 (1E); 152891/11989; 19; U2 | 0/2 (2E); 242637/9254; 46; U2 |
| code-repair-javascript-affine-mission | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 0/2 (2E); 263809/9907; 27; U2 | 0/2 (2E); 51924/6809; 12; U2 | 0/2 (2E); 90972/4847; 15; U2 | 0/2 (2E); 224730/8962; 48; U2 |
| code-repair-javascript-affine-mission | review | declared | standard | before_history | handoff | review_declared_before_history_handoff | 0/2 (2E); 142907/5271; 17; U2 | 0/2 (2E); 152325/10669; 18; U2 | 0/2 (2E); 88566/5421; 13; U2 | 0/2 (2E); 247320/9357; 48; U2 |
| code-repair-javascript-affine-mission | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 214411/7281; 21; U2 | 1/2 (1E); 129422/10518; 18; U2 | 1/2 (1E); 123580/5112; 12; U2 | 0/2 (2E); 265090/6044; 48; U2 |
| code-repair-javascript-affine-mission | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (2E); 244922/5449; 24; U2 | 1/2 (1E); 119196/7522; 16; U2 | 1/2 (1E); 111340/6200; 12; U2 | 0/2 (2E); 286290/4546; 48; U2 |
| code-repair-javascript-affine-mission | review | hashline | budget_hints | before_history | handoff | review_hashline_before_history_handoff_budget_hints | 0/2 (2E); 160921/5611; 18; U2 | 0/2 (2E); 55466/7564; 11; U2 | 0/2 (2E); 129094/9611; 15; U2 | 0/2 (2E); 270047/13400; 48; U2 |
| code-repair-javascript-affine-mission | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 262072/11335; 29; U2 | 0/2 (2E); 125076/5982; 18; U2 | 0/2 (2E); 105081/6364; 14; U2 | 0/2 (2E); 226875/6677; 48; U2 |
| code-repair-javascript-affine-mission | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 0/2 (2E); 182981/7033; 22; U2 | 0/2 (2E); 188846/12398; 23; U2 | 1/2 (1E); 194750/8117; 20; U2 | 0/2 (2E); 318664/5489; 48; U2 |
| code-repair-javascript-affine-mission | review | hashline | standard | before_history | handoff | review_hashline_before_history_handoff | 0/2 (2E); 181091/6708; 18; U2 | 0/2 (2E); 81316/8584; 13; U2 | 1/2 (1E); 125966/6534; 14; U2 | 0/2 (2E); 265921/9247; 48; U2 |
| code-repair-javascript-affine-mission | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 91364/3487; 13; U2 | 0/2 (2E); 142114/11138; 21; U2 | 0/2 (2E); 76187/6108; 10; U2 | 0/2 (2E); 238316/7003; 48; U2 |
| code-repair-javascript-affine-mission | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 190538/6846; 23; U2 | 0/2 (2E); 121716/6468; 19; U2 | 1/2 (1E); 150103/6527; 14; U2 | 0/2 (2E); 336018/8325; 48; U2 |
| code-repair-python-clamp-mission | react | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 0/2 (2E); 115652/5067; 15; U2 | 0/2 (2E); 120656/8398; 16; U2 | 0/2 (2E); 84436/7916; 12; U2 | 0/2 (2E); 263296/8652; 48; U2 |
| code-repair-python-clamp-mission | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 168542/9892; 21; U2 | 0/2 (2E); 58785/5117; 10; U2 | 0/2 (2E); 125665/9079; 18; U2 | 0/2 (2E); 225469/5520; 48; U2 |
| code-repair-python-clamp-mission | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 0/2 (2E); 275932/11207; 28; U2 | 0/2 (2E); 67695/7041; 12; U2 | 0/2 (2E); 119976/10010; 17; U2 | 0/2 (2E); 269285/6100; 48; U2 |
| code-repair-python-clamp-mission | react | declared | standard | before_history | handoff | react_declared_before_history_handoff | 0/2 (2E); 141098/6185; 17; U2 | 0/2 (2E); 115921/11925; 19; U2 | 0/2 (2E); 77807/6065; 11; U2 | 0/2 (2E); 253944/17799; 48; U2 |
| code-repair-python-clamp-mission | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 158056/4771; 21; U2 | 0/2 (2E); 94301/12505; 16; U2 | 0/2 (2E); 72149/5338; 9; U2 | 0/2 (2E); 193289/4510; 48; U2 |
| code-repair-python-clamp-mission | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 241860/6104; 27; U2 | 0/2 (2E); 79271/7930; 15; U2 | 0/2 (2E); 65782/5068; 9; U2 | 0/2 (2E); 269797/5904; 48; U2 |
| code-repair-python-clamp-mission | react | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 0/2 (2E); 191588/8041; 23; U2 | 0/2 (2E); 77138/6186; 12; U2 | 0/2 (2E); 104713/8296; 13; U2 | 0/2 (2E); 266380/16116; 48; U2 |
| code-repair-python-clamp-mission | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 138866/7191; 18; U2 | 0/2 (2E); 49270/6640; 10; U2 | 0/2 (2E); 119892/6932; 16; U2 | 0/2 (2E); 219444/5399; 48; U2 |
| code-repair-python-clamp-mission | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 0/2 (2E); 251647/8767; 25; U2 | 0/2 (2E); 111889/7238; 16; U2 | 0/2 (2E); 127706/7495; 18; U2 | 0/2 (2E); 319511/5995; 48; U2 |
| code-repair-python-clamp-mission | react | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 0/2 (2E); 195692/10493; 21; U2 | 0/2 (2E); 49461/6727; 9; U2 | 0/2 (2E); 56427/4566; 9; U2 | 0/2 (2E); 282704/9016; 48; U2 |
| code-repair-python-clamp-mission | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 139518/3901; 17; U2 | 0/2 (2E); 42509/3911; 9; U2 | 0/2 (2E); 57891/3805; 8; U2 | 0/2 (2E); 243653/4816; 48; U2 |
| code-repair-python-clamp-mission | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 157209/4552; 21; U2 | 0/2 (2E); 76884/9020; 15; U2 | 0/2 (2E); 76401/5932; 10; U2 | 0/2 (2E); 309811/10246; 48; U2 |
| code-repair-python-clamp-mission | review | declared | budget_hints | before_history | handoff | review_declared_before_history_handoff_budget_hints | 0/2 (2E); 210813/8841; 22; U2 | 0/2 (2E); 102119/8817; 14; U2 | 0/2 (2E); 96714/7021; 13; U2 | 0/2 (2E); 272471/9433; 48; U2 |
| code-repair-python-clamp-mission | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 221245/7867; 25; U2 | 0/2 (2E); 79426/7225; 13; U2 | 0/2 (2E); 78151/4208; 13; U2 | 0/2 (2E); 231355/6348; 48; U2 |
| code-repair-python-clamp-mission | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 0/2 (2E); 235315/13650; 27; U2 | 0/2 (2E); 93554/8463; 16; U2 | 0/2 (2E); 95997/8143; 13; U2 | 0/2 (2E); 277296/7359; 48; U2 |
| code-repair-python-clamp-mission | review | declared | standard | before_history | handoff | review_declared_before_history_handoff | 0/2 (2E); 130511/4485; 17; U2 | 0/2 (2E); 170954/10138; 19; U2 | 0/2 (2E); 87935/7671; 12; U2 | 0/2 (2E); 244939/9476; 48; U2 |
| code-repair-python-clamp-mission | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 137153/4957; 17; U2 | 0/2 (2E); 81763/8122; 13; U2 | 2/2 (0E); 141136/6728; 15; U2 | 0/2 (2E); 262354/4361; 48; U2 |
| code-repair-python-clamp-mission | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (2E); 296076/6574; 32; U2 | 0/2 (2E); 187316/9804; 22; U2 | 0/2 (2E); 66349/4862; 9; U2 | 0/2 (2E); 324668/4625; 48; U2 |
| code-repair-python-clamp-mission | review | hashline | budget_hints | before_history | handoff | review_hashline_before_history_handoff_budget_hints | 2/2 (0E); 234886/11696; 22; U2 | 0/2 (2E); 95135/9517; 14; U2 | 0/2 (2E); 73514/6822; 11; U2 | 0/2 (2E); 241726/10261; 48; U2 |
| code-repair-python-clamp-mission | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 156183/6738; 19; U2 | 0/2 (2E); 101997/8361; 16; U2 | 0/2 (2E); 98734/5580; 13; U2 | 0/2 (2E); 259322/5235; 48; U2 |
| code-repair-python-clamp-mission | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 0/2 (2E); 271001/14628; 27; U2 | 0/2 (2E); 136429/12330; 22; U2 | 1/2 (1E); 194428/11504; 22; U2 | 0/2 (2E); 381012/11237; 48; U2 |
| code-repair-python-clamp-mission | review | hashline | standard | before_history | handoff | review_hashline_before_history_handoff | 0/2 (2E); 164212/5975; 18; U2 | 0/2 (2E); 93017/6817; 14; U2 | 1/2 (1E); 115725/7086; 15; U2 | 0/2 (2E); 237782/8383; 48; U2 |
| code-repair-python-clamp-mission | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 195501/5493; 23; U2 | 0/2 (2E); 99181/5436; 16; U2 | 0/2 (2E); 121246/8762; 13; U2 | 0/2 (2E); 299756/8220; 48; U2 |
| code-repair-python-clamp-mission | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 148437/4206; 22; U2 | 0/2 (2E); 221752/8260; 21; U2 | 1/2 (1E); 95463/5393; 12; U2 | 0/2 (2E); 286477/4197; 48; U2 |
| code-repair-python-clamp | react | declared | budget_hints | before_history | handoff | react_declared_before_history_handoff_budget_hints | 2/2 (0E); 105958/4565; 15; U2 | 0/2 (2E); 29168/7306; 6; U2 | 1/2 (1E); 62764/4401; 10; U2 | 0/2 (2E); 231793/17426; 40; U2 |
| code-repair-python-clamp | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 2/2 (0E); 101206/3853; 16; U2 | 0/2 (2E); 54435/6249; 10; U2 | 1/2 (1E); 63627/3776; 10; U2 | 1/2 (1E); 224213/7171; 45; U2 |
| code-repair-python-clamp | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 2/2 (0E); 121268/4348; 18; U2 | 2/2 (0E); 75588/5352; 14; U2 | 1/2 (1E); 59454/4274; 10; U2 | 1/2 (1E); 229185/9524; 39; U2 |
| code-repair-python-clamp | react | declared | standard | before_history | handoff | react_declared_before_history_handoff | 2/2 (0E); 157729/5126; 18; U2 | 2/2 (0E); 84475/8891; 13; U2 | 2/2 (0E); 63630/6466; 11; U2 | 0/2 (2E); 217656/16022; 39; U2 |
| code-repair-python-clamp | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 2/2 (0E); 164884/5528; 22; U2 | 2/2 (0E); 61806/5376; 12; U2 | 0/2 (2E); 77335/5077; 11; U2 | 1/2 (1E); 184074/7921; 39; U2 |
| code-repair-python-clamp | react | declared | standard | omit | stable | react_declared_omit_stable | 2/2 (0E); 112844/4164; 17; U2 | 1/2 (1E); 144335/11179; 18; U2 | 2/2 (0E); 85675/6202; 13; U2 | 1/2 (1E); 141202/5091; 35; U2 |
| code-repair-python-clamp | react | hashline | budget_hints | before_history | handoff | react_hashline_before_history_handoff_budget_hints | 2/2 (0E); 107260/4813; 15; U2 | 0/2 (2E); 19327/4902; 5; U2 | 1/2 (1E); 71965/3252; 11; U2 | 0/2 (2E); 291136/26746; 48; U2 |
| code-repair-python-clamp | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 120398/3343; 16; U2 | 0/2 (2E); 77807/7423; 12; U2 | 2/2 (0E); 88459/3929; 12; U2 | 0/2 (2E); 324135/10335; 45; U2 |
| code-repair-python-clamp | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 2/2 (0E); 171971/4899; 22; U2 | 2/2 (0E); 97722/5570; 16; U2 | 2/2 (0E); 86540/5107; 13; U2 | 0/2 (2E); 217589/7485; 45; U2 |
| code-repair-python-clamp | react | hashline | standard | before_history | handoff | react_hashline_before_history_handoff | 2/2 (0E); 155837/5576; 21; U2 | 0/2 (2E); 26272/6145; 6; U2 | 1/2 (1E); 60005/5094; 10; U2 | 0/2 (2E); 285133/23785; 48; U2 |
| code-repair-python-clamp | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 1/2 (1E); 144072/6093; 19; U2 | 1/2 (1E); 166218/6417; 19; U2 | 0/2 (2E); 38015/3497; 8; U2 | 0/2 (2E); 305485/6847; 48; U2 |
| code-repair-python-clamp | react | hashline | standard | omit | stable | react_hashline_omit_stable | 1/2 (1E); 300717/7111; 31; U2 | 0/2 (2E); 108465/10279; 16; U2 | 0/2 (2E); 62745/4736; 11; U2 | 1/2 (1E); 160390/4798; 37; U2 |
| code-repair-python-clamp | review | declared | budget_hints | before_history | handoff | review_declared_before_history_handoff_budget_hints | 2/2 (0E); 66331/3662; 12; U2 | 0/2 (2E); 30730/5729; 6; U2 | 1/2 (1E); 50064/5126; 8; U2 | 0/2 (2E); 298019/25442; 48; U2 |
| code-repair-python-clamp | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 221431/6626; 26; U2 | 1/2 (1E); 124762/7404; 18; U2 | 2/2 (0E); 82841/3076; 12; U2 | 1/2 (1E); 216875/8967; 37; U2 |
| code-repair-python-clamp | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 2/2 (0E); 141127/3728; 19; U2 | 2/2 (0E); 58343/4161; 12; U2 | 2/2 (0E); 78186/3743; 12; U2 | 1/2 (1E); 207348/10945; 36; U2 |
| code-repair-python-clamp | review | declared | standard | before_history | handoff | review_declared_before_history_handoff | 1/2 (1E); 178477/5883; 21; U2 | 0/2 (2E); 34185/7683; 7; U2 | 2/2 (0E); 56025/4010; 10; U2 | 0/2 (2E); 255559/24069; 45; U2 |
| code-repair-python-clamp | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 2/2 (0E); 113951/4594; 18; U2 | 2/2 (0E); 149442/6229; 18; U2 | 2/2 (0E); 70412/3881; 12; U2 | 1/2 (1E); 198674/7071; 39; U2 |
| code-repair-python-clamp | review | declared | standard | omit | stable | review_declared_omit_stable | 2/2 (0E); 231329/5575; 26; U2 | 0/2 (2E); 156025/9906; 20; U2 | 2/2 (0E); 84045/5143; 13; U2 | 1/2 (1E); 250867/9250; 40; U2 |
| code-repair-python-clamp | review | hashline | budget_hints | before_history | handoff | review_hashline_before_history_handoff_budget_hints | 2/2 (0E); 133170/4732; 17; U2 | 1/2 (1E); 60586/6089; 9; U2 | 1/2 (1E); 89175/6417; 12; U2 | 0/2 (2E); 234820/27218; 46; U2 |
| code-repair-python-clamp | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 2/2 (0E); 88666/4243; 15; U2 | 1/2 (1E); 66498/4412; 12; U2 | 2/2 (0E); 100005/3803; 15; U2 | 2/2 (0E); 127530/6762; 30; U2 |
| code-repair-python-clamp | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 2/2 (0E); 201336/7288; 22; U2 | 2/2 (0E); 94120/7932; 16; U2 | 2/2 (0E); 79948/3501; 12; U2 | 1/2 (1E); 149669/8604; 37; U2 |
| code-repair-python-clamp | review | hashline | standard | before_history | handoff | review_hashline_before_history_handoff | 2/2 (0E); 160831/6584; 19; U2 | 1/2 (1E); 66070/10941; 11; U2 | 2/2 (0E); 55833/4068; 10; U2 | 1/2 (1E); 299725/24451; 47; U2 |
| code-repair-python-clamp | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 2/2 (0E); 171503/4634; 22; U2 | 2/2 (0E); 90088/6912; 14; U2 | 1/2 (1E); 73195/4543; 12; U2 | 0/2 (2E); 282415/17785; 44; U2 |
| code-repair-python-clamp | review | hashline | standard | omit | stable | review_hashline_omit_stable | 1/2 (1E); 229097/6665; 26; U2 | 2/2 (0E); 143994/9165; 18; U2 | 2/2 (0E); 132016/6847; 17; U2 | 0/2 (2E); 259271/16915; 44; U2 |


---

## O536 — 2026-12-25

Mission et mission avec rapport, visibilité des commandes. Isoler la variante de consigne.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 4096 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review; éditeur : hashline, declared; effort : budget_hints, standard; catalogue : omit, before_history ; classement : stable, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261225T194922-2fd8cd4296ee92c5) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-536.json) · SDK `dcadd10623022bca11f5373d685e9ea158925ecc`

Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 128 | 18 | 110 | 0 | 12348985 (128/128) | 486093 (128/128) | 1418 (128/128) | 128/128 |
| glm-5.3-flash | 128 | 7 | 121 | 0 | 8273886 (128/128) | 782524 (128/128) | 1153 (128/128) | 128/128 |
| mimo-v2.6-pro | 128 | 40 | 88 | 0 | 7823267 (128/128) | 564590 (128/128) | 896 (128/128) | 128/128 |
| gpt-oss:120b | 128 | 0 | 128 | 0 | 18943763 (128/128) | 627942 (128/128) | 3072 (128/128) | 128/128 |
| TOTAL | 512 | 65 | 447 | 0 | 47389901 (512/512) | 2461149 (512/512) | 6539 (512/512) | 512/512 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Éditeur | Effort | Placement | Rang | Harnais source | D | L | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-javascript-affine-mission-report | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 262739/10359; 30; U2 | 1/2 (1E); 167669/19019; 18; U2 | 1/2 (1E); 192547/13633; 18; U2 | 0/2 (2E); 296057/8944; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 1/2 (1E); 182623/7277; 22; U2 | 0/2 (2E); 80807/13722; 14; U2 | 1/2 (1E); 167003/13320; 19; U2 | 0/2 (2E); 315525/11120; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 132073/3718; 19; U2 | 0/2 (2E); 129043/18855; 17; U2 | 1/2 (1E); 137279/7195; 13; U2 | 0/2 (2E); 214502/6224; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 230773/5202; 25; U2 | 0/2 (2E); 79201/11249; 16; U2 | 0/2 (2E); 53807/4153; 8; U2 | 0/2 (2E); 279564/5876; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 259744/9104; 27; U2 | 0/2 (2E); 70476/11830; 12; U2 | 0/2 (2E); 134244/6507; 17; U2 | 0/2 (2E); 342808/16085; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 1/2 (1E); 180013/9360; 18; U2 | 0/2 (2E); 94885/9207; 15; U2 | 0/2 (2E); 73952/8093; 12; U2 | 0/2 (2E); 323222/17293; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 171705/4364; 20; U2 | 0/2 (2E); 133202/11641; 22; U2 | 0/2 (2E); 70049/3585; 9; U2 | 0/2 (2E); 335534/13262; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 160442/6257; 21; U2 | 0/2 (2E); 110951/9330; 15; U2 | 0/2 (2E); 39602/2789; 7; U2 | 0/2 (2E); 406272/11006; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 213879/10167; 23; U2 | 0/2 (2E); 144301/12388; 17; U2 | 1/2 (1E); 133127/12144; 15; U2 | 0/2 (2E); 353509/12667; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 1/2 (1E); 145133/8870; 16; U2 | 0/2 (2E); 249498/12296; 27; U2 | 2/2 (0E); 214724/10600; 21; U2 | 0/2 (2E); 356172/13160; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 174975/7351; 20; U2 | 0/2 (2E); 163979/13574; 19; U2 | 1/2 (1E); 125655/3991; 13; U2 | 0/2 (2E); 284847/7011; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (2E); 132518/5018; 18; U2 | 0/2 (2E); 182828/10967; 26; U2 | 1/2 (1E); 118327/5819; 13; U2 | 0/2 (2E); 338013/12737; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 147266/9249; 18; U2 | 1/2 (1E); 205539/13288; 26; U2 | 0/2 (2E); 102673/14041; 13; U2 | 0/2 (2E); 229331/7864; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 0/2 (2E); 187710/9431; 21; U2 | 0/2 (2E); 205102/17099; 29; U2 | 1/2 (1E); 146282/12812; 17; U2 | 0/2 (2E); 207806/5091; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 145454/5885; 17; U2 | 0/2 (2E); 129833/8258; 19; U2 | 1/2 (1E); 148447/5956; 14; U2 | 0/2 (2E); 356163/14200; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 154596/6217; 18; U2 | 0/2 (2E); 124319/8338; 20; U2 | 1/2 (1E); 97684/4268; 11; U2 | 0/2 (2E); 313311/10868; 48; U2 |
| code-repair-javascript-affine-mission | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 220333/9464; 25; U2 | 0/2 (2E); 137554/9292; 18; U2 | 0/2 (2E); 129968/14177; 18; U2 | 0/2 (2E); 319102/8213; 48; U2 |
| code-repair-javascript-affine-mission | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 1/2 (1E); 282847/13872; 29; U2 | 0/2 (2E); 81127/9585; 15; U2 | 1/2 (1E); 154074/12755; 18; U2 | 0/2 (2E); 293828/6414; 48; U2 |
| code-repair-javascript-affine-mission | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 193475/5188; 22; U2 | 0/2 (2E); 115373/10729; 15; U2 | 1/2 (1E); 104224/5647; 11; U2 | 0/2 (2E); 216932/4265; 48; U2 |
| code-repair-javascript-affine-mission | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 178993/7207; 21; U2 | 1/2 (1E); 85937/7847; 12; U2 | 0/2 (2E); 117312/9692; 12; U2 | 0/2 (2E); 302331/6889; 48; U2 |
| code-repair-javascript-affine-mission | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 126112/5242; 15; U2 | 0/2 (2E); 72492/10557; 13; U2 | 0/2 (2E); 117263/13390; 16; U2 | 0/2 (2E); 335220/18691; 48; U2 |
| code-repair-javascript-affine-mission | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 0/2 (2E); 154728/6939; 20; U2 | 0/2 (2E); 117284/10675; 18; U2 | 1/2 (1E); 205224/13200; 20; U2 | 0/2 (2E); 215402/10821; 48; U2 |
| code-repair-javascript-affine-mission | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 182934/6081; 20; U2 | 0/2 (2E); 159511/8438; 22; U2 | 1/2 (1E); 105248/6905; 11; U2 | 0/2 (2E); 288531/6515; 48; U2 |
| code-repair-javascript-affine-mission | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 224825/4946; 26; U2 | 0/2 (2E); 123658/11222; 19; U2 | 0/2 (2E); 117710/9877; 12; U2 | 0/2 (2E); 266523/12346; 48; U2 |
| code-repair-javascript-affine-mission | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 155231/5448; 20; U2 | 0/2 (2E); 107295/13099; 16; U2 | 2/2 (0E); 169158/8294; 18; U2 | 0/2 (2E); 341225/12457; 48; U2 |
| code-repair-javascript-affine-mission | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 1/2 (1E); 134603/6241; 17; U2 | 0/2 (2E); 103019/10362; 17; U2 | 0/2 (2E); 79587/7693; 13; U2 | 0/2 (2E); 321094/8533; 48; U2 |
| code-repair-javascript-affine-mission | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 165287/7484; 19; U2 | 0/2 (2E); 194263/13797; 26; U2 | 1/2 (1E); 133205/6347; 13; U2 | 0/2 (2E); 239389/5103; 48; U2 |
| code-repair-javascript-affine-mission | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (2E); 189234/6902; 23; U2 | 0/2 (2E); 214835/16917; 26; U2 | 1/2 (1E); 101598/4918; 13; U2 | 0/2 (2E); 314440/9751; 48; U2 |
| code-repair-javascript-affine-mission | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 190825/11448; 20; U2 | 1/2 (1E); 124715/9991; 17; U2 | 1/2 (1E); 203931/13722; 19; U2 | 0/2 (2E); 213288/6747; 48; U2 |
| code-repair-javascript-affine-mission | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 1/2 (1E); 116914/7431; 13; U2 | 0/2 (2E); 181762/15730; 21; U2 | 1/2 (1E); 132137/9734; 16; U2 | 0/2 (2E); 333300/17179; 48; U2 |
| code-repair-javascript-affine-mission | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 237857/6519; 25; U2 | 0/2 (2E); 65700/2902; 12; U2 | 0/2 (2E); 127416/5287; 13; U2 | 0/2 (2E); 302502/6504; 48; U2 |
| code-repair-javascript-affine-mission | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 149393/5493; 24; U2 | 0/2 (2E); 184031/8528; 21; U2 | 0/2 (2E); 102285/6657; 12; U2 | 0/2 (2E); 332732/12327; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 205907/7812; 22; U2 | 0/2 (2E); 82050/10599; 14; U2 | 1/2 (1E); 174097/15736; 20; U2 | 0/2 (2E); 345285/14673; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 2/2 (0E); 241790/8978; 25; U2 | 0/2 (2E); 164881/26429; 18; U2 | 1/2 (1E); 159728/6519; 19; U2 | 0/2 (2E); 341344/10221; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 148747/4223; 19; U2 | 0/2 (2E); 130159/17414; 18; U2 | 2/2 (0E); 159952/7757; 15; U2 | 0/2 (2E); 255545/4369; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 188626/5855; 23; U2 | 0/2 (2E); 182620/24175; 24; U2 | 1/2 (1E); 96798/5545; 11; U2 | 0/2 (2E); 329852/4736; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 191395/8119; 20; U2 | 0/2 (2E); 80862/4487; 14; U2 | 0/2 (2E); 104862/14821; 14; U2 | 0/2 (2E); 343019/15709; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 0/2 (2E); 326233/16921; 33; U2 | 0/2 (2E); 148655/18823; 21; U2 | 0/2 (2E); 115536/16826; 16; U2 | 0/2 (2E); 332072/15298; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 135011/4440; 19; U2 | 0/2 (2E); 81397/4368; 13; U2 | 0/2 (2E); 118817/7692; 12; U2 | 0/2 (2E); 219958/5884; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 230129/5350; 28; U2 | 1/2 (1E); 112219/7935; 17; U2 | 0/2 (2E); 67201/2615; 9; U2 | 0/2 (2E); 325949/12141; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 178400/5867; 22; U2 | 0/2 (2E); 153840/14767; 20; U2 | 2/2 (0E); 166101/7849; 17; U2 | 0/2 (2E); 212789/8396; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 1/2 (1E); 328860/17088; 32; U2 | 0/2 (2E); 128769/12313; 21; U2 | 0/2 (2E); 104190/15026; 14; U2 | 0/2 (2E); 334091/10117; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 126923/7573; 16; U2 | 1/2 (1E); 117752/12517; 15; U2 | 2/2 (0E); 131413/5168; 14; U2 | 0/2 (2E); 313750/7206; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (2E); 281242/7337; 31; U2 | 0/2 (2E); 123341/10868; 17; U2 | 0/2 (2E); 101926/10093; 12; U2 | 0/2 (2E); 308827/8587; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 242047/8522; 25; U2 | 0/2 (2E); 108397/19049; 17; U2 | 0/2 (2E); 130880/11017; 16; U2 | 0/2 (2E); 226353/7513; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 0/2 (2E); 171122/9345; 19; U2 | 0/2 (2E); 162083/12672; 23; U2 | 1/2 (1E); 166508/15565; 20; U2 | 0/2 (2E); 241851/11241; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 1/2 (1E); 168884/6408; 19; U2 | 0/2 (2E); 75157/7473; 12; U2 | 1/2 (1E); 106949/3749; 12; U2 | 0/2 (2E); 331341/11604; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 238599/7679; 26; U2 | 0/2 (2E); 120499/6647; 19; U2 | 1/2 (1E); 76371/6528; 11; U2 | 0/2 (2E); 303280/7827; 48; U2 |
| code-repair-python-clamp-mission | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 153887/5188; 19; U2 | 0/2 (2E); 117589/15659; 16; U2 | 0/2 (2E); 115192/5995; 14; U2 | 0/2 (2E); 355995/11918; 48; U2 |
| code-repair-python-clamp-mission | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 0/2 (2E); 222089/11342; 26; U2 | 0/2 (2E); 115580/13947; 16; U2 | 1/2 (1E); 145678/13572; 17; U2 | 0/2 (2E); 240593/5060; 48; U2 |
| code-repair-python-clamp-mission | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 239550/6593; 28; U2 | 0/2 (2E); 133108/16020; 19; U2 | 1/2 (1E); 105101/5046; 11; U2 | 0/2 (2E); 294776/6879; 48; U2 |
| code-repair-python-clamp-mission | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 187483/9193; 24; U2 | 0/2 (2E); 190076/9796; 22; U2 | 0/2 (2E); 40131/2638; 7; U2 | 0/2 (2E); 263611/6612; 48; U2 |
| code-repair-python-clamp-mission | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 181375/7394; 21; U2 | 0/2 (2E); 71301/8317; 11; U2 | 1/2 (1E); 94216/11017; 13; U2 | 0/2 (2E); 231802/6556; 48; U2 |
| code-repair-python-clamp-mission | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 1/2 (1E); 171294/10070; 22; U2 | 0/2 (2E); 87805/10760; 15; U2 | 0/2 (2E); 108448/10312; 15; U2 | 0/2 (2E); 332724/17545; 48; U2 |
| code-repair-python-clamp-mission | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 146124/3486; 20; U2 | 0/2 (2E); 152959/20751; 21; U2 | 1/2 (1E); 137553/5743; 13; U2 | 0/2 (2E); 338614/9805; 48; U2 |
| code-repair-python-clamp-mission | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 241280/7000; 24; U2 | 0/2 (2E); 101433/12911; 13; U2 | 0/2 (2E); 64616/4777; 9; U2 | 0/2 (2E); 244702/8520; 48; U2 |
| code-repair-python-clamp-mission | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 202687/10337; 24; U2 | 1/2 (1E); 91360/13549; 14; U2 | 0/2 (2E); 69525/10102; 11; U2 | 0/2 (2E); 299688/10655; 48; U2 |
| code-repair-python-clamp-mission | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 1/2 (1E); 241593/12661; 23; U2 | 0/2 (2E); 141830/21234; 18; U2 | 0/2 (2E); 102435/11221; 15; U2 | 0/2 (2E); 286566/12454; 48; U2 |
| code-repair-python-clamp-mission | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 178403/4561; 22; U2 | 0/2 (2E); 82130/4753; 15; U2 | 0/2 (2E); 96188/7156; 10; U2 | 0/2 (2E); 243563/5707; 48; U2 |
| code-repair-python-clamp-mission | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (2E); 180640/5884; 20; U2 | 0/2 (2E); 128363/14437; 18; U2 | 0/2 (2E); 74844/7146; 10; U2 | 0/2 (2E); 264579/6805; 48; U2 |
| code-repair-python-clamp-mission | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 137590/5262; 17; U2 | 0/2 (2E); 97256/8333; 14; U2 | 1/2 (1E); 204056/11136; 19; U2 | 0/2 (2E); 297507/10905; 48; U2 |
| code-repair-python-clamp-mission | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 1/2 (1E); 255844/10713; 25; U2 | 0/2 (2E); 148923/10897; 19; U2 | 1/2 (1E); 166344/12399; 19; U2 | 0/2 (2E); 290001/9204; 48; U2 |
| code-repair-python-clamp-mission | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 214028/5542; 26; U2 | 0/2 (2E); 107897/10629; 16; U2 | 1/2 (1E); 144470/8646; 13; U2 | 0/2 (2E); 283495/8675; 48; U2 |
| code-repair-python-clamp-mission | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 205969/5616; 26; U2 | 0/2 (2E); 193406/9263; 23; U2 | 0/2 (2E); 117399/7977; 13; U2 | 0/2 (2E); 321766/8957; 48; U2 |


---

## O537 — 2026-12-26

Paires avec ou sans shell d’inspection. Modification de la surface des outils.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 4096 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review; éditeur : hashline, declared; effort : budget_hints, standard; catalogue : omit, before_history ; classement : stable, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261226T022935-972e04edf5267cd2) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-537.json) · SDK `0e8a368be9dba5420c0ad1471dafdef1e35004ed`

Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 128 | 32 | 96 | 0 | 11380447 (128/128) | 480137 (128/128) | 1317 (128/128) | 128/128 |
| glm-5.3-flash | 128 | 29 | 99 | 0 | 7647052 (128/128) | 745756 (128/128) | 1107 (128/128) | 128/128 |
| mimo-v2.6-pro | 128 | 42 | 86 | 0 | 7107446 (128/128) | 509412 (128/128) | 895 (128/128) | 128/128 |
| gpt-oss:120b | 128 | 1 | 127 | 0 | 19729874 (128/128) | 582697 (128/128) | 3071 (128/128) | 128/128 |
| TOTAL | 512 | 104 | 408 | 0 | 45864819 (512/512) | 2318002 (512/512) | 6390 (512/512) | 512/512 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Éditeur | Effort | Placement | Rang | Harnais source | D | L | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-javascript-affine-mission-report-shell | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_inspection_shell | 1/2 (1E); 155781/9523; 16; U2 | 2/2 (0E); 139330/13743; 17; U2 | 2/2 (0E); 159516/10529; 19; U2 | 0/2 (2E); 333249/10847; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints_inspection_shell | 2/2 (0E); 142508/9382; 17; U2 | 1/2 (1E); 141415/14890; 17; U2 | 1/2 (1E); 117065/12197; 17; U2 | 0/2 (2E); 301133/8544; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only_inspection_shell | 0/2 (2E); 180332/6167; 22; U2 | 0/2 (2E); 61326/7395; 12; U2 | 0/2 (2E); 39225/4238; 8; U2 | 0/2 (2E); 328627/6965; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | react | declared | standard | omit | stable | react_declared_omit_stable_inspection_shell | 0/2 (2E); 119139/5455; 18; U2 | 0/2 (2E); 71272/4363; 12; U2 | 0/2 (2E); 20441/2281; 6; U2 | 0/2 (2E); 244332/6829; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_inspection_shell | 1/2 (1E); 131702/5741; 16; U2 | 1/2 (1E); 120739/13692; 17; U2 | 1/2 (1E); 101992/9283; 14; U2 | 0/2 (2E); 239707/6119; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints_inspection_shell | 0/2 (2E); 255267/11767; 23; U2 | 0/2 (2E); 132016/13504; 19; U2 | 1/2 (1E); 90928/9694; 14; U2 | 0/2 (2E); 361155/7422; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only_inspection_shell | 0/2 (2E); 119798/4049; 16; U2 | 1/2 (1E); 53115/5575; 10; U2 | 0/2 (2E); 30178/2742; 7; U2 | 0/2 (2E); 320690/15885; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | react | hashline | standard | omit | stable | react_hashline_omit_stable_inspection_shell | 0/2 (2E); 130372/4670; 17; U2 | 0/2 (2E); 68782/5573; 13; U2 | 0/2 (2E); 54202/3639; 10; U2 | 0/2 (2E); 357887/8975; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_inspection_shell | 2/2 (0E); 145344/9169; 18; U2 | 1/2 (1E); 118085/7575; 16; U2 | 2/2 (0E); 149574/7635; 16; U2 | 0/2 (2E); 267916/11267; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints_inspection_shell | 1/2 (1E); 174324/8338; 20; U2 | 2/2 (0E); 148586/14954; 19; U2 | 1/2 (1E); 120382/8569; 15; U2 | 0/2 (2E); 330479/8202; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only_inspection_shell | 0/2 (2E); 103862/4059; 15; U2 | 0/2 (2E); 82145/9236; 15; U2 | 1/2 (1E); 157609/9004; 17; U2 | 0/2 (2E); 241967/7188; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | review | declared | standard | omit | stable | review_declared_omit_stable_inspection_shell | 0/2 (2E); 205203/6513; 21; U2 | 0/2 (2E); 78409/6504; 16; U2 | 0/2 (2E); 34238/3377; 8; U2 | 0/2 (2E); 265300/8168; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_inspection_shell | 1/2 (1E); 218755/8409; 20; U2 | 0/2 (2E); 78878/12274; 13; U2 | 0/2 (2E); 79755/5480; 12; U2 | 0/2 (2E); 313018/8770; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints_inspection_shell | 1/2 (1E); 130558/7982; 17; U2 | 0/2 (2E); 102104/12121; 16; U2 | 2/2 (0E); 165719/14339; 19; U2 | 0/2 (2E); 331041/10660; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only_inspection_shell | 0/2 (2E); 152068/6623; 19; U2 | 0/2 (2E); 58172/5905; 12; U2 | 0/2 (2E); 98649/8905; 14; U2 | 0/2 (2E); 330842/9283; 48; U2 |
| code-repair-javascript-affine-mission-report-shell | review | hashline | standard | omit | stable | review_hashline_omit_stable_inspection_shell | 0/2 (2E); 120273/4689; 17; U2 | 0/2 (2E); 107318/5990; 18; U2 | 0/2 (2E); 78258/6672; 12; U2 | 0/2 (2E); 331429/8863; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 150511/8212; 16; U2 | 1/2 (1E); 86457/10071; 15; U2 | 1/2 (1E); 153608/17131; 17; U2 | 0/2 (2E); 341159/10011; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 1/2 (1E); 164114/10537; 18; U2 | 0/2 (2E); 146433/18283; 18; U2 | 1/2 (1E); 106949/10318; 14; U2 | 0/2 (2E); 342799/11058; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 159842/3428; 23; U2 | 0/2 (2E); 95648/12068; 17; U2 | 0/2 (2E); 76997/3809; 10; U2 | 0/2 (2E); 281665/8772; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 249688/7367; 30; U2 | 0/2 (2E); 140085/11321; 21; U2 | 2/2 (0E); 129832/7478; 14; U2 | 0/2 (2E); 393558/11863; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 175312/6896; 17; U2 | 0/2 (2E); 141148/14199; 22; U2 | 0/2 (2E); 131929/15912; 15; U2 | 0/2 (2E); 318373/9503; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 0/2 (2E); 171868/5882; 21; U2 | 0/2 (2E); 83242/10328; 15; U2 | 0/2 (2E); 90084/3439; 14; U2 | 0/2 (2E); 314127/8536; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 163160/4505; 21; U2 | 1/2 (1E); 73770/5785; 13; U2 | 0/2 (2E); 122572/7287; 17; U2 | 0/2 (2E); 307107/7087; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 276268/6625; 27; U2 | 0/2 (2E); 103863/10183; 18; U2 | 0/2 (2E); 119909/5980; 15; U2 | 0/2 (2E); 328857/8061; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 222356/10100; 22; U2 | 2/2 (0E); 160446/13000; 17; U2 | 2/2 (0E); 194777/11434; 20; U2 | 0/2 (2E); 280349/9169; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 1/2 (1E); 357706/15911; 32; U2 | 1/2 (1E); 130502/10048; 18; U2 | 2/2 (0E); 258133/11369; 24; U2 | 0/2 (2E); 282943/9807; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 172052/5236; 21; U2 | 0/2 (2E); 277600/7619; 29; U2 | 1/2 (1E); 131660/6111; 13; U2 | 0/2 (2E); 260563/8471; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (2E); 195541/5886; 25; U2 | 0/2 (2E); 157614/12360; 24; U2 | 2/2 (0E); 144873/6040; 14; U2 | 0/2 (2E); 335310/10044; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 304125/11479; 28; U2 | 0/2 (2E); 112316/9463; 18; U2 | 0/2 (2E); 122129/6071; 14; U2 | 0/2 (2E); 235314/7102; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 1/2 (1E); 159608/8184; 19; U2 | 0/2 (2E); 137088/11524; 17; U2 | 0/2 (2E); 167579/11665; 18; U2 | 0/2 (2E); 309649/6485; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 205036/4967; 24; U2 | 2/2 (0E); 131794/11841; 16; U2 | 0/2 (2E); 32753/3342; 7; U2 | 0/2 (2E); 281316/10621; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 182313/4318; 22; U2 | 0/2 (2E); 85529/6546; 16; U2 | 2/2 (0E); 143496/5815; 14; U2 | 0/2 (2E); 284665/6482; 48; U2 |
| code-repair-python-clamp-mission-report-shell | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_inspection_shell | 2/2 (0E); 210836/15119; 23; U2 | 0/2 (2E); 59643/9558; 10; U2 | 1/2 (1E); 151621/9513; 17; U2 | 0/2 (2E); 294079/9648; 48; U2 |
| code-repair-python-clamp-mission-report-shell | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints_inspection_shell | 1/2 (1E); 126761/8404; 16; U2 | 1/2 (1E); 108070/15428; 17; U2 | 1/2 (1E); 128213/9630; 17; U2 | 0/2 (2E); 275536/12513; 48; U2 |
| code-repair-python-clamp-mission-report-shell | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only_inspection_shell | 0/2 (2E); 215536/13891; 24; U2 | 0/2 (2E); 63644/14352; 12; U2 | 0/2 (2E); 99310/7604; 13; U2 | 0/2 (2E); 228619/6085; 48; U2 |
| code-repair-python-clamp-mission-report-shell | react | declared | standard | omit | stable | react_declared_omit_stable_inspection_shell | 0/2 (2E); 110147/6388; 17; U2 | 0/2 (2E); 155066/15550; 21; U2 | 0/2 (2E); 33272/3325; 8; U2 | 0/2 (2E); 339969/15587; 48; U2 |
| code-repair-python-clamp-mission-report-shell | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_inspection_shell | 1/2 (1E); 143010/7929; 19; U2 | 0/2 (2E); 99800/10891; 14; U2 | 1/2 (1E); 107687/13831; 15; U2 | 0/2 (2E); 332086/10560; 48; U2 |
| code-repair-python-clamp-mission-report-shell | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints_inspection_shell | 1/2 (1E); 141187/7823; 20; U2 | 2/2 (0E); 164049/28846; 22; U2 | 0/2 (2E); 131185/9350; 17; U2 | 0/2 (2E); 405230/13780; 48; U2 |
| code-repair-python-clamp-mission-report-shell | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only_inspection_shell | 0/2 (2E); 192770/7766; 20; U2 | 0/2 (2E); 158381/19553; 19; U2 | 0/2 (2E); 19870/3327; 6; U2 | 0/2 (2E); 311573/10111; 48; U2 |
| code-repair-python-clamp-mission-report-shell | react | hashline | standard | omit | stable | react_hashline_omit_stable_inspection_shell | 0/2 (2E); 138599/9931; 18; U2 | 0/2 (2E); 76567/12367; 15; U2 | 0/2 (2E); 32831/3258; 8; U2 | 0/2 (2E); 348299/8179; 48; U2 |
| code-repair-python-clamp-mission-report-shell | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_inspection_shell | 1/2 (1E); 175782/12433; 21; U2 | 1/2 (1E); 130949/11374; 17; U2 | 1/2 (1E); 86262/8656; 13; U2 | 0/2 (2E); 308705/11206; 48; U2 |
| code-repair-python-clamp-mission-report-shell | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints_inspection_shell | 1/2 (1E); 142210/11331; 19; U2 | 0/2 (2E); 128368/15957; 18; U2 | 1/2 (1E); 150813/12397; 17; U2 | 0/2 (2E); 341699/12522; 48; U2 |
| code-repair-python-clamp-mission-report-shell | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only_inspection_shell | 0/2 (2E); 111331/4849; 17; U2 | 0/2 (2E); 91193/2824; 15; U2 | 0/2 (2E); 61140/3290; 10; U2 | 0/2 (2E); 236839/5923; 48; U2 |
| code-repair-python-clamp-mission-report-shell | review | declared | standard | omit | stable | review_declared_omit_stable_inspection_shell | 0/2 (2E); 182522/4348; 21; U2 | 1/2 (1E); 137058/10434; 23; U2 | 0/2 (2E); 20558/2990; 6; U2 | 0/2 (2E); 337174/7371; 48; U2 |
| code-repair-python-clamp-mission-report-shell | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_inspection_shell | 1/2 (1E); 149110/6270; 15; U2 | 1/2 (1E); 136006/8248; 19; U2 | 1/2 (1E); 111618/16334; 15; U2 | 0/2 (2E); 317464/12752; 48; U2 |
| code-repair-python-clamp-mission-report-shell | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints_inspection_shell | 2/2 (0E); 149284/8868; 15; U2 | 0/2 (2E); 92409/11650; 15; U2 | 1/2 (1E); 92027/9029; 14; U2 | 0/2 (2E); 350374/10800; 48; U2 |
| code-repair-python-clamp-mission-report-shell | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only_inspection_shell | 0/2 (2E); 123750/5736; 17; U2 | 0/2 (2E); 143128/17781; 21; U2 | 1/2 (1E); 122925/9439; 16; U2 | 0/2 (2E); 360589/10149; 48; U2 |
| code-repair-python-clamp-mission-report-shell | review | hashline | standard | omit | stable | review_hashline_omit_stable_inspection_shell | 1/2 (1E); 157213/7945; 20; U2 | 1/2 (1E); 180362/15653; 23; U2 | 1/2 (1E); 97583/5312; 14; U2 | 0/2 (2E); 345171/5365; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 150897/6656; 18; U2 | 0/2 (2E); 98858/10448; 18; U2 | 1/2 (1E); 138646/15181; 18; U2 | 0/2 (2E); 313673/13822; 47; U2 |
| code-repair-python-clamp-mission-report | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 1/2 (1E); 234598/9138; 23; U2 | 0/2 (2E); 138302/17729; 17; U2 | 0/2 (2E); 94853/8963; 16; U2 | 0/2 (2E); 247445/11235; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 264218/5302; 29; U2 | 0/2 (2E); 130740/8959; 18; U2 | 1/2 (1E); 116710/7121; 12; U2 | 0/2 (2E); 299667/6466; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 166137/4633; 21; U2 | 0/2 (2E); 78289/8552; 15; U2 | 1/2 (1E); 141810/7165; 14; U2 | 0/2 (2E); 312178/7013; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 168812/5203; 21; U2 | 0/2 (2E); 128581/13632; 20; U2 | 1/2 (1E); 136938/10924; 16; U2 | 0/2 (2E); 357116/9365; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 1/2 (1E); 250096/11927; 23; U2 | 1/2 (1E); 165362/20941; 23; U2 | 1/2 (1E); 143961/8361; 16; U2 | 0/2 (2E); 380991/11407; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 130866/3883; 18; U2 | 0/2 (2E); 112186/14857; 17; U2 | 0/2 (2E); 79181/8307; 12; U2 | 0/2 (2E); 291128/10535; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 256171/4526; 27; U2 | 1/2 (1E); 144501/10803; 17; U2 | 1/2 (1E); 139752/6221; 15; U2 | 0/2 (2E); 286976/4542; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 140626/9277; 20; U2 | 2/2 (0E); 161525/17377; 20; U2 | 0/2 (2E); 164964/6734; 19; U2 | 0/2 (2E); 224988/4724; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 1/2 (1E); 226876/12859; 23; U2 | 0/2 (2E); 209076/9574; 23; U2 | 1/2 (1E); 139964/6522; 18; U2 | 1/2 (1E); 283041/10159; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 165296/3734; 21; U2 | 1/2 (1E); 107000/7118; 15; U2 | 1/2 (1E); 140588/9471; 14; U2 | 0/2 (2E); 340051/8023; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (2E); 148929/4224; 20; U2 | 1/2 (1E); 114315/9183; 14; U2 | 0/2 (2E); 87536/4285; 12; U2 | 0/2 (2E); 301000/5822; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 221626/11116; 22; U2 | 1/2 (1E); 118263/13781; 16; U2 | 0/2 (2E); 113132/4938; 14; U2 | 0/2 (2E); 342171/13768; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 0/2 (2E); 202986/6748; 24; U2 | 0/2 (2E); 122063/14207; 21; U2 | 1/2 (1E); 175879/12748; 19; U2 | 0/2 (2E); 222088/6212; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 140193/3981; 18; U2 | 0/2 (2E); 80933/9767; 13; U2 | 0/2 (2E); 131775/9714; 14; U2 | 0/2 (2E); 308964/5415; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 247286/5830; 29; U2 | 0/2 (2E); 187138/10429; 23; U2 | 0/2 (2E); 89831/3687; 12; U2 | 0/2 (2E); 288465/4579; 48; U2 |


---

## O538 — 2026-12-26

Délégation, panel interrompu et invalidation de harnais. Les essais absents ne sont pas des témoins.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 4096 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review; éditeur : hashline, declared; effort : budget_hints, standard; catalogue : omit, before_history ; classement : stable, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261226T021244-0ed448ddd6a07da1) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-538.json) · SDK `2fc8caca7daa1725dc058672ace90a5f2aad343d`

Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 128 | 12 | 42 | indeterminate=2, not_run=72 | 4995668 (56/128) | 193590 (56/128) | 576 (128/128) | 56/128 |
| glm-5.3-flash | 128 | 4 | 36 | invalid_harness=1, indeterminate=2, not_run=85 | 3006623 (43/128) | 277834 (43/128) | 408 (128/128) | 43/128 |
| mimo-v2.6-pro | 128 | 26 | 27 | indeterminate=2, not_run=73 | 3169170 (55/128) | 198652 (55/128) | 380 (128/128) | 55/128 |
| gpt-oss:120b | 128 | 0 | 43 | indeterminate=3, not_run=82 | 6681669 (46/128) | 201276 (46/128) | 1072 (128/128) | 46/128 |
| TOTAL | 512 | 42 | 148 | invalid_harness=1, indeterminate=9, not_run=312 | 17853130 (200/512) | 871352 (200/512) | 2436 (512/512) | 200/512 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Éditeur | Effort | Placement | Rang | Harnais source | D | L | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-javascript-affine-mission-report-delegate | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_delegation | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,I1,N1); 5176[1/2]/197[1/2]; 2; U1 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints_delegation | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,I1,N1); 5128[1/2]/132[1/2]; 2; U1 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only_delegation | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (1E,N1); 51050[1/2]/3373[1/2]; 7; U1 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | react | declared | standard | omit | stable | react_declared_omit_stable_delegation | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_delegation | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (1E,N1); 50274[1/2]/3163[1/2]; 6; U1 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints_delegation | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (1E,N1); 55472[1/2]/5893[1/2]; 8; U1 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only_delegation | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (1E,N1); 27985[1/2]/1286[1/2]; 4; U1 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | react | hashline | standard | omit | stable | react_hashline_omit_stable_delegation | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (1E,N1); 37319[1/2]/2878[1/2]; 5; U1 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation | 1/2 (0E,N1); 70541[1/2]/2536[1/2]; 9; U1 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints_delegation | 0/2 (1E,N1); 92621[1/2]/3270[1/2]; 11; U1 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only_delegation | 0/2 (1E,N1); 93252[1/2]/2943[1/2]; 12; U1 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | review | declared | standard | omit | stable | review_declared_omit_stable_delegation | 1/2 (0E,N1); 90668[1/2]/3239[1/2]; 10; U1 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_delegation | 0/2 (0E,I1,N1); 2327[1/2]/114[1/2]; 1; U1 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints_delegation | 0/2 (1E,N1); 85773[1/2]/3191[1/2]; 10; U1 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only_delegation | 0/2 (0E,I1,N1); 68976[1/2]/1795[1/2]; 8; U1 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report-delegate | review | hashline | standard | omit | stable | review_hashline_omit_stable_delegation | 0/2 (1E,N1); 81852[1/2]/2298[1/2]; 12; U1 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-javascript-affine-mission-report | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 1/2 (0E,N1); 103019[1/2]/3792[1/2]; 10; U1 | 0/2 (1E,N1); 50151[1/2]/4166[1/2]; 9; U1 | 1/2 (0E,N1); 62553[1/2]/2837[1/2]; 7; U1 | 0/2 (1E,N1); 120652[1/2]/3404[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 0/2 (1E,N1); 116848[1/2]/3580[1/2]; 14; U1 | 1/2 (0E,N1); 60554[1/2]/5355[1/2]; 8; U1 | 1/2 (0E,N1); 57530[1/2]/3234[1/2]; 7; U1 | 0/2 (1E,N1); 167356[1/2]/9628[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (1E,N1); 102544[1/2]/3823[1/2]; 12; U1 | 1/2 (0E,N1); 52102[1/2]/3679[1/2]; 8; U1 | 0/2 (1E,N1); 41710[1/2]/2699[1/2]; 6; U1 | 0/2 (1E,N1); 148145[1/2]/3499[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (1E,N1); 63313[1/2]/2528[1/2]; 9; U1 | 0/2 (1E,N1); 69071[1/2]/5088[1/2]; 11; U1 | 1/2 (0E,N1); 83017[1/2]/3710[1/2]; 9; U1 | 0/2 (1E,N1); 152220[1/2]/4450[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (1E,N1); 50623[1/2]/2122[1/2]; 7; U1 | 0/2 (1E,N1); 70546[1/2]/4752[1/2]; 10; U1 | 1/2 (0E,N1); 56895[1/2]/3032[1/2]; 7; U1 | 0/2 (1E,N1); 167318[1/2]/8941[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 0/2 (1E,N1); 161316[1/2]/3733[1/2]; 14; U1 | 0/2 (1E,N1); 41803[1/2]/9913[1/2]; 9; U1 | 1/2 (0E,N1); 57163[1/2]/3140[1/2]; 7; U1 | 0/2 (1E,N1); 183968[1/2]/4455[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (1E,N1); 112873[1/2]/2978[1/2]; 13; U1 | 0/2 (1E,N1); 60675[1/2]/4584[1/2]; 9; U1 | 0/2 (1E,N1); 31105[1/2]/2540[1/2]; 5; U1 | 0/2 (1E,N1); 159478[1/2]/2819[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (1E,N1); 68305[1/2]/3267[1/2]; 9; U1 | 0/2 (1E,N1); 99683[1/2]/8517[1/2]; 12; U1 | 1/2 (0E,N1); 93056[1/2]/3394[1/2]; 9; U1 | 0/2 (1E,N1); 198375[1/2]/6225[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 0/2 (1E,N1); 57022[1/2]/3165[1/2]; 7; U1 | 0/2 (1E,N1); 10994[1/2]/4190[1/2]; 3; U1 | 1/2 (0E,N1); 59624[1/2]/2536[1/2]; 7; U1 | 0/2 (1E,N1); 173113[1/2]/7349[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 1/2 (0E,N1); 126330[1/2]/5241[1/2]; 15; U1 | 1/2 (0E,N1); 123921[1/2]/6545[1/2]; 16; U1 | 1/2 (0E,N1); 70209[1/2]/3247[1/2]; 8; U1 | 0/2 (1E,N1); 177389[1/2]/5296[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (1E,N1); 56520[1/2]/2255[1/2]; 8; U1 | 0/2 (1E,N1); 56492[1/2]/12523[1/2]; 9; U1 | 0/2 (1E,N1); 54434[1/2]/3692[1/2]; 8; U1 | 0/2 (1E,N1); 132348[1/2]/4215[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (1E,N1); 95129[1/2]/2521[1/2]; 10; U1 | 0/2 (1E,N1); 66232[1/2]/2525[1/2]; 12; U1 | 0/2 (1E,N1); 55563[1/2]/2816[1/2]; 9; U1 | 0/2 (1E,N1); 141804[1/2]/2281[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 0/2 (1E,N1); 148977[1/2]/6175[1/2]; 15; U1 | 1/2 (0E,N1); 63478[1/2]/8874[1/2]; 8; U1 | 1/2 (0E,N1); 59939[1/2]/2523[1/2]; 7; U1 | 0/2 (1E,N1); 181978[1/2]/3987[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 1/2 (0E,N1); 111876[1/2]/4776[1/2]; 12; U1 | 0/2 (1E,N1); 95907[1/2]/5134[1/2]; 10; U1 | 1/2 (0E,N1); 58354[1/2]/4086[1/2]; 7; U1 | 0/2 (1E,N1); 110075[1/2]/4067[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (1E,N1); 66496[1/2]/3813[1/2]; 9; U1 | 0/2 (1E,N1); 85275[1/2]/7711[1/2]; 9; U1 | 1/2 (0E,N1); 93235[1/2]/5157[1/2]; 10; U1 | 0/2 (1E,N1); 101969[1/2]/3418[1/2]; 24; U1 |
| code-repair-javascript-affine-mission-report | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (1E,N1); 121386[1/2]/2892[1/2]; 13; U1 | 0/2 (1E,N1); 158456[1/2]/11130[1/2]; 17; U1 | 0/2 (1E,N1); 30178[1/2]/2065[1/2]; 6; U1 | 0/2 (1E,N1); 183147[1/2]/3049[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_delegation | 1/2 (0E,N1); 68618[1/2]/4813[1/2]; 7; U1 | 0/2 (1E,N1); 16997[1/2]/4764[1/2]; 4; U1 | 0/2 (1E,N1); 43376[1/2]/1819[1/2]; 6; U1 | 0/2 (0E,I1,N1); 55915[1/2]/2365[1/2]; 10; U1 |
| code-repair-python-clamp-mission-report-delegate | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints_delegation | 1/2 (0E,N1); 90847[1/2]/4558[1/2]; 10; U1 | 0/2 (1E,N1); 25936[1/2]/4690[1/2]; 5; U1 | 1/2 (0E,N1); 167822[1/2]/9919[1/2]; 13; U1 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-python-clamp-mission-report-delegate | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only_delegation | 0/2 (1E,N1); 62168[1/2]/2009[1/2]; 9; U1 | 0/2 (1E,N1); 71623[1/2]/6985[1/2]; 10; U1 | 1/2 (0E,N1); 75513[1/2]/5159[1/2]; 9; U1 | 0/2 (0E,I1,N1); 76816[1/2]/2688[1/2]; 13; U1 |
| code-repair-python-clamp-mission-report-delegate | react | declared | standard | omit | stable | react_declared_omit_stable_delegation | 0/2 (1E,N1); 79261[1/2]/2309[1/2]; 10; U1 | 0/2 (0E,V1,N1); 101208[1/2]/8087[1/2]; 12; U1 | 0/2 (1E,N1); 41239[1/2]/2441[1/2]; 7; U1 | 0/2 (0E,N2); —/—; 0; U0 |
| code-repair-python-clamp-mission-report-delegate | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_delegation | 0/2 (1E,N1); 35575[1/2]/1370[1/2]; 6; U1 | 0/2 (1E,N1); 54166[1/2]/4842[1/2]; 7; U1 | 0/2 (1E,N1); 34047[1/2]/2293[1/2]; 5; U1 | 0/2 (0E,I1,N1); 112130[1/2]/5364[1/2]; 17; U1 |
| code-repair-python-clamp-mission-report-delegate | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints_delegation | 0/2 (1E,N1); 60895[1/2]/5614[1/2]; 7; U1 | 0/2 (1E,N1); 41254[1/2]/3117[1/2]; 7; U1 | 1/2 (0E,N1); 65964[1/2]/3592[1/2]; 7; U1 | 0/2 (1E,N1); 160382[1/2]/2055[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only_delegation | 0/2 (1E,N1); 52676[1/2]/1821[1/2]; 8; U1 | 0/2 (1E,N1); 77768[1/2]/5475[1/2]; 10; U1 | 0/2 (1E,N1); 62188[1/2]/2457[1/2]; 6; U1 | 0/2 (1E,N1); 161149[1/2]/3336[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | react | hashline | standard | omit | stable | react_hashline_omit_stable_delegation | 0/2 (1E,N1); 37174[1/2]/1871[1/2]; 5; U1 | 0/2 (1E,N1); 82729[1/2]/5099[1/2]; 12; U1 | 1/2 (0E,N1); 72936[1/2]/4237[1/2]; 7; U1 | 0/2 (1E,N1); 157244[1/2]/3079[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation | 1/2 (0E,N1); 81867[1/2]/5799[1/2]; 8; U1 | 0/2 (0E,I1,N1); 47423[1/2]/8345[1/2]; 9; U1 | 0/2 (1E,N1); 99926[1/2]/10473[1/2]; 10; U1 | 0/2 (1E,N1); 157258[1/2]/3345[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints_delegation | 0/2 (1E,N1); 88049[1/2]/5724[1/2]; 10; U1 | 0/2 (0E,I1,N1); 13521[1/2]/580[1/2]; 4; U1 | 1/2 (0E,N1); 95846[1/2]/6385[1/2]; 10; U1 | 0/2 (1E,N1); 128760[1/2]/3199[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only_delegation | 0/2 (1E,N1); 74738[1/2]/2076[1/2]; 9; U1 | 0/2 (1E,N1); 76838[1/2]/6758[1/2]; 9; U1 | 1/2 (0E,N1); 76071[1/2]/4125[1/2]; 7; U1 | 0/2 (1E,N1); 165817[1/2]/3647[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | review | declared | standard | omit | stable | review_declared_omit_stable_delegation | 0/2 (1E,N1); 174161[1/2]/4227[1/2]; 16; U1 | 0/2 (0E,N2); —/—; 0; U0 | 1/2 (0E,N1); 58073[1/2]/2680[1/2]; 7; U1 | 0/2 (1E,N1); 141194[1/2]/5680[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_delegation | 0/2 (1E,N1); 71682[1/2]/5081[1/2]; 9; U1 | 0/2 (0E,N2); —/—; 0; U0 | 1/2 (0E,N1); 52539[1/2]/3448[1/2]; 6; U1 | 0/2 (1E,N1); 172533[1/2]/11229[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints_delegation | 0/2 (1E,N1); 147570[1/2]/5741[1/2]; 15; U1 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (1E,N1); 57595[1/2]/8429[1/2]; 7; U1 | 0/2 (1E,N1); 163308[1/2]/3421[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only_delegation | 0/2 (1E,N1); 60271[1/2]/1857[1/2]; 8; U1 | 0/2 (0E,N2); —/—; 0; U0 | 1/2 (0E,N1); 59357[1/2]/3493[1/2]; 7; U1 | 0/2 (1E,N1); 110745[1/2]/3106[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report-delegate | review | hashline | standard | omit | stable | review_hashline_omit_stable_delegation | 0/2 (1E,N1); 133253[1/2]/2923[1/2]; 14; U1 | 0/2 (0E,N2); —/—; 0; U0 | 0/2 (1E,N1); 14719[1/2]/1517[1/2]; 3; U1 | 0/2 (1E,N1); 152983[1/2]/2673[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 1/2 (0E,N1); 69264[1/2]/3942[1/2]; 7; U1 | 0/2 (1E,N1); 97908[1/2]/12349[1/2]; 12; U1 | 0/2 (1E,N1); 56612[1/2]/2415[1/2]; 7; U1 | 0/2 (1E,N1); 177180[1/2]/5722[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 1/2 (0E,N1); 205379[1/2]/7394[1/2]; 16; U1 | 0/2 (1E,N1); 69893[1/2]/6950[1/2]; 10; U1 | 1/2 (0E,N1); 56942[1/2]/2320[1/2]; 7; U1 | 0/2 (1E,N1); 108658[1/2]/3499[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (1E,N1); 108598[1/2]/4601[1/2]; 13; U1 | 0/2 (1E,N1); 28075[1/2]/1429[1/2]; 5; U1 | 0/2 (1E,N1); 29489[1/2]/4981[1/2]; 5; U1 | 0/2 (1E,N1); 151157[1/2]/6394[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (1E,N1); 48923[1/2]/1742[1/2]; 8; U1 | 0/2 (1E,N1); 68370[1/2]/6304[1/2]; 10; U1 | 0/2 (1E,N1); 36717[1/2]/2264[1/2]; 6; U1 | 0/2 (1E,N1); 177989[1/2]/3036[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (1E,N1); 141486[1/2]/6053[1/2]; 15; U1 | 0/2 (1E,N1); 41353[1/2]/9233[1/2]; 7; U1 | 1/2 (0E,N1); 59418[1/2]/3410[1/2]; 7; U1 | 0/2 (1E,N1); 166256[1/2]/4523[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 0/2 (1E,N1); 180542[1/2]/5392[1/2]; 17; U1 | 0/2 (1E,N1); 93195[1/2]/12170[1/2]; 13; U1 | 1/2 (0E,N1); 57323[1/2]/5109[1/2]; 7; U1 | 0/2 (1E,N1); 175234[1/2]/10362[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (1E,N1); 87346[1/2]/3342[1/2]; 11; U1 | 0/2 (1E,N1); 65872[1/2]/4654[1/2]; 8; U1 | 0/2 (1E,N1); 39430[1/2]/8782[1/2]; 6; U1 | 0/2 (1E,N1); 157070[1/2]/3002[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (1E,N1); 81202[1/2]/2401[1/2]; 12; U1 | 0/2 (1E,N1); 105095[1/2]/4589[1/2]; 10; U1 | 0/2 (1E,N1); 56190[1/2]/3291[1/2]; 6; U1 | 0/2 (1E,N1); 94981[1/2]/2908[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 1/2 (0E,N1); 89173[1/2]/3897[1/2]; 11; U1 | 0/2 (1E,N1); 95272[1/2]/12005[1/2]; 12; U1 | 0/2 (1E,N1); 66561[1/2]/4169[1/2]; 7; U1 | 0/2 (1E,N1); 125455[1/2]/2744[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 1/2 (0E,N1); 67097[1/2]/2835[1/2]; 7; U1 | 0/2 (1E,N1); 45177[1/2]/5613[1/2]; 8; U1 | 1/2 (0E,N1); 69993[1/2]/3096[1/2]; 9; U1 | 0/2 (1E,N1); 113423[1/2]/3520[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (1E,N1); 58462[1/2]/1499[1/2]; 8; U1 | 0/2 (1E,N1); 110454[1/2]/4313[1/2]; 13; U1 | 0/2 (1E,N1); 30495[1/2]/1264[1/2]; 6; U1 | 0/2 (1E,N1); 106357[1/2]/2079[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (1E,N1); 43092[1/2]/1483[1/2]; 8; U1 | 0/2 (1E,N1); 87894[1/2]/3699[1/2]; 11; U1 | 0/2 (1E,N1); 73847[1/2]/3103[1/2]; 9; U1 | 0/2 (1E,N1); 179081[1/2]/4612[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 0/2 (1E,N1); 59366[1/2]/3030[1/2]; 8; U1 | 0/2 (1E,N1); 108679[1/2]/6949[1/2]; 13; U1 | 1/2 (0E,N1); 62247[1/2]/2527[1/2]; 7; U1 | 0/2 (1E,N1); 178513[1/2]/3652[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 0/2 (1E,N1); 145680[1/2]/6093[1/2]; 14; U1 | 0/2 (1E,N1); 101385[1/2]/8632[1/2]; 10; U1 | 0/2 (1E,N1); 118726[1/2]/7691[1/2]; 11; U1 | 0/2 (1E,N1); 147946[1/2]/5812[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (1E,N1); 56564[1/2]/1820[1/2]; 8; U1 | 0/2 (1E,N1); 31861[1/2]/4553[1/2]; 6; U1 | 0/2 (1E,N1); 11834[1/2]/1555[1/2]; 3; U1 | 0/2 (1E,N1); 94556[1/2]/2560[1/2]; 24; U1 |
| code-repair-python-clamp-mission-report | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (1E,N1); 86102[1/2]/4226[1/2]; 12; U1 | 0/2 (1E,N1); 81337[1/2]/10964[1/2]; 11; U1 | 1/2 (0E,N1); 69166[1/2]/2578[1/2]; 7; U1 | 0/2 (1E,N1); 112244[1/2]/4581[1/2]; 24; U1 |


---

## O539 — 2026-12-26

Accès à la délégation en lecture et témoin, mesures des trajectoires enfant.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 4096 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review; éditeur : hashline, declared; effort : budget_hints, standard; catalogue : omit, before_history ; classement : stable, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261226T040801-501209f0667f6727) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-539.json) · SDK `1dd5de5639630270f919dd512fba88e234e5af11`

Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 128 | 18 | 110 | 0 | 12255187 (128/128) | 494623 (128/128) | 1405 (128/128) | 128/128 |
| glm-5.3-flash | 128 | 3 | 125 | 0 | 8061659 (128/128) | 759989 (128/128) | 1142 (128/128) | 128/128 |
| mimo-v2.6-pro | 128 | 45 | 83 | 0 | 7664556 (128/128) | 522205 (128/128) | 924 (128/128) | 128/128 |
| gpt-oss:120b | 128 | 3 | 125 | 0 | 19572052 (128/128) | 567949 (128/128) | 3071 (128/128) | 128/128 |
| TOTAL | 512 | 69 | 443 | 0 | 47553454 (512/512) | 2344766 (512/512) | 6542 (512/512) | 512/512 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Éditeur | Effort | Placement | Rang | Harnais source | D | L | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-javascript-affine-mission-report-delegate | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_delegation | 1/2 (1E); 147622/7565; 15; U2 | 1/2 (1E); 146654/13726; 20; U2 | 0/2 (2E); 124236/11706; 14; U2 | 0/2 (2E); 352818/11676; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints_delegation | 1/2 (1E); 222800/11694; 27; U2 | 0/2 (2E); 100146/11076; 16; U2 | 2/2 (0E); 113486/4951; 14; U2 | 0/2 (2E); 349070/14682; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only_delegation | 0/2 (2E); 181127/5783; 22; U2 | 0/2 (2E); 103950/7248; 16; U2 | 0/2 (2E); 81452/7739; 11; U2 | 0/2 (2E); 259501/12906; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | declared | standard | omit | stable | react_declared_omit_stable_delegation | 0/2 (2E); 189267/7667; 24; U2 | 0/2 (2E); 103843/11724; 17; U2 | 0/2 (2E); 65818/5602; 10; U2 | 0/2 (2E); 273337/10110; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_delegation | 0/2 (2E); 254717/7195; 28; U2 | 0/2 (2E); 140759/14252; 18; U2 | 0/2 (2E); 100399/13360; 14; U2 | 0/2 (2E); 332942/7689; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints_delegation | 0/2 (2E); 281834/10524; 31; U2 | 0/2 (2E); 116414/12847; 17; U2 | 1/2 (1E); 147457/14252; 18; U2 | 0/2 (2E); 353140/7036; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only_delegation | 0/2 (2E); 151321/3632; 20; U2 | 0/2 (2E); 72718/5438; 12; U2 | 1/2 (1E); 145400/7288; 13; U2 | 0/2 (2E); 230136/5704; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | hashline | standard | omit | stable | react_hashline_omit_stable_delegation | 0/2 (2E); 180247/7362; 21; U2 | 0/2 (2E); 201916/10462; 22; U2 | 0/2 (2E); 98915/4882; 11; U2 | 0/2 (2E); 310775/9978; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation | 2/2 (0E); 159565/8919; 16; U2 | 0/2 (2E); 118331/18494; 17; U2 | 2/2 (0E); 127245/7689; 14; U2 | 1/2 (1E); 349220/12732; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints_delegation | 1/2 (1E); 137394/7418; 16; U2 | 0/2 (2E); 220158/24805; 22; U2 | 0/2 (2E); 174849/7720; 21; U2 | 2/2 (0E); 333792/14602; 47; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only_delegation | 0/2 (2E); 180576/4109; 23; U2 | 0/2 (2E); 100245/4490; 17; U2 | 0/2 (2E); 88631/2755; 14; U2 | 0/2 (2E); 301112/7375; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | declared | standard | omit | stable | review_declared_omit_stable_delegation | 0/2 (2E); 222183/4504; 26; U2 | 0/2 (2E); 174054/16173; 21; U2 | 0/2 (2E); 137461/6719; 17; U2 | 0/2 (2E); 335966/7526; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_delegation | 0/2 (2E); 153402/8574; 20; U2 | 0/2 (2E); 90233/9463; 14; U2 | 1/2 (1E); 203146/11964; 19; U2 | 0/2 (2E); 370300/10425; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints_delegation | 0/2 (2E); 269152/10874; 27; U2 | 0/2 (2E); 118881/11088; 20; U2 | 1/2 (1E); 186593/8733; 19; U2 | 0/2 (2E); 330017/6544; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only_delegation | 0/2 (2E); 151783/6645; 17; U2 | 0/2 (2E); 98268/11319; 14; U2 | 2/2 (0E); 151673/6351; 14; U2 | 0/2 (2E); 224811/5495; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | hashline | standard | omit | stable | review_hashline_omit_stable_delegation | 0/2 (2E); 216570/5812; 23; U2 | 0/2 (2E); 83385/4509; 13; U2 | 1/2 (1E); 114558/4972; 13; U2 | 0/2 (2E); 313878/9451; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 298333/11025; 28; U2 | 0/2 (2E); 98755/13579; 16; U2 | 1/2 (1E); 149299/11593; 16; U2 | 0/2 (2E); 316111/14491; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 1/2 (1E); 117266/6059; 13; U2 | 0/2 (2E); 68263/8114; 12; U2 | 1/2 (1E); 100214/6925; 13; U2 | 0/2 (2E); 346933/11423; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 139623/4975; 19; U2 | 0/2 (2E); 162961/10545; 23; U2 | 0/2 (2E); 96123/9359; 12; U2 | 0/2 (2E); 224407/4264; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 214615/7478; 25; U2 | 0/2 (2E); 116884/14698; 20; U2 | 0/2 (2E); 97344/6276; 13; U2 | 0/2 (2E); 286140/5945; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 152978/5607; 19; U2 | 0/2 (2E); 119875/12889; 17; U2 | 1/2 (1E); 83500/9268; 12; U2 | 0/2 (2E); 323818/12986; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 0/2 (2E); 169622/5832; 21; U2 | 0/2 (2E); 149317/21538; 21; U2 | 1/2 (1E); 104237/7781; 13; U2 | 0/2 (2E); 257450/9714; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 189733/4499; 22; U2 | 0/2 (2E); 126086/19433; 19; U2 | 0/2 (2E); 103789/8837; 14; U2 | 0/2 (2E); 281749/8133; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 192301/5830; 24; U2 | 0/2 (2E); 94776/11631; 20; U2 | 1/2 (1E); 100900/7095; 15; U2 | 0/2 (2E); 321320/5521; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 2/2 (0E); 280337/12129; 25; U2 | 0/2 (2E); 152276/12279; 22; U2 | 1/2 (1E); 148844/8757; 17; U2 | 0/2 (2E); 298372/8454; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 1/2 (1E); 193367/9729; 22; U2 | 0/2 (2E); 169520/17112; 18; U2 | 1/2 (1E); 106407/5192; 15; U2 | 0/2 (2E); 287480/9021; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 185942/5973; 21; U2 | 0/2 (2E); 164873/11856; 21; U2 | 0/2 (2E); 82188/6706; 12; U2 | 0/2 (2E); 302899/7201; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (2E); 177935/5208; 22; U2 | 0/2 (2E); 137388/10235; 20; U2 | 1/2 (1E); 94741/6234; 13; U2 | 0/2 (2E); 347332/7845; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 204166/7933; 22; U2 | 0/2 (2E); 110804/13428; 16; U2 | 1/2 (1E); 152767/9081; 18; U2 | 0/2 (2E); 361830/10246; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 0/2 (2E); 292502/11262; 27; U2 | 0/2 (2E); 98923/7139; 16; U2 | 1/2 (1E); 148293/13453; 17; U2 | 0/2 (2E); 263330/7952; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 225375/8398; 24; U2 | 0/2 (2E); 155072/12338; 20; U2 | 0/2 (2E); 67058/3876; 10; U2 | 0/2 (2E); 291025/7731; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 167016/4412; 24; U2 | 0/2 (2E); 165547/9818; 23; U2 | 0/2 (2E); 112556/4381; 14; U2 | 0/2 (2E); 294967/5337; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_delegation | 0/2 (2E); 194826/8155; 22; U2 | 0/2 (2E); 106084/11367; 15; U2 | 1/2 (1E); 113701/6631; 15; U2 | 0/2 (2E); 365119/10258; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints_delegation | 2/2 (0E); 241526/13244; 25; U2 | 0/2 (2E); 131257/13887; 19; U2 | 1/2 (1E); 171948/11424; 19; U2 | 0/2 (2E); 345523/16342; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only_delegation | 0/2 (2E); 205512/5936; 23; U2 | 0/2 (2E); 101189/16402; 17; U2 | 0/2 (2E); 127361/6341; 15; U2 | 0/2 (2E); 232821/5458; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | declared | standard | omit | stable | react_declared_omit_stable_delegation | 0/2 (2E); 140859/4277; 20; U2 | 0/2 (2E); 112146/12827; 17; U2 | 0/2 (2E); 152255/6877; 17; U2 | 0/2 (2E); 246316/5348; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_delegation | 0/2 (2E); 182824/7175; 22; U2 | 0/2 (2E); 101156/13747; 13; U2 | 0/2 (2E); 124504/8607; 16; U2 | 0/2 (2E); 328289/7099; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints_delegation | 0/2 (2E); 255318/13668; 31; U2 | 0/2 (2E); 91179/10987; 16; U2 | 0/2 (2E); 88708/12815; 13; U2 | 0/2 (2E); 324570/12716; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only_delegation | 0/2 (2E); 228975/5742; 27; U2 | 0/2 (2E); 75575/9080; 13; U2 | 1/2 (1E); 146411/10074; 13; U2 | 0/2 (2E); 306720/8749; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | hashline | standard | omit | stable | react_hashline_omit_stable_delegation | 0/2 (2E); 189625/9505; 24; U2 | 0/2 (2E); 83170/6452; 17; U2 | 0/2 (2E); 102121/6480; 12; U2 | 0/2 (2E); 343789/10903; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation | 0/2 (2E); 141382/11579; 17; U2 | 0/2 (2E); 122238/14431; 18; U2 | 2/2 (0E); 167423/8480; 17; U2 | 0/2 (2E); 300683/10046; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints_delegation | 2/2 (0E); 152594/11596; 16; U2 | 0/2 (2E); 126504/11753; 18; U2 | 1/2 (1E); 130169/9555; 18; U2 | 0/2 (2E); 301139/10838; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only_delegation | 0/2 (2E); 163902/6390; 19; U2 | 0/2 (2E); 132212/9573; 19; U2 | 0/2 (2E); 68061/6363; 9; U2 | 0/2 (2E); 346458/13013; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | declared | standard | omit | stable | review_declared_omit_stable_delegation | 0/2 (2E); 161619/8046; 20; U2 | 0/2 (2E); 126488/9388; 17; U2 | 1/2 (1E); 130936/5086; 15; U2 | 0/2 (2E); 303243/8413; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_delegation | 1/2 (1E); 167667/9783; 18; U2 | 0/2 (2E); 141464/12961; 16; U2 | 1/2 (1E); 140706/10093; 15; U2 | 0/2 (2E); 398284/15186; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints_delegation | 0/2 (2E); 222316/13783; 27; U2 | 0/2 (2E); 129829/12321; 19; U2 | 1/2 (1E); 146494/13012; 15; U2 | 0/2 (2E); 299971/5410; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only_delegation | 0/2 (2E); 172907/4429; 20; U2 | 0/2 (2E); 115481/9290; 17; U2 | 1/2 (1E); 144778/7467; 13; U2 | 0/2 (2E); 343875/7133; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | hashline | standard | omit | stable | review_hashline_omit_stable_delegation | 0/2 (2E); 152065/6132; 19; U2 | 0/2 (2E); 219576/13537; 23; U2 | 2/2 (0E); 126635/6737; 14; U2 | 0/2 (2E); 334283/8172; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | budget_hints | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 176671/12794; 18; U2 | 0/2 (2E); 46145/7610; 9; U2 | 1/2 (1E); 81764/7656; 11; U2 | 0/2 (2E); 297916/8968; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | budget_hints | omit | stable | react_declared_omit_stable_budget_hints | 0/2 (2E); 212693/12523; 23; U2 | 0/2 (2E); 123854/11984; 19; U2 | 1/2 (1E); 115458/12077; 17; U2 | 0/2 (2E); 285578/10926; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | standard | before_history | recovery_only | react_declared_before_history_recovery_only | 0/2 (2E); 131116/4412; 18; U2 | 0/2 (2E); 99307/7991; 16; U2 | 1/2 (1E); 102358/7198; 12; U2 | 0/2 (2E); 291869/5811; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | standard | omit | stable | react_declared_omit_stable | 0/2 (2E); 201353/6088; 23; U2 | 1/2 (1E); 148977/11179; 18; U2 | 0/2 (2E); 98593/6998; 13; U2 | 0/2 (2E); 304965/5498; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | budget_hints | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 248834/11777; 26; U2 | 0/2 (2E); 120291/11243; 18; U2 | 2/2 (0E); 147261/9487; 14; U2 | 0/2 (2E); 332755/13852; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | budget_hints | omit | stable | react_hashline_omit_stable_budget_hints | 0/2 (2E); 181515/6484; 21; U2 | 1/2 (1E); 165431/21301; 18; U2 | 1/2 (1E); 126302/9844; 15; U2 | 0/2 (2E); 321638/8635; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | standard | before_history | recovery_only | react_hashline_before_history_recovery_only | 0/2 (2E); 151416/4079; 22; U2 | 0/2 (2E); 114904/9205; 18; U2 | 0/2 (2E); 75227/10054; 12; U2 | 0/2 (2E); 242486/7064; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | standard | omit | stable | react_hashline_omit_stable | 0/2 (2E); 214255/6064; 26; U2 | 0/2 (2E); 150730/8423; 20; U2 | 0/2 (2E); 70833/7484; 11; U2 | 0/2 (2E); 344760/10948; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | budget_hints | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 199491/7446; 20; U2 | 0/2 (2E); 145819/15518; 19; U2 | 1/2 (1E); 130215/7058; 16; U2 | 0/2 (2E); 328799/10979; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | budget_hints | omit | stable | review_declared_omit_stable_budget_hints | 0/2 (2E); 136876/8082; 17; U2 | 0/2 (2E); 77922/11412; 13; U2 | 0/2 (2E); 123141/12210; 17; U2 | 0/2 (2E); 232589/4585; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | standard | before_history | recovery_only | review_declared_before_history_recovery_only | 0/2 (2E); 135783/6698; 15; U2 | 0/2 (2E); 188293/10935; 23; U2 | 1/2 (1E); 95341/3987; 12; U2 | 0/2 (2E); 243054/4388; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | standard | omit | stable | review_declared_omit_stable | 0/2 (2E); 136440/5658; 17; U2 | 0/2 (2E); 155227/6964; 22; U2 | 1/2 (1E); 102215/5257; 15; U2 | 0/2 (2E); 322028/7479; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | budget_hints | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 165265/5791; 20; U2 | 0/2 (2E); 86599/14424; 14; U2 | 1/2 (1E); 117099/7807; 14; U2 | 0/2 (2E); 221960/7849; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | budget_hints | omit | stable | review_hashline_omit_stable_budget_hints | 0/2 (2E); 241439/10087; 26; U2 | 0/2 (2E); 232572/15914; 27; U2 | 0/2 (2E); 170689/16323; 20; U2 | 0/2 (2E); 249496/6338; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | standard | before_history | recovery_only | review_hashline_before_history_recovery_only | 0/2 (2E); 184163/5541; 20; U2 | 0/2 (2E); 87538/6646; 13; U2 | 0/2 (2E); 99478/4829; 14; U2 | 0/2 (2E); 296395/3925; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | standard | omit | stable | review_hashline_omit_stable | 0/2 (2E); 263289/7033; 29; U2 | 0/2 (2E); 121227/7491; 21; U2 | 2/2 (0E); 116792/6397; 15; U2 | 0/2 (2E); 308703/5425; 48; U2 |


---

## O540-541 — 2026-12-26

Récupération hors ligne de 540. Effort parent fixé, témoin et trois variantes de délégation.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 4096 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react, review; éditeur : hashline, declared; effort : budget_hints; catalogue : omit, before_history ; classement : stable, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261226T071919-3ca055585eb22398) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-540.json) · SDK `1e418fa46b3a781c6901a2e930c1c3b8bdb7633e`

Exécution 540, publication récupérée 541; zéro nouvelle inférence imputée à 541. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 128 | 34 | 94 | 0 | 13879600 (128/128) | 624682 (128/128) | 1499 (128/128) | 128/128 |
| glm-5.3-flash | 128 | 21 | 107 | 0 | 8360910 (128/128) | 926906 (128/128) | 1173 (128/128) | 128/128 |
| mimo-v2.6-pro | 128 | 81 | 47 | 0 | 9424484 (128/128) | 618808 (128/128) | 1048 (128/128) | 128/128 |
| gpt-oss:120b | 128 | 0 | 128 | 0 | 20254188 (128/128) | 638168 (128/128) | 3061 (128/128) | 128/128 |
| TOTAL | 512 | 136 | 376 | 0 | 51919182 (512/512) | 2808564 (512/512) | 6781 (512/512) | 512/512 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Effort=budget_hints; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Arch. | Éditeur | Placement | Rang | Harnais source | D | L | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-javascript-affine-mission-report-delegate-guided | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_delegation_guided | 1/2 (1E); 155103/5289; 17; U2 | 0/2 (2E); 204525/29981; 23; U2 | 2/2 (0E); 155125/8421; 15; U2 | 0/2 (2E); 367686/12939; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-guided | react | declared | omit | stable | react_declared_omit_stable_budget_hints_delegation_guided | 0/2 (2E); 324879/11917; 33; U2 | 0/2 (2E); 170724/13837; 23; U2 | 2/2 (0E); 117617/6736; 14; U2 | 0/2 (2E); 299181/9151; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-guided | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_delegation_guided | 0/2 (2E); 209173/12398; 23; U2 | 0/2 (2E); 110868/15738; 18; U2 | 1/2 (1E); 95488/5367; 11; U2 | 0/2 (2E); 348860/10790; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-guided | react | hashline | omit | stable | react_hashline_omit_stable_budget_hints_delegation_guided | 0/2 (2E); 251269/9478; 25; U2 | 0/2 (2E); 88439/19696; 16; U2 | 2/2 (0E); 148779/9111; 16; U2 | 0/2 (2E); 296357/5410; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-guided | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation_guided | 1/2 (1E); 134546/6867; 14; U2 | 0/2 (2E); 124712/12617; 18; U2 | 2/2 (0E); 124405/6950; 14; U2 | 0/2 (2E); 311380/8887; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-guided | review | declared | omit | stable | review_declared_omit_stable_budget_hints_delegation_guided | 1/2 (1E); 164538/7926; 22; U2 | 0/2 (2E); 123058/10283; 16; U2 | 1/2 (1E); 99539/6531; 13; U2 | 0/2 (2E); 324773/5530; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-guided | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_delegation_guided | 0/2 (2E); 289990/12632; 29; U2 | 0/2 (2E); 115883/12465; 17; U2 | 2/2 (0E); 121339/5354; 13; U2 | 0/2 (2E); 361987/9361; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-guided | review | hashline | omit | stable | review_hashline_omit_stable_budget_hints_delegation_guided | 0/2 (2E); 214267/7545; 25; U2 | 0/2 (2E); 60178/9665; 11; U2 | 1/2 (1E); 149481/6593; 17; U2 | 0/2 (2E); 321449/5789; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-roomy | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_delegation_roomy | 0/2 (2E); 170111/5648; 19; U2 | 1/2 (1E); 84243/11261; 13; U2 | 1/2 (1E); 131148/5612; 16; U2 | 0/2 (2E); 235698/7106; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-roomy | react | declared | omit | stable | react_declared_omit_stable_budget_hints_delegation_roomy | 2/2 (0E); 154867/9528; 18; U2 | 0/2 (2E); 136045/11328; 18; U2 | 2/2 (0E); 132425/6848; 14; U2 | 0/2 (2E); 281807/11527; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-roomy | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_delegation_roomy | 1/2 (1E); 233229/7506; 23; U2 | 0/2 (2E); 166309/19996; 24; U2 | 1/2 (1E); 110602/7120; 13; U2 | 0/2 (2E); 324630/9485; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-roomy | react | hashline | omit | stable | react_hashline_omit_stable_budget_hints_delegation_roomy | 0/2 (2E); 345006/9797; 32; U2 | 0/2 (2E); 139651/17732; 17; U2 | 2/2 (0E); 146696/8581; 16; U2 | 0/2 (2E); 310474/5713; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-roomy | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation_roomy | 0/2 (2E); 145360/5984; 16; U2 | 0/2 (2E); 89985/13759; 15; U2 | 2/2 (0E); 115416/4657; 13; U2 | 0/2 (2E); 250597/9248; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-roomy | review | declared | omit | stable | review_declared_omit_stable_budget_hints_delegation_roomy | 1/2 (1E); 330556/10385; 31; U2 | 0/2 (2E); 111805/15821; 17; U2 | 2/2 (0E); 140404/6742; 15; U2 | 0/2 (2E); 375750/19205; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-roomy | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_delegation_roomy | 0/2 (2E); 205145/8249; 24; U2 | 0/2 (2E); 166479/20083; 24; U2 | 1/2 (1E); 141343/8512; 14; U2 | 0/2 (2E); 303086/4698; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate-roomy | review | hashline | omit | stable | review_hashline_omit_stable_budget_hints_delegation_roomy | 0/2 (2E); 196563/9508; 23; U2 | 2/2 (0E); 218360/17071; 28; U2 | 2/2 (0E); 126958/6190; 14; U2 | 0/2 (2E); 319140/7061; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_delegation | 1/2 (1E); 168038/8788; 18; U2 | 0/2 (2E); 81762/13293; 14; U2 | 0/2 (2E); 97085/12090; 13; U2 | 0/2 (2E); 292713/9092; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | declared | omit | stable | react_declared_omit_stable_budget_hints_delegation | 1/2 (1E); 163495/6334; 19; U2 | 1/2 (1E); 146770/11829; 20; U2 | 1/2 (1E); 185195/11850; 20; U2 | 0/2 (2E); 348884/10537; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_delegation | 0/2 (2E); 227030/11965; 27; U2 | 0/2 (2E); 118537/13267; 18; U2 | 0/2 (2E); 125456/11966; 15; U2 | 0/2 (2E); 337988/17036; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | react | hashline | omit | stable | react_hashline_omit_stable_budget_hints_delegation | 2/2 (0E); 196179/12470; 19; U2 | 0/2 (2E); 128676/12973; 20; U2 | 1/2 (1E); 188043/10091; 19; U2 | 0/2 (2E); 313473/6422; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation | 2/2 (0E); 146522/9271; 16; U2 | 0/2 (2E); 165937/18125; 21; U2 | 2/2 (0E); 157208/9026; 19; U2 | 0/2 (2E); 361029/14055; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | declared | omit | stable | review_declared_omit_stable_budget_hints_delegation | 0/2 (2E); 248283/11444; 30; U2 | 1/2 (1E); 178637/14302; 20; U2 | 2/2 (0E); 215857/11615; 21; U2 | 0/2 (2E); 345226/18114; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_delegation | 0/2 (2E); 294785/13792; 27; U2 | 1/2 (1E); 156481/19064; 21; U2 | 1/2 (1E); 148600/13005; 16; U2 | 0/2 (2E); 362429/14634; 48; U2 |
| code-repair-javascript-affine-mission-report-delegate | review | hashline | omit | stable | review_hashline_omit_stable_budget_hints_delegation | 0/2 (2E); 237965/8720; 27; U2 | 0/2 (2E); 138996/17381; 20; U2 | 1/2 (1E); 266712/12766; 24; U2 | 0/2 (2E); 325452/5946; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 0/2 (2E); 182750/7104; 22; U2 | 1/2 (1E); 116268/16876; 14; U2 | 1/2 (1E); 197000/14050; 20; U2 | 0/2 (2E); 296081/12274; 48; U2 |
| code-repair-javascript-affine-mission-report | react | declared | omit | stable | react_declared_omit_stable_budget_hints | 0/2 (2E); 223138/8761; 22; U2 | 1/2 (1E); 85971/11718; 15; U2 | 2/2 (0E); 229909/12318; 23; U2 | 0/2 (2E); 272354/11172; 37; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 325629/15386; 33; U2 | 0/2 (2E); 92820/15847; 16; U2 | 0/2 (2E); 114741/10154; 16; U2 | 0/2 (2E); 337410/7929; 48; U2 |
| code-repair-javascript-affine-mission-report | react | hashline | omit | stable | react_hashline_omit_stable_budget_hints | 0/2 (2E); 244320/10009; 28; U2 | 0/2 (2E); 117222/17109; 19; U2 | 0/2 (2E); 165910/14392; 18; U2 | 0/2 (2E); 315420/15994; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 165840/9465; 16; U2 | 0/2 (2E); 203359/10144; 24; U2 | 2/2 (0E); 147724/7757; 17; U2 | 0/2 (2E); 354734/12386; 48; U2 |
| code-repair-javascript-affine-mission-report | review | declared | omit | stable | review_declared_omit_stable_budget_hints | 2/2 (0E); 380974/18411; 33; U2 | 0/2 (2E); 123260/11183; 18; U2 | 1/2 (1E); 192138/11355; 20; U2 | 0/2 (2E); 284721/8108; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 1/2 (1E); 154448/8596; 18; U2 | 1/2 (1E); 234334/15349; 23; U2 | 2/2 (0E); 179866/8117; 18; U2 | 0/2 (2E); 387700/9434; 48; U2 |
| code-repair-javascript-affine-mission-report | review | hashline | omit | stable | review_hashline_omit_stable_budget_hints | 0/2 (2E); 261347/12857; 26; U2 | 1/2 (1E); 189109/19352; 26; U2 | 1/2 (1E); 256401/13829; 25; U2 | 0/2 (2E); 270831/7586; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-guided | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_delegation_guided | 1/2 (1E); 173151/8131; 21; U2 | 2/2 (0E); 157820/16871; 20; U2 | 2/2 (0E); 118880/4904; 14; U2 | 0/2 (2E); 326835/11348; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-guided | react | declared | omit | stable | react_declared_omit_stable_budget_hints_delegation_guided | 0/2 (2E); 168986/7979; 18; U2 | 0/2 (2E); 177138/19453; 24; U2 | 2/2 (0E); 126829/7627; 14; U2 | 0/2 (2E); 433997/11802; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-guided | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_delegation_guided | 0/2 (2E); 160498/7077; 19; U2 | 1/2 (1E); 111310/13105; 15; U2 | 2/2 (0E); 121721/7488; 14; U2 | 0/2 (2E); 340177/14009; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-guided | react | hashline | omit | stable | react_hashline_omit_stable_budget_hints_delegation_guided | 0/2 (2E); 244212/9754; 30; U2 | 1/2 (1E); 93939/9250; 14; U2 | 1/2 (1E); 119212/10055; 14; U2 | 0/2 (2E); 328131/8128; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-guided | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation_guided | 0/2 (2E); 191655/10661; 22; U2 | 0/2 (2E); 114745/20859; 21; U2 | 1/2 (1E); 87626/8558; 11; U2 | 0/2 (2E); 237983/7659; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-guided | review | declared | omit | stable | review_declared_omit_stable_budget_hints_delegation_guided | 1/2 (1E); 147253/7069; 15; U2 | 0/2 (2E); 150211/12297; 18; U2 | 2/2 (0E); 116858/6159; 14; U2 | 0/2 (2E); 309068/8371; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-guided | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_delegation_guided | 1/2 (1E); 312816/17178; 30; U2 | 1/2 (1E); 110629/9228; 14; U2 | 2/2 (0E); 112633/6593; 13; U2 | 0/2 (2E); 346966/13287; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-guided | review | hashline | omit | stable | review_hashline_omit_stable_budget_hints_delegation_guided | 0/2 (2E); 350539/14739; 34; U2 | 0/2 (2E); 89547/9350; 16; U2 | 2/2 (0E); 117336/5957; 14; U2 | 0/2 (2E); 318777/5487; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-roomy | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_delegation_roomy | 1/2 (1E); 160631/8864; 16; U2 | 0/2 (2E); 146989/16982; 21; U2 | 2/2 (0E); 134325/7519; 14; U2 | 0/2 (2E); 351581/8846; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-roomy | react | declared | omit | stable | react_declared_omit_stable_budget_hints_delegation_roomy | 0/2 (2E); 243535/9903; 27; U2 | 1/2 (1E); 103108/15064; 16; U2 | 2/2 (0E); 186258/9169; 19; U2 | 0/2 (2E); 282905/8606; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-roomy | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_delegation_roomy | 0/2 (2E); 238273/14665; 28; U2 | 0/2 (2E); 71019/13860; 15; U2 | 1/2 (1E); 108383/5839; 13; U2 | 0/2 (2E); 311543/11123; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-roomy | react | hashline | omit | stable | react_hashline_omit_stable_budget_hints_delegation_roomy | 1/2 (1E); 145534/7220; 19; U2 | 0/2 (2E); 92501/13456; 15; U2 | 2/2 (0E); 123487/6115; 14; U2 | 0/2 (2E); 319069/8619; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-roomy | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation_roomy | 1/2 (1E); 282473/8154; 29; U2 | 0/2 (2E); 86788/11443; 14; U2 | 1/2 (1E); 154331/11610; 17; U2 | 0/2 (2E); 241597/8776; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-roomy | review | declared | omit | stable | review_declared_omit_stable_budget_hints_delegation_roomy | 1/2 (1E); 265773/17364; 27; U2 | 0/2 (2E); 85150/13715; 15; U2 | 2/2 (0E); 127607/9527; 15; U2 | 0/2 (2E); 287176/15842; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-roomy | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_delegation_roomy | 2/2 (0E); 163463/8270; 18; U2 | 0/2 (2E); 121501/9889; 18; U2 | 1/2 (1E); 107127/7775; 13; U2 | 0/2 (2E); 330173/9230; 48; U2 |
| code-repair-python-clamp-mission-report-delegate-roomy | review | hashline | omit | stable | review_hashline_omit_stable_budget_hints_delegation_roomy | 0/2 (2E); 205266/14237; 22; U2 | 1/2 (1E); 207344/12022; 25; U2 | 1/2 (1E); 184642/10976; 19; U2 | 0/2 (2E); 303673/4907; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints_delegation | 0/2 (2E); 248114/9114; 25; U2 | 0/2 (2E); 68440/11357; 10; U2 | 0/2 (2E); 104290/15510; 17; U2 | 0/2 (2E); 277566/10377; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | declared | omit | stable | react_declared_omit_stable_budget_hints_delegation | 1/2 (1E); 126528/7655; 13; U2 | 0/2 (2E); 107497/13246; 16; U2 | 2/2 (0E); 210960/18089; 22; U2 | 0/2 (2E); 367565/10028; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints_delegation | 1/2 (1E); 226741/9311; 26; U2 | 0/2 (2E); 80196/10192; 13; U2 | 0/2 (2E); 170170/10895; 19; U2 | 0/2 (2E); 335919/8913; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | react | hashline | omit | stable | react_hashline_omit_stable_budget_hints_delegation | 0/2 (2E); 204185/9118; 22; U2 | 0/2 (2E); 125239/16958; 20; U2 | 1/2 (1E); 162927/14584; 20; U2 | 0/2 (2E); 311268/5243; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation | 0/2 (2E); 184501/8796; 24; U2 | 0/2 (2E); 131281/14681; 22; U2 | 2/2 (0E); 229628/12363; 23; U2 | 0/2 (2E); 385250/18705; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | declared | omit | stable | review_declared_omit_stable_budget_hints_delegation | 2/2 (0E); 194461/9125; 22; U2 | 1/2 (1E); 263414/16457; 29; U2 | 1/2 (1E); 146717/13616; 18; U2 | 0/2 (2E); 282923/10483; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints_delegation | 0/2 (2E); 355797/15660; 31; U2 | 0/2 (2E); 126012/17945; 19; U2 | 0/2 (2E); 112467/9380; 14; U2 | 0/2 (2E); 383083/5457; 48; U2 |
| code-repair-python-clamp-mission-report-delegate | review | hashline | omit | stable | review_hashline_omit_stable_budget_hints_delegation | 1/2 (1E); 191759/7769; 21; U2 | 0/2 (2E); 178025/20835; 26; U2 | 0/2 (2E); 122261/11379; 16; U2 | 0/2 (2E); 309627/5373; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | before_history | recovery_only | react_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 199830/8456; 22; U2 | 1/2 (1E); 63039/5312; 11; U2 | 2/2 (0E); 234754/15364; 22; U2 | 0/2 (2E); 293108/8137; 48; U2 |
| code-repair-python-clamp-mission-report | react | declared | omit | stable | react_declared_omit_stable_budget_hints | 0/2 (2E); 164090/7176; 22; U2 | 1/2 (1E); 119477/14144; 19; U2 | 1/2 (1E); 144621/11661; 17; U2 | 0/2 (2E); 267265/15654; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | before_history | recovery_only | react_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 172775/4916; 23; U2 | 1/2 (1E); 106928/15854; 13; U2 | 0/2 (2E); 66659/10157; 11; U2 | 0/2 (2E); 312533/9900; 48; U2 |
| code-repair-python-clamp-mission-report | react | hashline | omit | stable | react_hashline_omit_stable_budget_hints | 1/2 (1E); 175526/9096; 22; U2 | 0/2 (2E); 154584/13599; 16; U2 | 0/2 (2E); 103752/7169; 15; U2 | 0/2 (2E); 275890/11864; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 198741/10161; 23; U2 | 0/2 (2E); 47065/5869; 9; U2 | 0/2 (2E); 121926/10725; 14; U2 | 0/2 (2E); 367388/15289; 48; U2 |
| code-repair-python-clamp-mission-report | review | declared | omit | stable | review_declared_omit_stable_budget_hints | 0/2 (2E); 185654/6172; 22; U2 | 0/2 (2E); 125229/10190; 19; U2 | 1/2 (1E); 138926/9073; 16; U2 | 0/2 (2E); 211986/6322; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | before_history | recovery_only | review_hashline_before_history_recovery_only_budget_hints | 0/2 (2E); 174588/4709; 22; U2 | 0/2 (2E); 116609/15273; 16; U2 | 1/2 (1E); 187088/14876; 20; U2 | 0/2 (2E); 222605/7450; 48; U2 |
| code-repair-python-clamp-mission-report | review | hashline | omit | stable | review_hashline_omit_stable_budget_hints | 0/2 (2E); 276907/12153; 29; U2 | 0/2 (2E); 238733/19005; 27; U2 | 1/2 (1E); 195473/14390; 20; U2 | 0/2 (2E); 341261/10314; 48; U2 |


---

## O542 — 2026-12-27

Panel resserré, limites allongées et délégation extended. Hausse de score non isolable.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 2; 8192 sortie/inférence; contexte 131072; catalogue 2048; pas 64; outils 64; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : review; éditeur : declared; effort : budget_hints; catalogue : omit, before_history ; classement : stable, recovery_only.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261227T060006-1ec3eeba2722b8f7) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-542.json) · SDK `dc9a378c2cc38b2f583a47764e0a0385991e5dae`

Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 24 | 23 | 1 | 0 | 3120532 (24/24) | 130386 (24/24) | 296 (24/24) | 24/24 |
| glm-5.3-flash | 24 | 19 | 5 | 0 | 3164809 (24/24) | 212164 (24/24) | 322 (24/24) | 24/24 |
| mimo-v2.6-pro | 24 | 23 | 1 | 0 | 2274647 (24/24) | 112899 (24/24) | 217 (24/24) | 24/24 |
| gpt-oss:120b | 24 | 12 | 12 | 0 | 15641529 (24/24) | 500997 (24/24) | 1354 (24/24) | 24/24 |
| TOTAL | 96 | 77 | 19 | 0 | 24201517 (96/96) | 956446 (96/96) | 2189 (96/96) | 96/96 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Arch.=review; Éditeur=declared; Effort=budget_hints; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Placement | Rang | Harnais source | D | L | M | O |
| --- | --- | --- | --- | --- | --- | --- | --- |
| code-repair-javascript-affine-mission-report-delegate-extended | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation_extended | 2/2 (0E); 250026/8583; 23; U2 | 1/2 (1E); 154995/20097; 19; U2 | 2/2 (0E); 172081/8419; 15; U2 | 0/2 (2E); 1680663/56808; 128; U2 |
| code-repair-javascript-affine-mission-report-delegate-extended | omit | stable | review_declared_omit_stable_budget_hints_delegation_extended | 2/2 (0E); 328996/14014; 29; U2 | 2/2 (0E); 179614/14874; 23; U2 | 2/2 (0E); 111711/5415; 14; U2 | 1/2 (1E); 1252595/31514; 112; U2 |
| code-repair-javascript-affine-mission-report-delegate-roomy | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation_roomy | 2/2 (0E); 258702/9655; 28; U2 | 2/2 (0E); 315154/18480; 29; U2 | 2/2 (0E); 261055/9828; 22; U2 | 1/2 (1E); 1582553/53497; 114; U2 |
| code-repair-javascript-affine-mission-report-delegate-roomy | omit | stable | review_declared_omit_stable_budget_hints_delegation_roomy | 2/2 (0E); 267167/10721; 27; U2 | 2/2 (0E); 280040/14298; 29; U2 | 2/2 (0E); 249697/8550; 22; U2 | 1/2 (1E); 1136826/42823; 106; U2 |
| code-repair-javascript-affine-mission-report | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 1/2 (1E); 201104/8411; 21; U2 | 2/2 (0E); 312748/22670; 30; U2 | 2/2 (0E); 249434/10973; 21; U2 | 0/2 (2E); 1398966/33416; 128; U2 |
| code-repair-javascript-affine-mission-report | omit | stable | review_declared_omit_stable_budget_hints | 2/2 (0E); 336560/11113; 31; U2 | 1/2 (1E); 223251/12424; 24; U2 | 2/2 (0E); 247237/10806; 23; U2 | 1/2 (1E); 1385525/47843; 116; U2 |
| code-repair-python-clamp-mission-report-delegate-extended | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation_extended | 2/2 (0E); 188751/10456; 20; U2 | 2/2 (0E); 240803/17607; 24; U2 | 2/2 (0E); 135298/7410; 14; U2 | 2/2 (0E); 1117472/34177; 110; U2 |
| code-repair-python-clamp-mission-report-delegate-extended | omit | stable | review_declared_omit_stable_budget_hints_delegation_extended | 2/2 (0E); 244945/10849; 22; U2 | 1/2 (1E); 280968/12958; 28; U2 | 2/2 (0E); 117001/6095; 14; U2 | 0/2 (2E); 1527651/70734; 128; U2 |
| code-repair-python-clamp-mission-report-delegate-roomy | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints_delegation_roomy | 2/2 (0E); 254405/12932; 21; U2 | 2/2 (0E); 266178/22744; 27; U2 | 2/2 (0E); 183308/7751; 17; U2 | 2/2 (0E); 1546632/45467; 119; U2 |
| code-repair-python-clamp-mission-report-delegate-roomy | omit | stable | review_declared_omit_stable_budget_hints_delegation_roomy | 2/2 (0E); 406055/16508; 35; U2 | 1/2 (1E); 317238/15488; 31; U2 | 2/2 (0E); 200708/8872; 19; U2 | 1/2 (1E); 926001/21924; 96; U2 |
| code-repair-python-clamp-mission-report | before_history | recovery_only | review_declared_before_history_recovery_only_budget_hints | 2/2 (0E); 211685/8908; 21; U2 | 2/2 (0E); 242235/18989; 25; U2 | 1/2 (1E); 133600/17767; 15; U2 | 1/2 (1E); 1423383/37789; 123; U2 |
| code-repair-python-clamp-mission-report | omit | stable | review_declared_omit_stable_budget_hints | 2/2 (0E); 172136/8236; 18; U2 | 1/2 (1E); 351585/21535; 33; U2 | 2/2 (0E); 213517/11013; 21; U2 | 2/2 (0E); 663262/25005; 74; U2 |


---

## O544 — 2026-12-27

Click, large panel d’éditeurs, interruption et invalidation. Pas de taux sur le plan.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 1; 8192 sortie/inférence; contexte 131072; catalogue 2048; pas 24; outils 24; plafond financier 20 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react; éditeur : exact, hashline, patch, compact, declared, separate; effort : ND; catalogue : omit ; classement : stable.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261227T211730-7a78f625e5e7fbe0) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-544.json) · SDK `0b507ca155029945ce8f6a76282be12473f68867`

Mission Click autonome, succès strict distinct du contrôle caché. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 144 | 0 | 12 | indeterminate=2, not_run=130 | 2415085 (13/144) | 79999 (13/144) | 209 (144/144) | 13/144 |
| gemma4:31b | 144 | 0 | 14 | indeterminate=4, not_run=126 | 4543410 (16/144) | 27925 (16/144) | 390 (144/144) | 16/144 |
| glm-5.3-flash | 144 | 0 | 7 | invalid_harness=1, indeterminate=2, not_run=134 | 1048685 (10/144) | 105657 (10/144) | 114 (144/144) | 10/144 |
| mimo-v2.6-pro | 144 | 0 | 6 | indeterminate=3, not_run=135 | 628704 (9/144) | 115336 (9/144) | 74 (144/144) | 9/144 |
| TOTAL | 576 | 0 | 39 | invalid_harness=1, indeterminate=11, not_run=525 | 8635884 (48/576) | 328917 (48/576) | 787 (576/576) | 48/576 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Arch.=react; Effort=—; Placement=omit; Rang=stable; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Éditeur | Harnais source | D | G | L | M |
| --- | --- | --- | --- | --- | --- | --- |
| click-C07B86A | compact | click_compact | 0/1 (1E); 165720/2717; 16; U1 | 0/1 (1E); 308377/1448; 24; U1 | 0/1 (1E); 139412/8820; 15; U1 | 0/1 (1E); 78893/18079; 9; U1 |
| click-C07B86A | declared | click_declared | 0/1 (1E); 212431/5745; 16; U1 | 0/1 (1E); 413065/2919; 24; U1 | 0/1 (1E); 54344/16261; 7; U1 | 0/1 (1E); 72644/19798; 8; U1 |
| click-C07B86A | exact | click_exact | 0/1 (1E); 215706/5013; 18; U1 | 0/1 (1E); 366081/635; 24; U1 | 0/1 (1E); 55487/8877; 8; U1 | 0/1 (1E); 58941/10969; 8; U1 |
| click-C07B86A | hashline | click_hashline | 0/1 (1E); 199483/11488; 16; U1 | 0/1 (1E); 396254/1087; 24; U1 | 0/1 (0E,V1); 257307/15173; 20; U1 | 0/1 (1E); 69207/16742; 8; U1 |
| click-C07B86A | patch | click_patch | 0/1 (1E); 151976/2560; 12; U1 | 0/1 (1E); 351978/637; 24; U1 | 0/1 (1E); 67226/9395; 9; U1 | 0/1 (1E); 24754/8617; 5; U1 |
| click-C07B86A | separate | click_separate | 0/1 (1E); 176936/11968; 14; U1 | 0/1 (0E,I1); —/—; 21; U0 | 0/1 (1E); 11298/8496; 3; U1 | 0/1 (1E); 83595/16819; 9; U1 |
| click-C124DBA | compact | click_compact | 0/1 (1E); 178222/3618; 18; U1 | 0/1 (1E); 287638/1919; 24; U1 | 0/1 (1E); 60417/11438; 10; U1 | 0/1 (0E,I1); 84375/5209; 9; U1 |
| click-C124DBA | declared | click_declared | 0/1 (1E); 186701/4580; 18; U1 | 0/1 (1E); 283300/4043; 24; U1 | 0/1 (1E); 60523/11853; 8; U1 | 0/1 (0E,I1); 42909/2844; 6; U1 |
| click-C124DBA | exact | click_exact | 0/1 (0E,I1); 131422/7521; 16; U1 | 0/1 (1E); 279278/2380; 24; U1 | 0/1 (0E,I1); 81854/8676; 12; U1 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C124DBA | hashline | click_hashline | 0/1 (1E); 183268/8040; 16; U1 | 0/1 (1E); 134577/948; 15; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C124DBA | patch | click_patch | 0/1 (1E); 220404/7081; 19; U1 | 0/1 (1E); 270724/3354; 24; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,I1); 113386/16259; 12; U1 |
| click-C124DBA | separate | click_separate | 0/1 (1E); 247672/6846; 19; U1 | 0/1 (1E); 286598/3410; 24; U1 | 0/1 (0E,I1); 260817/6668; 22; U1 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C1DAEF1 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C1DAEF1 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C1DAEF1 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C1DAEF1 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C1DAEF1 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C1DAEF1 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C22D77D | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C22D77D | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C22D77D | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C22D77D | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C22D77D | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C22D77D | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | compact | click_compact | 0/1 (0E,I1); —/—; 0; U0 | 0/1 (0E,I1); 332054/1303; 24; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,I1); 835/16; 1; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 161531/1387; 17; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 345799/1003; 24; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | patch | click_patch | 0/1 (1E); 145144/2822; 11; U1 | 0/1 (1E); 325321/1436; 24; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,I1); —/—; 24; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C338818 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C338818 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C338818 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C338818 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C338818 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C338818 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C3551FA | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C3551FA | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C3551FA | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C3551FA | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C3551FA | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C3551FA | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4D75E4 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4D75E4 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4D75E4 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4D75E4 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4D75E4 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4D75E4 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C630C01 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C630C01 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C630C01 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C630C01 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C630C01 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C630C01 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7387F9 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7387F9 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7387F9 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7387F9 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7387F9 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7387F9 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7A0E6E | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7A0E6E | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7A0E6E | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7A0E6E | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7A0E6E | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7A0E6E | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7B51C5 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7B51C5 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7B51C5 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7B51C5 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7B51C5 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7B51C5 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7F063D | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7F063D | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7F063D | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7F063D | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7F063D | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C7F063D | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C83CAE8 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C83CAE8 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C83CAE8 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C83CAE8 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C83CAE8 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C83CAE8 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C9FF31D | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C9FF31D | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C9FF31D | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C9FF31D | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C9FF31D | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C9FF31D | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA145A5 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA145A5 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA145A5 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA145A5 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA145A5 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA145A5 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA943BC | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA943BC | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA943BC | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA943BC | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA943BC | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CA943BC | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CC87CA9 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CC87CA9 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CC87CA9 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CC87CA9 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CC87CA9 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CC87CA9 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CCFAD96 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CCFAD96 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CCFAD96 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CCFAD96 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CCFAD96 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CCFAD96 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CD7653F | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CD7653F | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CD7653F | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CD7653F | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CD7653F | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CD7653F | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CE75F39 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CE75F39 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CE75F39 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CE75F39 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CE75F39 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CE75F39 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CFC71C5 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CFC71C5 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CFC71C5 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CFC71C5 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CFC71C5 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-CFC71C5 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |


---

## O545 — 2026-12-28

Click réduit, verdicts du vérificateur et récupération. Couverture très partielle.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 1; 16384 sortie/inférence; contexte 131072; catalogue 2048; pas 32; outils 64; plafond financier 15 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react; éditeur : exact, hashline, patch, compact, declared, separate; effort : ND; catalogue : omit ; classement : stable.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261228T050117-038b6c269202edd0) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-545.json) · SDK `9ae3e9f3a9c6f39397f207cd77171cb75de449b5`

Mission Click autonome, succès strict distinct du contrôle caché. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 36 | 0 | 6 | indeterminate=2, not_run=28 | 4027643 (8/36) | 206391 (8/36) | 204 (36/36) | 8/36 |
| gemma4:31b | 36 | 1 | 17 | indeterminate=7, invalid_harness=1, not_run=10 | 9287976 (20/36) | 76163 (20/36) | 679 (36/36) | 20/36 |
| glm-5.3-flash | 36 | 0 | 5 | indeterminate=3, not_run=28 | 2545245 (8/36) | 176367 (8/36) | 165 (36/36) | 8/36 |
| mimo-v2.6-pro | 36 | 0 | 1 | indeterminate=3, not_run=32 | 1064308 (4/36) | 233065 (4/36) | 76 (36/36) | 4/36 |
| TOTAL | 144 | 1 | 29 | indeterminate=15, not_run=98, invalid_harness=1 | 16925172 (40/144) | 691986 (40/144) | 1124 (144/144) | 40/144 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Arch.=react; Effort=—; Placement=omit; Rang=stable; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Éditeur | Harnais source | D | G | L | M |
| --- | --- | --- | --- | --- | --- | --- |
| click-C07B86A | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 612427/1990; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C07B86A | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 743085/808; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C07B86A | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 617140/802; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C07B86A | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 800776/837; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C07B86A | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 713772/828; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C07B86A | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,V1); 446844/1286; 28; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C124DBA | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 442753/3272; 32; U1 | 0/1 (0E,I1); 72666/27234; 11; U1 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C124DBA | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 306115/908; 32; U1 | 0/1 (0E,I1); 88096/11370; 12; U1 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C124DBA | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,I1); —/—; 10; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C124DBA | hashline | click_hashline | 0/1 (0E,I1); 394369/25917; 21; U1 | 0/1 (0E,I1); —/—; 11; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C124DBA | patch | click_patch | 0/1 (0E,I1); 124380/6753; 12; U1 | 0/1 (1E); 472724/7054; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C124DBA | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 122634/731; 14; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C22D77D | compact | click_compact | 0/1 (1E); 567252/30085; 26; U1 | 0/1 (1E); 450791/2378; 32; U1 | 0/1 (1E); 526749/4469; 32; U1 | 0/1 (0E,I1); 373225/79841; 22; U1 |
| click-C22D77D | declared | click_declared | 0/1 (1E); 536261/25663; 32; U1 | 0/1 (1E); 74569/1559; 14; U1 | 0/1 (1E); 143270/38979; 16; U1 | 0/1 (0E,I1); 250265/34398; 17; U1 |
| click-C22D77D | exact | click_exact | 0/1 (1E); 499876/24208; 29; U1 | 0/1 (0E,I1); —/—; 13; U0 | 0/1 (1E); 550670/17055; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C22D77D | hashline | click_hashline | 0/1 (1E); 588475/26261; 24; U1 | 0/1 (1E); 456657/2385; 32; U1 | 0/1 (0E,I1); 606669/31084; 29; U1 | 0/1 (0E,I1); 323103/83128; 23; U1 |
| click-C22D77D | patch | click_patch | 0/1 (1E); 629436/21743; 32; U1 | 0/1 (0E,I1); —/—; 27; U0 | 0/1 (1E); 555906/29792; 32; U1 | 0/1 (1E); 117715/35698; 14; U1 |
| click-C22D77D | separate | click_separate | 0/1 (1E); 687594/45761; 28; U1 | 1/1 (0E); 190018/1700; 22; U1 | 0/1 (1E); 1219/16384; 1; U1 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C262682 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,I1); —/—; 12; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 521473/12170; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 650296/13980; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 445314/2629; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,I1); —/—; 25; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C4626CA | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 499416/16746; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | compact | click_compact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | declared | click_declared | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | exact | click_exact | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | hashline | click_hashline | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (1E); 475101/2075; 32; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | patch | click_patch | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,I1); 246071/2025; 23; U1 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |
| click-C5B60D2 | separate | click_separate | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 | 0/1 (0E,N1); —/—; 0; U0 |


---

## O546 — 2026-12-28

Click, huit présentations dont ancres intégrées, censure différenciée par voie.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 1; 16384 sortie/inférence; contexte 131072; catalogue 2048; pas 32; outils 64; plafond financier 15 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react; éditeur : hashline, hashline_inline, compact, compact_inline, exact, patch, declared, separate; effort : ND; catalogue : omit ; classement : stable.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261228T071306-e6a6094a349aefa6) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-546.json) · SDK `42e1b762e41cecd9f424f225aaff5a853ba20b6d`

Mission Click autonome, succès strict distinct du contrôle caché. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 32 | 1 | 11 | blocked=20 | 11242386 (13/32) | 1347357 (13/32) | 328 (32/32) | 13/32 |
| gemma4:31b | 32 | 0 | 32 | 0 | 18124510 (32/32) | 211737 (32/32) | 872 (32/32) | 32/32 |
| glm-5.3-flash | 32 | 3 | 29 | 0 | 12445379 (32/32) | 696125 (32/32) | 599 (32/32) | 32/32 |
| mimo-v2.6-pro | 32 | 3 | 25 | blocked=4 | 3500173 (28/32) | 1016967 (28/32) | 235 (32/32) | 28/32 |
| TOTAL | 128 | 7 | 97 | blocked=24 | 45312448 (105/128) | 3272186 (105/128) | 2034 (128/128) | 105/128 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Arch.=react; Effort=—; Placement=omit; Rang=stable; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Éditeur | Harnais source | D | G | L | M |
| --- | --- | --- | --- | --- | --- | --- |
| click-C07B86A | compact_inline | paired_compact_inline | 0/1 (0E,B1); 1165/85; 1; U1 | 0/1 (1E); 421377/1743; 23; U1 | 0/1 (1E); 15003/16958; 3; U1 | 0/1 (1E); 82641/46353; 8; U1 |
| click-C07B86A | compact | paired_compact | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 709239/17138; 30; U1 | 0/1 (1E); 949234/13124; 32; U1 | 0/1 (1E); 63652/43786; 6; U1 |
| click-C07B86A | declared | paired_declared | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 198069/16775; 16; U1 | 0/1 (1E); 446734/30324; 23; U1 | 0/1 (0E,B1); —/—; 0; U0 |
| click-C07B86A | exact | paired_exact | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 814360/837; 32; U1 | 0/1 (1E); 30306/16717; 5; U1 | 0/1 (0E,B1); —/—; 0; U0 |
| click-C07B86A | hashline_inline | paired_hashline_inline | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 338074/3451; 24; U1 | 0/1 (1E); 87974/16989; 8; U1 | 0/1 (1E); 31692/21087; 5; U1 |
| click-C07B86A | hashline | paired_hashline | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 723163/2461; 32; U1 | 0/1 (1E); 762903/5263; 32; U1 | 0/1 (1E); 139693/44946; 9; U1 |
| click-C07B86A | patch | paired_patch | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 184015/4056; 20; U1 | 0/1 (1E); 64992/27916; 9; U1 | 0/1 (0E,B1); —/—; 0; U0 |
| click-C07B86A | separate | paired_separate | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 816489/830; 32; U1 | 0/1 (1E); 11430/16682; 3; U1 | 0/1 (0E,B1); —/—; 0; U0 |
| click-C124DBA | compact_inline | paired_compact_inline | 0/1 (1E); 1007340/124240; 32; U1 | 0/1 (1E); 154438/1085; 12; U1 | 0/1 (1E); 155649/19155; 13; U1 | 0/1 (1E); 87354/32137; 7; U1 |
| click-C124DBA | compact | paired_compact | 0/1 (1E); 595736/113753; 20; U1 | 0/1 (1E); 579484/3396; 26; U1 | 0/1 (1E); 115172/44125; 10; U1 | 0/1 (1E); 19023/16620; 3; U1 |
| click-C124DBA | declared | paired_declared | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 598978/8456; 32; U1 | 0/1 (1E); 723546/24213; 32; U1 | 0/1 (1E); 68030/25257; 6; U1 |
| click-C124DBA | exact | paired_exact | 0/1 (1E); 189711/45482; 12; U1 | 0/1 (1E); 687396/3806; 32; U1 | 0/1 (1E); 44092/18295; 6; U1 | 0/1 (1E); 129514/43333; 8; U1 |
| click-C124DBA | hashline_inline | paired_hashline_inline | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 167519/1191; 13; U1 | 0/1 (1E); 145624/16875; 11; U1 | 0/1 (1E); 34446/16737; 4; U1 |
| click-C124DBA | hashline | paired_hashline | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 241591/1388; 16; U1 | 0/1 (1E); 684732/3484; 32; U1 | 0/1 (1E); 56633/17071; 5; U1 |
| click-C124DBA | patch | paired_patch | 0/1 (1E); 407898/107039; 17; U1 | 0/1 (1E); 685541/5332; 32; U1 | 0/1 (1E); 581799/29796; 32; U1 | 0/1 (1E); 56189/29063; 5; U1 |
| click-C124DBA | separate | paired_separate | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 724635/6213; 32; U1 | 0/1 (1E); 762277/33305; 32; U1 | 0/1 (1E); 88590/31349; 6; U1 |
| click-C22D77D | compact_inline | paired_compact_inline | 0/1 (1E); 1189348/100780; 32; U1 | 0/1 (1E); 174220/666; 13; U1 | 0/1 (1E); 431835/19678; 24; U1 | 0/1 (1E); 303264/67948; 13; U1 |
| click-C22D77D | compact | paired_compact | 0/1 (1E); 1189097/107768; 32; U1 | 0/1 (1E); 711730/4938; 32; U1 | 0/1 (1E); 1015/16384; 1; U1 | 1/1 (0E); 260490/42408; 14; U1 |
| click-C22D77D | declared | paired_declared | 0/1 (1E); 1185246/158624; 32; U1 | 0/1 (1E); 593185/7279; 32; U1 | 0/1 (1E); 291375/64193; 13; U1 | 1/1 (0E); 243818/39608; 14; U1 |
| click-C22D77D | exact | paired_exact | 0/1 (1E); 1135965/115067; 32; U1 | 0/1 (1E); 745586/3875; 32; U1 | 1/1 (0E); 650477/27066; 24; U1 | 0/1 (1E); 146740/39862; 9; U1 |
| click-C22D77D | hashline_inline | paired_hashline_inline | 0/1 (1E); 850377/159095; 25; U1 | 0/1 (1E); 825200/3116; 32; U1 | 1/1 (0E); 536953/27659; 24; U1 | 0/1 (1E); 127876/45362; 10; U1 |
| click-C22D77D | hashline | paired_hashline | 1/1 (0E); 946883/79653; 29; U1 | 0/1 (1E); 971812/1983; 32; U1 | 0/1 (1E); 67973/19875; 8; U1 | 0/1 (1E); 127357/49767; 9; U1 |
| click-C22D77D | patch | paired_patch | 0/1 (1E); 1281561/133086; 32; U1 | 0/1 (1E); 680689/7060; 32; U1 | 1/1 (0E); 121994/18319; 11; U1 | 1/1 (0E); 136173/14028; 12; U1 |
| click-C22D77D | separate | paired_separate | 0/1 (1E); 1262059/102685; 32; U1 | 0/1 (1E); 756632/4345; 32; U1 | 0/1 (1E); 579638/5805; 32; U1 | 0/1 (1E); 107748/31650; 8; U1 |
| click-C4626CA | compact_inline | paired_compact_inline | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 569452/4661; 32; U1 | 0/1 (1E); 910264/23141; 32; U1 | 0/1 (1E); 75155/22219; 7; U1 |
| click-C4626CA | compact | paired_compact | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 525124/14661; 30; U1 | 0/1 (1E); 881634/26126; 32; U1 | 0/1 (1E); 175151/44395; 10; U1 |
| click-C4626CA | declared | paired_declared | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 777772/37940; 32; U1 | 0/1 (1E); 781127/27384; 32; U1 | 0/1 (1E); 156958/45094; 10; U1 |
| click-C4626CA | exact | paired_exact | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 547388/7031; 32; U1 | 0/1 (1E); 20297/16787; 5; U1 | 0/1 (1E); 148449/40791; 9; U1 |
| click-C4626CA | hashline_inline | paired_hashline_inline | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 213850/2391; 16; U1 | 0/1 (1E); 365479/23756; 17; U1 | 0/1 (1E); 155721/42242; 10; U1 |
| click-C4626CA | hashline | paired_hashline | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 710754/8639; 32; U1 | 0/1 (1E); 282653/21141; 18; U1 | 0/1 (1E); 170033/55312; 10; U1 |
| click-C4626CA | patch | paired_patch | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 760669/18159; 31; U1 | 0/1 (1E); 81442/24055; 11; U1 | 0/1 (1E); 185207/33784; 10; U1 |
| click-C4626CA | separate | paired_separate | 0/1 (0E,B1); —/—; 0; U0 | 0/1 (1E); 516079/6835; 26; U1 | 0/1 (1E); 859756/1535; 32; U1 | 0/1 (1E); 122576/34758; 8; U1 |


---

## O547 — 2026-12-28

Click, Exact et compact intégré croisés avec une relance bornée en cas de troncature.

**Type / étapes / autonomie :** code; 1 consigne/mission autonome, boucles et outils internes.

**Plafonds et répétitions :** répétitions max 1; 16384 sortie/inférence; contexte 131072; catalogue 2048; pas 32; outils 64; plafond financier 15 USD; plafond cumulé de jetons non documenté dans l'index.

**Configurations :** architecture : react; éditeur : exact, exact_retry, compact_inline, compact_inline_retry; effort : ND; catalogue : omit ; classement : stable.

**Sources :** [preuves](https://github.com/ThomasValbret/NimAgentLibrary/tree/bd21b066100c0c1027dcc8912603faa1022930ef/experimental-evidence/omnitest/runs/run-20261228T142924-eb206b7895f78460) · [carte](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-547.json) · SDK `0dc23c0b551b6d9ed67cb4e72728816244189c16`

Mission Click autonome, succès strict distinct du contrôle caché. Le nombre de répétitions est un maximum prévu, non le nombre de relances après erreur. L'index donne les compteurs cumulés par cellule.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 12 | 1 | 11 | 0 | 9066853 (12/12) | 1268079 (12/12) | 288 (12/12) | 12/12 |
| gemma4:31b | 12 | 0 | 11 | indeterminate=1 | 6372379 (11/12) | 46172 (11/12) | 322 (12/12) | 11/12 |
| glm-5.3-flash | 12 | 1 | 11 | 0 | 3232383 (12/12) | 429249 (12/12) | 170 (12/12) | 12/12 |
| mimo-v2.6-pro | 12 | 0 | 12 | 0 | 1941429 (12/12) | 589453 (12/12) | 107 (12/12) | 12/12 |
| TOTAL | 48 | 2 | 45 | indeterminate=1 | 20613044 (47/48) | 2332953 (47/48) | 887 (48/48) | 47/48 |

### Chaque combinaison effective de plan, par cas et modèle

Constantes des lignes : Questions=1; Arch.=react; Effort=—; Placement=omit; Rang=stable; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Éditeur | Harnais source | D | G | L | M |
| --- | --- | --- | --- | --- | --- | --- |
| click-C124DBA | compact_inline_retry | paired_compact_inline_retry | 1/1 (0E); 541364/85127; 20; U1 | 0/1 (1E); 170211/1276; 13; U1 | 0/1 (1E); 43984/38923; 6; U1 | 0/1 (1E); 88523/44092; 7; U1 |
| click-C124DBA | compact_inline | paired_compact_inline | 0/1 (1E); 222391/46831; 12; U1 | 0/1 (1E); 526912/4663; 32; U1 | 0/1 (1E); 251020/16435; 16; U1 | 0/1 (1E); 53523/28412; 5; U1 |
| click-C124DBA | exact_retry | paired_exact_retry | 0/1 (1E); 142674/62680; 11; U1 | 0/1 (1E); 440335/2837; 23; U1 | 0/1 (1E); 26185/33037; 4; U1 | 0/1 (1E); 101975/46314; 7; U1 |
| click-C124DBA | exact | paired_exact | 0/1 (1E); 211706/55836; 12; U1 | 0/1 (1E); 614993/4503; 28; U1 | 0/1 (1E); 49731/40641; 6; U1 | 0/1 (1E); 91595/26653; 7; U1 |
| click-C22D77D | compact_inline_retry | paired_compact_inline_retry | 0/1 (1E); 1240620/112877; 32; U1 | 0/1 (1E); 735576/1556; 27; U1 | 0/1 (1E); 126131/9628; 12; U1 | 0/1 (1E); 127370/41451; 8; U1 |
| click-C22D77D | compact_inline | paired_compact_inline | 0/1 (1E); 1272534/120576; 32; U1 | 0/1 (0E,I1); —/—; 8; U0 | 0/1 (1E); 41182/36075; 5; U1 | 0/1 (1E); 98826/29179; 7; U1 |
| click-C22D77D | exact_retry | paired_exact_retry | 0/1 (1E); 1117329/105772; 32; U1 | 0/1 (1E); 777374/4625; 32; U1 | 0/1 (1E); 951118/16142; 32; U1 | 0/1 (1E); 461984/106221; 17; U1 |
| click-C22D77D | exact | paired_exact | 0/1 (1E); 942277/93190; 32; U1 | 0/1 (1E); 772994/5456; 32; U1 | 1/1 (0E); 249198/56374; 12; U1 | 0/1 (1E); 267869/72605; 13; U1 |
| click-C4626CA | compact_inline_retry | paired_compact_inline_retry | 0/1 (1E); 1170565/215797; 32; U1 | 0/1 (1E); 547711/7526; 32; U1 | 0/1 (1E); 473929/41905; 25; U1 | 0/1 (1E); 176630/71375; 9; U1 |
| click-C4626CA | compact_inline | paired_compact_inline | 0/1 (1E); 680299/136917; 23; U1 | 0/1 (1E); 692219/3458; 32; U1 | 0/1 (1E); 258713/31499; 16; U1 | 0/1 (1E); 40607/19466; 5; U1 |
| click-C4626CA | exact_retry | paired_exact_retry | 0/1 (1E); 1107722/153542; 32; U1 | 0/1 (1E); 575026/5369; 31; U1 | 0/1 (1E); 666881/84077; 27; U1 | 0/1 (1E); 294521/62650; 13; U1 |
| click-C4626CA | exact | paired_exact | 0/1 (1E); 417372/78934; 18; U1 | 0/1 (1E); 519028/4903; 32; U1 | 0/1 (1E); 94311/24513; 9; U1 | 0/1 (1E); 138006/41035; 9; U1 |


---

## O549 — 2026-12-29

Click : Exact et Hashline compact avec ancres inline, chacun en référence, réserve finale ecReserveReport ou préférence de lecture 32 lignes (plafond 80). ecBudgetHints/ecReadHints constants.

**Type / étapes / autonomie :** code; 1 mission autonome, pas internes bornés.

**Plafonds et répétitions :** 2 répétitions; sortie 16384 par inférence; contexte 131072; pas 32; outils 64; budget 20 USD; plafond cumulé de jetons ND.

**Configurations :** architecture : react; éditeur : exact, exact_reserve, exact_window, compact_inline, compact_inline_reserve, compact_inline_window; effort : ND; placement : omit; classement : stable.

**Sources :** [résultats Omnitest](https://github.com/ThomasValbret/Omnitest/tree/bb899e66d12c33a3075b35c29b66b9689ff431c5/runs/run-20261229T013526-26a2b1ee94a487ab) · [fiche](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-549.json) · SDK `edc6b705c0d0b56aca32a5ab28aca4d4146603fa`

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 36 | 2 | 29 | blocked=5 | 21151448 (32/36) | 3235435 (32/36) | 710 (36/36) | 32/36 |
| gemma4:31b | 36 | 3 | 33 | 0 | 18859992 (36/36) | 171861 (36/36) | 899 (36/36) | 36/36 |
| glm-5.3-flash | 36 | 4 | 32 | 0 | 14231170 (36/36) | 877656 (36/36) | 631 (36/36) | 36/36 |
| mimo-v2.6-pro | 36 | 0 | 36 | 0 | 4027548 (36/36) | 1238870 (36/36) | 278 (36/36) | 36/36 |
| TOTAL | 144 | 9 | 130 | blocked=5 | 58270158 (140/144) | 5523822 (140/144) | 2518 (144/144) | 140/144 |

### Cas × harnais × modèle

Constantes des lignes : Questions=1; Arch.=react; Effort=—; Placement=omit; Rang=stable; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Éditeur | Harnais source | D | G | L | M |
| --- | --- | --- | --- | --- | --- | --- |
| click-C124DBA | compact_inline_reserve | paired_compact_inline_reserve | 0/2 (2E); 1359520/232379; 46; U2 | 0/2 (2E); 742316/6764; 43; U2 | 0/2 (2E); 403053/40866; 22; U2 | 0/2 (2E); 174242/60712; 14; U2 |
| click-C124DBA | compact_inline_window | paired_compact_inline_window | 0/2 (2E); 1028696/194572; 39; U2 | 0/2 (2E); 158019/1485; 17; U2 | 0/2 (2E); 390054/63508; 31; U2 | 0/2 (2E); 119021/52607; 10; U2 |
| click-C124DBA | compact_inline | paired_compact_inline | 0/2 (2E); 590671/110437; 27; U2 | 0/2 (2E); 338650/2367; 27; U2 | 0/2 (2E); 72124/33272; 10; U2 | 0/2 (2E); 143524/61148; 12; U2 |
| click-C124DBA | exact_reserve | paired_exact_reserve | 0/2 (2E); 529882/149423; 29; U2 | 0/2 (2E); 1671807/8319; 64; U2 | 0/2 (2E); 61144/46807; 10; U2 | 0/2 (2E); 173698/66925; 13; U2 |
| click-C124DBA | exact_window | paired_exact_window | 0/2 (2E); 351199/89376; 21; U2 | 0/2 (2E); 856263/5306; 43; U2 | 0/2 (2E); 116368/78927; 12; U2 | 0/2 (2E); 214767/68193; 14; U2 |
| click-C124DBA | exact | paired_exact | 0/2 (2E); 1216161/192563; 43; U2 | 0/2 (2E); 952865/23258; 45; U2 | 0/2 (2E); 96108/46293; 11; U2 | 0/2 (2E); 176323/56285; 13; U2 |
| click-C22D77D | compact_inline_reserve | paired_compact_inline_reserve | 0/2 (2E); 2312964/199906; 64; U2 | 1/2 (1E); 542460/2204; 33; U2 | 1/2 (1E); 1597166/38165; 63; U2 | 0/2 (2E); 239136/53863; 17; U2 |
| click-C22D77D | compact_inline_window | paired_compact_inline_window | 0/2 (2E); 2456914/247391; 64; U2 | 0/2 (2E); 1820696/2849; 63; U2 | 0/2 (2E); 1818325/37456; 64; U2 | 0/2 (2E); 217059/66080; 16; U2 |
| click-C22D77D | compact_inline | paired_compact_inline | 1/2 (0E,B1); 1021725[1/2]/96709[1/2]; 27; U1 | 2/2 (0E); 557473/2403; 34; U2 | 0/2 (2E); 1176475/18851; 48; U2 | 0/2 (2E); 306731/102020; 18; U2 |
| click-C22D77D | exact_reserve | paired_exact_reserve | 0/2 (1E,B1); 1292414[1/2]/113496[1/2]; 32; U1 | 0/2 (2E); 1611091/12238; 64; U2 | 0/2 (2E); 1311917/42038; 33; U2 | 0/2 (2E); 206788/61335; 15; U2 |
| click-C22D77D | exact_window | paired_exact_window | 1/2 (0E,B1); 779582[1/2]/94674[1/2]; 25; U1 | 0/2 (2E); 1168762/10480; 64; U2 | 2/2 (0E); 631570/62620; 36; U2 | 0/2 (2E); 173902/42573; 13; U2 |
| click-C22D77D | exact | paired_exact | 0/2 (1E,B1); 1187859[1/2]/98046[1/2]; 32; U1 | 0/2 (2E); 1601955/8498; 64; U2 | 1/2 (1E); 313260/55893; 21; U2 | 0/2 (2E); 271447/97543; 18; U2 |
| click-C4626CA | compact_inline_reserve | paired_compact_inline_reserve | 0/2 (1E,B1); 1124798/220977; 43; U2 | 0/2 (2E); 708861/6687; 43; U2 | 0/2 (2E); 1924080/54826; 64; U2 | 0/2 (2E); 321383/93472; 19; U2 |
| click-C4626CA | compact_inline_window | paired_compact_inline_window | 0/2 (2E); 881323/191997; 39; U2 | 0/2 (2E); 1291829/11991; 61; U2 | 0/2 (2E); 721215/33766; 46; U2 | 0/2 (2E); 282475/90070; 18; U2 |
| click-C4626CA | compact_inline | paired_compact_inline | 0/2 (2E); 1143550/215760; 44; U2 | 0/2 (2E); 743151/7070; 45; U2 | 0/2 (2E); 1596731/5953; 64; U2 | 0/2 (2E); 321724/90250; 18; U2 |
| click-C4626CA | exact_reserve | paired_exact_reserve | 0/2 (2E); 1476548/293121; 48; U2 | 0/2 (2E); 1524282/13869; 64; U2 | 0/2 (2E); 1311033/58546; 49; U2 | 0/2 (2E); 181766/49617; 16; U2 |
| click-C4626CA | exact_window | paired_exact_window | 0/2 (2E); 1688507/356335; 53; U2 | 0/2 (2E); 1121332/23210; 61; U2 | 0/2 (2E); 231223/72719; 18; U2 | 0/2 (2E); 302903/69084; 18; U2 |
| click-C4626CA | exact | paired_exact | 0/2 (2E); 709135/138273; 34; U2 | 0/2 (2E); 1448180/22863; 64; U2 | 0/2 (2E); 459324/87150; 29; U2 | 0/2 (2E); 200659/57093; 16; U2 |


---

## O550 — 2026-12-30

Qualification réelle du transport natif Ollama, B natif indépendant vs SDK, C think=false, D continuité avec ou sans thinking.

**Type / étapes / autonomie :** transport, réponse directe et appel d'outils synthétiques; ni code ni documentaire; direct 1 génération; single 2; chain 3; D une réponse initiale commune puis deux branches d'une continuation (pas trois missions indépendantes).

**Plafonds et répétitions :** 4 répétitions par épreuve; contexte 32768, sortie 16384 par inférence; 1/2/3 générations par épisode B/C; 3 POST par bloc D; zéro retry; concurrence 1; plafond 336 POST, 8 USD.

**Configurations :** B native/sdk effort omis; C SDK false (GLM incompatible selon fiche); D initial/keep/drop, Gemma incompatible, champ thinking si présent.

**Sources :** [preuves](https://github.com/ThomasValbret/Omnitest/tree/bb899e66d12c33a3075b35c29b66b9689ff431c5/runs/run-20261230T232529-9f2f240255982fd4) · [carte 550](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-550.json)

Unités = reçus de qualification (y compris les branches D et les incompatibles). Les incompatibles ne sont pas des échecs. Les jetons sont les compteurs des tentatives réglées connues; 192 reçus planifiés, 262 POST réservés, 0,019319 USD comptabilisés selon le résumé.

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 48 | 44 | 0 | incompatible=4 | 24835 (44/48) | 1974 (44/48) | 80 (48/48) | 44/48 |
| gemma4:31b | 48 | 24 | 12 | incompatible=12 | 3816 (36/48) | 564 (36/48) | 48 (48/48) | 36/48 |
| glm-5.3-flash | 48 | 34 | 2 | incompatible=12 | 10019 (36/48) | 3610 (36/48) | 56 (48/48) | 36/48 |
| mimo-v2.6-pro | 48 | 45 | 3 | 0 | 9364 (48/48) | 1430 (48/48) | 78 (48/48) | 48/48 |
| TOTAL | 192 | 147 | 17 | incompatible=28 | 48034 (164/192) | 7578 (164/192) | 262 (192/192) | 164/192 |

### Phase × épreuve × bras × modèle

| Phase | Épreuve | Bras | D | G | L | M |
| --- | --- | --- | --- | --- | --- | --- |
| B | chain | native | 4/4 (0E); 4651/378; 12; U4 | 0/4 (4E); 400/100; 4; U4 | 4/4 (0E); 2568/1240; 12; U4 | 4/4 (0E); 1824/257; 12; U4 |
| B | chain | sdk | 4/4 (0E); 4654/378; 12; U4 | 0/4 (4E); 400/100; 4; U4 | 2/4 (2E); 1680/1065; 8; U4 | 4/4 (0E); 1824/256; 12; U4 |
| B | direct | native | 4/4 (0E); 136/51; 4; U4 | 4/4 (0E); 68/8; 4; U4 | 4/4 (0E); 64/336; 4; U4 | 4/4 (0E); 44/56; 4; U4 |
| B | direct | sdk | 4/4 (0E); 136/58; 4; U4 | 4/4 (0E); 68/8; 4; U4 | 4/4 (0E); 64/245; 4; U4 | 4/4 (0E); 44/56; 4; U4 |
| B | single | native | 4/4 (0E); 2780/215; 8; U4 | 4/4 (0E); 804/80; 8; U4 | 4/4 (0E); 1568/218; 8; U4 | 4/4 (0E); 1028/172; 8; U4 |
| B | single | sdk | 4/4 (0E); 2780/195; 8; U4 | 4/4 (0E); 804/80; 8; U4 | 4/4 (0E); 1568/216; 8; U4 | 4/4 (0E); 1028/185; 8; U4 |
| C | chain | false | 4/4 (0E); 4272/312; 12; U4 | 0/4 (4E); 400/100; 4; U4 | 0/4 (0E,X4); —/—; 0; U0 | 1/4 (3E); 843/128; 6; U4 |
| C | direct | false | 4/4 (0E); 32/8; 4; U4 | 4/4 (0E); 68/8; 4; U4 | 0/4 (0E,X4); —/—; 0; U0 | 4/4 (0E); 52/8; 4; U4 |
| C | single | false | 4/4 (0E); 2568/160; 8; U4 | 4/4 (0E); 804/80; 8; U4 | 0/4 (0E,X4); —/—; 0; U0 | 4/4 (0E); 1044/76; 8; U4 |
| D | continuity | drop | 2/4 (0E,X2); 746[2/4]/6[2/4]; 2; U2 | 0/4 (0E,X4); —/—; 0; U0 | 4/4 (0E); 816/93; 4; U4 | 4/4 (0E); 568/60; 4; U4 |
| D | continuity | initial | 4/4 (0E); 1288/207; 4; U4 | 0/4 (0E,X4); —/—; 0; U0 | 4/4 (0E); 752/167; 4; U4 | 4/4 (0E); 460/109; 4; U4 |
| D | continuity | keep | 2/4 (0E,X2); 792[2/4]/6[2/4]; 2; U2 | 0/4 (0E,X4); —/—; 0; U0 | 4/4 (0E); 939/30; 4; U4 | 4/4 (0E); 605/67; 4; U4 |


---

## O551 — 2026-12-31

MiMo, review, éditeur déclaratif, rappels de budget, catalogue omis ; mission-report et délégation guided, Python clamp/JS affine.

**Type / étapes / autonomie :** code; 1 mission autonome, pas internes bornés.

**Plafonds et répétitions :** 2 répétitions; sortie 4096 par inférence; contexte 131072; pas 24; outils 24; budget 1.5 USD; plafond cumulé de jetons ND.

**Configurations :** architecture : review; éditeur : declared; effort : budget_hints; placement : omit; classement : stable.

**Sources :** [résultats Omnitest](https://github.com/ThomasValbret/Omnitest/tree/bb899e66d12c33a3075b35c29b66b9689ff431c5/runs/run-20261231T044229-cf734c86c1ee5a00) · [fiche](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-551.json) · SDK `c72825ea9883c15affac45cdd9f3375e7bf9702f`

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| mimo-v2.6-pro | 8 | 5 | 3 | 0 | 664691 (8/8) | 44032 (8/8) | 71 (8/8) | 8/8 |
| TOTAL | 8 | 5 | 3 | 0 | 664691 (8/8) | 44032 (8/8) | 71 (8/8) | 8/8 |

### Cas × harnais × modèle

Constantes des lignes : Questions=1; Arch.=review; Éditeur=declared; Effort=budget_hints; Placement=omit; Rang=stable; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Harnais source | M |
| --- | --- | --- |
| code-repair-javascript-affine-mission-report-delegate-guided | review_declared_omit_stable_budget_hints_delegation_guided | 2/2 (0E); 216215/12637; 21; U2 |
| code-repair-javascript-affine-mission-report | review_declared_omit_stable_budget_hints | 2/2 (0E); 235717/11375; 23; U2 |
| code-repair-python-clamp-mission-report-delegate-guided | review_declared_omit_stable_budget_hints_delegation_guided | 1/2 (1E); 141191/9274; 16; U2 |
| code-repair-python-clamp-mission-report | review_declared_omit_stable_budget_hints | 0/2 (2E); 71568/10746; 11; U2 |


---

## O552 — 2026-12-31

DeepSeek, review, catalogue omis/stable ou avant historique/handoff, Python clamp/JS affine.

**Type / étapes / autonomie :** code; 1 mission autonome, pas internes bornés.

**Plafonds et répétitions :** 2 répétitions; sortie 2048 par inférence; contexte 131072; pas 16; outils 16; budget 1 USD; plafond cumulé de jetons ND.

**Configurations :** architecture : review; éditeur : ND; effort : ND; placement : omit, before_history; classement : stable, handoff.

**Sources :** [résultats Omnitest](https://github.com/ThomasValbret/Omnitest/tree/bb899e66d12c33a3075b35c29b66b9689ff431c5/runs/run-20261231T033349-7ffb9849c7e059c3) · [fiche](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-552.json) · SDK `c72825ea9883c15affac45cdd9f3375e7bf9702f`

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| deepseek-v4.1-flash:1017 | 8 | 6 | 2 | 0 | 425177 (8/8) | 15319 (8/8) | 63 (8/8) | 8/8 |
| TOTAL | 8 | 6 | 2 | 0 | 425177 (8/8) | 15319 (8/8) | 63 (8/8) | 8/8 |

### Cas × harnais × modèle

Constantes des lignes : Questions=1; Arch.=review; Éditeur=—; Effort=—; Harnais source=—; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Placement | Rang | D |
| --- | --- | --- | --- |
| code-repair-javascript-affine | before_history | handoff | 2/2 (0E); 97657/4463; 15; U2 |
| code-repair-javascript-affine | omit | stable | 2/2 (0E); 103485/3093; 15; U2 |
| code-repair-python-clamp | before_history | handoff | 2/2 (0E); 81871/3774; 14; U2 |
| code-repair-python-clamp | omit | stable | 0/2 (2E); 142164/3989; 19; U2 |


---

## O553 — 2026-12-31

Gemma, confirmation Click : Exact contre Hashline compact avec ancres inline.

**Type / étapes / autonomie :** code; 1 mission autonome, pas internes bornés.

**Plafonds et répétitions :** 2 répétitions; sortie 16384 par inférence; contexte 131072; pas 32; outils 64; budget 1.5 USD; plafond cumulé de jetons ND.

**Configurations :** architecture : react; éditeur : exact, compact_inline; effort : ND; placement : omit; classement : stable.

**Sources :** [résultats Omnitest](https://github.com/ThomasValbret/Omnitest/tree/bb899e66d12c33a3075b35c29b66b9689ff431c5/runs/run-20261231T025416-a563e1deaedf6e93) · [fiche](https://github.com/ThomasValbret/NimAgentLibrary/blob/85ede792272dc23c34a54701d0ca5911f7374a99/omnicard-553.json) · SDK `c72825ea9883c15affac45cdd9f3375e7bf9702f`

### Résultats par modèle

| Modèle | Plan/reçus | Succès | Échecs | Autres états | Entrée connue (couverture) | Sortie connue (couverture) | POST connus (couverture) | Usage complet |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| gemma4:31b | 4 | 1 | 3 | 0 | 2564658 (4/4) | 12500 (4/4) | 108 (4/4) | 4/4 |
| TOTAL | 4 | 1 | 3 | 0 | 2564658 (4/4) | 12500 (4/4) | 108 (4/4) | 4/4 |

### Cas × harnais × modèle

Constantes des lignes : Questions=1; Arch.=react; Effort=—; Placement=omit; Rang=stable; Contexte=131072; Catalogue max=2048.

| Cas (sans préfixe catalogue-) | Éditeur | Harnais source | G |
| --- | --- | --- | --- |
| click-C22D77D | compact_inline | paired_compact_inline | 1/2 (1E); 916611/2926; 44; U2 |
| click-C22D77D | exact | paired_exact | 0/2 (2E); 1648047/9574; 64; U2 |


## Publications non ajoutées comme campagnes d'inférence distinctes

| ID | État / motif |
| --- | --- |
| EUR (22 nov.) | Un POST HTTP 401, usage inconnu ; aucune paire achevée. Relance EUR-R ci-dessus. |
| V1-annulation | 57 reçus annulés : 51 FAIL, 6 NOT_QUALIFIED ; clé invalide, aucune consommation attestée. |
| O501 | Bloquée sans résultat de mission. |
| O502 | Publication verte, 30 essais de 3 questions déclarés dans le guide, coût estimé 0,124481 USD ; plafond 4 pas/question, 12 POST et 12 outils/essai, une répétition, pas de matrice ou d'usage individuel conservé. Panel historique GPT-OSS, DeepSeek, Gemma prévu. Nombre de réussites et tokens ND. À conserver comme série déclarée, pas comme 30 décisions vérifiées. |
| O503 | 30 répétitions, 900 essais annoncés dans la relecture ; trois questions/essai, catalogue/ReAct, 6 USD ; manifestes/données de mission manquants. Pas de résultats par modèle recomptables. À conserver comme série déclarée. |
| O508–509 | Qualification hors ligne, aucun fournisseur réel. |
| O519 | Interrompue, pas de cellule publiée; existence de POST non établie. |
| O521 | Refus d'autorisation en phase plan. |
| O541 | Récupération de l'exécution 540; zéro POST supplémentaire. |
| O543 | Pool indisponible avant inférence. |
| O548 | Plan publié, aucune exécution retrouvée. |
| O504/520/528/532 | Pas de run NimAgent identifié dans les sources consultées; ne pas déduire une exécution de l'existence d'une fiche. |
| A2, ADAPT, CORR, E4, F8, relectures, CI, C08a synthétique | Fixtures, rejeux, mesures sur traces antérieures, ou tests sans modèle réel. Pas de nouveau dénominateur live. |


## Limites de couverture

Toutes les pièces structurées demandées par ce générateur ont été récupérées. Les 121 dossiers du rapport Codex ne sont pas 121 campagnes live. Les séries historiques dont les dates sont seulement celles des dépôts ou la ventilation absente restent ainsi signalées. Les 42 exécutions Omnitest du gel comprennent des échecs de préparation et des collectes hors ligne; les cellules non évaluées ne sont pas des échecs d'agent. Les configurations modèle×cas×harnais sont conservées sans prétendre que des cas ou des répétitions sont indépendants. Les plafonds absents ne sont pas inventés; le détail des étapes de certains scénarios historiques n'est pas récupérable à partir de l'index. Le fichier ne republie aucun texte libre de prompt ou de raisonnement.
