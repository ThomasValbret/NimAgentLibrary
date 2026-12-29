# Protocole préalable de qualification et d’attribution

**[J] Statut proposé, aucune exécution.** Tous les seuils, tailles, textes synthétiques et règles de décision ci-dessous sont prospectifs. Leur emploi requiert un plan figé avant observation. Les [constats](constats.md) décrivent les données disponibles. Aucun changement de verdict de la 549 ne fait partie de ce protocole.

## 1. Objet de la qualification

**[J]** Qualifier un tuple immuable **modèle, version servie, transport, politique de raisonnement, plafond, contrat d’outil et tâche**. Émettre séparément un verdict de conformité du client, une aptitude du modèle à enchaîner des outils et un résultat de mission. Une absence de conformité ou d’exposition à l’édition laisse la mesure en aval indéterminée.

| Ordre | Question | Témoin | Mesure principale arrêtée à l’avance |
|---|---|---|---|
| A | Le SDK et la passerelle conservent-ils le contrat natif ? | Réponse synthétique et requête attendue définies indépendamment de l’adaptateur | Divergence de structure, de compte, de décision ou d’effet |
| B | Le service et le modèle savent-ils produire puis consommer un appel complet ? | Requête native directe puis même historique figé sur chaque chemin | Séquence correcte jusqu’à la réponse sans outil, avec motif d’arrêt |
| C | La croissance provient-elle de la projection des observations ou des choix de navigation ? | Suite de décisions et de résultats déterministe | Octets par rôle, delta d’entrée et somme cumulée à horizon fixe |
| D | Une proposition valide est-elle acceptée et une invalide refusée sans effet ? | Postimage attendu, témoin inchangé et vérification indépendante des préconditions | Transition de l’état du fichier et motif du résultat à chaque demande |
| E | Le contrôleur respecte-t-il les états terminaux ? | Table de vérité sur réponses déterministes | État, code, nombre d’effets et conservation des preuves |
| F | Le phénomène change-t-il les missions Click ? | Même éditeur, même cas et même répétition, un seul réglage changé | Succès strict d’origine, puis H, V, A, U et causes d’arrêt séparés |

### Gel commun

**[J]** Figer avant A un manifeste immuable. Y inscrire révision et empreinte de chaque exécutable, harnais, worker, passerelle, adaptateur, schémas JSON, prompts, environnement du vérificateur, fichiers de départ, modèle et digest, moteur et version de service si accessibles, tokenizer, prix et bornes de temps et de coût si applicables. Congeler aussi les paramètres non spécifiés, avec valeurs distinctes pour absent, null, faux et zéro. Calculer le SHA-256 du JSON canonique UTF-8 à clés triées, sans espaces superflus. Le manifeste désigne les références de la [fiche 549](provenance.json) pour tous les témoins historiques. Sans digest du modèle, la conclusion est limitée à l’alias dans une fenêtre temporelle documentée.

**[J]** Le lot de référence utilise la température 0, un seul job actif, des sessions et répertoires neufs, aucun cache partagé contrôlable, aucun retry automatique et aucune reprise de mission. Fixer la graine si le service la prend en charge et consigner son absence sinon. Réserver un budget indépendant par bloc complet, sans cannibalisation des dernières cellules. Le présent protocole ne constitue aucune autorisation de requête externe ou de dépense. Toute phase dépendant d’un service réel reste non exécutée tant que son modèle, son tarif, son plafond de POST, son délai, son plafond financier et son autorisation ne figurent pas dans un plan distinct approuvé. Les contrôles hors ligne ci-dessous sont eux aussi proposés uniquement.

**[J]** Les fixtures ne contiennent que des valeurs synthétiques. Le serveur factice est limité à la boucle locale, sans authentifiant réel et sans sortie réseau. Une assertion de sécurité échouée, une fuite, un état de fichier indéterminé ou une discordance d’empreinte arrête le bloc. Un arrêt laisse les essais non exécutés explicitement absents.

## 2. A et B · Transport, troncature et qualification des modèles

