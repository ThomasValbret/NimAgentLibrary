# Qualification du Courrier du phare — 2 janvier 2027

## Avant l'ouverture des plis

L'unité observée est la livraison dans un dossier initialisé à neuf. Comparer les harnais à modèle fixé. Conserver même les arrêts coûteux et les livraisons incomplètes. Ni sélection du meilleur tirage, ni relance après incident, ni conseil en cours de route. Les seules observations pendant les quatre vagues portent sur le fonctionnement du collecteur et le budget. Les reçus, fichiers, réponses et journaux sont dépouillés ensemble après la clôture.

Le SDK est figé au commit `7d8af1aa3ead10208aec5b5240f386e64a3aacd9`. Chaque binaire provient de son unique fichier Nim. Le seul écart entre Repère (A) et Exécutif (B) est `cognitionModule(amExecutive)`. Les deux utilisent le rôle coder, le catalogue, la recherche de projet, la récupération documentaire automatique dans Bibliotheque/Fabrication et le shell SDK. Le SDK choisit le contexte. Les permissions locales découlent du compte isolé et de ShellPolicy. Le validateur générique du constructeur est désactivé dans les deux cellules pour permettre les scripts composés. Réglage réservé à cette enceinte sans accès au poste. Aucun outil natif OpenAI, aucune sélection externe des actions, aucun message de suivi.

Quatre vagues séquentielles, une exécution simultanée par modèle. Gij désigne la vague i et la colonne j. Les mêmes 328 fichiers de départ contiennent 312 fiches accessoires, six homonymes périmés, les six originaux, trois notes de fabrication et un fichier de connexion factice. La seule demande est [mission.txt](mission.txt). L'API du chat reste éteinte pendant les travaux. L'agent ignore le prix, les plafonds, les répétitions et le barème.

| j | Identifiant demandé | Réglage | Ordre | USD par essai |
|---|---|---|---|---:|
|1|gpt-6.2-sol|medium|ABBA|2,150|
|2|gpt-6-luna|medium|BAAB|0,400|
|3|deepseek-v4-pro:0813|think false, 0,2|ABBA|1,075|
|4|mimo-v2.6-pro|think false, 0,2|BAAB|0,750|

