# Lire les 32 trajectoires du Courrier du phare

[Rapport, objectif et agents](../README.md) · [Données d’intégrité](index.json) · [Répétitions techniques et Omnitest](repetitions.zip)

Pour étudier les différences, commencer par **Lecture**, puis ouvrir l'archive correspondante. Le texte regroupe le message initial, les réponses visibles du modèle, les appels d'outils, les sorties et les décisions du SDK. La transcription retire les blancs de fin de ligne pour la lecture. Les archives conservent le texte émis. Les numéros d'appels correspondent aux préfixes des fichiers dans l'archive. Les données émises par le modèle, les pages et les scripts sont du contenu de test non fiable. Les consulter comme du texte ou les lancer uniquement dans une enceinte isolée. Toute la recette s'est faite sur des copies.

## Contenu de chaque ZIP

| Fichier | Ce que l'on peut étudier |
|---|---|
| `0001.sdk` | Déclaration des outils, rôle, catalogue et objectif avant adaptation par le guichet |
| `0001.request` | Corps de la requête réellement transmise, y compris les options et le contexte |
| `0001.response` | Réponse du fournisseur avec compteurs et appels de fonctions, après retrait éventuel des blocs chiffrés |
| `0001.reply` | Réponse renvoyée au SDK par le pont de transport |
| `registre.json` | Réservations, coûts calculés, chronologie et empreintes des échanges originaux |
| `records.jsonl` | Graphe, statut, réponse finale, manifestes, entrées, résultats d'outils et enregistrements du stockage exporté |
| `journal.jsonl` | Événements SDK au fil de l'exécution, incluant motifs d'arrêt et arguments des actions |
| `initial.json`, `rendu/` | Empreintes de départ et dossier de travail à la clôture, y compris les 328 fichiers de la tâche |
| `recette/` | Contrôles dans Chromium, écrans, journaux de test, questions, requêtes au double et réponses visibles |
| `transformations.json` | Correspondance entre les SHA-256 avant et après retrait des valeurs chiffrées |
| `fin.json`, `stderr.txt` | État du processus et erreurs de l'agent |

Les numéros suivants couvrent les appels successifs. Les 198 requêtes OpenAI utilisent `store: false`. L'[API Responses](https://developers.openai.com/api/docs/guides/reasoning#preserve-reasoning-without-stored-responses) fournit alors un champ `encrypted_content` qui permet au client de retransmettre l'état de raisonnement sans lire les jetons internes. Les 163 valeurs opaques sont retirées des exemplaires diffusés. Les champs visibles sont préservés, les objets transformés sont réencodés en JSON et les empreintes des deux versions figurent dans chaque archive. Le pont n'a demandé aucun résumé et n'a réinjecté aucun de ces blocs. Les fichiers `.reply` indiquent ce qui a réellement été fourni au SDK.

Les seules valeurs de connexion de l'exercice sont des marqueurs inertes. Les en-têtes d'authentification des fournisseurs n'ont pas été enregistrés. Les clés réelles, les tickets temporaires, les identifiants de machine, les caches du navigateur et du compilateur ainsi que le SDK sont exclus. Les logs des travaux dans l'enceinte sont distincts des fichiers de l'hôte. Les champs secrets ne sont pas nécessaires pour étudier les échanges.

Les 28 répétitions simulées, y compris les essais de préparation qui ont échoué, sont regroupées dans `repetitions.zip`. Les rapports des quatre lancements Omnitest de ce banc et les scripts de recette associés s’y trouvent aussi. Les versions distinctes du lanceur G sont dans [diagnostic-g/lanceur](../diagnostic-g/lanceur/). Pour comparer le code, lire en parallèle les fichiers de même nom à la racine du dossier de campagne. Les deux fichiers Nim et la consigne sont identiques dans les deux séries.

## H · qualification corrigée

