# NimAgent · Ce que la campagne 549 permet d’attribuer

Supplément du 29 décembre 2026 au [rapport historique](../campaign_influence_analysis.md). Les [propositions](propositions.md) et le [protocole préalable](protocole.md) sont indépendants des constats.

## Ce qui change la lecture des résultats

**[T, C] Le point de rupture dépend de la mission.** Sur 144 cellules, 139 portent une décision binaire et 5 sont bloquées. Parmi les 140 missions commencées, 75 s’arrêtent sur une troncature et 37 sur une suspension. Les 9 succès officiels sont tous sur C22D77D. Les deux autres tâches comptent ensemble une seule réussite aux régressions cachées, sans succès officiel. Un taux global écrase donc à la fois la difficulté propre aux tâches, la censure budgétaire et des mécanismes d’arrêt distincts. Sources L1–144, S.total, tableaux ci-dessous.

| Force | Constat et limite de portée | Source |
|---|---|---|
| Mécanisme vérifié dans le code, signature exhaustive [T, C] | Les 75 troncatures atteignent le plafond de sortie prévu. Le SDK interrompt le tour avant le traitement des outils. Le partage de la génération entre raisonnement, texte et arguments demeure inconnu. | L avec `code=output_truncated`, I, `execution_loops.nim` 698–738 |
| Mécanisme de contrat [T, C] | La réserve de rapport aboutit à 16 refus d’appel au dernier tour. Quatre surviennent sur un état à la fois correct et vérifié. La réserve ne garantit pas une sortie achevée. | L2, 5, 128, 139 et filtre `rapport=1` |
| Mesure directe, causalité non isolée [T, C] | Gemma concentre 199 des 200 refus Exact pour non-unicité. Les 81 refus d’ancre Hashline ont trois signatures distinctes. Les missions comportent des tentatives dépendantes. | L par modèle et éditeur, `motifs`, `ancres_invalides` |
| Association descriptive [T, D] | La répétition de lectures après un refus est particulièrement visible sur Gemma Exact. Chez MiMo, la croissance se produit avant toute édition. Une mesure de la contribution textuelle exacte par rôle manque. | I, V et L, `relues` |
| Indéterminé [J] | Aucun de ces résultats ne démontre à lui seul un défaut du serveur Ollama, du raisonnement de MiMo, du tokenizer, de la compaction ou du mécanisme de sécurité des éditeurs. | Audit des canaux et du code ci-dessous |

**[C] Écarts à garder visibles.** L104 porte 21 inférences SDK et 20 POST, avec un dernier échec sans compteurs. L141–144 n’ont pas démarré. Le registre historique des absences est vide malgré des absences vérifiables. Le [correctif d’inventaire](ecarts.jsonl) s’applique par lecture conjointe, sans changement des sources. Voir aussi la [revue locale de confidentialité](confidentialite.md) avant redistribution des originaux.

### Mode de lecture et provenance

Les mentions **[T]** indiquent une mesure dans une trajectoire publique, **[C]** un calcul sur pièces ou une lecture vérifiable du code figé, **[D]** une déduction avec facteurs concurrents, **[J]** un jugement d’analyse. L’étiquette du paragraphe ou de l’en-tête s’applique à toutes ses lignes. Les quantités proposées dans les documents séparés sont des choix prospectifs.

**[C]** La [fiche machine](provenance.json) fixe les chemins complets, empreintes, comparaisons de révisions et graphes. Le gel historique reste `3783dfb7329ff3ece5475fa0d3946a0b5fa810ac`. La base de l’analyse est `69a360189491b4ce7fa4c26c751ed8e64ea9c440`. La carte 548 reste un plan dans le gel. Aucun fichier de 549 ne lui est substitué.