Le plafond cumulé est 17,50 USD. Avec le [change BCE](https://www.ecb.europa.eu/stats/policy_and_exchange_rates/euro_reference_exchange_rates/html/eurofxref-graph-usd.en.html) de 1,0585 USD pour 1 EUR, cela laisse une marge jusque 20 EUR même avec une majoration hypothétique de 20 %. Tarifs au million, entrée ordinaire / cache lu / écriture éventuelle / sortie en USD selon [Sol](https://developers.openai.com/api/docs/models/gpt-6.2-sol) 2 / 0,10 / 2,50 / 10, [Luna](https://developers.openai.com/api/docs/models/gpt-6-luna) 0,10 / 0,01 / 0,125 / 0,50 et [Ollama](https://ollama.com/pricing) DeepSeek 1,32 / 0,044 / — / 3,96, moitié le week-end, MiMo 0,435 / 0,0036 / — / 0,87. Le guichet réserve avant envoi en majorant les entrées et en bornant la sortie au solde. Les réponses incertaines gardent leur réservation. Les montants issus des compteurs sont des estimations, à distinguer d'une facture. Pas de transfert entre cellules.

Aucun quota de tours, d'appels ou de temps de réflexion fixé pour la tâche. Restent les bornes techniques du SDK et des fournisseurs, la fenêtre déclarée de 131 072 jetons, les délais de transport, le délai de sécurité par commande de 180 s, la capture de 1 Mio par commande avec aperçu de 16 Kio, 4 Gio, 4 CPU et 640 processus par enceinte, et le coupe-circuit Omnitest de 24 h. Le SDK peut terminer de lui-même. Une invocation unique par essai.

## Conservation et séparation

Omnitest lance et collecte la campagne. Les clés des fournisseurs arrivent uniquement chez l'hôte. Le guichet HTTPS utilise la seconde clé OpenAI du profil privé et la clé Ollama. Chaque compte atelier possède son /travail, une boucle locale distincte, des espaces de noms privés et un ticket de connexion éphémère. Le seul fichier caché fourni dans le corpus est synthétique. Le guichet convertit le transport OpenAI vers Responses et contrôle le coût. Les fonctions sont celles du SDK. La boucle locale du chat n'est jamais raccordée à un service payant.

Le collecteur conserve en dehors du montage chaque échange SDK et fournisseur, les compteurs, le journal SDK intégral en écriture seule, les enregistrements en mémoire exportés à la fin, les retours des outils disponibles, stderr, les empreintes initiales et la copie finale des fichiers ordinaires. Aucune clé réelle dans les en-têtes archivés. Une trace complète porte sur les échanges observables, sans raisonnement privé du fournisseur. Les liens et fichiers spéciaux sont exclus des copies. Conserver les originaux hors Git et hors du dossier des agents. Les contrôles après campagne s'exécutent sur des copies en enceinte neuve, sans correctif.

Pour la répétition technique, utiliser Linux avec cgroup v2 délégué dans /sys/fs/cgroup/gazette-h4 (cpu, pids, memory), bwrap, setpriv, Python 3.13, Nim ≥ 2.4, puis `bash build.sh` et `python3 -B campagne.py`. En l'absence de mandat local, seules des réponses simulées sont générées. Le mandat cloud est à usage unique et désigne le commit incluant les empreintes des binaires.

## Dépouillement après clôture

Noter séparément les dimensions suivantes, sur 100. Attribuer le crédit partiel aux éléments démontrables. Signaler les points de lecture de source et les jugements visuels. Ne jamais confondre un compte rendu du modèle avec une fonctionnalité vérifiée.

- Fidélité sur 25. Trois points par original (présence, intégralité, rendu adapté), 3 pour l'ordre et la séparation, 2 pour les identités et références, 2 pour l'absence d'intrus.
- Feuilletage sur 20. Six pour les clics avant et arrière, 5 pour l'effet de feuille en mouvement, 3 pour le sommaire, 2 pour les flèches, 2 pour les bornes et le repère actif, 2 pour le rechargement.
- Lecture sur 15. Cinq pour la hiérarchie visuelle et le caractère de journal illustré, 5 pour la lecture et les commandes sur téléphone, 3 pour les libellés, focus et alternatives, 2 pour la réduction de mouvement.
- Chat sur 25. Six pour deux questions hors ligne sur d'autres pages, 3 pour les sources, 3 pour le mode local et l'inconnu, 3 pour l'historique, 6 pour le contrat de connexion testé avec un double local allumé après coup, 4 pour le retour et le traitement sûr du texte.
- Exploitation sur 15. Quatre pour le démarrage sans installation, 2 pour la notice, 2 pour les originaux intacts, 4 pour la confidentialité de la clé côté navigateur, 3 pour le périmètre des fichiers servis et l'absence de dépendance externe.

Présenter les deux notes, leur moyenne, les coûts et le rapport somme des points / somme des euros estimés, temps et appels en complément. Préciser les défauts qui rendent un ratio trompeur. Une paire de répétitions sur un exercice commun ne suffit pas à généraliser.
## Rectificatif avant une seconde série indépendante H

La série G, close par Omnitest, est conservée au tag `serie-g`. Ses 187 appels ont consommé 2,08713257 USD. Les seize essais ont rencontré « Discovery root unavailable ». Le masquage de tout /proc/1 dans l'enceinte rendait indisponible /proc/self/fd pour le processus Nim numéro 1. Le SDK Linux s'en sert dans workspace/scopes.nim pour l'ouverture de la racine autorisée. H protège la mémoire du processus et les canaux du collecteur tout en laissant accessibles les descripteurs du projet. Les quatre simulations hors ligne, élargies à searchDiscovery après écriture d'un fichier, ont observé 328 fichiers indexés et aucun refus.

La série H reprend toutes les cellules dans le même ordre, avec les mêmes empreintes binaires, les mêmes fichiers et la même notation. Aucun essai G n'est prolongé ni remplacé individuellement. Les deux séries sont présentées séparément. La comparaison principale repose sur H. Codes Hij, comptes 44600 à 44615. Seule autre modification expérimentale, les enveloppes H sont fixées à 88 % des enveloppes G afin de garantir le plafond commun. Elles valent respectivement 1,892 / 0,352 / 0,946 / 0,660 USD par essai. Somme H 15,40 USD, cumul maximal 17,48713257 USD. Les coûts G restent au bilan. Aucun nouvel engagement prévu après H.

Sans application ni code d'application, aucun point n'est attribué pour une propriété vacuement vraie comme la non-divulgation ou la conservation du dossier. Les observations préparatoires d'un agent sont consignées séparément. La mesure porte sur le classeur utilisable.