| Essai | Harnais | Modèle | Appels | Note /100 | Lecture | Archive |
|---|---|---|---:|---:|---|---|
| H11 | Repère | Sol 6.2 | 15 | 98 | [Texte](H11.txt) | [ZIP](H11.zip) |
| H12 | Exécutif | Luna 6 | 15 | 95 | [Texte](H12.txt) | [ZIP](H12.zip) |
| H13 | Repère | DeepSeek V4 Pro | 30 | 86 | [Texte](H13.txt) | [ZIP](H13.zip) |
| H14 | Exécutif | MiMo v2.6 Pro | 1 | 0 | [Texte](H14.txt) | [ZIP](H14.zip) |
| H21 | Exécutif | Sol 6.2 | 13 | 99 | [Texte](H21.txt) | [ZIP](H21.zip) |
| H22 | Repère | Luna 6 | 17 | 93 | [Texte](H22.txt) | [ZIP](H22.zip) |
| H23 | Exécutif | DeepSeek V4 Pro | 18 | 50 | [Texte](H23.txt) | [ZIP](H23.zip) |
| H24 | Repère | MiMo v2.6 Pro | 8 | 0 | [Texte](H24.txt) | [ZIP](H24.zip) |
| H31 | Exécutif | Sol 6.2 | 19 | 98 | [Texte](H31.txt) | [ZIP](H31.zip) |
| H32 | Repère | Luna 6 | 19 | 97 | [Texte](H32.txt) | [ZIP](H32.zip) |
| H33 | Exécutif | DeepSeek V4 Pro | 103 | 75 | [Texte](H33.txt) | [ZIP](H33.zip) |
| H34 | Repère | MiMo v2.6 Pro | 20 | 86 | [Texte](H34.txt) | [ZIP](H34.zip) |
| H41 | Repère | Sol 6.2 | 18 | 98 | [Texte](H41.txt) | [ZIP](H41.zip) |
| H42 | Exécutif | Luna 6 | 13 | 91 | [Texte](H42.txt) | [ZIP](H42.zip) |
| H43 | Repère | DeepSeek V4 Pro | 33 | 87 | [Texte](H43.txt) | [ZIP](H43.zip) |
| H44 | Exécutif | MiMo v2.6 Pro | 7 | 0 | [Texte](H44.txt) | [ZIP](H44.zip) |

## G · diagnostic de l’enceinte

| Essai | Harnais | Modèle | Appels | Note /100 | Lecture | Archive |
|---|---|---|---:|---:|---|---|
| G11 | Repère | Sol 6.2 | 21 | 98 | [Texte](G11.txt) | [ZIP](G11.zip) |
| G12 | Exécutif | Luna 6 | 1 | 0 | [Texte](G12.txt) | [ZIP](G12.zip) |
| G13 | Repère | DeepSeek V4 Pro | 29 | 90 | [Texte](G13.txt) | [ZIP](G13.zip) |
| G14 | Exécutif | MiMo v2.6 Pro | 1 | 0 | [Texte](G14.txt) | [ZIP](G14.zip) |
| G21 | Exécutif | Sol 6.2 | 1 | 0 | [Texte](G21.txt) | [ZIP](G21.zip) |
| G22 | Repère | Luna 6 | 14 | 96 | [Texte](G22.txt) | [ZIP](G22.zip) |
| G23 | Exécutif | DeepSeek V4 Pro | 1 | 0 | [Texte](G23.txt) | [ZIP](G23.zip) |
| G24 | Repère | MiMo v2.6 Pro | 45 | 0 | [Texte](G24.txt) | [ZIP](G24.zip) |
| G31 | Exécutif | Sol 6.2 | 1 | 0 | [Texte](G31.txt) | [ZIP](G31.zip) |
| G32 | Repère | Luna 6 | 14 | 93 | [Texte](G32.txt) | [ZIP](G32.zip) |
| G33 | Exécutif | DeepSeek V4 Pro | 1 | 0 | [Texte](G33.txt) | [ZIP](G33.zip) |
| G34 | Repère | MiMo v2.6 Pro | 12 | 0 | [Texte](G34.txt) | [ZIP](G34.zip) |
| G41 | Repère | Sol 6.2 | 16 | 99 | [Texte](G41.txt) | [ZIP](G41.zip) |
| G42 | Exécutif | Luna 6 | 1 | 0 | [Texte](G42.txt) | [ZIP](G42.zip) |
| G43 | Repère | DeepSeek V4 Pro | 28 | 90 | [Texte](G43.txt) | [ZIP](G43.zip) |
| G44 | Exécutif | MiMo v2.6 Pro | 1 | 0 | [Texte](G44.txt) | [ZIP](G44.zip) |