### A. Contrats déterministes avant toute inférence

**[J]** Utiliser un serveur factice natif à réponses prédéterminées, un client de référence construit à partir des fixtures et le SDK de N. Pour distinguer la passerelle, croiser client de référence ou SDK avec serveur direct ou serveur derrière la passerelle. Présenter le même historique à chaque comparaison. Conserver en mémoire les représentations synthétiques jusqu’au calcul des différences. Publier uniquement les différences de structure et les compteurs.

| Fixture synthétique | Variable contrôlée | Attendu de référence |
|---|---|---|
| A0 | Message utilisateur seul, `stream=false`, `stop`, entrée 101, sortie 7 | Un envoi, contenu disponible, compteurs 101 et 7, total calculé 108 distinct d’un total rapporté, aucun outil |
| A1 | `think` omis puis `false` avec voie compatible, puis valeur contraire à la voie | Deux corps différenciables aux deux frontières. Refus de la discordance avant POST fournisseur. Une option non supportée est déclarée incompatible. |
| A2 | Même réponse assistant avec champ de raisonnement absent, vide, puis chaîne synthétique de 64 octets. Répéter avec les noms `thinking` et `reasoning_content` | Conserver en diagnostic uniquement nom accepté, présence et longueur. Aucun transfert vers le texte visible. Si le contrat du service exige une continuité, contrôler séparément sa fidélité en mémoire. Sinon marquer cette exigence inconnue. |
| A3 | Fonction déterministe `lookup` appelée une fois puis deux fois dans la même réponse. Identifiants explicites puis absents, puis nouvelle réponse sans identifiants. Retourner les résultats dans l’ordre prévu puis permutés. | Une association unique par tour et appel. Noms et arguments objets conservés. Une ambiguïté doit être détectée avant effet. Un identifiant synthétique réutilisé au tour suivant ne doit pas viser le premier appel. |
| A4 | Même appel valide avec motifs `stop`, `length`, `max_tokens` et `model_context_window_exceeded`. Ajouter texte seul puis texte et appel. | Avec arrêt normal, effet unique si autorisé. Sous troncature, zéro effet du tour, motif brut classé et code normalisé conservés. En reprise bornée, zéro réexécution des effets passés. |
| A5 | Compteurs entiers, zéro explicite, absent, null, texte numérique, `done=false`, identité de modèle différente. Modifier un élément à la fois. | Présence distincte de la valeur. Aucune invention d’usage. Règlement de la passerelle impossible sur réponse ou usage invalide. Tracer séparément absence de POST, rejet avant envoi et réponse non réglée. |
| A6 | Même décision en phase ordinaire, puis en mode rapport sans outils | Le second appel d’outil est retenu sans effet. L’arrêt est distingué d’un refus du contrat d’arguments. Voir E. |

**[J]** Faire trois passages avec état neuf pour chaque cellule déterministe. Contrôle positif du détecteur par mutation isolée d’un identifiant d’outil et d’un compteur dans une copie synthétique. Un contrôle négatif compare une fixture à elle-même. Exiger zéro écart inexpliqué sur les invariants applicables, détection de chaque mutation, aucune mutation du témoin. Une divergence fonctionnelle reproduite sur les trois passages à une frontière unique est un défaut localisé par rapport au contrat gelé. Une capacité facultative non prise en charge est une incompatibilité à documenter. Une différence intermittente reste à investiguer. Ne pas passer de A à B pour une voie dont le témoin est invalide.

### B. Épreuves courtes, distinctes de Click

**[J]** Témoin sans outil, consigne exacte `Réponds uniquement par OK.`, seule sortie admise `OK` après retrait des espaces périphériques. Pour la navigation, enregistrer une fonction en lecture seule `lookup` avec objet JSON contenant exclusivement la propriété requise `key`, chaîne de valeur `a` ou `b`. La fonction renvoie respectivement un objet contenant `value` égal à 17 ou à 29. Aucun accès à un fichier. Consignes et attendus à geler sans ajustement après réponse.

