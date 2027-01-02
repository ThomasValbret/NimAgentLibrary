# Relire cette qualification

Les deux harnais sont dans `agents/`. Un seul fichier Nim par binaire, un seul import. La demande est dans `mission.txt`. Ni les sélecteurs de navigateur ni la grille de notation ne sont accessibles aux agents. Le code Python est le lanceur, l'isolation, le transport et la recette externe.

## Lire les preuves hors ligne

Pour contrôler les notes, les reçus, les totaux et les deux archives sans service externe, lancer `python3 -B evaluation/verifier.py`. Ce contrôle local établit la cohérence interne du paquet.


- `gazette.html` compare les harnais à modèle fixé et contient les captures de la série H. Il s'ouvre directement dans un navigateur. Les captures non disponibles sont signalées.
- `qualifications.csv` conserve les seize notes et sous-notes, y compris les essais sans classeur. Les détails du barème sont dans `bareme.json`. Le tableau `synthese.csv` regroupe les deux répétitions de chaque paire. Les décimales des CSV utilisent le point.
- `integrite.json` recense les empreintes des fichiers bruts, les outils offerts, les modes de journalisation, les compteurs et les documents injectés. `preuves/Hij.json` donne le journal expurgé de chaque cellule. Une ligne d'événement contient le rang du SDK, le temps en millisecondes depuis le départ du journal, le type d'événement, l'outil éventuel et un motif restreint. Les trous de rang correspondent à d'autres enregistrements du stockage.
- Les reçus contiennent `n` pour le numéro d'échange et `i, o, c, w` pour l'entrée totale, la sortie, l'entrée réutilisée et l'écriture du cache. Les champs `amount` et `reservation` sont en milliardièmes de dollar. La réservation est la majoration avant envoi. Un reçu finalisé est compté à son coût estimé effectif. Un refus par le guichet de coût ne constitue pas un appel facturé.
- `diagnostic-g/` conserve la série initiale et l'explication de son défaut. Les archives d’étude contiennent des copies vérifiées des échanges, le corpus synthétique, les livraisons et les captures. Elles excluent les données de connexion privées et les caches du navigateur. Les en-têtes d'authentification ne sont jamais archivés par le guichet. Les empreintes permettent de comparer une archive privée conservée sur la machine, sans certifier à elles seules l'origine des traces.

## Reproduire les contrôles

Le banc a tourné avec Nim 2.4.2, Python 3.14.10, bubblewrap 0.13.1, libseccomp, Chromium 156 et Playwright sur Linux. Pour la compilation et les simulations, suivre le protocole à la racine. Le lanceur du banc nécessite une délégation des espaces de noms, des UID temporaires et du groupe de contrôle. Le programme testé s'exécute sous le compte sans privilèges atelier. Une simple exécution sans mandat ne déclenche aucun achat.

Le dépouillement original nécessite les archives privées conservées dans le dossier frère `etat-gazette`. Les scripts se lancent depuis la racine de gazette avec `python3 -B evaluation/nom-du-script.py`.

1. `audit.py` rapproche corps des requêtes, réponses, compteurs, réservations, empreintes et séquences de H. `preuves.py G H` compare le journal exporté avec le journal du stockage après alignement du numéro de séquence et du mode.
2. `depouiller.py inventaire` inspecte les interfaces dans des enceintes neuves. `inspecter.py inventaire` en liste les commandes. Les sélecteurs sont adaptés après observation des interfaces, sans modification de l'application. `depouiller.py controle` utilise ces sélecteurs. Travailler dans un dossier de preuves vierge, le collecteur refuse d'écraser une copie. Les vidéos et la géométrie physique d'un téléphone ne font pas partie de cette recette.
3. `resume.py`, suivi des identifiants, donne les indicateurs de contenu et de requêtes. La revue vérifie les captures, le mouvement et les réponses dans le DOM. Les contrôles de présence textuelle peuvent inclure des pages cachées. Le texte seul ne suffit pas à valider la page active. Les captures à 390 × 844 et 1 366 × 900 pixels sont des fenêtres émulées.
4. `notation.py` valide les notes codées dans `notes.txt` par rapport aux maxima prévus, puis calcule les moyennes et les rapports. Chaque chiffre représente un critère dans l'ordre de `bareme.json`. `publier.py` embarque les captures et les mesures dans la vue HTML. Les appréciations visuelles et la pertinence des extraits ont été jugées par l’assistant à partir de ces observations, sans modèle arbitre supplémentaire.

Les requêtes du chat portent sur le coefficient de marée du 20 avril (96), la portée de Grenat (7,2 milles), puis le prix d'un voyage vers Mars (absent). Après l'activation du double local, les deux derniers tours portent sur la pleine mer du 19 avril et le lendemain. Le double vérifie implicitement le fonctionnement du réseau local. Le banc vérifie explicitement la route, le modèle, le jeton, les extraits, l'historique et l'affichage littéral d'une balise. Ce test n'apporte aucune mesure de la qualité d'un futur service de réponse.

## Compléments de recette

Les sélecteurs de H13 et H23 précisent le script dans leur sous-dossier. L'inventaire initial conserve l'échec du lancement à la racine. Le contrôle complémentaire de H12 laisse 3,5 secondes au sommaire pour tourner trois feuilles. Pour H11, la passe supplémentaire de mise en service utilise uniquement la variable prévue dans sa notice. La capture par défaut préserve le comportement initial.

Les scripts de dépouillement écrivent dans l'état privé hors dépôt. Les dossiers de preuves publiques sont des copies choisies après vérification. Pour relire la qualification sans réexécuter les applications, consulter directement les CSV et les journaux expurgés. Le champ `contexte_20` est une recherche littérale de 07:38 dans les messages du second appel du double. Les compteurs de chaînes ne sont pas un contrôle sémantique exhaustif. Les deux exemples ont subi de nouveau les 19 observations navigateur et les cinq questions après extraction.

Le mandat de campagne H est consommé. La campagne est close. Aucune clé réelle ni aucun mandat de dépense n'est fourni. Le générateur du corpus encode la valeur inerte attendue par le banc de test.

## Vérifier les échanges détaillés

Exécuter `python3 -B evaluation/controle_archives.py` hors ligne pour relier chaque archive aux fichiers du banc, aux empreintes des originaux et aux versions expurgées. Le contrôle vérifie la présence exacte de la consigne dans les premières requêtes du SDK et des fournisseurs. Le programme `evaluation/sources_rapport.py` produit les sections du rapport à partir des deux fichiers Nim et de la consigne. `evaluation/verifier.py` vérifie leur concordance dans les rapports Markdown et HTML.

L’[index des échanges](echanges/README.md) présente les 32 textes et les 32 archives. Leur lecture et leur contrôle ne nécessitent ni clé ni appels externes. Le code publié dans `evaluation/exporter.py` sert uniquement à reconstruire les copies d'étude depuis les originaux privés. La reconstruction nécessite les identifiants locaux exclusivement pour le contrôle de confidentialité en mémoire. Les scripts qui manipulent les originaux s'exécutent depuis la racine du dépôt consommateur, séparément du SDK.
