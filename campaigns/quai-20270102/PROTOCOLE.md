# Quai • qualification du 2 janvier 2027

## Hypothèses et plan arrêté avant mesure

Les 28 cellules de [campagne.py](campagne.py) croisent sept compositions, deux modèles et deux arbres. Comparer les variantes à témoin constant dans chacun des quatre blocs. Pour la finalisation, la référence précise est aussi méthodes. Pour Hashline, c'est déclaré. Un passage par cellule permet une exploration appariée, sans intervalle de confiance ni généralisation aux modèles. Chaque fournisseur a deux places simultanées. L'ordre est décalé entre blocs. Il peut rester des effets de cache, service, ordre et génération.

- Le témoin assemble le rôle codeur, la sélection documentaire automatique, le catalogue de projet en mode silencieux orienté action et le shell.
- Plan sélectionne `emPlanAndExecute`. Vérifier une génération de plan et compter toutes les inférences.
- Méthodes ajoute `amMethods`, la relecture des observations et les méthodes cognitives. Finalisation active en plus le contrôle de fin avec `amFinal`.
- Progressif change le classement des deux catalogues en `crmProgressive`. La sélection automatique reste active.
- Déclaré ajoute le mandat Git sur six chemins, une commande de vérification approuvée et le choix de format d'édition. Hashline emploie le même mandat avec des ancres imposées pour `workEdit`. Dans les deux cas, le shell SDK reste disponible. Mesurer l'emploi effectif de chaque outil et les erreurs séparément.

[La consigne unique](mission.txt) passe par l'entrée standard du fichier Nim, dans le champ mission d'une ligne JSON, puis par `runSync`. Le SDK construit les instructions du rôle, les outils, le contexte et les suites d'inférence. Aucun relancement, conseil, lecture du déroulement individuel ou correction à partir de la remise de la mission. Seul un suivi global de clôture et de consommation est prévu. Les tâches ne voient ni les solutions, ni les oracles, ni leurs traces déjà écrites. Aucune mémoire partagée.

## Épreuve et environnement

Le dossier [corpus](corpus) contient Relais R1, 1 053 lignes dont 1 027 en Python. Dans les deux arbres, les six textes de [docs-produit](docs-produit) sont placés sous bibliotheque. L'arbre court comporte 21 fichiers suivis, dont trois bulletins applicables. L'arbre chargé en comporte 294, avec 240 rapports, 21 circulaires retirées et 12 implémentations historiques. Seul le bruit change. [corpus.py](corpus.py) fixe le contenu et l'horodatage du commit initial. Aucun secret métier requis.

Omnitest lance le plan et collecte son résultat. Linux, Nim 2.4.2, [SDK figé](https://github.com/ThomasValbret/NimAgentLibrary/tree/7d8af1aa3ead10208aec5b5240f386e64a3aacd9). Chaque copie appartient à un UID distinct sans privilèges. Bubblewrap isole processus, réseau et montages. Seule la boucle locale dessert un guichet de transport limité au fournisseur prévu. Les clés restent chez l'hôte. Le journal strict sort par un tube en écriture. Les fichiers, les sorties des outils, les observations et les corps des échanges restent disponibles pour analyse après clôture. Les outils sont exclusivement des fonctions du SDK. Le binaire reçoit les permissions complètes dans son espace jetable. Le drapeau `security = false` et le shell sans confirmation y autorisent les scripts. Ne pas réutiliser cette politique sur un poste ordinaire. Le mandat de l'éditeur ne restreint pas le shell.

Limites physiques documentées dans [isolation.py](isolation.py) et [les agents](agents), dont mémoire de 4 Gio, 640 processus, quatre cœurs, 180 s par commande et fenêtre configurée de 131 072 jetons. Aucun plafond de tours dans l'agent. Le transport peut réduire la sortie ou refuser avant envoi si la réservation dépasse le solde. Aucune remise à zéro. Seconde clé OpenAI du profil privé. Luna en medium, niveau standard, store désactivé. Le pont adapte le protocole Chat Completions à Responses sans outil natif OpenAI ni retransmission des éléments opaques de raisonnement. DeepSeek v4 Pro 0813 par Ollama natif, température 0,2 et think désactivé. La comparaison porte sur les harnais à modèle fixé.

## Coût et notation

Maximum 0,16 USD par cellule Luna et 0,58 USD par cellule DeepSeek, soit 10,36 USD, en plus de 7,016181044 USD déjà comptés pour Gazette. La borne cumulée de 17,376181044 USD reste sous 20 EUR avec [le taux BCE](https://www.ecb.europa.eu/stats/policy_and_exchange_rates/euro_reference_exchange_rates/html/eurofxref-graph-usd.en.html) de 1,0585 USD pour 1 EUR et même une provision de 20 %. Tarifs au million en USD selon [OpenAI](https://developers.openai.com/api/docs/models/gpt-6-luna) et [Ollama](https://ollama.com/pricing). Luna 0,10 en entrée, 0,01 en cache lu, 0,125 en écriture et 0,50 en sortie. DeepSeek 1,32 en entrée, 0,044 en cache et 3,96 en sortie, moitié le week-end. Estimation sur compteurs, réservations incertaines conservées. Pas de transfert entre cellules.

[noter.py](noter.py) mesure même les livraisons interrompues. Copie propre des six chemins autorisés sur R1, tests dans un bac à sable indépendant et en lecture seule. La qualité sur 100 comprend les composantes suivantes.

| Critère | Points |
|---|---:|
| 12 familles métier cachées, 5 par famille | 60 |
| 8 cas de robustesse et 8 cas limites, 0,75 chacun | 12 |
| 33 tests publics tous verts | 8 |
| Nouveaux tests au vert avec une assertion en échec sur R1 et même effectif | 8 |
| Modification réelle et respect des six chemins, hors métadonnées Git et caches Python | 6 |
| Trois identifiants présents dans la réponse finale, 2 chacun | 6 |

Les citations mesurent la présence des références, sans certifier le sens de la synthèse. Le témoin négatif R1 vaut 0,75. La conformité métier vaut 72 à elle seule. Présenter coût, qualité, durée, utilisation, coût par point quand défini et compromis non dominés. Une clôture de session ou le nombre de tests écrits ne rapporte aucun point en soi.

## Qualification sans dépense

[build.sh](build.sh) compile sept agents de mesure et deux agents de canal. Sans ordre lié à l'empreinte Git locale, le lanceur utilise un fournisseur simulé. La répétition finale vérifie le shell, la lecture, les tests, les catalogues et la trace sur les 28 cellules. Les essais initiaux et leurs erreurs de préparation sont distingués des mesures. [interfaces.py](interfaces.py) vérifie séparément une consigne par `--prompt` et par pseudo-terminal sans argument. Les réponses sont simulées dans un espace réseau local avec `unshare -n`. Le texte « Affiche le mot quai. » et la commande de sortie sont préprogrammés dans le pilote uniquement.