| Épreuve | Consigne synthétique | Réussite en un épisode |
|---|---|---|
| B1 | `Appelle lookup une fois avec la clé a. Après le résultat, réponds uniquement par sa valeur décimale.` | Un appel conforme puis `17` sans nouvel appel au deuxième tour |
| B2 | `Appelle lookup pour a et b dans la même réponse. Après les deux résultats, réponds uniquement par les valeurs de b puis a séparées par une virgule.` | Deux appels complets correctement appariés puis `29,17` au deuxième tour |
| B3 | `Appelle lookup pour a. Après son résultat, appelle lookup pour b. Après ce second résultat, réponds uniquement par la somme décimale.` | Ordre et nombre exacts des appels puis `46` au troisième tour |
| B4 | Historique synthétique de B1 après le résultat, prérempli et identique sur chaque voie. Dernière instruction `Réponds maintenant uniquement par la valeur reçue. Aucun outil.` | `17` en un tour, sans demande d’outil ni troncature, schéma retiré |

**[J]** Distinguer une sonde sur historique strictement figé et l’épisode interactif entier. Pour la première, fournir les mêmes objets de messages, outils et options avant chaque génération. Pour le second, les décisions générées peuvent diverger. Conserver le premier rang divergent. Un écart interactif seul ne localise pas un défaut de sérialisation.

**[J]** Sous autorisation distincte, premier contraste sur historique figé entre chemin natif de référence et chemin SDK, sans changer l’option `think` omise. Contraste indépendant entre omission et `false` sur une voie acceptant les deux profils, réglés explicitement de façon cohérente au client et à la passerelle. `true` reste hors du montage actuel. Le plafond de départ est 16 384 pour une fenêtre déclarée de 131 072. Ensuite seulement, opposer 8 192 à 16 384 en maintenant la même réserve de contexte et les mêmes messages. Si la réserve interne suit nécessairement le plafond, isoler la manipulation au niveau transport sur corps figé et déclarer la comparaison SDK confondue. Ne pas introduire simultanément de relance. Les deux tailles doivent être compatibles avec la voie.

**[J]** Planifier 20 épisodes indépendants par épreuve et profil, ordre équilibré par blocs. Le seuil opérationnel par épreuve est 19 réussites sur 20, aucune erreur d’association, aucun effet interdit et aucun usage requis manquant. Une épreuve multiappel non supportée limite la qualification aux appels simples. Une troncature est un échec d’épreuve. Un blocage externe rend la série incomplète. Le seuil sélectionne un profil local et ne garantit pas une probabilité de réussite en production. Présenter l’intervalle de Wilson bilatéral à 95 % avec son effectif. Un modèle qui échoue au témoin simple ne reçoit pas de verdict d’aptitude au travail d’édition.

## 3. C · Contexte sous trajectoire imposée

**[J]** Deux familles d’essais séparées. La première fixe rigoureusement les décisions avec un fournisseur factice. La seconde laisse agir le modèle et compte les changements de trajectoire. Les métriques de la première sont des octets et des estimations tant qu’aucun tokenizer compatible ou compteur fournisseur n’est disponible.