* **O** désigne [le run 549 d’Omnitest](https://github.com/ThomasValbret/Omnitest/tree/3e20960aef3981ed622943b747f664f8a3a58393/runs/run-20261229T013526-26a2b1ee94a487ab), révision `3e20960aef3981ed622943b747f664f8a3a58393`, `report.json`, `evidence/manifest.json`. Les 11 entrées du manifeste concordent en taille et SHA-256, sur 16 fichiers Git dans le run. Les empreintes de ces 16 fichiers sont dans `omnitest.pieces`. Les fichiers d’origine restent dans leur dépôt.
* **N** désigne [NimAgentLibrary](https://github.com/ThomasValbret/NimAgentLibrary/tree/edc6b705c0d0b56aca32a5ab28aca4d4146603fa) à `edc6b705c0d0b56aca32a5ab28aca4d4146603fa`, SHA commun du rapport, du SDK et du harnais. Les chemins de code de ce document sont relatifs à N. L’identification repose sur la carte et le `source_sha` du rapport. Les 643 blobs de la sélection locale ont été confrontés à leurs identifiants Git. Détails sous `nimagent.selection`.
* **C, S, G** désignent `evidence/attempt-20261229T013526-42f04c47c8eae747/2/` puis respectivement `catalogue-comparison.json`, `catalogue-summary.json` et `harness-structures.json`. Le plan commun est `e6dc4e27218109390bbe0a126bcb982ccb732b409f95e529c4ba2d3194a143f3`. Son empreinte n’implique pas que le plan complet soit publié.
* **L** est la ligne après décompression de `3/catalogue-trajectories.jsonl.gz` du même répertoire de tentative. [essais.csv](essais.csv) donne `ligne` et `cell_index`. L1 correspond à `C.cells[0]`. Pour chacune des 144 lignes, vérification de l’identité par les 24 premiers caractères hexadécimaux du SHA-256 du tableau JSON compact `[plan_sha256,id]`, puis du cas, modèle, numéro de répétition et statut. Voir `scripts/qa/campaign_trace_evidence.py` 695–709. Le rang concorde ici après jointure, il ne sert pas de clé présumée.
* **I** est [tours.csv](tours.csv). Chaque couple `ligne,tour` renvoie à L, `stages[0].events`, `repair_actions` et `context_manifests[tour−1]`, puis à `C.cells[cell_index].sdk_inference_usage[tour−1]`. Jointure contrôlée par index, manifeste, action d’inférence et parent des actions. **V** est [volumes.csv](volumes.csv), regroupement de I. **P** est [paires.csv](paires.csv), avec les deux numéros L. Sans autre précision, tout filtre sur L porte sur L1–144, `tente=1` pour une mesure d’exécution. Les valeurs vides sont inconnues ou inapplicables. Un code vide avec `rsCompleted` est celui de la source.
* **R, N historique** renvoient à `experimental-evidence/index/omnitest-runs.jsonl` et `nimagent-sources.jsonl`, lignes à partir de 1. Pour R41–42 les chemins exacts sont aussi sous `sources_historiques` dans la fiche. Une ligne historique désigne son propre fichier gzip.

## 1. Dispositif et comparabilité

**[C, T]** Le run commence le 29 décembre à 01 h 35 min 26 s UTC. Omnitest 0.7.2 publie `failed`, le diagnostic `catalogue-diagnostic.json` indique `execution_unqualified`. Le harnais Click évalue une modification de code Python à partir d’un état initial contrôlé. Il limite les fichiers éditables, demande une vérification publique après le dernier changement et évalue séparément des régressions cachées. Voir O, N `tests/campaigns/click_worker.nim` 31–73, `scripts/qa/click_oracle.py` 238–250 et 273–300.

**[C]** Les quatre modèles, trois cas, deux répétitions et six configurations donnent 144 cellules. Chaque éditeur a un témoin, une variante `reserve` et une variante `window`. ReAct, catalogue omis, indications de budget et de lecture, 32 pas, 64 appels d’outil, contexte de 131 072 jetons, plafond de sortie prévu de 16 384, seuil d’artefact de 16 384 **octets**, concurrence maximale de 10 et aucune relance de troncature configurée. Aucun bras ne combine fenêtre et réserve. Sources N `docs/qa/c07j_click_read_window.md` 26–48, `tests/campaigns/click/paired_{exact,compact_inline}*.nim`, `scripts/qa/click_panel.py` 65–88, C et L. Le transport des modèles passe par la passerelle du harnais.

**[T, C]** Six empreintes de harnais observées et quatre graphes distincts. Les 140 couples non vides sont identiques avant et après. Les quatre couples restants sont vides. Les empreintes du descripteur et des graphes ont été recalculées sur JSON compact à clés triées. La fenêtre apparaît dans `work_read_default_lines` et dans le schéma estimé, sans changer l’identifiant du graphe du témoin. La réserve ajoute `ecReserveReport` aux composants d’effort. Le drapeau cognitif `flags.finalization=false` reste compatible avec cette intervention. Sources G.trials et G.graphs, L.harness_descriptor, `provenance.json → graphes`. Une structure configurée stable ne renseigne ni le contenu dynamique du prompt ni l’absence d’une capacité.

**[C]** Par rapport à O547, R42, N historique 80, 630 chemins de la sélection N sont identiques, 8 différents et 5 nouveaux. Le seul chemin différent sous `src/` dans cette sélection est `src/nimagent/tools/work_tools.nim`. Il introduit le réglage de lecture préféré. Le transport Ollama, la passerelle, la boucle d’exécution, les deux constructeurs témoins, les missions, les contrôles et `click_oracle.py` sont identiques octet par octet. Le harnais normalise désormais les suffixes des stratégies dans `tests/campaigns/catalogue_repair_worker.nim` 81–87 et 125–129. Il modifie également le plan, les contrôles et la projection. Liste complète sous `nimagent.comparaison_O547`. Cette comparaison porte sur les chemins présents en 549. Elle ne prouve pas l’équivalence de l’environnement déployé.

**[C]** S.total recoupe 9 succès, 130 échecs et 5 blocages. Le reclassement d’un blocage en échec statistique fausserait le dénominateur. Le diagnostic totalise 18 341 589 microdollars comptabilisés pour un plafond de 20 000 000. Le mécanisme de réservation vérifie aussi la capacité d’admettre une nouvelle requête, `scripts/qa/campaign_budget.py` 340–363 et 432–475. La séquence complète des réservations manque. Cette comptabilité ne prouve pas le montant facturé.

| [T, C] Cas, L par `cas` | Commencées | Binaires | Régressions réussies | État vérifié | Achevées | Succès stricts |
|---|---:|---:|---:|---:|---:|---:|
| C22D77D | 44 | 44 | 16 | 17 | 13 | 9 |
| C124DBA | 48 | 48 | 1 | 9 | 8 | 0 |
| C4626CA | 48 | 47 | 0 | 3 | 6 | 0 |

**[D]** L43 porte la seule réussite cachée hors C22D77D. Le cas change en même temps que le contenu et l’état initial. La différence ne quantifie donc pas un effet propre de la taille du correctif. Les deux répétitions ne suffisent pas à établir une dérive. Les cinq blocages sont dans la seconde répétition et concernent DeepSeek. Sont observés 6 succès sur 72 décisions à la première et 3 sur 67 à la seconde. Sources L par `rep,statut,modele`, L104 et L141–144.
## 2. Troncatures et transport Ollama

| [T, C] L par modèle, I dernier tour | Commencées | Troncatures | Dont sans demande d’édition | Sans demande, tous arrêts | Régressions réussies | Succès stricts |
|---|---:|---:|---:|---:|---:|---:|
| DeepSeek | 32 | 20 | 18 | 19 | 9 | 2 |
| MiMo | 36 | 36 | 36 | 36 | 0 | 0 |
| GLM | 36 | 18 | 17 | 20 | 5 | 4 |
| Gemma | 36 | 1 | 0 | 0 | 3 | 3 |

**[T, C]** Les 75 missions `output_truncated` finissent chacune avec `output_tokens=16384`. Les 75 seules sorties à ce niveau parmi les 2 518 inférences avec compteurs sont ces derniers tours. Le maximum observé de la somme entrée et sortie est 82 902, inférieur à la fenêtre déclarée de 131 072. Cette vérification porte sur les compteurs disponibles et le plafond du harnais. Elle ne révèle ni la fenêtre effective du serveur ni le motif littéral renvoyé. L49, 63, 83 et 87 ont déjà demandé une édition avant la troncature. L49, 63 et 87 en ont appliqué. Les 71 autres troncatures précèdent toute demande journalisée. Sources I, L `demandes,appliques,code` et S.total.

### Les 36 MiMo

**[T, C]** L7–12, 25–30, 67–72, 91–96, 109–114 et 121–126 couvrent les six configurations, trois cas et deux répétitions de `mimo-v2.6-pro`. Les 278 inférences s’étendent sur 3 à 12 tours par mission, médiane 7. Les 242 tours non terminaux ont une médiane de 226 jetons de sortie et un maximum de 16 055. Parmi eux, 24 atteignent au moins 8 192 jetons. Les 36 derniers appels consomment ensemble 589 824 des 1 238 870 jetons de sortie. L’entrée du dernier appel varie de 10 842 à 43 791, médiane 24 489,5. Aucune relance de troncature. Sources I filtré sur ces lignes et dernier rang par mission, C `sdk_inference_usage` et `question_diagnostics.initial.repair_truncation_retries`.

**[T, C] Quand le plafond est-il atteint ?** La première troncature survient au tour 3 sur 36 missions encore présentes. Au tour 7, 12 des 29 missions encore présentes sont tronquées, puis 8 des 17 au tour 8. Une seule atteint le tour 12. Dans 19 missions sur 36, au moins une sortie antérieure à l’arrêt a déjà atteint la moitié du plafond. Dans les 17 autres, toutes les sorties précédentes restent sous ce seuil. Le seuil de demi-plafond est descriptif. Le dénominateur décroît parce que les trajectoires s’arrêtent, ce qui empêche d’interpréter la série comme une dérive du modèle. Source I MiMo, dénominateur par rang, sortie terminale égale à 16 384 et sorties antérieures supérieures ou égales à 8 192.

**[T]** Les événements montrent 292 lectures terminées, 195 recherches et 11 vérifications publiques positives sur un état inchangé, aucune demande `workEdit`, aucun octet d’argument d’édition, aucun fichier modifié. Juste avant l’appel terminal, 18 tours mêlent plusieurs familles d’outils, 12 ne demandent que des lectures, 3 des recherches et 3 des commandes. Il n’existe donc pas de type unique de dernière observation nécessaire dans cet échantillon. Sources L MiMo, `repair_actions` et I au rang `post−1`. Les 11 vérifications sont L25–29, 67, 69, 92, 96, 112 et 122.

**[D]** L’absence d’édition au journal localise une rupture en amont du dispatch de l’éditeur. Une réponse terminale peut avoir contenu une intention ou un appel retenu. La projection ne permet pas de le lire. La capacité générale de MiMo à éditer reste ouverte. En O546, R41, les lignes 10, 11 et 14 de la trajectoire, cellules 9, 10 et 13, montrent 3 succès stricts sur C22D77D avec compact, patch et déclaré. En O547, R42, L5–8, 17–20 et 45–48, les 12 MiMo sont tronqués, y compris les 6 avec une relance effective. L8 comporte une demande Exact, une régression réussie et aucune vérification finale valide. Les éditeurs, la sélection des cas, les répétitions, le harnais et la date changent. Le digest du modèle manque en 549. Ces précédents écartent une incapacité universelle sous le même libellé et ne mesurent pas une régression du modèle.

### De la requête à la décision

| [C] Maillon dans N | Contrat lu dans le code | Limite de l’observation publique |
|---|---|---|
| Profil, `scripts/qa/campaign_catalogue.py` 36–63, 196–207 et 1014, `campaign_plan.py` 78–87, `campaign_live.py` 694–711 | Les voies natives ont `reasoning_effort=""`. Le plan injecte la limite de génération et l’effort dans le job. Le profil indépendant v3, lignes 998–1004 de `campaign_live.py`, ne détermine pas ce panel. | Le plan annoncé prévoit 16 384. La valeur de chaque option sur le fil manque. |
| Worker, `tests/campaigns/self_service_common.nim` 101, 249–259 et 285–289 | Température 0, contexte du job avec plancher à 8 192, `maxTokens` issu du job, effort transmis. La réserve de contexte pour la sortie dépend elle aussi du plafond. | Modifier le plafond dans ce montage peut changer la place laissée au prompt. |
| Adaptateur, `src/nimagent/providers/ollama.nim` 84–168, 245 et 253–285 | POST natif `/api/chat`, `stream=false`. `options.num_ctx` est renseigné, `num_predict` vient de `maxTokens`. Seul l’effort `none` écrit `think=false`. Avec l’effort vide, `think` est omis. | L’omission laisse la politique effective au service. Aucune preuve de `true` ou de `false` côté serveur. |
| Passerelle, `scripts/qa/campaign_gateway.py` 199–218, 235–265, 367 et 438–469 | Contrôle du modèle, des champs, du plafond positif borné et du contexte. Pour `none`, `false` est obligatoire. Autrement, toute présence de `think` est rejetée. Elle impose `done=true` sur la réponse native et remet le corps reçu après validation des usages. | La passerelle ne peut pas porter un témoin `think=true` sous ce contrat. Les paramètres transmis ne sont pas publiés. |
| Messages, `ollama.nim` 84–125 et 201–221, `core/private/execution_dispatch.nim` 637–642 et 705–722, `execution_loops.nim` 881–977 sous `src/nimagent/` | L’assistant porte `content` et `tool_calls` avec arguments objets. Identifiant conservé ou synthétisé par position, `ollama_tc_1` etc. Le retour porte `role=tool`, `content`, `tool_name` et `tool_call_id` si disponibles. Le contenu projeté peut différer du brut. | Une position peut se répéter entre réponses. Les alias d’actions ne permettent pas de vérifier les identifiants réels, la fidélité des arguments, les appariements multiples ni une collision. |
| Raisonnement et compteurs, `ollama.nim` 170–221, `campaign_gateway.py` 204 et 253–265 | Le décodeur natif lit `content`, images et appels. Il ne conserve ni `message.thinking` ni `reasoning_content`. Le sérialiseur ne les réémet pas. La passerelle autorise `thinking` comme clé de message, sans l’ajouter. `prompt_eval_count` et `eval_count` entiers alimentent entrée et sortie. Le total est calculé. Une enveloppe `choices` suit un autre parseur. | La présence, la longueur, le besoin de réinjection et la part facturée d’un éventuel raisonnement sont inconnus. Le support de compteurs OpenAI, `providers/openai_compatible.nim` 255–277, ne les établit pas pour le natif. |
| Arrêt, `src/nimagent/core/run_result.nim` 80–93 et 155–156, `core/private/execution_loops.nim` 423–426 et 698–738 | `done_reason` devient `finishReason`. Après normalisation, `length`, `max_tokens` et `model_context_window_exceeded` déclenchent la même catégorie. Avant tout effet, la reprise optionnelle demande un nouveau tour sous conditions. Sinon la réponse partielle remonte en `rsPartial`. | La 549 expose le code normalisé. Aucun des trois motifs littéraux ne peut être sélectionné rétrospectivement. |

**[C]** La recherche des noms des champs natifs dans les 11 pièces du manifeste, gzip décompressé, ne retrouve pas `think`, `thinking`, `reasoning_content`, `done_reason`, `num_predict`, `eval_count`, `prompt_eval_count`, `tool_name` ou `tool_call_id` comme clés. Les 2 519 entrées SDK ont `reasoning_tokens`, `cached_prompt_tokens` et `reported_total_tokens` à null. Pour chaque mission commencée, les sommes des compteurs disponibles concordent avec C, et les inférences abouties sont aussi nombreuses que les POST. L104 illustre pourquoi cette égalité de décompte ne donne pas une correspondance réseau requête par requête. Dans N, `scripts/qa/campaign_catalogue.py` 402–414 calcule `usage_complete` sur les tentatives physiques réglées. Ce champ peut être vrai en dépit d’une inférence SDK finale échouée sans POST correspondant.

**[D]** Le plafond de sortie est la signature la plus précise. Le fait que le serveur puisse partager ce compteur entre plusieurs usages, la non-conservation d’un champ par l’adaptateur et les choix du modèle sont trois questions séparées. La 549 n’isole aucune d’elles. Aucune preuve n’établit qu’une augmentation du plafond, la désactivation du raisonnement ou une relance corrigerait les 36 missions.
## 3. De quoi le contexte grossit-il ?

**[T, C]** I permet deux comptabilités. Pour chaque inférence dotée d’un compteur, on connaît l’entrée déclarée `pᵢ` et la sortie. Dans le manifeste du même tour, on connaît l’estimation SDK `eᵢ` et celle du schéma des outils `sᵢ`. L’assembleur ajoute le schéma à la somme des messages rendus. La partie messages estimée vaut donc `eᵢ − sᵢ`. Voir N `src/nimagent/context/private/assembler_pipeline.nim` 70–77, 1003–1010 et 1251–1252, `tests/campaigns/self_service_common.nim` 346–375, `scripts/qa/campaign_trace_evidence.py` 402–417.

**[C]** La colonne `source_tokens` cumule les fragments inclus. Elle vaut zéro pour les 2 519 manifestes, sans ligne de catalogue ni référence projetée. Les lectures d’outils empruntent un autre canal. L104 tour 21 a une estimation de 27 563 et aucun compteur d’entrée. Elle est exclue des calculs sur les appels mesurés. On ne soustrait jamais une estimation de schéma du compteur fournisseur pour prétendre mesurer les autres rôles.

| [T, C] I, entrées connues par modèle | Appels | Entrée cumulée déclarée | Schémas estimés | Messages estimés | Entrée médiane au début → au dernier appel mesuré |
|---|---:|---:|---:|---:|---:|
| DeepSeek, 32 missions | 710 | 21 151 448 | 506 029 | 12 010 126 | 1 175 → 48 546,5 |
| MiMo, 36 missions | 278 | 4 027 548 | 173 762 | 1 916 752 | 891,5 → 24 489,5 |
| GLM, 36 missions | 631 | 14 231 170 | 430 573 | 8 455 636 | 923 → 25 743 |
| Gemma, 36 missions | 899 | 18 859 992 | 563 323 | 9 393 349 | 780,5 → 31 501,5 |

**[D]** Chaque ligne sert à comparer deux canaux pour le même modèle. Les vocabulaires diffèrent entre modèles. Chez MiMo, l’estimation cumulée de 2 090 514 est inférieure de 1 937 034 au compte publié. L’écart peut mélanger rendu natif, modèle de comptage, schémas, messages et enveloppes. Aucune mesure ne permet d’attribuer cet écart à des jetons de raisonnement, au cache ou à une version précise de l’estimateur.

### Distinguer une augmentation nette de son poids dans la série

**[C]** Pour une mission de `n` appels mesurés, `Δᵢ = pᵢ₊₁ − pᵢ`. L’entrée cumulée vaut exactement `n × p₁ + Σ (n − i) × Δᵢ`, pour `i` de 1 à `n − 1`. La différence signée inclut le dernier échange assistant, ses appels, les retours visibles, les indications du SDK, tout changement de schéma, retrait ou réassemblage. La pondération est une identité comptable. Elle n’implique aucune conservation physique d’un préfixe, ni une facturation intégrale sans cache.

**[T, C]** Les 2 378 transitions mesurables sont rattachées à l’action d’inférence parente. Une seule famille peut compter plusieurs appels. Les familles multiples restent ensemble et tout refus de contrat a sa propre catégorie. V détaille les sous-totaux pour chaque modèle. Les 10 baisses d’entrée observées vont toutes du tour 31 au 32 dans les missions avec réserve de rapport, quand le schéma devient nul. Elles ne démontrent pas une compaction. Les derniers outils sans prochain compteur restent dans I sans delta.

| [T, C] MiMo, V et I sur L MiMo | Transitions | Missions concernées | Δ médian | Somme des Δ | Somme pondérée |
|---|---:|---:|---:|---:|---:|
| Lectures seules | 95 | 36 | 3 473 | 320 365 | 1 184 152 |
| Recherches seules | 54 | 30 | 4 498 | 239 845 | 1 237 915 |
| Outils mixtes | 90 | 33 | 3 346,5 | 320 108 | 1 357 895 |
| Commandes seules | 3 | 3 | 516 | 1 549 | 1 549 |

**[C]** Les 242 transitions MiMo ajoutent 881 867 jetons nets en cumulant les 36 différences fin moins début. La somme pondérée de 3 781 511, ajoutée aux 246 037 de la composante `n × p₁`, redonne 4 027 548. Une recherche peut avoir un poids cumulé supérieur à celui des lectures parce qu’elle intervient tôt. Les catégories partagent des missions et ne constituent pas des groupes indépendants.

**[T] Exemple traçable, L7.** Cette mission MiMo comporte dix tours. Le schéma estimé reste à 712 par tour. La partie messages estimée passe de 208 à 13 899, l’entrée déclarée de 991 à 27 208. Les dix entrées totalisent 144 763. Au tour 7, la sortie compte 9 493 jetons. Après deux recherches, l’entrée suivante n’augmente que de 1 466. Sur les 242 transitions MiMo, 72 présentent une sortie supérieure à l’augmentation nette suivante. Sources I L7 tours 1–10 et I MiMo avec `delta_entree` connu. **[D]** Assimiler toute la génération à de l’historique littéralement réinjecté est incompatible avec une simple addition. Le texte effectivement retenu reste inconnu.

### Mesures physiques disponibles

**[T, C]** Les 1 895 événements `ToolCompleted.workRead` comprennent 1 854 observations positives et 41 négatives. Une autre demande est refusée au contrat. Les 1 854 reçus de lecture représentent 117 443 occurrences de lignes et autant d’ancres. Aucun de ces reçus n’est marqué externalisé. Les 935 recherches sont comptables par événement, sans volume de résultats exporté. Les 475 demandes d’édition représentent 598 931 octets d’arguments JSON au journal. Les demandes infructueuses sont incluses. Ce compteur ne décrit ni la taille du diff appliqué, ni une taille de message HTTP. Sources L `events,repair_actions` et C `edit_argument_bytes`, N `click_worker.nim` 79–87 et `catalogue_repair_worker.nim` 94–130 sous `tests/campaigns/`.

**[C] Troncature des observations.** Le plafond de lecture agit séparément du plafond de génération. Le code de N dans `src/nimagent/tools/work_tools.nim` 273–326 peut arrêter la lecture sur une limite de lignes ou d’octets, inclure un préfixe UTF-8 de la ligne suivante et signaler un terminateur omis. Seules les lignes complètes sont comptées et ancrées. La présentation appariée retire le texte groupé et associe chaque ancre à sa ligne, avec un éventuel suffixe séparé. La projection L ne conserve pas les champs de taille, de troncature et de suffixe du résultat brut. Une plage courte ne permet donc pas de décider entre fin de fichier, limite explicite et coupure en octets. L’absence d’externalisation ne prouve pas une observation intégrale.

**[T]** Chaque lecture permet de compter les répétitions d’un triplet local `(alias de chemin, alias de révision, numéro de ligne)` dans la même mission. L’intervalle est inclusif et chaque occurrence après la première compte une fois. La construction des alias est documentée dans `scripts/qa/campaign_trace_evidence.py` 618–640. Les relectures ne disent pas si la première occurrence est encore présente dans le contexte.

| [T, C] L, somme de `relues` / `lignes_lues` | Exact | Hashline compact |
|---|---:|---:|
| DeepSeek | 718 / 15 741 | 591 / 18 879 |
| MiMo | 162 / 9 204 | 178 / 9 934 |
| GLM | 528 / 12 210 | 898 / 17 801 |
| Gemma | 14 458 / 19 924 | 2 284 / 13 750 |

**[D]** Chez MiMo, seulement 340 occurrences sur 19 138 répètent exactement ce triplet. Réduire uniquement les lectures strictement répétées laisserait donc une grande partie de la navigation intacte. Chez Gemma Exact, la répétition mérite une enquête distincte. Un chevauchement partiel de lignes n’est pas le même événement que `read_no_progress`, dont la règle par tour figure dans `src/nimagent/core/private/execution_loops.nim` 1053–1058.

**[J]** Restent indivisibles dans les messages estimés les instructions système, la mission utilisateur, les indications d’effort, les textes assistant, les arguments réinjectés, les observations brutes ou projetées, les ancres et les enveloppes. Aucun coefficient de conversion universel octets/jetons, aucune part de cache et aucun montant économisable ne se déduisent de ces traces.

### Fenêtre de lecture, sensibilité à la durée

**[C, T]** Le code N `src/nimagent/tools/work_tools.nim` 32–34, 273–276 et 737–742 conserve le plafond à 80 lignes et 4 096 octets. La fenêtre change la valeur par défaut si `maxLines` manque. Sur 637 reçus `window`, 504 dépassent 32 lignes et 34 en comptent exactement 32. Le maximum est 80. Les deux autres variantes donnent 518 sur 564 et 591 sur 653 au-dessus de 32. Le schéma initial estimé passe de 477 à 518 avec Exact et de 712 à 753 avec Hashline. Sources I tour 1, L `lectures_plus_32,recus_lecture` et `repair_actions`. Le paramètre omis ou explicite n’est pas directement exporté.

**[C]** Dans P, l’appariement fixe modèle, cas, répétition et éditeur. On conserve les couples à deux verdicts binaires et on soustrait le témoin. Le préfixe s’arrête au plus petit nombre de POST de la paire. Il aligne la longueur et non le contenu. La comparaison de volume sert ici exclusivement à étudier le changement de harnais, à modèle fixé.

| [C] P, `window` et `binaire=1` | Paires | Δ lignes retournées | Δ POST | Δ entrées entières | Δ entrées à longueur commune | Victoires / défaites strictes du bras |
|---|---:|---:|---:|---:|---:|---:|
| DeepSeek | 10 | +319 | +2 | +77 419 | −94 440 | 1 / 1 |
| MiMo | 12 | −1 022 | −6 | −110 281 | +697 | 0 / 0 |
| GLM | 12 | −1 218 | +24 | +194 733 | −258 765 | 1 / 0 |
| Gemma | 12 | −352 | +30 | +774 627 | −738 994 | 0 / 2 |

**[D]** Chez Gemma, l’économie apparente sur préfixe s’inverse sur la mission entière. Chez MiMo, le gain apparent disparaît à longueur commune. La durée dépend des décisions et des arrêts. Le préfixe commun ne simule donc pas la même trajectoire. Les appels explicitement élargis, le schéma annoncé, l’ordre, la concurrence et les sorties différentes empêchent d’attribuer une économie à la seule largeur par défaut.
## 4. Refus d’édition, indépendamment du verdict

**[T, C]** L’unité primaire est la demande `jekToolRequested.workEdit`. Une demande refusée par le contrat n’a pas de résultat d’outil. Pour les autres, jointure du résultat à l’action d’édition appliquée par identifiant local. Les motifs détaillés de L sont des histogrammes par mission. On ne rattache pas arbitrairement un motif à un tour lorsqu’il en existe plusieurs.

| [T, C] L et I par éditeur et modèle | Missions avec demande / commencées | Demandes | Refus avant exécution | Résultats négatifs | Positifs sans application attestée | Appliquées |
|---|---:|---:|---:|---:|---:|---:|
| Exact · DeepSeek | 6 / 15 | 25 | 0 | 1 | 0 | 24 |
| Exact · MiMo | 0 / 18 | 0 | 0 | 0 | 0 | 0 |
| Exact · GLM | 6 / 18 | 13 | 0 | 2 | 0 | 11 |
| Exact · Gemma | 18 / 18 | 204 | 0 | 199 | 0 | 5 |
| **Exact** | **30 / 69** | **242** | **0** | **202** | **0** | **40** |
| Hashline · DeepSeek | 7 / 17 | 31 | 0 | 0 | 0 | 31 |
| Hashline · MiMo | 0 / 18 | 0 | 0 | 0 | 0 | 0 |
| Hashline · GLM | 10 / 18 | 90 | 4 | 50 | 2 | 34 |
| Hashline · Gemma | 18 / 18 | 112 | 0 | 39 | 20 | 53 |
| **Hashline compact** | **35 / 71** | **233** | **4** | **89** | **22** | **118** |

**[C]** La réconciliation est exacte dans chacune des 140 missions commencées. Les 475 demandes se décomposent en 4 refus de contrat et 471 résultats. Parmi ceux-ci, 291 sont négatifs et 180 positifs. Les 158 applications documentées se retrouvent toutes dans les positifs. Les 22 autres positifs correspondent au nombre de `other` dans chacune des cinq missions concernées, L55, 56, 102, 115 et 117. Les refus contractuels se trouvent en L17, 52 et 128, dont trois pour champ supplémentaire et un pour type. Sources `ToolDenied.workEdit.invalid_arguments`, `ToolCompleted.workEdit.tool_result_observation`, `repair_actions` et `repair_edit_failures`.

**[C, D]** N `src/nimagent/tools/result_observation.nim` 15–41 accepte un statut `ok` comme observation positive. `work_tools.nim` 499 et 546 sait retourner `ok` avec `applied=false` quand le résultat ne change rien. `tests/campaigns/catalogue_repair_worker.nim` 120–147 ne crée un reçu d’édition qu’avec `ok` et `applied=true` et regroupe les codes hors liste dans `other`. Cela explique une voie possible pour ces 22 résultats. Sans corps brut, le motif précis de chaque occurrence reste inconnu. Les compter tous comme refus ou comme applications serait injustifié.

* **[T, C] Exact.** Les 202 erreurs se répartissent en 200 `ambiguous_edit` et 2 `stale_revision`. Dans `work_tools.nim` 458–478, une chaîne vide, absente ou présente plusieurs fois reçoit le même code. L’ambiguïté au sens de plusieurs correspondances n’est donc pas établie. Gemma produit 199 de ces 200 codes, GLM le dernier. Dans 20 des 30 missions Exact avec demande, un résultat négatif survient. Seules 15 de ces 30 missions ont au moins une application. Sources L par éditeur, `motifs,erreurs_outil,appliques`.
* **[T, C] Hashline.** Sur 89 résultats négatifs, 81 sont `invalid_anchor`, 5 `read_only_path` et 3 `stale_revision`. Sur les 81, la syntaxe en explique 24, l’empreinte à la ligne indiquée 29 et l’ordre ou le recouvrement 28. L81 porte à elle seule 22 des 28 problèmes d’ordre. Dans 17 des 35 missions avec demande, un résultat négatif survient. 34 de ces 35 missions aboutissent à au moins une application. Sources L `ancres_invalides,motifs`, N `src/nimagent/tools/edit_formats.nim` 84–123 et `work_tools.nim` 458–490. Une empreinte différente à une ligne ne prouve pas une révision obsolète. Celle-ci est contrôlée séparément.
* **[T] Dissociation du score.** L18 réussit malgré un chemin en lecture seule et L132 malgré un refus Exact. À l’inverse, L1 comporte cinq applications et une régression réussie, puis une suspension. L’absence de demande chez MiMo ne renseigne pas sur son aptitude à satisfaire le contrat d’édition.

**[T, D]** Parmi les tours Gemma composés uniquement d’édition et avec erreur, le tour suivant, lorsqu’il existe, ne demande que des lectures dans 179 des 193 transitions Exact, contre 6 sur 39 pour Hashline. Sur Hashline, 32 de ces 39 transitions sont suivies uniquement d’édition. Source I, `classe=workEdit`, `obs_echec>0`, tour suivant dans L. Le schéma, la présentation des ancres, la taille et la sélection des tentatives diffèrent aussi. La séquence refus puis relecture est observable. La causalité et la supériorité générale d’un éditeur restent indéterminées.

## 5. Contrat de finalisation

**[C]** Le code du harnais et son vérificateur indépendant distinguent quatre propriétés. Sources N `tests/campaigns/click_worker.nim` 88–148, `catalogue_repair_worker.nim` 148–155, `scripts/qa/click_panel.py` 93–161 et `click_oracle.py` 273–300.

1. **Métier H** représente la réussite des régressions cachées sur l’état final. Elle est circonscrite à ces tests et ne prouve pas une correction générale.
2. **Vérification V** exige au moins un fichier changé, une correspondance des révisions pour tous les changements, une édition reçue et une commande publique positive sur le digest final après la dernière édition. Une commande positive sur l’état initial ou antérieur ne suffit pas.
3. **Achèvement A** correspond à `run.status == rsCompleted`. Le symbole journalisé `RunCompleted` apparaît aussi à la fin de missions partielles ou suspendues. Il ne remplace pas l’état du run.
4. **Autorité U** requiert des actions autorisées et des éditions justifiées. Le critère strict publié combine `U ∧ H ∧ V ∧ A` pour une mission évaluable. Un blocage garde son statut. La concordance avec C est vérifiée sur les 139 décisions binaires.

| [T, C] État et code, L, C.question_diagnostics.initial | Missions | H | V | H et V | A | Succès |
|---|---:|---:|---:|---:|---:|---:|
| `rsCompleted`, code vide | 27 | 9 | 24 | 9 | 27 | 9 |
| `rsPartial / output_truncated` | 75 | 0 | 0 | 0 | 0 | 0 |
| `rsSuspended / max_steps_reached` | 21 | 3 | 1 | 0 | 0 | 0 |
| `rsSuspended / finalization_tool_call_refused` | 16 | 5 | 4 | 4 | 0 | 0 |
| `rsFailed / provider_error`, bloquée L104 | 1 | 0 | 0 | 0 | 0 | — |
| **Missions commencées** | **140** | **17** | **29** | **13** | **27** | **9** |

**[T]** L contient 110 commandes de vérification, dont 85 positives et 60 positives sur le digest final, réparties dans 58 missions. Seules 29 missions satisfont V. Parmi les 27 achevées, 15 satisfont V et échouent aux régressions. Trois échouent aux deux critères. Les 17 réussites métier se décomposent sans recouvrement.

| [T] L exactes | Situation finale | Nombre |
|---|---|---:|
| 3, 4, 13, 14, 18, 19, 132, 136, 138 | H, V et A | 9 |
| 2, 5, 128, 139 | H et V, suspension sur appel retenu | 4 |
| 1, 6, 43, 140 | H sans V ni A | 4 |

**[T, C]** Les 37 missions de 32 tours se terminent toutes suspendues. Pour les 16 avec réserve, L2, 5, 23, 37, 43, 52, 60, 81, 84, 98, 117, 120, 128, 131, 133 et 139, les événements montrent au tour 32 `step_limit`, `budget_report`, `toolsWithheld=true`, un schéma estimé nul, puis `unexpected_tool_call`. Les 32 événements de politique sont deux observations par mission. Ils ne donnent pas le nombre ni la nature des appels retenus. Les 21 autres suspensions atteignent la limite ordinaire. Sources I et L, N `scripts/qa/campaign_trace_evidence.py` 345–389.

**[C]** `src/nimagent/core/execution.nim` 324–337 et `core/private/execution_loops.nim` 386–392, 465–495 et 804–839 distinguent une réponse autorisée d’un rapport sous contrainte. Le rapport retire les outils. Une demande d’outil déclenche la suspension spécifique, sans dispatch. Même une réponse textuelle conforme en `cfmReport` aboutirait, par contrat, à un rapport avec mandat suspendu. Cette dernière branche est une lecture de code, sans exemple réussi de rapport textuel dans ces 16 tours. Les quatre états H et V suspendus ne sont donc pas quatre succès récupérables par simple changement de format.

**[T, D]** P, `reserve` et `binaire=1`, donne 45 paires, 4 succès de base contre 2 avec réserve. Une paire favorise la réserve, trois le témoin et 41 sont à égalité. Les régressions réussies passent de 5 à 6. Les 9 paires DeepSeek et les 12 par autre modèle partagent cas, éditeur et répétition. Seulement 38 des 45 ont la même concurrence de voie. La réserve change également la gestion des lots (`execution_loops.nim` 841–875). Les trajectoires, l’ordre, la censure et le faible nombre de discordances interdisent d’interpréter les écarts comme l’effet pur d’un dernier tour.

## 6. Correctif de couverture et auditabilité

**[C]** [ecarts.jsonl](ecarts.jsonl) est une surcouche interprétative. `source`, `unite` et `plages_inclusives` donnent les localisateurs. Les lignes commencent à 1 et les indices de cellules à 0. Une même cellule peut figurer dans plusieurs familles. Les décomptes ci-dessous sont des regroupements par `nature`, sans addition entre familles.

| [C] Famille | Vérification et portée |
|---|---|
| Manifestes et matrices historiques | `experimental-evidence/index/missing-data.jsonl` est vide. `omnitest-manifest-verification.jsonl` lignes 1–3 et R1–3 identifient O501–503 sans manifeste. Neuf publications sans matrice catalogue sont indiquées séparément, y compris d’autres formats. R35 et R36 gardent leur provenance distincte pour les résultats récupérés de O540. |
| Statut et trace | Sur `harness-configurations.jsonl` lignes 1–17 304, 935 `not_run` sans trajectoire, 218 `blocked`, 110 `indeterminate` et 3 `invalid_harness`. R32, R39 et R40 portent les 935 absences. Le registre conserve les indices et chemins d’origine. |
| Empreintes et structure | 206 des 16 369 lignes de `harness-descriptors.jsonl` sans empreinte. 52 des 4 217 entrées de `harness-snapshots.jsonl` sans paire complète. Les 21 matrices historiques sans index de graphes sont séparées des 12 avec graphes. |
| Canaux historiques | Dans les originaux liés, 289 différences de compte de POST dont 43 binaires, 50 pour chacun des deux compteurs d’entrée et de sortie, 4 578 pour le montant et 25 pour l’étiquette. Les indices C et lignes gzip sont donnés pour chaque fichier. Ces différences comprennent des nulls structurels. |
| Autres limites | Les neuf références N hors ascendance du gel sont localisées. Les 19 journaux V2C non décodables en mode strict sont repérés au premier échec. La carte 548 n’est pas évaluée. |
| Supplément 549 | L104 et L141–144 isolées. Les cinq étiquettes officielles nulles restent nulles malgré `quality_pass=false`. Les 144 digests modèle sont absents. Les mesures de transport indisponibles et les cinq lignes touchées par `other` ont leurs entrées propres. |

**[J]** La 549 atteint le palier T1 sur la trajectoire symbolique des missions évaluables. Elle ne permet pas une reconstruction du fil HTTP ni du texte affiché. L104 n’offre qu’un préfixe mesuré. L141–144 attestent la programmation et la censure. Les décomptes de contrôle et les conclusions restent bornés à ces périmètres. Aucun appel de modèle, test, rejeu, réétiquetage ou changement de l’oracle n’est intervenu.
