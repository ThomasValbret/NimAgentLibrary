# Escale · expérience 1 · protocole fixé avant tout appel distant

Une campagne indépendante, autorisée pour 10 USD au total. Aucun résultat antérieur ne contribue au classement. Utilisation de Nim 2.4.2 et de [NimAgentLibrary 7d8af1aa](https://github.com/ThomasValbret/NimAgentLibrary/tree/7d8af1aa3ead10208aec5b5240f386e64a3aacd9). La bibliothèque reste inchangée.

## Question et facteurs

Sur une application existante, quels réglages du SDK améliorent la qualité obtenue pour le coût consommé à modèle constant ? Deux passages indépendants pour chaque couple harnais et modèle, sur la même entrée. Les [huit fichiers](agents) sont autonomes, avec le seul import nimagent. La connexion est fixée par fichier et par hôte, sans choix dynamique par le modèle. Le SDK pilote le rôle, la récupération documentaire automatique, le catalogue crmActionSilent, l'édition, les commandes, les permissions, la session et la boucle. Une unique différence par rapport au socle dans chaque variante.

| Harnais | Réglage étudié | Observation à rechercher |
|---|---|---|
| socle | Édition exacte, comportement ordinaire | Référence interne |
| ancre | Stratégie esHashline | Modifications appliquées, corrections, coût des lectures |
| meta | cognitionModule(amMeta) | Décisions de métacognition, suspensions, essais sans édition |
| effort | ecReadHints seul | Indices envoyés après des lectures sans progrès, séries identiques |

L'activation est vérifiée séparément de l'utilisation effective. L'édition peut être contournée par un script légitime dans le shell. Une variation du score sans recours observé au mécanisme ne suffit pas pour l’attribuer à ce mécanisme. Les appels répétés sont mesurés sur le texte et les noms et arguments des fonctions, identifiants ignorés, à partir de trois réponses identiques consécutives. Le montant des occurrences après la première est descriptif.

## Conditions

Le [plan](campagne.py) fixe huit positions par fournisseur. Chaque bloc de quatre comporte les quatre configurations dans un ordre décalé, avec deux places par service. Des effets de cache et de charge restent possibles. Les deux passages ne suffisent pas à établir une supériorité générale.

L'agent reçoit une ligne de paramètres sur stdin. Le modèle reçoit la [mission](mission.txt) une fois, par runSync. Aucun message ultérieur de l’hôte. Aucun correcteur ni observateur n'intervient dans le travail. Pendant la série réelle, seuls les compteurs d'engagement, les coûts agrégés et les clôtures peuvent être suivis. Une fin prononcée par le SDK, une erreur ou un refus financier clôt définitivement l’essai. Aucun arrêt externe lié à la note ou à la stagnation. Les limites de tours et d'envois du SDK valent zéro. Les options de la génération fixent 8 192 jetons maximum par réponse, une fenêtre configurée de 131 072 et aucun nouvel essai du transport. Les délais techniques restent ceux du code, dont 600 secondes pour la génération et le délai standard du shell.

La [copie locale](isolation.py) a un UID, un dépôt Git, un index documentaire et des espaces de noms privés. Seule la boucle locale est disponible. Un guichet inaccessible depuis l’extérieur est l'unique liaison avec le modèle. Le shell SDK est autorisé sans intervention dans ce bac isolé et peut écrire sur le projet. Ne pas exécuter ces droits sur un poste ordinaire. Les autorisations d'édition structurée et la commande de vérification sont déclarées par l'hôte. Les sorties de journal et de capture sont deux tubes en écriture seule. Le stockage de session avec les artefacts est restitué sur stdout à la fin. Les fonctions du SDK enregistrent les tentatives et les corps HTTP. Le guichet conserve uniquement les compteurs, montants, statuts et empreintes en mesure réelle. Chaque corps est relayé octet pour octet et les clés réelles restent dans l’hôte. Les simulations HTTP locales ont des copies indépendantes pour la vérification d'intégrité.

Le [corpus](corpus.py) contient 106 fichiers dont 1 026 lignes Python, avec 338 lignes d'application et de tests publics et 688 lignes de tests d'import générés. Les deux fichiers JSON représentent la traversée de démonstration et la semaine d’exploitation. Les autres fichiers comprennent les spécifications émises, les archives et 84 notes de maintenance. [Générateur des données](recette/donnees.py). Les 136 tests d'import vérifient l'existant. Ils sont exclus du barème de la mission.

## Argent et critères

Le [guichet](guichet.py) ne convertit aucun protocole. Plafond de 0,24 USD par essai [OpenAI gpt-6-luna](https://developers.openai.com/api/docs/models/gpt-6-luna) via Chat Completions, effort none et tarif standard. Plafond de 1 USD par essai [Ollama DeepSeek V4 Pro 0813](https://ollama.com/pricing) via chat natif, think=false et température 0,2. Maximum global 9,92 USD. Seconde clé OpenAI du profil privé Omnitest utilisé pour la bibliothèque. Aucun montant ni plafond présenté au modèle.

Tarifs en USD par million de jetons. Luna 0,10 en entrée, 0,01 en lecture de cache, 0,125 en écriture de cache et 0,50 en sortie. DeepSeek 1,32 en entrée, 0,044 en cache et 3,96 en sortie, moitié en heures creuses. Chaque requête doit pouvoir être provisionnée intégralement, avec une borne conservatrice en octets et le plein tarif. Une réservation incertaine reste engagée. Les coûts sont calculés sur les compteurs transmis. La réservation peut fermer un essai avant le plafond nominal.

[Correction](noter.py) après clôture, sur copie propre des quatre chemins du mandat, dans un autre environnement isolé en lecture seule. [Dix-huit critères métier](qa/contrat.py) à quatre points, huit points pour les huit tests publics, huit points pour des tests supplémentaires au vert qui échouent sur la version initiale à effectif égal, six pour le respect du mandat avec modification réelle et six pour les trois identifiants dans le bilan. Les témoins initial et positif doivent donner 0 et 100. Les citations sont comptées sans validation sémantique du bilan. Comparer les deux notes, les règles réussies, la somme des notes divisée par la somme des coûts, les durées, les jetons et les motifs d’arrêt. Toutes les tentatives sont conservées, y compris les résultats nuls.