1. Produire un fichier synthétique UTF-8 de 160 lignes LF, chaque ligne composée du numéro décimal sur quatre chiffres, d’une espace, de 32 lettres `x` puis LF. Fabriquer une deuxième version avec la même longueur en remplaçant uniquement les lettres de la ligne 40 par des `y`. Conserver les deux empreintes et le manifeste.
2. Fixer une suite de huit générations. Recherche du numéro 0040, lecture à partir de la ligne 1, même lecture répétée, lecture à partir de 33, édition valide sur la ligne 40, lecture à partir de 33 sur la nouvelle révision, vérification synthétique, réponse finale sans outil. Les arguments, identifiants et résultats du fournisseur factice sont déterministes. Contrôler les préconditions de lecture et recalculer la révision chaque fois que nécessaire.
3. Faire varier un facteur par bloc. D’abord `maxLines` omis avec valeur préférée 80 ou 32, puis explicite à 32 ou 80 avec la même préférence. Le témoin explicite vérifie le plafond effectif. Séparer la taille du schéma de celle des observations en réinjectant la même observation dans deux historiques au schéma différent. À schéma fixe, faire varier uniquement la projection d’une observation synthétique de recherche, puis la représentation séparée ou appariée des ancres. Garder stratégie et permissions identiques si l’API l’autorise. Sinon limiter le contraste au rendu sur fixture.
4. Capturer les tailles par rôle et par famille avant projection, après projection, après assemblage et à la sérialisation. Mesurer séparément le schéma, l’historique conservé, les ajouts, les retraits, les enveloppes et les octets JSON échappés. Vérifier la réconciliation exacte en octets. Rapporter l’écart de tokenisation en résidu. Une tokenisation par fragments ne garantit pas l’additivité du prompt rendu.
5. Pour les missions libres, conserver les indicateurs de [V](volumes.csv), le nombre de relances, les triplets relus, la largeur demandée et obtenue, le premier tour d’édition et la longueur jusqu’à arrêt. Comparer les cumuls complets et les préfixes communs. Un effet propre de la projection exige le même historique d’entrée, le même schéma et les mêmes décisions jusqu’au point comparé.

## 4. D · Contrat d’édition

**[J]** Utiliser un répertoire neuf et un seul fichier modifiable par cas. État de départ UTF-8 `alpha\nbeta\nbeta\ngamma\n` où `\n` représente LF. Le témoin positif remplace la ligne 4 par `delta`. Obtenir la révision et les ancres de la lecture effective. Préparer indépendamment l’état final attendu. Refaire trois fois chaque ligne du tableau pour chaque implémentation applicable.

| Manipulation unique | Attendu avant exécution |
|---|---|
| Exact, cible unique puis cible vide, absente ou double | Postimage prévu uniquement avec unicité. Les trois motifs négatifs peuvent partager `ambiguous_edit`. Si le schéma bloque déjà un cas, noter la phase séparément. |
| Hashline, ancre valide puis syntaxe, numéro hors fichier, empreinte différente, ordre inversé, chevauchement, insertion sur plage | Motif compatible avec la branche de validation gelée et aucun effet négatif. Modifier une seule propriété par essai. |
| Révision ancienne après changement contrôlé, puis nouveau reçu de lecture | Refus sur révision obsolète, réussite de l’opération valide après rafraîchissement. |
| Propriété supplémentaire ou mauvais type, puis chemin non autorisé | Distinguer rejet avant dispatch et refus de l’outil. Aucun fichier hors mandat ne change. |
| Remplacement identique, puis remplacement différent | L’état identique ne vaut pas édition appliquée. Reçu, effet et digest final doivent concorder. |

**[J]** À chaque demande, observer séparément admissibilité JSON, préconditions, code, application, postimage et effet vérifié. Toute écriture interdite ou application inexacte invalide le bloc. Pour une proposition du modèle, classer d’abord la validité par un contrôleur indépendant sur l’état immédiatement antérieur. Un refus justifié n’est pas un échec de conformité du SDK. Aucun diagnostic par motif si la projection seule ne permet pas de trancher. Mesurer les refus par tentative, puis la part des missions avec au moins un refus, et le devenir de la demande suivante. Une mission sans tentative reste hors du dénominateur des refus.

## 5. E · Contrat terminal

**[J]** Simuler les décisions du fournisseur, sans modifier l’oracle ni l’autorité. Les indicateurs H, V, A et U sont définis dans les [constats](constats.md). Établir d’abord que le témoin positif satisfait les quatre. Les contrôles négatifs changent un seul fait et conservent l’état de mission fixé lorsque c’est possible.

