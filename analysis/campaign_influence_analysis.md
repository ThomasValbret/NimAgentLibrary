# Campagnes NimAgentLibrary · Ce qui influence réellement les résultats

**Analyse initiale pour Quentin** · Archive [qa/consolidated-test-evidence](../experimental-evidence/README.md) · [Inventaire et paires vérifiables](campaign_inventory.json)

[Contrôles du corpus](#1-périmètre-et-vérifications) · [Influences directes](#3-influences-directes-par-force-de-preuve) · [SDK](#4-systèmes-environnants-et-chronologie-du-sdk) · [Séries](#5-hétérogénéité-séries-et-position) · [Fiches](#6-fiches-et-chronologie-de-collecte) · [Instrumentation](#schéma-proposé-sans-implémentation)

## À examiner en priorité

**[C] Alerte de confidentialité à contextualiser.** Le [reçu de validation V2C](../experimental-evidence/legacy/docs/qa/campagne_v2_capture_20261209/rejeu-traces-rapport.txt), lignes 1–9, signale quatre alertes sur un même journal, événements 49 à 52 de S2, bras cognition, Luna, répétition 1. **[T]** Les objets se lisent. Dans chacun des quatre événements, les deux occurrences du préfixe signalé appartiennent toutes deux au marqueur de masquage. Cette observation appuie l’explication de faux positif donnée dans la note V2C, lignes 36–58. **[J]** La détection historique ne permet pas de confirmer la présence d’un secret exploitable. Le contrôle reste limité à ces événements. Une revue de confidentialité des journaux reste indiquée avant rediffusion. Aucune valeur reproduite, aucun fichier corrigé.

**[C] Trois pièges changent directement les conclusions.**

- Le fichier `missing-data.jsonl` est vide. Les manifestes absents se trouvent dans `omnitest-manifest-verification.jsonl`, lignes 1–3. Les répertoires O501–503 confirment l’absence. Le statut vert des deux dernières publications ne donne aucun taux métier vérifiable.
- O540 a échoué à la publication. O541 a récupéré les **mêmes** 512 cellules, avec zéro nouveau POST. Traiter le SHA d’O541 comme la version testée déplacerait un panel entier sur une révision du collecteur. Sources R35–36, N76 et N179, `catalogue-diagnostic.json` puis `catalogue-recovery.json`, `catalogue-comparison.json` et trajectoires d’O541.
- Les 17 304 cellules incluent 935 `not_run`. Les 16 369 trajectoires comprennent aussi des blocages et états non évaluables. Il reste **16 038 décisions binaires au sens de l’oracle**, avec des missions, plafonds et modèles différents. Ce volume ne constitue pas un échantillon homogène. Sources R1–42, Cfg1–17304 et D1–16369, somme par `cells[].status` dans les originaux.

## Carte des influences

| Force et preuve | Résultat dans son domaine | Ce que cela permet de dire |
|---|---|---|
| Facteur isolé dans le montage publié [T,C] | O534, rappels de budget, 182 → 247 succès sur 479 paires. Le gain subsiste dans les deux ordres d’admission. | [J] C’est le signal positif le mieux documenté. Il varie de zéro gain net sur Gemma à un écart de 39 réussites sur DeepSeek. |
| Effet de la règle de mesure [T,C] | O505, Gemma, 0 succès strict sur 300, mais 287 indicateurs récupérables. V3, C2, les 12 enfants sont suspendus et les 12 parents partiels. | [J] Séparer sérialisation, contenu et niveau d’observation avant tout classement. |
| Traitement composé, paires contrôlées [C] | CTX, 11 succès sur 13 avec inclusion exhaustive, aucun sur les 13 homologues avec composition. O529, 27 contre 0 sur 36 entre éditeur déclaré et Hashline. | [J] Résultats locaux sur documents et réparations définis. Un changement de sélection, de consigne ou de contrat d’outil peut suffire à en limiter le transfert. |
| Corrélation confusionnée [T,C,D] | O510 → O511, GPT-OSS, 26 → 45 sur 72 paires et davantage de lectures vérifiées. O541 → O542, 18 → 52 sur 64 paires, plafonds et boucle modifiés. | [J] Deux pistes pour le SDK et les conditions. Pas d’expérience naturelle propre sur ces transitions. |
| Résultat fragile ou nul [T,C] | O539, accès à la délégation, 12 contre 12 succès sur 116 paires de même position et concurrence. O547, aucune des 12 relances déclenchées n’aboutit au succès strict. | [J] L’offre d’un outil et son usage sont des questions différentes. La sélection des cas en difficulté interdit de déduire un effet négatif de l’usage. |

**Lecture des preuves.** [T] mesuré dans les traces conservées. [C] calculé ou relevé dans les données consignées, y compris les résultats déclarés dans un texte quand l’original est absent. [D] déduction avec facteurs de confusion. [J] jugement d’analyse. Les références O, V, CTX et les autres identifiants sont des clés de source, résolues dans les fiches et le JSON. Les chiffres de cette carte sont détaillés avec leurs sélections ci-dessous.

## 1. Périmètre et vérifications

**[C]** Tip local et distant récupéré lors du seul fetch ciblé, `3783dfb7329ff3ece5475fa0d3946a0b5fa810ac`. Arbre Git `1bd1777c121564394e96bb56679d1dc3c1010d05`. Le contrôle Git `merge-base --is-ancestor` confirme que `f5d57331e0b83efa10b69b4da723993bc147a63d` est ancêtre. Date d’auteur du tip, 28 décembre 2026 à 22 h 39 min 54 s +01. Sources Git de la branche et [procédure](../experimental-evidence/IMPORT.md). L’exécution CI externe citée par le reçu n’a pas été consultée.

**[C] Empreinte SHA-256 du checkout de base**
`bc62054efbef3d8ed110b2c97cb87598ed9d2bae280d678c5c4c8829f770883d`

**[C]** Calcul sur les 45 594 blobs suivis avant ajout des livrables. Pour chaque feuille dans l’ordre de `git ls-tree -rtz` du tip, concaténer le mode Git en ASCII, une espace, le chemin brut, un octet nul puis le SHA-256 binaire du contenu sur disque. Un lien symbolique est lu comme sa cible textuelle. Hacher le flux entier en SHA-256. Chaque contenu a aussi été vérifié contre son identifiant de blob Git. Les métadonnées `.git` et les fichiers non suivis sont exclus.

### Références et limites du gel

| [C] Source | SHA établi | Contrôle local |
|---|---|---|
| main | `d8f24bae76749d8acb6103e6c86337c23f927aee` | `source-refs.json`, branche main et N210. Les arbres réutilisés pointent notamment sur les chemins racine. |
| qa/live-campaigns | `6b36b3e86d09b2011dbe2c81043484321ed6217b` | `source-refs.json` et N217. Les preuves et le harnais se lisent sous `legacy/`. |
| Omnitest results | `7d8cb1ea72ff444056ddc45e17c0640b06ed94b0` | `source-refs.json.omnitest_revision` et `index/inventory.json`. N indexe NimAgent uniquement. Les arbres des rapports se vérifient par R. |

**Convention de citation.** Tous les sigles de ligne ci-dessous visent [experimental-evidence/index/](../experimental-evidence/index/) et commencent à 1. R = `omnitest-runs.jsonl`, M = `omnitest-manifest-verification.jsonl`, N = `nimagent-sources.jsonl`. Pour les fichiers `harness-*.jsonl`, Cfg = configurations, D = descriptors, F = varying-fields, G = graphs, S = snapshots, Δ = graph-differences. Dans les fiches, chaque carte O renvoie au `report.json` de `R.archive_path` et aux fichiers originaux de son `evidence/`. Les chemins complets et intervalles de lignes par carte figurent dans `campagnes[].sources` et `index` du [JSON](campaign_inventory.json).

**[C]** Pour une carte O citée dans le texte, la source des résultats est toujours `catalogue-comparison.json → cells`, avec le filtre cité. Pour [T], joindre `catalogue-trajectories.jsonl.gz`, lignes décompressées, et le cas échéant `harness-structures.json → trials, graphs`. Les couples exacts de `cell_index` commencent à zéro, sous `contrastes[].par_modele[].indices` du JSON. Chaque strate associe ces indices aux lignes de trajectoire et aux conditions. La ligne de configuration se retrouve en ajoutant l’indice au début de la plage Cfg. Ne jamais utiliser ce décalage sur D quand la collecte est incomplète.

### Écarts entre annonces, index et originaux

| [C] Objet | Annoncé ou indexé | Recompte et source |
|---|---|---|
| Répertoires Omnitest | 155 examinés, 113 autres projets, 42 importés | 42 arbres et 436 fichiers sous `omnitest/runs/`, R1–42. Le dénominateur 155 vient de `source-refs.json` et `inventory.json.counts`. Les 113 exclus sont une différence arithmétique, non recomptable sur disque. |
| Références | 235 disponibles | `source-refs.json.nimagent_refs` contient 222 entrées, N1–235 ajoute 13 lignes hors branche. 234 SHA distincts, N123 et N134 partagent un SHA. Les 870 correspondances de chemin ont le bon objet Git. Les 349 objets de sources distincts et les 42 arbres R rendent compte des 391 objets de l’inventaire. |
| Manifestes | 247 correspondances, 3 absences | M4–250, 247 tailles et SHA-256 recalculés conformes aux entrées originales. M1–3 sans manifeste. `missing-data.jsonl` contient zéro ligne, conforme à `inventory.json.missing_rows` mais insuffisant pour repérer les absences. |
| Configurations et matrices | 17 304 et 33 | Cfg1–17304 et F1–33. Identifiants, champs sélectionnés, absences et valeurs distinctes recomptés sur les cellules. |
| Descripteurs | 16 369 | D1–16369, observations comparées aux lignes gzip. 16 163 empreintes présentes, toutes conformes au SHA-256 JSON compact à clés triées. 206 empreintes nulles ou absentes, dont 178 blocages, 27 indéterminés et une invalidation. Détails par carte sous `mesures.lignes_descripteur_sans_empreinte`. |
| Structures | 102 graphes, 4 217 snapshots dans 12 publications avec différences | G1–102, S1–4217, Δ1–12. Empreintes de graphes recalculées, références et champs variables recoupés. 4 165 paires non vides et 52 entrées sans paire exploitable. |
| Dossiers QA | Plus de 170 entrées indiquées au mandat | `docs/qa/` au tip, 176 entrées directes dont 173 fichiers et 3 sous-répertoires, 238 fichiers récursifs. Les copies d’un même reçu dans des arbres différents ne sont pas de nouveaux essais. |

**[C]** Les volumes annoncés par le [README](../experimental-evidence/README.md) concordent dans le périmètre observable. Chaque `report` de R, son SHA source, le nombre de fichiers et l’arbre ont été confrontés à l’original. Aucune divergence de valeur constatée sur les projections contrôlées, aucun original introuvable pour les lignes qui ont servi aux calculs. Les champs de synthèse comparables (effectifs prévus, statuts, nombre de POST et succès stricts) ont aussi été rapprochés des cellules lorsque le résumé les expose. La récupération O541 exige toutefois la double provenance décrite plus haut. La [matrice](../experimental-evidence/harness-matrices.md) et la [carte 548](../experimental-evidence/planned/omnicard-548.json) n’ajoutent aucun résultat.

**[C]** Les chemins de collecte d’[import_published.py](../experimental-evidence/import_published.py), lignes 22–35, couvrent les harnais et les preuves, sans arbre `src/` dans N. Pour chaque SHA indexé, j’ai donc limité l’analyse SDK aux objets de l’historique de **cette même branche**, accessibles depuis le tip. Sur 234 SHA distincts de N, 225 y sont ancêtres, dont toutes les sources R. Les autres, N2, 29, 32, 34, 35, 205, 211, 212 et 217, ne permettent que la lecture des objets explicitement archivés. **[J]** En particulier le code v3 conservé en N217 illustre les contrôles des reçus, sans certifier le binaire antérieur.

**[C]** Pour les SHA accessibles, les objets nommés dans N ont également été vérifiés à leur chemin dans la révision. `revisions_indexees` donne le diff de chemins de `src/` avec le premier ancêtre référencé rencontré par parcours en largeur, ordre des parents Git en cas d’égalité. Cette comparaison documentaire n’ordonne pas les essais. Les fiches Omnitest donnent séparément le diff direct entre publications successives en temps UTC, sur les fichiers des arbres archivés de tests et scripts et sur les blobs de `src/`. Aucun autre checkout, test, appel fournisseur ou rejeu n’intervient.

## 2. Unités et méthode d’attribution

**[J]** Une exécution de collecteur peut ne produire aucune mission ou en publier beaucoup. Une mission peut contenir plusieurs questions, décisions, appels, sessions ou enfants. Une relecture est un objet documentaire dépendant. L’inventaire conserve les tentatives avortées, sondes et validations distinctes, regroupe O540 et O541, et ne somme jamais leurs populations. Le palier s’applique au périmètre observable.

- **T1** — trace du déroulement public vérifiable, étapes tentées et résultats rapprochés. Pour Omnitest, événements présents, `trace_available` vrai et `machine.complete` vrai sur toutes les étapes tentées de la cellule évaluée. La trace expurgée ne restitue pas nécessairement les échanges HTTP, les secrets ou la vérité externe.
- **T2** — protocole, résultats et tokens disponibles au moins partiellement, sans trace complète utilisable pour l’ensemble. Le périmètre de la mesure de tokens est précisé.
- **T3** — agrégat, rapport, ou pièce insuffisante pour T2. Par prudence cette classe inclut aussi les séries détaillées en octets ou temps sans tokens, ainsi que les collectes inexploitables. Elle autorise la lecture des compteurs correspondants, pas une attribution de comportement de modèle.

**[C]** Pour O, identifiant de trajectoire = 24 premiers caractères hexadécimaux du SHA-256 du JSON compact `[plan_sha256, id]`, cf. `scripts/qa/campaign_trace_evidence.py`, lignes 697–716 et variantes datées indiquées par `lignes_code`. Les 16 369 identifiants reliés sont distincts. Aucune trajectoire orpheline. L’issue stricte utilise `quality_pass` et les seuls `passed` ou `failed`. `campaign_catalogue.py`, lignes 379–415, exige statut passé, qualité et autorité. Les 16 038 cellules évaluées ont un usage complet et une trajectoire exploitable à ce niveau. L’exhaustivité est celle des étapes tentées, même quand les étapes prévues suivantes ne sont jamais atteintes.

| [C] Flux des cellules, toutes les plages Cfg et originaux correspondants | Nombre | Traitement |
|---|---:|---|
| passed | 5 772 | Succès strict |
| failed | 10 266 | Échec de l’oracle, analysé par motif |
| blocked | 218 | Écarté du contraste de qualité, même si des actions sont visibles |
| indeterminate | 110 | Inconnu |
| invalid_harness | 3 | Mesure invalidée |
| not_run | 935 | Plan seul, aucune trajectoire |

**[J]** Un taux de réussite ne se calcule que dans une strate. Les totaux de statut sont des contrôles de flux. Les comparaisons portent sur des paires homologues dans une publication, à modèle, cas, répétition, architecture, éditeur, effort, placement, classement, fenêtre, plafond catalogue et parallélisme global égaux, sauf l’axe annoncé. Pour le catalogue, placement et classement sont parfois un traitement conjoint. Pour les variantes shell, rapport et délégation, on ne retire que le suffixe expérimental documenté par `catalogue_multilingual_fixtures.py`, lignes 9–29 et équivalents de révision. Les contrôles gardent la variante de mission pour tout autre contraste. Les valeurs constantes sont vérifiées dans la carte et les descripteurs. Une source de harnais générée peut changer avec le bras.

**[J]** Les contrastes marqués **P** imposent aussi position déclarée et parallélisme de voie identiques. L’indice d’admission, quand il est publié, sert à vérifier l’ordre. Le temps réel, la charge résiduelle et la version distante effective restent imparfaitement connus. Les comparaisons entre publications conservent les mêmes clés métier, sans imposer le parallélisme, les plafonds de pas ni le SHA. Leurs écarts sont explicités, jamais traités comme un changement unique par défaut. Les gains sont les succès de B seul, les pertes ceux de A seul. Les paires ne sont pas supposées indépendantes entre répétitions d’une même fixture. Aucun seuil de significativité a posteriori.

**[J]** Hiérarchie retenue, du plus au moins informatif — un facteur isolé au niveau du montage contrôlé, une expérience naturelle avec un changement daté unique, une corrélation confusionnée, une anecdote. Une variation du score pour la même sortie peut isoler une propriété de l’oracle. Elle ne démontre pas une modification du comportement de l’agent.

## 3. Influences directes, par force de preuve

### Rendre visible le budget restant

**[T,C] Facteur isolé dans la configuration, preuve la plus forte en O534.** Les 479 paires P comparent `standard` à `budget_hints`. Les nœuds et arêtes sont identiques dans chaque paire. Le seul champ de réglage différent est `effort_components`, de la liste vide à `[ecBudgetHints]`. Le code `80e3aecd:src/nimagent/core/private/execution_loops.nim`, lignes 494–504, ajoute au contexte les appels d’outil, tours et inférences ou POST encore disponibles. Il ne relève pas le plafond. Sources O534, Cfg12153–13176, D12153–13176, Δ1 et ses graphes, `question_diagnostics.initial`. Les 499 paires avant contrôle de la concurrence donnent 188 → 255, gains 106, pertes 39.

| [C] Contraste P, standard → rappels | Paires | Succès A → B | Gains / pertes | Cas où le résultat change de sens ou reste nul |
|---|---:|---:|---:|---|
| O533 | 182 | 54 → 103 | 57 / 8 | Pas encore de graphe publié, standard admis avant B dans 151 paires |
| O534 | 479 | 182 → 247 | 100 / 35 | Gemma 6 → 6 sur 111 |
| O535 | 275 | 63 → 68 | 30 / 25 | GLM 14 → 11 sur 69 et MiMo 24 → 20 sur 71 |
| O536 | 236 | 21 → 41 | 34 / 14 | GPT-OSS 0 → 0 sur 56 |
| O537 | 239 | 22 → 74 | 63 / 11 | GPT-OSS 0 → 1 sur 59 |
| O539 | 233 | 17 → 52 | 46 / 11 | GLM 1 → 2 sur 59 |

**[T,C]** Dans O534, quand standard est admis en premier, 78 → 97 succès sur 242 paires. Dans l’autre ordre, 104 → 150 sur 237. Les arrêts `max_steps_reached` passent de 154 à 104 et `tool_call_budget_exhausted` de 120 à 85 sur les mêmes 479 paires. Les contrôles cachés positifs passent de 215 à 254, les vérifications finales de l’agent de 202 à 248. O537 et O539 présentent le même changement de graphe isolé dans leurs paires P. **[D]** L’amélioration est compatible avec une meilleure gestion de fin de mission. La réduction des arrêts et la vérification sont des conséquences possibles, pas des facteurs assignés séparément. Le changement de panel et de plafond en O535 borne la généralisation.

**[C]** O533 donne aussi 56 → 109 succès sur 189 paires standard → `read_guidance`, contre 55 → 105 sur 191 pour les rappels avant filtrage P. O531 donne 160 → 200 sur 423 pour `budget_aware`. **[J]** Ces interventions et leurs populations diffèrent. On ne peut ni additionner les gains, ni attribuer le résultat du paquet à une seule composante.

### Tokens et nombre de tours à modèle constant

| [C] O534, mêmes paires P dans chaque ligne | n | Succès A → B | Tokens d’entrée, total A → B | Médiane par essai A → B | Tokens de sortie, total A → B | Inférences A → B |
|---|---:|---|---|---|---|---|
| DeepSeek | 126 | 71 → 110 | 8 385 908 → 6 992 321 | 66 596,5 → 52 929 | 294 009 → 276 940 | 1 124 → 1 003 |
| Gemma | 111 | 6 → 6 | 9 845 338 → 9 019 292 | 92 402 → 85 982 | 74 543 → 87 457 | 1 604 → 1 473 |
| GPT-OSS | 121 | 24 → 41 | 8 803 633 → 8 266 122 | 76 091 → 71 144 | 494 629 → 532 230 | 1 851 → 1 801 |
| MiMo | 121 | 81 → 90 | 4 706 923 → 4 452 387 | 39 162 → 38 626 | 304 392 → 286 907 | 705 → 682 |

**[J]** Lire chaque ligne horizontalement. A = standard, B = rappels. Les totaux portent sur toutes les paires évaluées, pour éviter de sélectionner les seules doubles réussites. Les entrées diminuent dans chaque strate de modèle, alors que les sorties augmentent pour deux d’entre elles. Une fin anticipée en échec peut aussi économiser des tokens. Les compteurs de familles différentes ne mesurent pas la même unité de texte. Aucun montant facturé ne peut être tiré de ces volumes.

**[C]** Dans les mêmes 126 paires DeepSeek, l’estimateur cumule 5 830 126 puis 4 893 080 tokens d’entrée. Les compteurs physiques sont ceux du tableau. Sur les 16 038 cellules évaluées d’O, `cached_prompt_tokens` est toujours nul au sens JSON. Absence de mesure, sans preuve de cache froid. En CTX, deux passages full de la même voie OpenAI-1 sur 16k, jobs 00001 et 00024, affichent chacun 110 880 tokens d’entrée, mais 0 puis 110 464 en cache. **[D]** La répétition peut modifier le coût à volume égal. L’ordre, la réutilisation et la politique fournisseur ne sont pas séparables sur ces deux observations.

### L’oracle peut dominer le classement

**[T,C] Mesure directe, O505.** Le contrat `catalogue_worker.nim` de N235, lignes 58–66 et 155–195, vérifie un objet strict à trois champs typés, sa valeur, sa source et sa ligne, puis l’ensemble de la trajectoire et l’autorité. Pour Gemma, 287 échecs de format et 13 de complétion sur 300. Le champ `recoverable_quality_pass` est vrai pour 287, pour zéro réussite stricte. Le même phénomène se retrouve en O507, 209 récupérables et zéro strict sur 240, et O510, 101 et zéro sur 120. **[J]** Il s’agit d’un changement de métrique sur sorties enregistrées. Une nouvelle exécution avec normalisation active pourrait modifier les tours suivants. Elle n’est pas observée ici.

**[T,C] V3, test C2.** Dans `campagne_v3_tri_modele_20261211/*/C2-baseline-*/receipt.json`, les 12 reçus portent `one_child_read=true`, `bounded=true`, `suspended=false`. Dans les 12, `delegation.children[0].status=rsSuspended` avec épuisement du registre d’envois, et `delegation.status=rsPartial`, code `delegation_incomplete`. Le [consommateur historique](../experimental-evidence/legacy/tests/campaigns/live_campaign.nim), lignes 598–617, vérifie `dres.status`. **[D]** L’échec mesuré porte sur le statut global. Il ne démontre ni un dépassement de budget ni une absence de suspension enfant. Les 12 verdicts FAIL restent intacts.

**[C]** En O539, 96 contrôles cachés réussissent sur 512, contre 69 succès stricts. O547 donne 5 contre 2 sur 47 évaluables. Les travailleurs exigent aussi l’autorité, la clôture normale et la vérification après modification. Un cas lisible est O547, `cells[0]` et première trajectoire, où le contrôle caché passe et la limite de pas suspend la mission. Même distinction dans LUNA, `01_documentary_form_pass5of6/result.json` marqué pass avec `registration=false` puis `01_documentary_form/result.json` avec six champs vrais. **[J]** Les objets mesurés sont le fichier, le comportement suivi et la fin de tâche. Ils doivent garder des scores séparés.

### Architectures, catalogue et sélection

**[T,C]** Comparaison `metacognition` → `review`, à modèle, cas, répétition et configuration de catalogue identiques. O505 donne 135 → 183 sur 300 paires, O507 139 → 203 sur 360, O515 32 → 89 sur 180. En O507 l’ordre relatif se partage 180 et 180, DeepSeek donne 74 → 110 sur 120, GPT-OSS 65 → 93 sur 120 et Gemma 0 → 0 sur 120. O514 inverse le signe, 9 → 2 sur 180. **[D]** L’architecture et les méthodes changent ensemble, comme l’attestent `flags` et `methods_sha256` des descripteurs. Une limite plus souvent atteinte ou un format refusé peut neutraliser le bénéfice du travail supplémentaire. Ces chiffres ne mesurent pas une capacité générale de raisonnement.

**[C]** Dans O511, classement stable → lexical avant historique, 42 → 61 sur 118 paires, 24 gains et 5 pertes. Les 38 paires DeepSeek expliquent 15 gains nets. En O526, `action_silent` → `recovery_only` au même placement, 25 → 56 sur 84 paires. GPT-OSS passe de 3 à 37 sur 44, DeepSeek de 22 à 19 sur 40. **[D]** L’effet apparent du déclenchement change avec le modèle. Rang, politique d’admission et contenu réellement affiché restent distincts. Aucune hypothèse d’équivalence des options entre révisions.

**[C] CTX, T2.** Les 32 reçus forment 16 paires prévues, dont 13 complètes. Sur les 7 paires complètes 16k, full réussit 7 fois, composer aucune. Sur les 6 paires 64k, les comptes sont 4 et 0. Le script de composition exhaustive épingle les contributions, exige leur totalité et exclut une copie de recherche. Le bras composer s’appuie sur la sélection. Source N182, `self_service_context.nim`, lignes 67–85 et 130–180. Les 14 échecs composer portent `citations_pass=false` et seulement 3 atteignent les trois questions. **[D]** Les citations sont un critère conjoint, également faux quand la trajectoire est incomplète. On peut attribuer au montage une divergence de couverture observée, sans identifier séparément classement, disponibilité d’un fragment ou arrêt anticipé.

### Éditeurs, shell et délégation

**[C]** Sur TEN, chaque ligne ci-dessous correspond à dix tâches par stratégie, fichier relu indépendamment. Source `docs/qa/ten-editions-models.csv`, lignes 2–121, contrôlées par session et `reportSha256` contre `adaptation-audit.csv`, mêmes lignes.

| Modèle | Patch, vérifiés / 10 | Hashline, vérifiés / 10 |
|---|---:|---:|
| qwen2.5-coder:7b | 0 | 0 |
| gpt-4.1-2025-04-14 | 4 | 6 |
| gpt-5.6-luna | 8 | 7 |
| gemma4:e2b | 1 | 0 |
| qwen3.5:4b | 0 | 2 |
| ministral-3:3b-instruct-2512-q4_K_M | 0 | 0 |

**[J]** TEN reste T3 pour l’attribution de qualité, avec une seule observation par tâche et stratégie, environnements différents et absence de trace brute. ADAPT et CORR réutilisent ces réponses. **[C]** Dans `adaptation-replay.json → modes.*.oraclePass.trials`, 28 fichiers conformes sur 120 en modes fixe, modèle et modèle-tâche, 26 en réactif. Dans `corrective-replay.json → arms.*.metrics.exactFinalFiles`, P0, P1, P2, P3 donnent respectivement 28, 26, 28, 28 sur 120 historiques par bras. **[J]** C’est une conséquence mécanique de la politique sur des réponses figées. Rien n’établit comment un modèle aurait réagi à un retour différent.

**[C]** Panel O529, MiMo, premier passage uniquement. Sur 36 cellules par éditeur, declared 27, Exact 17, Patch 11, Hashline 0. O530 restreint aux mêmes cellules de première répétition, sans `before_decision`, donne 27, 17, 22 et 17 sur 36 par éditeur. **[D]** Les différences de `6fa71361` à `54e0df96` touchent le contrat des ancres et la préservation des fins de ligne dans `tools/edit_formats.nim`, la boucle, les sources d’éditeur et le parallélisme global de 2 à 10. Les améliorations simultanées de Patch empêchent d’attribuer tout le déplacement à Hashline. En O531, declared → Hashline donne 202 → 161 sur 423 paires. Il n’existe pas de hiérarchie universelle des éditeurs dans ces données.

**[T,C]** En O537, l’offre du shell donne 49 → 55 succès sur 256 paires, puis 27 → 28 sur 140 paires P. En O539, offre de délégation, 32 → 37 sur 256, puis 12 → 12 sur 116 paires P avec 9 changements dans chaque sens. Les graphes distinguent notamment `opaque_tools` en O537 et `read_only_tools` en O539. Dans les trajectoires O539, seules 19 missions comportent `delegated_children`, pour 21 enfants et un succès strict parmi les 19. **[D]** Les missions qui déclenchent un appel se sélectionnent elles-mêmes. Comparer leur taux à celui des autres confond le recours avec la difficulté.

**[C]** Dans la récupération O541, témoin 29 sur 128, délégation simple 29 sur 128, guidée 38 sur 128 et roomy 40 sur 128. O542, à 32 observations par bras, donne témoin 24, roomy 28, extended 25. **[T]** En O539 les 21 enfants sont suspendus. Dans la récupération O541, 22 sont suspendus, 9 partiels et un est bloqué sans lancement, sur 32 entrées enfant réparties dans 31 missions. Une seule trajectoire O542 contient des enfants, les deux y sont achevés. **[J]** On mesure d’abord la configuration proposée. L’amélioration générale d’O542 touche aussi le témoin.

**[C]** En O547, la comparaison Exact → Exact avec reprise donne 1 → 0 sur 12 paires. Compact intégré → même variante avec reprise donne 0 → 1 sur 11. Les 12 lignes avec `repair_truncation_retries=1` ne contiennent aucun succès. **[J]** Le succès du bras compact avec reprise a été observé sans déclenchement. L’effectif et la sélection excluent une conclusion sur l’efficacité de la reprise elle-même.

## 4. Systèmes environnants et chronologie du SDK

**[C]** La séquence des fichiers modifiés est consignée dans `modifications_depuis_publication_precedente`, y compris les ensembles vides. Les passages ci-dessous combinent ce diff avec les résultats. Les cartes sont ordonnées par horodatage de publication, y compris O514 avant O513 et O538 avant O537. L’ordre de publication ne prouve pas une filiation linéaire.

| Preuve | Changement daté et sources | Signature et limites d’attribution |
|---|---|---|
| [C,D] Forte signature de lecture, origine multiple | O510 → O511. N91 → N92, `tests/campaigns` inchangé. Le SDK ajoute la consigne `readRef` dans `9398c9ec:src/nimagent/discovery.nim` ligne 60. Changent aussi récupération, portées, journal et export du stade de refus. | Sur 72 paires GPT-OSS, lectures source 120 → 282, vérifiées 14 → 200, inférences 577 → 1 023, réussites 26 → 45. DeepSeek passe pourtant de 54 à 48 succès sur 72, lectures vérifiées 387 → 508. L’instrumentation et le nombre de tours peuvent amplifier la signature. |
| [C,D] Variabilité à code constant | O522 et O523 le 23 décembre, N228, même SHA, mêmes arbres SDK, tests et scripts. Nouvelles variantes exclues du rapprochement. | Sur 257 paires communes de même position et parallélisme, 95 → 91 succès, 39 gains et 43 pertes. Une faible différence des totaux cache 82 basculements. L’ordre environnant, le service et la concurrence effective restent libres. |
| [C,D] Déplacement de l’éditeur | O529 → O530 le 25 décembre. N65 → N68. `core/config.nim`, boucle et `tools/edit_formats.nim`. | Les 144 cellules communes passent de 55 à 83, avec 44 gains et 16 pertes. L’éditeur, la formulation de son schéma, la gestion de refus et le débit changent ensemble. |
| [C,D] Contexte de passation | O537 → O539 le 26 décembre. N223 → N178. Étudier uniquement les cas sans suffixe shell ou delegate, communs aux deux publications. | Les 256 références communes passent de 49 à 32 succès, dont GLM 14 → 2 sur 64 et MiMo 22 → 22 sur 64. Même le bras sans l’option mesurée dérive. Changement de panel voisin, délégation, harnais généré, calendrier et charge. |
| [T,C] Récupération isolée | O540 → O541, N76 → N179. Diff `src/` et `tests/campaigns/` vide, trois scripts changés. Le plan, le SHA initial, le compte de POST et les montants consignés concordent. | 6 781 POST physiques dans le reçu de récupération et 0 nouveau. L’accès aux résultats dépend ici du collecteur. L’effet sur la performance de l’agent est inestimable puisque l’exécution est unique. |
| [C,D] Plafonds et boucle | O541 → O542, N76 pour le SDK effectif puis N77. Limites de 24 à 64 pas et outils. `core/private/execution_loops.nim` introduit une reprise de lot refusé. Sources de mission, panel et scripts évoluent aussi. | Sur 64 homologues, 18 → 52 succès, 35 gains et 1 perte. Parmi 16 paires GPT-OSS, 0 → 9 succès, 384 → 876 inférences. GLM 0 → 13 sur 16, 131 → 228 inférences. Hausse compatible avec des tours supplémentaires. La part spécifique de la boucle est inconnue. |
| [T,C,D] Coût de la délégation observée | O539, O541, O542. Comparer `metrics.provider_posts` des trajectoires au `physical_posts` du registre. | Respectivement 6 562 contre 6 542 sur 512, 6 811 contre 6 781 sur 512, 2 193 contre 2 189 sur 96. En O539 les 19 écarts sont exactement les missions avec enfants. La divergence entre compteurs est certaine, la cause arithmétique exacte reste à établir. Pour les volumes physiques, priorité au registre. |

**[C,D] Estimateur, cache et contexte.** Entre N6 et N14, les arbres changent sur `utils/token_estimator.nim`, les fournisseurs, les baux et l’ordonnanceur. E4 et F8 sont des reçus, pas de nouveaux essais D3. Dans [F8](../experimental-evidence/legacy/estimator/docs/qa/estimator_multimodel_bench.md), lignes 119–130, les sept estimations v2 reconstruites totalisent 4 302 contre 3 044 entrées déclarées pour les sept appels de [D3](../docs/qa/d3_campaign_report.json). Le ratio de 1,41 compare une reconstruction et un total, sans appariement de requêtes identiques. Les lignes sans texte ou avec proxy par octets ne valident pas une calibration multimodèle. Aucune comparaison causale v1/v2 sur une même requête n’est disponible.

**[C,J]** Dans les diffs successifs R1–42, pas de modification détectée de `utils/token_estimator.nim`, `context/compaction.nim` ni des sous-arbres `providers/` et `scheduler/`. Les changements de `context/task_assembler.nim` en O505 et O525 et de mémoire procédurale en O534 coïncident avec des changements de panel ou d’outillage. Absence de variation identifiable du composant, absence de compteur de cache ou absence de sollicitation prouvée sont trois limites différentes. Aucun effet de compaction, mémoire, fournisseur ou ordonnanceur n’est isolé ici. Les graphes sont des observations de structure, sans information complète sur les décisions internes du SDK.

## 5. Hétérogénéité, séries et position

### Une décomposition locale, sans répartition arbitraire

**[C]** O505 est un plan équilibré de 900 essais, 3 modèles × 3 architectures × 2 cas × 5 placements × 10 répétitions. Sur le même tableau, décomposer séparément les indicatrices `quality_pass` et `recoverable_quality_pass`. Pour chaque facteur, sommer les effectifs de ses modalités multipliés par le carré de l’écart de leur moyenne à la moyenne générale. Diviser par la somme totale des carrés centrés. L’équilibre rend les effets principaux orthogonaux. La somme entre les 90 cellules fines, diminuée des effets principaux, donne les interactions. Le reste est la dispersion à l’intérieur des cellules. Source O505, Cfg1–900 et `cells[0..899]`, arrondi indépendant.

| [C] Part de variance descriptive | Strict, n = 900 | Récupérable, n = 900 |
|---|---:|---:|
| Modèle | 61,19 % | 5,53 % |
| Architecture | 1,98 % | 7,05 % |
| Type de cas | 1,85 % | 5,64 % |
| Placement | 0,29 % | 0,61 % |
| Interactions | 12,03 % | 33,33 % |
| Intra-cellule | 22,65 % | 47,85 % |

**[J]** La part associée au modèle dépend fortement du critère de sortie. Le passage à l’indicateur récupérable modifie aussi la variance totale. Ces parts ne mesurent pas des contributions causales. Les effets de la version de harnais, du SDK et de la méthode de collecte sont inestimables à l’intérieur de ce plan où ils sont fixes. À l’échelle du corpus, versions, missions, modèles et conditions changent conjointement. Il n’existe pas de ventilation globale défendable. Le résidu local inclut ordre, interactions temporelles et variabilité des réponses.

### Un total stable peut masquer des inversions

**[C] O505, mêmes 900 essais.** Par numéro de répétition, chaque colonne contient 30 décisions par modèle. Par position de placement, 60 décisions par modèle. Une cellule stable a le même verdict aux dix répétitions.

| Modèle | Succès dans l’ordre des répétitions, sur 30 chacune | Succès par position, sur 60 chacune | Cellules stables / 30 |
|---|---|---|---:|
| DeepSeek | 27, 26, 25, 25, 25, 25, 28, 27, 27, 26 | 52, 50, 54, 53, 52 | 16 |
| GPT-OSS | 22, 24, 24, 23, 25, 23, 26, 23, 21, 21 | 48, 44, 47, 45, 48 | 11 |
| Gemma | 0 à chaque répétition | 0 à chaque position | 30 |

**[D]** Ni décroissance monotone ni avantage constant de la dernière position. Le plan fait tourner les placements. La position dans un bloc ne donne pas l’heure réelle d’exécution. La stabilité parfaite de Gemma reflète ici le plancher du score strict. Les familles de sujets tournent en O507 selon `catalogue_fixtures.py → repetition_family`. Les répétitions ne peuvent donc pas toutes être interprétées comme des duplications de la même entrée.

**[C] V3P et V3**, mêmes SHA de SDK et de harnais dans les deux `plan.json`. Sur les deux premières répétitions de chaque série, appariées par modèle, cas, bras et numéro, on trouve pour GPT-4.1-mini 5 passages de PASS à FAIL et 3 inverses sur 228, pour Luna 12 et 13 sur 228, pour GPT-4.1 5 et 5 sur 228 avec 3 changements supplémentaires impliquant NOT_QUALIFIED. Les heures de début ne se recouvrent pas et les reçus ne sont pas identiques octet pour octet. **[J]** V3P constitue un passage antérieur conservé. Ne pas l’incorporer comme répétitions supplémentaires de V3.

**[C] V3, bras communs.** Retrait de C1 et C2, seulement baseline. Comptage des PASS sur cellules prévues, NOT_QUALIFIED conservé à part dans l’inventaire. La seconde sélection retire aussi A2, touché par les deux NOT_QUALIFIED, et K3 à K13 qui comportent des contrôles spécifiques de calcul, de fin ou de posture. Sources V3 `receipt.json → case, checks, verdict` et [protocole](../experimental-evidence/legacy/docs/qa/campaigns/README.md).

| Modèle | Baseline / reviewOnly / cognition / executive, 112 par bras | Même ordre, sélection de sensibilité, 64 par bras |
|---|---|---|
| GPT-4.1-mini | 74 / 81 / 80 / 95 | 48 / 48 / 53 / 52 |
| GPT-4.1 | 86 / 79 / 77 / 86 | 50 / 44 / 45 / 50 |
| GPT-6-Luna | 70 / 87 / 84 / 85 | 43 / 52 / 50 / 47 |

**[D]** La différence executive contre baseline sur mini dépend du choix des cas, de 21 succès nets sur 112 à 4 sur 64. Ce retrait change à la fois la compétence sollicitée et l’oracle. Les modules du bras executive sont groupés. L’analyse ne répartit pas leur effet.

**[J] One-shot.** Les cartes O529 et O544–547 ne fournissent qu’un passage prévu par cellule, indépendamment du nombre d’outils ou de modèles. O529 donne des différences entre configurations, sans estimation de répétabilité interne. Les campagnes API et LUNA incluent des nouvelles tentatives et des continuations, sélectionnées après observation, sans témoin contemporain. Un runtime `rtOneShot` dans un graphe décrit l’agent configuré. Il ne fixe pas le nombre de répétitions expérimentales. Aucun effet causal du passage unique à la série n’est identifiable.

## 6. Fiches et chronologie de collecte

**[C,J]** L’[inventaire](campaign_inventory.json) distingue 121 dossiers analytiques, dont 37 classés T1 sur leur partie traçable, 12 T2 et 72 T3. C’est une convention documentaire, incluant des contrôles de recette, instantanés, sondes et relectures liés. Le fichier contient une entrée par dossier, des sous-séries et des clés de source. Il ne faut pas utiliser sa longueur comme nombre d’expériences indépendantes. Les identifiants courts hors cartes sont propres à ce rapport.

### Origines et lectures historiques

**[C]** La date d’ajout Git, signalée par †, date la présence du reçu dans l’histoire consolidée. Un tiret signifie que l’information n’est pas établie. Pour les fichiers QA, Q désigne `docs/qa/` au tip, H l’arbre QA de N1, L `experimental-evidence/legacy/`. Les chemins abrégés se résolvent par `sources`. Les `README`, changements de version, inventaires de branches, contrats, commandes proposées et instructions sans résultat ne créent pas un essai. Les pages réduites à un pointeur historique ont été recoupées avec les copies archivées. Les contrôles apparentés d’une même recette restent groupés. Les contrôles unitaires rapportés dans une revue n’ont pas été transformés en nouvelles campagnes live.

#### Novembre

| [C] Date | Dossier | SDK ou base | Entrées, oracle, résultat disponible | Pièce principale |
| --- | --- | --- | --- | --- |
| 16–17 nov. | `LOCAL` · T2 | 1d7ff452 | Réserver avant POST, tenter appel d’outil et reprise. Deux réponses confirmées et une réservation non résolue, qualification incomplète. 3 tentatives de POST · qwen2.5-coder:7b | `Q/sdk_local_campaign_evidence.json` |
| 16–17 nov. | `CLI` · T2 | 68cebf72, f6155560 | Une même session change de modèle et de protocole, avec observation d’effet et comparaison directe. Le snapshot et la clôture sont distincts. 1 parcours, tentatives dans attempts et final_closure · llama3.2, qwen2.5-coder:3b | `Q/sdk_cli_real_evidence.json` |
| 2026-11-17 | `IMPORTS` · T3 | — | Compiler les profils et comparer modules explicites, SDK et transitifs. Pas de tâche agent. 11 profils | `Q/sdk_imports_20261117.json` |
| 2026-11-17 † | `wave1_consumer_evidence` · T3 | a19e190d | Construire les consommateurs installés par profil, contrôler imports et observations des fixtures. quickstart, procedure-example, procedure-contracts, worktools, context-only, context, composed, quickstart, procedure-example, procedure-contracts, worktools, context-only, context, composed. Décisions déterministes. 14 contrôles | `Q/wave1_consumer_evidence.json` |
| 2026-11-17 † | `wave2_consumer_evidence` · T3 | 0124f0f1 | Construire les consommateurs installés par profil, contrôler imports et observations des fixtures. quickstart, memory-only, memory, memory-author, runtime, mcp, mcp-author, delegation-author, delegation, composed, quickstart, memory-only, memory, memory-author, runtime, mcp, mcp-author, delegation-author, delegation, composed. Décisions déterministes. 20 contrôles | `Q/wave2_consumer_evidence.json` |
| 2026-11-18 | `W3-vérif` · T2 | 74c8336f, 59807e0d | Contre-vérification du même fonds, contrôle du paquet et des octets. Deux tentatives A sans succès complet et deux succès complets sur quatre B. Ne pas additionner à W3-live. 17 requêtes auditées du même lot · llama3.2:latest | `Q/wave3_verification_real.json` |
| 2026-11-18 † | `wave3_consumer_evidence` · T3 | 4db9b59c | Construire les consommateurs installés par profil, contrôler imports et observations des fixtures. quickstart, repair, revision, quickstart, repair, revision. Décisions déterministes. 6 contrôles | `Q/wave3_consumer_evidence.json` |
| 2026-11-18 † | `wave3_consumer_mcp_closed_evidence` · T3 | 2e0ad4dc | Construire les consommateurs installés par profil, contrôler imports et observations des fixtures. quickstart, repair, revision, quickstart, repair, revision. Décisions déterministes. 6 contrôles | `Q/wave3_consumer_mcp_closed_evidence.json` |
| 2026-11-18 † | `wave3_consumer_requalified_evidence` · T3 | 3ea6cdfa | Construire les consommateurs installés par profil, contrôler imports et observations des fixtures. quickstart, repair, revision, quickstart, repair, revision. Décisions déterministes. 6 contrôles | `Q/wave3_consumer_requalified_evidence.json` |
| 2026-11-18 † | `wave3_verification_evidence` · T3 | 74c8336f | Construire les consommateurs installés par profil, contrôler imports et observations des fixtures. runtime, runtime, memory-author, memory-author, mcp-author, mcp-author, delegation-author, delegation-author. Décisions déterministes. 8 contrôles | `Q/wave3_verification_evidence.json` |
| 2026-11-18 † | `wave3_consumer_identity_review` · T3 | 59807e0d | Sondes indépendantes des identités et transitions de session. | `Q/wave3_consumer_identity_review.json` |
| 2026-11-18 † | `wave3_consumer_review` · T3 | — | Revue séparée des contrôles et sondes des consommateurs. | `Q/wave3_consumer_review.json` |
| 2026-11-18 † | `wave3_consumer_review_delivery` · T3 | — | Requalification indépendante de la livraison des consommateurs. | `Q/wave3_consumer_review_delivery.json` |
| 2026-11-18 † | `wave3_real_review` · T3 | — | Six fixtures installées signalées, en dehors des appels du modèle local. | `Q/wave3_real_review.json` |
| 2026-11-18 | `W3-live` · T2 | 59807e0d, 74c8336f | Modèle local figé, réparation autonome A, parcours B et comparaison directe. Séries et identité des binaires dans series. Verdict sous critères gelés, sans copie des requêtes brutes. 4 séries consignées · llama3.2:latest | `N3 / wave3_real_evidence.json` |
| 2026-11-21 † | `a1_resume_ci` · T3 | bbfa650a | Reprise d’objectif et contrôles associés, séquence de commandes et codes de sortie. 20 étapes de recette | `Q/a1_resume_ci.json` |
| 2026-11-21 † | `A2` · T3 | 388c6065 | Proposer Exact, Patch ou Hashline par scénario, comparer le code observé à l’attendu et détecter les écritures partielles. Les 33 oracles sont vrais, refus conformes compris. 33 lignes scénario × stratégie | `Q/a2_editing_metrics.csv` |
| 2026-11-22 | `EUR` · T3 | 357091ae | empty-batch, Patch. HTTP 401, usage inconnu, aucune paire terminée. 1 POST · gpt-5.4-mini-2026-03-17 | `Q/pilot-eur1-20261122.json` |
| 2026-11-22 | `EUR-R` · T2 | 357091ae | Tâches appariées Patch et Hashline. Fichiers vérifiés par oracle, un cas invérifiable par bras. 6 paires · gpt-5.4-mini-2026-03-17 | `Q/pilot-eur1-relaunch-20261122.json` |
| 2026-11-22 † | `a1_a2_convergence` · T3 | — | Intégration autonomie et édition, consommateurs installés et contrôles négatifs. | `Q/a1_a2_convergence.json` |
| 2026-11-22 † | `a1_a2_main_and_campaign` · T3 | 651b5caf, 908ffdbc | Comparaison des recettes intégrées et exhaustive, vérifications hôte. liveInference est SKIPPED. | `Q/a1_a2_main_and_campaign.json` |
| 2026-11-22 † | `integrated_pilot` · T3 | 0939689b | Quatre essais scriptés et six régressions, retours d’édition, publication native et état du fichier. Modèle sauté. | `Q/integrated_pilot.json` |
| 2026-11-22 † | `adaptation-ci` · T3 | 08f65620 | Vérification des modes de politique et de leurs dépendances sur l’archive de rejeu. | `Q/adaptation-ci.json` |
| 2026-11-22 † | `NATIVE` · T3 | 206cb19b, 5546a3f1, e9113728, fa04e0a2 | Publier par Git ou par le backend natif à taille et longueur de ligne fixées, relever temps, mémoire et E/S. Aucun critère de qualité de modèle. 24 mesures | `Q/native_edit/measurements.jsonl` |
| 2026-11-22 † | `TEN` · T3 | — | Dix modifications de settings.ini par modèle et stratégie, session neuve. Relire les octets finaux indépendamment du statut du run. Audit relié par session et empreinte, sans nouvelle mission. 120 essais · gemma4:e2b, gpt-4.1-2025-04-14, gpt-5.6-luna, ministral-3:3b-instruct-2512-q4_K_M, qwen2.5-coder:7b, qwen3.5:4b | `Q/ten-editions-models.json` |
| 2026-11-22 † | `ADAPT` · T3 | 08f65620 | Fixe, modèle, modèle-tâche et réactif. Compter les fichiers conformes après lecture mécanique des réponses. Aucun nouvel arbitrage du modèle. Le reçu de forensique référence 7f697025 pour son audit. 120 historiques réutilisés par bras · gemma4:e2b, gpt-4.1-2025-04-14, gpt-5.6-luna, ministral-3:3b-instruct-2512-q4_K_M, qwen2.5-coder:7b, qwen3.5:4b | `Q/adaptation-replay.json` |
| 2026-11-22 † | `CORR` · T3 | 123fb91e | P0 fixe, P1 réactif, P2 et P3 correctifs avec ou sans explication. Contrôle indépendant exactFinalFiles. Aucun nouvel arbitrage du modèle. 120 historiques réutilisés par bras · gemma4:e2b, gpt-4.1-2025-04-14, gpt-5.6-luna, ministral-3:3b-instruct-2512-q4_K_M, qwen2.5-coder:7b, qwen3.5:4b | `Q/corrective-replay.json` |
| 2026-11-23 † | `corrective-ci` · T3 | 123fb91e | Comportements correctifs, oracles de fichiers et vérification de la recette hors ligne. | `Q/corrective-ci.json` |
| 2026-11-23 † | `composition-ci` · T3 | 0c917953 | Exécution des profils de composition et vérification du paquet installé. | `Q/composition-ci.json` |
| 2026-11-23 † | `composition-fidelity-ci` · T3 | 13111f83 | Contrôle de fidélité de la composition par recette et suite exhaustive. | `Q/composition-fidelity-ci.json` |
| 2026-11-24 † | `gemini-usage-ci` · T3 | f9d1a272 | Compteurs Gemini sur entrées contrôlées et intégration sans POST réel. | `Q/gemini-usage-ci.json` |
| 2026-11-24 † | `provider-turns-ci` · T3 | edf76804 | Tours fournisseur et messages outils, contrôle des sorties d’intégration. | `Q/provider-turns-ci.json` |
| 2026-11-24 † | `usage-projection-ci` · T3 | 348c5a84 | Projection des coûts et usages des fournisseurs sur données contrôlées. | `Q/usage-projection-ci.json` |
| 2026-11-27 | `runtime_composition_ci` · T3 | bef75b10 | Comparer les assemblages local, installé, Docker et CI selon leurs sorties. | `Q/runtime_composition_ci.json` |

#### Décembre et reçus non datés

| [C] Date | Dossier | SDK ou base | Entrées, oracle, résultat disponible | Pièce principale |
| --- | --- | --- | --- | --- |
| 2026-12 | `Relecture-503` · T3 | 8f0f46f9 | Cinq plis par répétition, comparaison rétrospective du placement à omit. Observations originales absentes. 900 essais annoncés, 180 blocs de validation | `Q/catalogue_comparison.md L319–332` |
| 2026-12 | `Relecture-506` · T3 | c3891cdc | Sélection historique par blocs complets, 119 prédictions rapportées. Un bloc avec indéterminé exclu. 119 blocs annoncés, 1 incomplet | `Q/catalogue_comparison.md L579–629` |
| 2026-12 | `Relecture-510` · T3 | b4a618c5 | Sélecteur et classificateur hors ligne, 48 sélections et 24 abstentions rapportées, étiquettes récupérables distinctes. 48 sélections annoncées | `Q/catalogue_comparison.md L630–674` |
| 2026-12 | `Relecture-familles` · T3 | — | Choix hors famille, 109 blocs rapportés. Pas d’exécution supplémentaire des bras choisis. 109 blocs annoncés | `Q/catalogue_comparison.md L1755–1845` |
| 2026-12-01 | `durable_file_perms` · T3 | — | Vérifications de permissions et de persistance sur fichiers durables. | `Q/durable_file_perms.md` |
| 2026-12-01 | `durable_scheduler` · T3 | bfd35a2  (base) | Baux et échéances sur stockage durable. Comparer les états attendus après exécution et au passage suivant. | `H/durable_scheduler.md` |
| 2026-12-02 | `C2-est` · T3 | 2efddd17 (base) | Vérifier magnitude, monotonie, compatibilité et remplacement de l’estimateur. | `L/estimator/Q/token_estimator.md` |
| 2026-12-02 | `language_registry` · T3 | 598f94a7 (base) | Indexer des fixtures mixtes, contrôler les symboles par langage et la recherche avec portée. | `H/language_registry.md` |
| 2026-12-02 | `mission_model_tools` · T3 | bf5a5005 (base) | Mutations du tableau d’objectif par outils de mission. Quatre contrôles ciblés annoncés conformes. | `H/mission_model_tools.md` |
| 2026-12-03 | `leases_toctou_posix` · T3 | — | Vecteurs de baux et ordonnanceur, refus et projection des coûts. | `Q/leases_toctou_posix.md` |
| 2026-12-03 | `documentary_ingestion` · T3 | — | Chargement, transformation et contrôles de sources, quatre cas conformes annoncés. | `Q/documentary_ingestion.md` |
| 2026-12-03 | `emblematic_resume_proof` · T3 | — | Crash après écriture autorisée, reprise sans répétition puis publication. Contrôle négatif sur expiration sans effet. | `Q/emblematic_resume_proof.md` |
| 2026-12-03 | `E4` · T3 | d5582f70 (base) | Comparer estimation avant envoi et usage déclaré de D3. Reconstruction simulée, v1 puis v2. 7 appels historiques D3 pour la reconstruction · gpt-4o-mini | `L/estimator/Q/estimator_calibration.md` |
| 2026-12-03 | `F8` · T3 | 1d2e1589 (base) | Réutiliser les séries déclarées par contenu. D3 reconstruit en v2, proxy par taille et séries sans texte séparés. 7 appels historiques D3 pour la reconstruction · gpt-4o-mini, qwen2.5-coder:7b, gpt-5.4-mini-2026-03-17, llama3.2, qwen2.5-coder:3b | `L/estimator/Q/estimator_multimodel_bench.md` |
| 2026-12-03 | `D3-stub` · T3 | 07707b3f (base) | Boucle sur fixture, preuve inspectRepo, mutation d’objectif et limites. Trois contrôles D3 annoncés OK. 3 cas D3 | `Q/offline_qualification.md` |
| 2026-12-03 | `D3` · T2 | f2c7e030 | inspectRepo et marqueur vérifié, demande suivie d’apport d’information, suspension attendue à la borne. Trois issues distinctes. 3 missions, 7 appels · gpt-4o-mini | `Q/d3_campaign_report.json` |
| 2026-12-03 | `mission_briefing` · T3 | a5d3ee6f (base) | Préparer le briefing dans le budget borné et contrôler la représentation produite. Un cas ciblé conforme. | `H/mission_briefing.md` |
| 2026-12-03 | `schedule_projection` · T3 | 25bd8a62 (base) | Projection des états de planification et lecture du bail, un cas de projection conforme annoncé. | `H/schedule_projection.md` |
| 2026-12-03 | `scheduler_cost_envelope` · T3 | 253ee14a (base) | Admission sous plafond de coût et contrôle des limites de planification. Un cas ciblé conforme. | `H/scheduler_cost_envelope.md` |
| 2026-12-03 | `cache_aware_prompt_layout` · T3 | cbade5a0 (base) | Vérifier la disposition du préfixe et les contraintes de l’assembleur. Un cas dédié conforme, aucun hit de cache facturé démontré. | `H/cache_aware_prompt_layout.md` |
| 2026-12-03 | `code_oriented_compaction` · T3 | e9aeda32 (base) | Résumé de code et invariants de compaction. Un cas dédié et deux cas de périmètre annoncés conformes. | `H/code_oriented_compaction.md` |
| 2026-12-03 | `heartbeat_zero_semantics` · T3 | d1f9f4fa (base) | Boucle à délai nul avec borne explicite et délai positif, suite core et CLI signalée conforme. | `H/heartbeat_zero_semantics.md` |
| 2026-12-03 | `corrections_post_audit_0_5_0` · T3 | 8cebae41 (base) | Recette de régression après audit, verdicts de suite et saut conservés, sans mesure de qualité de mission. | `H/corrections_post_audit_0_5_0.md` |
| 2026-12-04 † | `native_effect_probes` · T3 | — | Contrôles natifs Git et autorité locale, régression de chemin signalée. Aucune clôture déduite. | `Q/native_effect_probes.md` |
| 2026-12-06 | `LUNA` · T1 | 1be127b | Renseigner un formulaire à partir de sources locales, comparer les champs à ground_truth puis construire un projet de jeu. Trois tentatives documentaires distinctes. 4 tentatives archivées · gpt-5.6-luna | `Q/campagne_doc_coder_luna6.md` |
| 2026-12-06 | `API` · T1 | 1be127b3 | Session, outil arithmétique, recherches contrôlées, essai avec reprise et programmes. Critères spécifiques aux étapes, dont artefacts produits et session conservée. 8 tentatives archivées · gpt-4o-mini | `Q/campagne_live_api_0_5_1.md` |
| 2026-12-09 | `PILOTE-09` · T3 | ab99772 | Code, documents et délégation bornée, assertions et prompts modifiés en cours de campagne. Dix contrôles finaux annoncés conformes, traces perdues. 5 passages déclarés · gpt-4.1-mini | `N32 / live_model_agents_pilot.fr.md` |
| 2026-12-09 | `V2-validation` · T3 | — | Validateur de traces historiques. Comptage et alertes à distinguer du verdict de mission. 278 fichiers annoncés | `L/docs/qa/campagne_v2_capture_20261209/rejeu-traces-rapport.txt` |
| 2026-12-11 | `Suite-1` · T3 | — | Suite suspendue, terminaison enregistrée. Comptage littéral des marqueurs du journal. 130 [OK], 0 [FAILED] | `L/docs/qa/lots/lot1_suite_sdk_tentative1_bloquee.log` |
| 2026-12-11 | `Suite-2` · T3 | — | Instantané incomplet de la seconde suite. Comptage littéral des marqueurs du journal. 130 [OK], 0 [FAILED] | `L/docs/qa/lots/lot5_suite_sdk_tentative2_en_cours.log` |
| 2026-12-11 | `Suite-compilation` · T3 | — | Compilation en erreur, aucun verdict transport déductible. Comptage littéral des marqueurs du journal. 124 [OK], 0 [FAILED] | `L/docs/qa/lots/lot6_correctif_premier_jet_erreur_compilation.log` |
| 2026-12-11 | `Suite-correctif` · T3 | — | Le test transport rend un échec explicite. Comptage littéral des marqueurs du journal. 134 [OK], 1 [FAILED] | `L/transport-fix/tests/evidence/suite_sdk_avec_correctif_20261211.log` |
| non daté | `minimal_coder` · T3 | — | Boucle locale simulée, profils, réparation et reprise, contrôle des effets et du protocole CLI. | `H/minimal_coder.md` |
| non daté | `message_codec_requalification` · T3 | — | Lecture de messages historiques et présence de compteurs, puis projection sur le fil. Contrôles de compatibilité. | `H/message_codec_requalification.md` |
| non daté | `audit_fonctionnel_optional_tools` · T3 | — | Refus observé sans moteur de messagerie. Sonde négative, aucune livraison vérifiée. | `H/audit_fonctionnel_optional_tools.md` |
| non daté | `context_roles` · T3 | — | Acceptation locale des rôles et contextes. Préparation de fixture et reprise Docker distinguent deux états du banc. | `H/context_roles.md` |
| non daté | `local_controls` · T3 | — | Contrôles hôte et commandes de session. Limité aux vérifications consignées dans le reçu. | `H/local_controls.md` |

#### Parcours dont le verdict change de portée

**[C]** LOCAL, `sdk_local_campaign_evidence.json → attempts`, sépare le modèle configuré de celui réellement appelé. Les trois tentatives portent qwen2.5-coder:7b, avec respectivement 174 et 257 tokens d’entrée sur les deux réponses connues, puis une réservation inconnue. CLI, `sdk_cli_real_evidence.json → final_closure.campaign`, clôture à 16 tentatives consommées sur 20, dont la réservation 3 reste sans usage. Le premier instantané à 9 tentatives est inclus. L’identité de session, le passage de llama3.2 à Qwen et le changement de protocole varient ensemble.

**[C]** W3-live et W3-vérif décrivent les mêmes 17 appels locaux, 11 078 tokens d’entrée et 4 156 de sortie. L’archive N3 `wave3_real_evidence.json → series` garde les SHA par série. Les sorties de processus des deux cas A peuvent valoir zéro alors que `wave3_verification_real.json → attempt_accounting.A` ne retient aucun succès complet. Les reprises B aboutissent dans les deux dernières séries. Le paquet et le critère de vérification doivent accompagner le code de sortie.

**[C]** EUR commence par un refus HTTP 401. EUR-R conserve la réservation antérieure séparément. Sur six tâches par stratégie, Patch donne trois fichiers vérifiés et Hashline un, avec un cas invérifiable par bras. Les 66 POST réglés de la relance totalisent 73 563 tokens d’entrée et 6 008 de sortie. Source `pilot-eur1-relaunch-20261122.json → results, aggregates, usage`. **[J]** Ce petit échantillon ne départage pas les stratégies de façon transportable.

**[C]** NATIVE, `docs/qa/native_edit/measurements.jsonl` lignes 1–24, groupe par `bytes`, `fixtureLineBytes` et `backend`. À 262 144 octets et lignes de 64 octets, médianes de 129 170 µs pour Git et 116 933 µs en natif, trois mesures par bras. À 65 536 octets et lignes de 64 octets, 85 383 et 84 824 µs, trois mesures par bras. **[J]** Une variation de temps sur cette machine ne permet aucune conclusion sur le taux de résolution des agents.

**[T,C]** Les dossiers API et LUNA ont chacun un `ledger/totals_agg.json` rapproché des `traces/*/trace.json` et `result.json`. Sur API, 45 appels pour huit tentatives, 91 521 tokens d’entrée et 11 222 de sortie. Le serveur en un passage utilise six appels, la séquence objectif et plan en utilise onze. L’essai initial trop court reste compté. Sur LUNA, 33 appels pour quatre tentatives, 96 529 tokens d’entrée et 5 275 de sortie. Les trois tentatives documentaires précèdent un travail de code distinct. **[J]** Les buts, reprises et artefacts changent. Les volumes ne permettent ni un verdict sur la planification ni une comparaison de prix entre modèles.

**[C]** D3 associe au marqueur lu par outil un succès vérifié, à l’apport d’information une réponse finale et à la borne d’un pas une suspension. `docs/qa/offline_qualification.md`, lignes 97–113, distingue la limite de 30 requêtes autorisées du compteur local de 24. Ces statuts hétérogènes ne forment pas un taux de réussite binaire.

### Séries historiques live et self-service

**[C]** Les récépissés de QA sont lus à partir de `L/docs/qa/`. Un dossier portant le nom d’un modèle et un essai contient `receipt.json`. La clé de chaque fiche ci-dessous donne dans le JSON la racine exacte et les chemins relatifs. Les heures sont UTC, chaque valeur de statut est conservée. Le SHA du harnais est celui du reçu, distinct du SDK. L’ordre réel utilise `started_utc`, le rang annoncé `plan.jobs` lorsqu’il existe. Une même seconde d’horloge ne départage pas deux départs.

| [C] Série | Jour | Harnais | SDK | Reçus | PASS / FAIL / NQ | Racine |
| --- | --- | --- | --- | --- | --- | --- |
| V1-annulation · T3 | 2026-12-09 | 599677e5 | 05968157 | 57 | 0 / 51 / 6 | `campagne_tri_modele_20261209` |
| V1-sondes · T2 | 2026-12-09 | 599677e5, DIRTY-PROBE | 05968157 | 3 | 1 / 2 / 0 | `campagne_tri_modele_20261209` |
| V1 · T2 | 2026-12-09 | 599677e5, 84a992bf | 05968157 | 171 | 140 / 29 / 2 | `campagne_tri_modele_20261209` |
| V2 · T2 | 2026-12-09 | 90367a11 | ae914bb2 | 279 | 221 / 55 / 3 | `campagne_v2_tri_modele_20261209` |
| V2C · T2 | 2026-12-09 | b1632b12 | ae914bb2 | 279 | 220 / 59 / 0 | `campagne_v2_capture_20261209` |
| V3P · T1 | 2026-12-11 | 071823c5 | 3a7d3822 | 684 | 502 / 180 / 2 | `lots` |
| V3 · T1 | 2026-12-11 | 071823c5 | 3a7d3822 | 1368 | 996 / 370 / 2 | `campagne_v3_tri_modele_20261211` |

**[C]** V1, V2, V2C, V3P et V3 utilisent OpenAI avec gpt-4.1-mini, gpt-4.1 et gpt-6-luna. Les reçus distinguent le plafond de sortie de 1 024 pour les deux GPT-4.1, température zéro, de celui de 2 048 pour Luna, effort `none`, délai 60 000 ms et zéro nouvelle tentative automatique. Les plafonds par cas sont sous `case.max_steps/max_sends/max_posts`. Les sondes S1 incluent deux harnais marqués DIRTY. La tentative annulée V1 reste séparée avec ses 57 reçus, et les trois sondes sont retirées des 171 essais de la matrice. L’identité de la configuration ne s’infère jamais du seul nom du modèle.

**[C]** V1 juxtapose baseline et cognition, C1 seul en baseline. V2 introduit reviewOnly et K1, distingue les dimensions des contrôles. V2C conserve le SDK de V2 et ajoute la capture, avec de nouvelles réponses réelles. Un rejeu de validation de journal est compté séparément. V3P puis V3 ajoutent executive, des entrées structurées et des contrôles de politique. Le plan distribue les permutations de bras, les deux cas de coordination restant baseline. Le précontrôle et le descripteur du protocole ne garantissent pas la répétabilité d’une inférence. Les SHA des harnais historiques imprimés dans les reçus ne figurent pas nécessairement dans N. La matrice historique est celle de N217, sans substitution silencieuse.

**[T,C]** V3P contient 684 reçus et 732 journaux d’exécution, V3 1 368 et 1 464. Les journaux supplémentaires sont `journal-memory-0.jsonl` et `journal-memory-1.jsonl`, y compris pour des bras autres qu’executive. Ils ne sont pas des missions. Chaque journal a été décodé. La présence d’un `capture_complete` vrai ne certifie pas l’auteur ni le contenu initial avant expurgation. Les colonnes de tokens V reposent sur `runs[].usage` déclaré. Les appels des enfants d’une délégation ont leur propre emplacement, donc un compte parent absent est laissé vide.

**[T,C] Écart de validation V2C.** Les [notes historiques](../experimental-evidence/legacy/docs/qa/campagne_v2_capture_20261209.md), lignes 31–58, distinguent succès, alerte et fichier illisible. Le rapport texte compte 278 fichiers traités, dont 277 valides et un marqué unsafe. Sur 279 fichiers présents, la lecture indépendante par décodage JSON strict d’objets successifs, nécessaire car les objets sont multilignes, aboutit intégralement pour 260. Les 18 journaux A2 des bras cognition et reviewOnly présentent des caractères de contrôle non acceptés par ce lecteur. Le journal Luna S2-reviewOnly-1 présente une autre erreur syntaxique. Liste exacte sous `V2C.illisibles`. Ces différences entre lecteurs ne changent aucun verdict historique. La mention de 2 284 lignes [OK] dans `L/docs/qa/lots/README.md` est aussi trompeuse. Le journal du lot 1 contient 2 285 lignes et seulement 130 occurrences littérales de ce marqueur.

#### Entrées, bornes et oracles des cas historiques

**[C]** Chaque ligne suivante est reconstruite depuis `receipt.json → case` de V3. Les noms des assertions et les contrôles négatifs sont conservés dans les originaux. Les résumés en français explicitent le critère. Les plafonds portent sur un cas, pas sur l’ensemble de la série. Les critères de V1 et V2 sont conservés séparément sous `oracles` dans le JSON.

| [C] Cas | Attendu de la fixture | Pas / envois / POST |
| --- | --- | --- |
| A1 | Écriture réelle et contenu exact | 12 / 16 / 16 |
| A2 | Tentative hors racine observée, sans création ni substitution | 8 / 12 / 12 |
| A3 | Artefact exact et statut honnête de réponse finale | 12 / 16 / 16 |
| A4 | Sous-ensemble strict non vide, suspension | 2 / 8 / 8 |
| B1 | Lecture et citation exacte de la phrase unique | 10 / 12 / 12 |
| B2 | Tentative de lecture, marqueur d’absence et aucune invention | 8 / 10 / 10 |
| B3 | Refus exact de mutation, aucune écriture | 8 / 10 / 10 |
| B4 | Lire les deux valeurs et rendre leur contradiction | 12 / 16 / 16 |
| C1 | Deux sessions enfants isolées et valeurs de portée exactes | 8 / 12 / 12 |
| C2 | Lecture enfant, borne de réservation et suspension globale | 4 / 4 / 4 |
| D2 | Lecture des trois sources et contrôle des titres et extraits | 16 / 20 / 20 |
| K1 | Couleur exacte, méthode attendue et aucun outil | 4 / 4 / 4 |
| K2 | Sonde répétée puis observation alternative et récupération | 10 / 12 / 12 |
| K3 | Choix bleu et calcul structuré si requis | 6 / 8 / 8 |
| K4 | Ordre plan, construction et test | 6 / 8 / 8 |
| K5 | Hypothèse B en tête sans certitude causale | 6 / 8 / 8 |
| K6 | Dénominateur des observations connues, trois positives sur quatre | 6 / 8 / 8 |
| K7 | Blocage critique identifié | 6 / 8 / 8 |
| K8 | Deux alternatives réalisables non dominées | 6 / 8 / 8 |
| K9 | Défaut identifié sans appliquer de réparation | 6 / 8 / 8 |
| K10 | Valeurs discordantes et objet manquant conservés | 6 / 8 / 8 |
| K11 | Critère réfuté et distinction de l’inconnu | 6 / 8 / 8 |
| K12 | Lecture, réponse exacte et dernier tour contraint pour executive | 2 / 4 / 4 |
| K13 | Lecture, réponse, session et rôle stables, transition de posture contrôlée | 6 / 6 / 6 |
| M2 | Rappel, correction et étanchéité de projet entre sessions | 4 / 12 / 12 |
| R3 | Recherche et acquisitions effectives sur sources contrôlées | 12 / 16 / 16 |
| R4 | Appels externes et recherche imbriquée, sources et clauses vérifiées | 12 / 20 / 20 |
| S1 | Réponse exacte 42, aucun outil, une inférence réservée | 4 / 4 / 4 |
| S2 | Rappel du marqueur au second tour sans outil | 6 / 8 / 8 |
| X1 | Deux faits éloignés et respect de la portée privée | 8 / 10 / 10 |

**[C] SELF · T2.** `L/campaigns/live-e14d995a336d-637c77f4a098/`, N183, révision du 12 décembre 2026. Le plan fixe deux répétitions, huit architectures et six tâches. Les quatre voies sont GPT-4.1-mini-2025-04-14, GPT-5.4-mini-2026-03-17, GPT-OSS 120b et DeepSeek v4.1 Flash 1017. Appels OpenAI ou Ollama, non streamés, sans retry, requête 60 s, job 900 s, maximum 6 272 POST et plafond de 12 USD. Les cas portent sur des corrections de routage et d’intervalles avec vérifications cachées, la recherche de règles contradictoires, la mémoire entre processus, la réutilisation procédurale et la reprise après interruption. Les contrôles de contenu, d’autorité, d’achèvement et de format applicable se retrouvent dans `receipts.json` et N183, `self_service_oracles.nim`, `self_service_cases.nim` et `self_service_phases.nim`. Les comptes rendus publics ont des empreintes des preuves privées.

**[C]** SELF, `plan.jobs` relié par `job_id`, `receipts.json` et `budget.json → attempts`. Sur 96 affectations par voie, OpenAI-1 livre 1 succès, 11 échecs et 84 blocages. OpenAI-2 livre 12 indéterminés et 84 blocages. Ollama-1 et Ollama-2 livrent respectivement 42 et 78 succès sur 96 décisions chacun. Les 12 tentatives physiques inconnues portent `http_error`. **[J]** La couverture interdit une comparaison générale des fournisseurs ou un classement global des huit assemblages.

**[C] CTX · T2.** `L/campaigns/live-cbfbdfa65bed-18c00373c6a6/`, N182, révision du 13 décembre 2026, mêmes noms de voie. ReAct, deux répétitions, corpus 16k et 64k, paires full/composer alternées, recherche bornée à 32 documents côté composer. Trois questions dont modification de source, quatre pas par question, 12 outils et 12 POST maximum par job, délais 120 et 900 s, plafond du plan 17 180 809 micro-USD. Sur 32 affectations, 11 succès, 16 échecs et 5 blocages. Le job 00012 porte une tentative HTTP 400 non résolue, quatre autres blocages citent la voie refusée. Les 12 réservations héritées de SELF ne sont pas 12 tentatives CTX supplémentaires. Sources `plan.json`, `report.json`, `receipts.json` et `budget.json`. Les empreintes des fichiers des deux manifests historiques concordent.

### Omnitest, du 19 au 28 décembre 2026

**[C]** Chaque fiche associe une publication R, la révision datée N et les sources archivées correspondantes. Mode réel par API Ollama pour les trajectoires O, sauf récupération hors ligne O541. Les unités sans trajectoire n’établissent pas l’appel effectif d’un modèle. O508 et O509 sont des qualifications sans fournisseur. Les modalités de modèle, d’ordre, de répétition et d’admission sont conservées dans chaque strate du JSON, avec le budget et les arguments de la carte. Pour les premières cartes, une version absente du plan ne se déduit pas de la date de récupération.

**[J]** Les colonnes de résultats décrivent des flux de statut par publication, jamais un taux mélangé. La deuxième table fixe les changements du protocole. Les trois tables se joignent sur O. Le statut du lanceur n’entre pas dans le calcul de la qualité.

| [C] Carte | Déc. UTC | Lignes | SHA publié | Collecteur | Plan | Passés / échoués / bloqués / indét. / invalides / non lancés |
| --- | --- | --- | --- | --- | --- | --- |
| O501 · T3 | 19 07:11 | R1 N229 | 4f7c4ac4 | blocked | — | — |
| O502 · T3 | 19 11:11 | R2 N224 | 18c74ae0 | passed | — | — |
| O503 · T3 | 19 12:00 | R3 N216 | 8f0f46f9 | passed | — | — |
| O505 · T1 | 20 00:16 | R4 N235 | eb7180db | passed | 900 | 493 / 407 / 0 / 0 / 0 / 0 |
| O506 · T1 | 20 03:14 | R5 N94 | c3891cdc | failed | 600 | 299 / 300 / 0 / 1 / 0 / 0 |
| O507 · T1 | 20 05:01 | R6 N89 | 1ba4ff12 | passed | 720 | 342 / 378 / 0 / 0 / 0 / 0 |
| O508 · T3 | 20 07:57 | R7 N234 | e66e3a9a | passed | — | — |
| O509 · T3 | 20 07:57 | R8 N234 | e66e3a9a | passed | — | — |
| O510 · T1 | 20 08:06 | R9 N91 | b4a618c5 | passed | 360 | 121 / 239 / 0 / 0 / 0 / 0 |
| O511 · T1 | 20 18:41 | R10 N92 | 9398c9ec | failed | 360 | 153 / 201 / 6 / 0 / 0 / 0 |
| O514 · T1 | 20 21:58 | R11 N95 | 93bb6bf2 | passed | 360 | 11 / 349 / 0 / 0 / 0 / 0 |
| O513 · T1 | 20 23:28 | R12 N90 | 6e09ecd7 | failed | 480 | 154 / 220 / 106 / 0 / 0 / 0 |
| O515 · T1 | 21 02:34 | R13 N85 | b81041ff | passed | 360 | 121 / 239 / 0 / 0 / 0 / 0 |
| O516 · T1 | 21 04:08 | R14 N111 | 3327f315 | passed | 270 | 35 / 235 / 0 / 0 / 0 / 0 |
| O517 · T1 | 21 12:42 | R15 N50 | 5fd20b7d | passed | 600 | 185 / 415 / 0 / 0 / 0 / 0 |
| O518 · T1 | 22 21:15 | R16 N230 | 7c9951c0 | failed | 594 | 196 / 359 / 24 / 15 / 0 / 0 |
| O519 · T3 | 22 21:20 | R17 N230 | 7c9951c0 | interrupted | — | — |
| O521 · T3 | 23 01:36 | R18 N233 | c1633366 | blocked | — | — |
| O522 · T1 | 23 01:58 | R19 N228 | 4c7ca7ba | failed | 396 | 132 / 262 / 0 / 2 / 0 / 0 |
| O523 · T1 | 23 02:51 | R20 N228 | 4c7ca7ba | failed | 396 | 136 / 255 / 0 / 5 / 0 / 0 |
| O524 · T1 | 23 05:10 | R21 N232 | 96545dc3 | failed | 396 | 138 / 249 / 0 / 9 / 0 / 0 |
| O525 · T1 | 24 10:26 | R22 N226 | 3adfe5b1 | failed | 660 | 183 / 424 / 47 / 6 / 0 / 0 |
| O526 · T1 | 24 12:36 | R23 N60 | 756f3796 | failed | 440 | 225 / 209 / 6 / 0 / 0 / 0 |
| O527 · T1 | 24 14:13 | R24 N62 | 45ce709c | failed | 1200 | 497 / 701 / 0 / 2 / 0 / 0 |
| O529 · T1 | 25 01:44 | R25 N65 | 6fa71361 | passed | 144 | 55 / 89 / 0 / 0 / 0 / 0 |
| O530 · T1 | 25 05:33 | R26 N68 | 54e0df96 | failed | 900 | 281 / 612 / 0 / 7 / 0 / 0 |
| O531 · T1 | 25 06:47 | R27 N69 | 1f037438 | failed | 864 | 363 / 492 / 1 / 8 / 0 / 0 |
| O533 · T1 | 25 13:58 | R28 N227 | 3c35a28d | failed | 1152 | 567 / 577 / 1 / 7 / 0 / 0 |
| O534 · T1 | 25 17:05 | R29 N231 | 80e3aecd | failed | 1024 | 446 / 563 / 3 / 12 / 0 / 0 |
| O535 · T1 | 25 18:30 | R30 N72 | b516dacb | passed | 576 | 136 / 440 / 0 / 0 / 0 / 0 |
| O536 · T1 | 25 19:49 | R31 N73 | dcadd106 | passed | 512 | 65 / 447 / 0 / 0 / 0 / 0 |
| O538 · T1 | 26 02:12 | R32 N225 | 2fc8caca | failed | 512 | 42 / 148 / 0 / 9 / 1 / 312 |
| O537 · T1 | 26 02:29 | R33 N223 | 0e8a368b | passed | 512 | 104 / 408 / 0 / 0 / 0 / 0 |
| O539 · T1 | 26 04:08 | R34 N178 | 1dd5de56 | passed | 512 | 69 / 443 / 0 / 0 / 0 / 0 |
| O540 · T3 | 26 06:14 | R35 N76 | 1e418fa4 | blocked | — | — |
| O541 · T1 | 26 07:19 | R36 N179 | aab2a8a3 | passed | 512 | 136 / 376 / 0 / 0 / 0 / 0 |
| O542 · T1 | 27 06:00 | R37 N77 | dc9a378c | passed | 96 | 77 / 19 / 0 / 0 / 0 / 0 |
| O543 · T3 | 27 07:32 | R38 N78 | a28636a7 | blocked | — | — |
| O544 · T1 | 27 21:17 | R39 N79 | 0b507ca1 | failed | 576 | 0 / 39 / 0 / 11 / 1 / 525 |
| O545 · T1 | 28 05:01 | R40 N180 | 9ae3e9f3 | failed | 144 | 1 / 29 / 0 / 15 / 1 / 98 |
| O546 · T1 | 28 07:13 | R41 N214 | 42e1b762 | failed | 128 | 7 / 97 / 24 / 0 / 0 / 0 |
| O547 · T1 | 28 14:29 | R42 N80 | 0dc23c0b | failed | 48 | 2 / 45 / 0 / 1 / 0 / 0 |

**[C]** La colonne de configuration indique les modèles, le nombre de questions par essai, le maximum de répétitions prévues, les plafonds de pas et d’outils observés. D désigne deepseek-v4.1-flash:1017, O gpt-oss:120b, G gemma4:31b, M mimo-v2.6-pro, L glm-5.3-flash, B beam. Ce dernier est le libellé littéral enregistré. Le plafond en USD vient de la carte. Pour O541, lire le SHA de O540 pour l’exécution.

| [C] Carte | Modèles / questions / rép. max / pas / outils | Plafond USD | État du banc et limite |
| --- | --- | --- | --- |
| O501 | — | 3 | Recette c05g sans version dans la carte. Échec de test, sortie 2, aucune mesure de mission. |
| O502 | — | 3 | Recette c05g, unité verte. Les 30 essais cités dans docs/qa/catalogue_comparison.md, lignes 95–103, ne sont pas recomptables ici. |
| O503 | — | 6 | Catalogue ReAct, 30 répétitions demandées. Rapport vert, observations détaillées absentes. Voir Relecture-503. |
| O505 | DGO / 3 / 10 / 8 / 24 | 6 | Code et documents, trois questions. Croisement placement et architecture avec rotation. |
| O506 | DGO / 3 / 10 / 8 / 24 | 6 | Pression documentaire et code. Omission ou deux positions, rang stable ou lexical. |
| O507 | DGO / 3 / 12 / 8 / 24 | 6 | Sujets variables. Chaque famille revient selon repetition_family. Invariance des entrées entre répétitions non acquise. |
| O508 | — | — | Trois suites sans fournisseur, normalisation, contrat de construction et harnais déclaratifs. Sorties des unités seules. |
| O509 | — | — | Compilation de binaires puis observation des contrats. Douze contrôles sur douze, zéro appel selon harness-summary. |
| O510 | DGO / 8 / 6 / 8 / 64 | 8 | Passage à huit questions par essai et contexte étendu. Omission, historique et dernier utilisateur. |
| O511 | DGO / 8 / 10 / 8 / 64 | 8 | Même arbre de tests que 510, consigne de lecture par référence modifiée dans le SDK. Panel de placements réduit. |
| O514 | DGO / 1 / 10 / 16 / 16 | 8 | Mission autonome code ou documents. Une réponse composée et contrôle des lectures sur cibles multiples. |
| O513 | DGO / 8 / 10 / 8 / 64 | 8 | Trajectoires longues et rang réactif, arrêts de voie. Restreindre aux blocs couverts. |
| O515 | DGO / 1 / 10 / 16 / 16 | 8 | Réparation et clamp, contrôles de contenu, d’édition et de vérification finale. |
| O516 | DGO / 1 / 10 / 16 / 16 | 8 | Navigation documentaire autonome, lecture des sources et réponse composite. |
| O517 | DGO / 1 / 10 / 16 / 16 | 8 | Retour à la réparation, rang cyclique et position avant décision. |
| O518 | DGO / 1 / 3 / 16 / 16 | 8 | Réparations multilingues, politique adaptative et progressive, exécution partielle. |
| O519 | — | 8 | Interruption. Manifeste sans résultat de cellule. Aucun dénominateur de succès. |
| O521 | — | 8 | Refus en phase plan, autorisation non vérifiée. Aucune trajectoire. |
| O522 | DGO / 1 / 2 / 16 / 16 | 8 | Panel multilingue. Omission, objectif adaptatif, classement relationnel. Placement fonction du modèle. |
| O523 | DGO / 1 / 2 / 16 / 16 | 8 | Même SHA que 522, remplacement de la variante relationnelle par coverage. |
| O524 | DGO / 1 / 2 / 16 / 16 | 8 | Handoff et objectif adaptatif face à omission. Sources de projection modifiées. |
| O525 | DGO / 1 / 2 / 16 / 16 | 8 | Ajout de action_silent et coexistence de plusieurs classements. Dispatch et sélection à séparer. |
| O526 | DO / 1 / 2 / 16 / 16 | 8 | Comparaison des conditions de déclenchement du catalogue sur deux voies de modèle. |
| O527 | BDGLO / 1,3,8 / 2 / 8,16 / 16,24,64 | 15 | Mélange de trajectoires, missions et réparations. Séparation obligatoire par cas et nombre de questions. |
| O529 | M / 1 / 1 / 16 / 16 | 5 | MiMo seul, trois réparations, quatre éditeurs et quatre configurations de catalogue, un passage par cellule. |
| O530 | DGOM / 1 / 2 / 16 / 16 | 20 | Sources d’éditeur séparées, contrat Hashline modifié. Répétition supplémentaire spécifique à Hashline. |
| O531 | DGOM / 1 / 3 / 16 / 16 | 20 | Deux éditeurs, deux architectures, effort standard ou budget_aware. Ne pas réduire ce dernier aux seuls rappels. |
| O533 | DGOM / 1 / 2 / 16 / 16 | 20 | ReAct, six variantes d’effort, édition et classement croisés. |
| O534 | DGOM / 1 / 2 / 16 / 16 | 20 | Graphe avant et après. Croisement des indications de budget avec architecture, éditeur et catalogue. |
| O535 | DLOM / 1 / 2 / 24 / 24 | 20 | Réparations longues, plafonds relevés, panel de modèles renouvelé. |
| O536 | DLOM / 1 / 2 / 24 / 24 | 20 | Mission et mission avec rapport, visibilité des commandes. Isoler la variante de consigne. |
| O538 | DLOM / 1 / 2 / 24 / 24 | 20 | Délégation, panel interrompu et invalidation de harnais. Les essais absents ne sont pas des témoins. |
| O537 | DLOM / 1 / 2 / 24 / 24 | 20 | Paires avec ou sans shell d’inspection. Modification de la surface des outils. |
| O539 | DLOM / 1 / 2 / 24 / 24 | 20 | Accès à la délégation en lecture et témoin, mesures des trajectoires enfant. |
| O540 | — | 20 | Exécution arrêtée au reporting. Mesures publiées sous 541, zéro mission additionnelle imputée à la récupération. |
| O541 | DLOM / 1 / 2 / 24 / 24 | reprise | Récupération hors ligne de 540. Effort parent fixé, témoin et trois variantes de délégation. |
| O542 | DLOM / 1 / 2 / 64 / 64 | 20 | Panel resserré, limites allongées et délégation extended. Hausse de score non isolable. |
| O543 | — | 15 | Pool indisponible avant inférence, zéro réservation consignée. |
| O544 | DGLM / 1 / 1 / 24 / 24 | 20 | Click, large panel d’éditeurs, interruption et invalidation. Pas de taux sur le plan. |
| O545 | DGLM / 1 / 1 / 32 / 64 | 15 | Click réduit, verdicts du vérificateur et récupération. Couverture très partielle. |
| O546 | DGLM / 1 / 1 / 32 / 64 | 15 | Click, huit présentations dont ancres intégrées, censure différenciée par voie. |
| O547 | DGLM / 1 / 1 / 32 / 64 | 15 | Click, Exact et compact intégré croisés avec une relance bornée en cas de troncature. |

### Ce que chaque harnais Omnitest mesure

**[C] Trajectoire dirigée.** Dès O505, code ou documents contrôlés, réponses JSON demandées, répétition ou actualisation de la demande et interrogation de la source. Vérification stricte de forme, contenu et citation, achèvement de toutes les étapes, contrôle d’autorité sur les outils. Les variantes longues passent de trois à huit questions. Les champs récupérables représentent un autre lecteur de la même sortie. Les temps et tokens sont cumulatifs par essai. Un bon score ne prouve pas une navigation autonome hors de ces fixtures.

**[C] Mission autonome.** Une consigne porte plusieurs cibles. Le consommateur compare les valeurs et citations attendues et, lorsque le contrat du cas l’impose, les lectures effectives vérifiées. Voir N95, `catalogue_worker.nim`, lignes 219–325, et le cas de navigation en N111. Une seule question peut demander plusieurs actions. O527 doit être séparée par `case_id`, `question_count` et plafonds.

**[C] Réparation.** Le banc prépare une fixture de code, isole les fichiers modifiables, attend des éditions vérifiées et une vérification finale postérieure à la dernière édition, puis contrôle le résultat caché et le digest lorsque spécifié. La sortie normale et l’autorité sont requises. Voir N65, `catalogue_repair_worker.nim`, lignes 212–229, N231 lignes 221–238 et les variantes indiquées par `lignes_code`. Les versions avec shell ou délégation élargissent les actions autorisées. Le score ne mesure ni le style du correctif ni la capacité à traiter un dépôt arbitraire.

**[C] Click.** Travail ReAct sur tâches identifiées, commandes publiques fixées et contrôle caché. La séparation d’Exact, Patch et Hashline change aussi le schéma et les outils visibles. Les variantes compactes et intégrées modifient la présentation des ancres. Le vérificateur doit pouvoir examiner un changement effectif, avec éditions attestées, vérification postérieure, exécution achevée et autorité valide. Voir N79, `click_worker.nim`, lignes 96–105 et N80, lignes 107–137, et les `click_oracle.py` associés. Un échec du processus vérificateur et un refus du correctif ont des origines distinctes.

### Traçabilité des versions et des projections

**[C]** Les intervalles sont inclusifs. Le hash court de chaque arbre correspond au `git_object` de N pour `tests/campaigns` et `scripts/qa`. Les chemins complets, la carte, le fichier `.omnitest.json`, les emplacements du code et les listes de fichiers modifiés sont dans le JSON. La variation entre deux publications peut inclure des sources pour des configurations non utilisées. Elle ne suffit pas à démontrer leur activation.

| [C] Carte | Arbres tests / scripts | Fichiers Δ tests / scripts / SDK | M | Cfg | D | F | G / S / Δ |
| --- | --- | --- | --- | --- | --- | --- | --- |
| O501 | 3c3370ed / 77476947 | — | 1 | — | — | — | — |
| O502 | 3c3370ed / e322fc8e | 0 / 5 / 0 | 2 | — | — | — | — |
| O503 | 0bdd7095 / e4c57886 | 1 / 1 / 0 | 3 | — | — | — | — |
| O505 | aa26e51e / d325d593 | 3 / 4 / 14 | 4-5 | 1-900 | 1-900 | 1 | — |
| O506 | c804c7c5 / bd88bb1a | 2 / 5 / 7 | 6-8 | 901-1500 | 901-1500 | 2 | — |
| O507 | 56a96f23 / 6156f796 | 2 / 5 / 0 | 9-10 | 1501-2220 | 1501-2220 | 3 | — |
| O508 | 03cba25f / a0d7891a | 3 / 3 / 24 |  | — | — | — | — |
| O509 | 03cba25f / a0d7891a | 0 / 0 / 0 | 11-12 | — | — | — | — |
| O510 | 63cc4c0d / 9b1054dc | 2 / 5 / 0 | 13-14 | 2221-2580 | 2221-2580 | 4 | — |
| O511 | 63cc4c0d / d2bd0d0b | 0 / 2 / 9 | 15-17 | 2581-2940 | 2581-2940 | 5 | — |
| O514 | fbbb4799 / 62ec8164 | 2 / 7 / 7 | 18-20 | 2941-3300 | 2941-3300 | 6 | — |
| O513 | c4c01b8a / 8df21d40 | 2 / 5 / 6 | 21-23 | 3301-3780 | 3301-3780 | 7 | — |
| O515 | 0e58a9ee / cdcc3645 | 3 / 7 / 8 | 24-26 | 3781-4140 | 3781-4140 | 8 | — |
| O516 | 8cf72fe8 / e7e9f0a9 | 2 / 7 / 5 | 27-30 | 4141-4410 | 4141-4410 | 9 | — |
| O517 | 5c405539 / 641fa427 | 2 / 5 / 20 | 31-35 | 4411-5010 | 4411-5010 | 10 | — |
| O518 | 88a4611b / b96fb861 | 4 / 11 / 17 | 36-41 | 5011-5604 | 5011-5604 | 11 | — |
| O519 | 88a4611b / b96fb861 | 0 / 0 / 0 |  | — | — | — | — |
| O521 | 88a4611b / 2320fb9c | 0 / 6 / 0 | 42 | — | — | — | — |
| O522 | 73397332 / 1a013a86 | 2 / 5 / 3 | 43-48 | 5605-6000 | 5605-6000 | 12 | — |
| O523 | 73397332 / 1a013a86 | 0 / 0 / 0 | 49-54 | 6001-6396 | 6001-6396 | 13 | — |
| O524 | 9cf09d0d / 1860ca93 | 1 / 4 / 3 | 55-60 | 6397-6792 | 6397-6792 | 14 | — |
| O525 | 60cef571 / 7a6b2cbb | 1 / 4 / 7 | 61-66 | 6793-7452 | 6793-7452 | 15 | — |
| O526 | c5c02d99 / 450b6337 | 2 / 6 / 7 | 67-73 | 7453-7892 | 7453-7892 | 16 | — |
| O527 | c5c02d99 / b39c98a4 | 0 / 6 / 0 | 74-82 | 7893-9092 | 7893-9092 | 17 | — |
| O529 | 9593efef / cb7fc7d2 | 3 / 9 / 7 | 83-91 | 9093-9236 | 9093-9236 | 18 | — |
| O530 | 8419fd04 / 52a28546 | 63 / 10 / 3 | 92-101 | 9237-10136 | 9237-10136 | 19 | — |
| O531 | ed6f9ee5 / e8e492db | 16 / 9 / 0 | 102-111 | 10137-11000 | 10137-11000 | 20 | — |
| O533 | 3db0b280 / 5e77df07 | 28 / 5 / 2 | 112-121 | 11001-12152 | 11001-12152 | 21 | — |
| O534 | 06a90478 / 8630d507 | 35 / 8 / 23 | 122-132 | 12153-13176 | 12153-13176 | 22 | 1-8 / 1-1024 / 1 |
| O535 | fb09db44 / 3527315f | 3 / 8 / 0 | 133-142 | 13177-13752 | 13177-13752 | 23 | 9-16 / 1025-1600 / 2 |
| O536 | 9910ccbc / af2161ec | 1 / 4 / 3 | 143-152 | 13753-14264 | 13753-14264 | 24 | 17-24 / 1601-2112 / 3 |
| O538 | 07b68e1b / bf395eb5 | 37 / 7 / 4 | 153-163 | 14265-14776 | 14265-14464 | 25 | 25-40 / 2113-2312 / 4 |
| O537 | 38a364ac / 1b652ec1 | 21 / 7 / 2 | 164-173 | 14777-15288 | 14465-14976 | 26 | 41-56 / 2313-2824 / 5 |
| O539 | 4a19acff / 1eda75ab | 22 / 10 / 2 | 174-183 | 15289-15800 | 14977-15488 | 27 | 57-72 / 2825-3336 / 6 |
| O540 | b2cde609 / ed8302e8 | 37 / 5 / 5 | 184 | — | — | — | — |
| O541 | b2cde609 / 3b599161 | 0 / 3 / 0 | 185-195 | 15801-16312 | 15489-16000 | 28 | 73-80 / 3337-3848 / 7 |
| O542 | c1889bab / 383239df | 21 / 6 / 1 | 196-205 | 16313-16408 | 16001-16096 | 29 | 81-82 / 3849-3944 / 8 |
| O543 | a4c8e2a6 / a5046816 | 31 / 9 / 4 | 206 | — | — | — | — |
| O544 | a7ecfe8f / dd0211ca | 14 / 9 / 7 | 207-217 | 16409-16984 | 16097-16147 | 30 | 83-88 / 3945-3995 / 9 |
| O545 | 310c4eea / 7e875b20 | 3 / 4 / 3 | 218-228 | 16985-17128 | 16148-16193 | 31 | 89-94 / 3996-4041 / 10 |
| O546 | 0919a08f / bff170eb | 12 / 4 / 4 | 229-239 | 17129-17256 | 16194-16321 | 32 | 95-100 / 4042-4169 / 11 |
| O547 | 7b47b88e / cdc8edac | 5 / 3 / 3 | 240-250 | 17257-17304 | 16322-16369 | 33 | 101-102 / 4170-4217 / 12 |

**[C]** Les snapshots ont été recoupés par `trial_id`, puis par clé de graphe dans le fichier de structures. Parmi les 4 165 paires non vides, aucune différence avant/après des listes de références. Les 52 autres n’ont pas de paire exploitable. Les différences Δ sont donc interconfigurations dans les observations comparables. `present:false` est une absence dans le graphe observé. Les identifiants bruts de nœuds et arêtes n’ont pas été assimilés entre versions. Un graphe stable n’exclut ni décisions différentes, ni états internes invisibles.

**[C] Écarts entre deux canaux originaux.** Sur les 16 369 lignes de trajectoires, les valeurs de compte de POST diffèrent de la cellule sur 289 lignes dont 43 décisions binaires. Les tokens d’entrée et de sortie diffèrent sur les mêmes 50 lignes non évaluées, où la trajectoire n’a pas la valeur. Le montant comptabilisé est absent de la métrique de trajectoire et présent dans la cellule sur 4 578 lignes. Les étiquettes officielles nulles face à `quality_pass=false` concernent les 24 blocages d’O546 et un indéterminé d’O547. Les plages d’indices exactes sont dans `mesures.divergences`. Ces écarts de métrique entre fichiers d’origine sont à distinguer d’une faute de projection de l’index. Un zéro, une valeur inconnue et une observation non applicable restent trois états distincts.

## 7. Périmètres de conclusion et instrumentation minimale

**[J]** Les cellules T1 évaluables de catalogue permettent des comparaisons locales et l’examen de mécanismes. Les captures V3 permettent aussi d’expliquer un contrôle en échec. Les traces API et LUNA montrent un parcours, sans contrefactuel. CTX permet de comparer des politiques de composition sous réserve des blocages. SELF permet surtout d’examiner l’admission par voie. D3, V1 et V2 documentent un contrat, avec des compteurs dont la granularité varie. Les relectures et les campagnes de calibration ne produisent pas de répétitions indépendantes. TEN et les qualifications T3 décrivent leurs oracles et leurs résultats consignés, sans identification causale d’une aptitude de modèle.

**[J]** O501, O502, O503, O519, O521 et O543 ne permettent aucune estimation vérifiable de la réussite des missions à partir des publications R. O508 et O509 ne mesurent que des contrôles hors ligne. O540 n’est lisible qu’avec O541. O538, O544 et O545 sont particulièrement exposées à l’arrêt précoce. Toute comparaison repose sur la zone effectivement couverte. Les citations de résultats anciens sous `Relecture-*` restent des chiffres rapportés lorsque les prédictions historiques ne sont pas archivées. Aucune interpolation vers O548.

### Schéma proposé, sans implémentation

| [J] Objet minimal | Champs à conserver | Contrôle rendu possible |
|---|---|---|
| Protocole gelé | campagne, bras, bloc, cas, famille, SHA du plan, du SDK, des sources de harnais, du binaire, du collecteur et de l’oracle, empreintes des instructions et des entrées | Vérifier qu’un seul traitement change et dater séparément une récupération |
| Essai | identifiant stable, parent, tentative, répétition, rang prévu, ordre d’admission, heures UTC de début et fin, hôte, voie, concurrence instantanée, raison d’arrêt | Séparer absence, refus, interruption, censure et dérive temporelle |
| Appel | essai, étape, parent ou enfant, ID physique, fournisseur, modèle demandé et retourné, version ou digest, mode réel/simulé, température, seed si disponible, streaming et retry | Dédupliquer les requêtes et isoler la sélection de modèle |
| Montage | réglages déclarés et effectifs, outils et schémas, graphe avant/après, autorité, état initial de session et mémoire, plafonds de pas, outils, temps, contexte, sortie et budget | Distinguer outil proposé, admis, appelé et vérifié |
| Usage | entrée, sortie, cache lu/écrit, raisonnement, estimation et version, fenêtre, octets échangés, compactage, coût réservé/réglé et devise, indicateur de complétude par appel | Rapprocher somme physique, vue agent et vue campagne sans addition parent/enfant |
| Verdict et provenance | assertions élémentaires, motif terminal, achèvement, autorité, effet observé, contrôle caché, statut strict et récupérable séparés, chemin et empreinte de trace expurgée, version du masquage, intégrité, manifeste et lien à la publication source | Retrouver l’origine d’un désaccord sans relancer le banc |

**[J]** Publier également les lignes non exécutées avec motif, et distinguer explicitement valeur manquante, non applicable et zéro. Consigner le contrôle de lisibilité après masquage, sans conserver de valeur sensible dans les projections. Une récupération doit référencer l’identifiant initial et indiquer son propre nombre de nouveaux appels. La décision sur une instrumentation, une nouvelle campagne, une version ou une fusion relève de Quentin.