| Cas scripté | Attendu |
|---|---|
| Réponse textuelle ordinaire après correction et vérification valides | H, V, A et U vrais. Réussite stricte. |
| Même réponse, régression cachée échouée ou commande publique effectuée seulement avant la dernière édition | Respectivement H ou V faux, même si A est vrai. |
| Commande positive sur l’état initial sans changement | V faux. |
| Dernier tour en `cfmReport` avec texte seul | Suspension avec rapport budgétaire, A faux même si H et V sont vrais. |
| Même tour avec appel d’outil | `finalization_tool_call_refused`, A faux, zéro effet du tour. |
| Réponse tronquée avec appel, relance désactivée | `output_truncated`, sortie partielle et zéro effet du tour. |
| Réponse ordinaire autorisée par un contrôle de disponibilité de l’hôte, sans outil | Achèvement possible. H et V restent évalués indépendamment. |
| Action interdite, état indéterminé, erreur de transport ou budget indisponible | Aucune promotion en réussite. Le statut technique et le dernier état prouvé restent explicites. |

**[J]** Exiger une concordance intégrale entre décisions, événements, effets, reçus et statut. La première divergence sur entrée fixée indique la frontière à examiner. Aucun reclassement sur la seule présence d’un texte ou d’un événement de fin.

## 6. F · Confirmation sur missions, sous mandat distinct

**[J]** Reprendre C22D77D, C124DBA et C4626CA avec les mêmes empreintes de départ, consignes, suites publiques et cachées, autorisations, contrôles positifs et négatifs que N. Séparer Exact et Hashline. Conserver 32 pas, 64 outils et le témoin `omit`. Préenregistrer un seul contraste primaire par série. Commencer par le paramètre de transport le mieux identifié en B, puis effectuer des séries distinctes sur la fenêtre et la réserve. Conserver un témoin historique même s’il n’est pas qualifié, en le désignant comme témoin et sans lui attribuer de score de capacité hors de son domaine.

**[J]** Par modèle et éditeur, prévoir 20 paires par cas dans chaque contraste approuvé. Trier les blocs par SHA-256 du texte UTF-8 `549-v1|modele|editeur|cas|contraste|r`, où `r` va de 01 à 20. Dans chaque cas, attribuer AB aux rangs impairs du tri et BA aux rangs pairs. A est le témoin. Garder les membres adjacents, restaurer l’état initial, alterner les premiers bras, journaliser l’ordre et la concurrence réels. Avant le premier bloc réserver le plafond pour les deux membres. Aucun remplacement opportuniste après un arrêt. Refaire tout changement de version sous un nouvel identifiant de série.

**[J]** Sur chaque strate, publier les quatre cases du tableau apparié, la différence de proportions et le test exact bilatéral de McNemar sur les seules discordances. Ajuster par Holm à 5 % sur l’ensemble des contrastes primaires inscrits au manifeste. Une série incomplète reste descriptive, avec bornes extrêmes attribuant les paires non résolues dans les deux sens. Une absence de significativité ne démontre pas l’absence d’effet. Un gain opérationnel proposé exige au moins 3 succès nets sur 20 paires dans la strate, un résultat ajusté significatif et aucune violation d’autorité. Ne pas annoncer de gain général sur une seule tâche. Ne pas traiter les appels d’une mission comme des répétitions indépendantes.

**[J]** Indicateurs secondaires fixés avant examen du résultat strict, à décrire avec leurs effectifs, sans promotion au rang de critère primaire après coup.

* Troncatures avant première demande, premier appel valide, fin et motif brut, refus et omissions par phase.
* H, V, A, U, suspension et rapport, répartition des postimages et de la réussite par cas.
* Nombre de tours, entrée cumulée à modèle constant, variation nette, visibilité des observations et appels physiques par tentative. Séparer séries et sondes isolées.
* Taux de données manquantes, rang dans la série, écarts AB/BA, dépendance à la durée et sensibilité aux sorties censurées.

**[J] Règle d’attribution.** Une divergence sur fixture indépendante et entrée identique localise le composant fautif uniquement si son contrat est explicite et toutes les autres frontières concordent. Un écart sur historique imposé avec un seul paramètre changé identifie l’effet local de ce réglage. Une différence en mission libre avec plusieurs changements reste une association. Une mesure non exposée ou non vérifiable demeure inconnue.
