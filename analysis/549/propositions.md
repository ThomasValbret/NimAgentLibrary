# Propositions d’implémentation · NimAgent et harnais de mesure

**[J] Périmètre.** Document de conception indépendant des [constats](constats.md) et du [protocole](protocole.md). Toutes les propositions sont à instruire. Aucune modification du SDK, des valeurs par défaut, des oracles, des branches de référence ou des résultats existants. Les chemins cités sont ceux de la [révision N](provenance.json).

## Priorité et responsabilité

| Priorité proposée | Responsable technique | Changement minimal | Preuve recherchée avant adoption |
|---|---|---|---|
| P0 | Collecteur QA et import documentaire | Registre des absences, provenance et filtre de publication | Chaque référence absente ou divergente est localisable sans exposer de charge utile |
| P0 | Adaptateur du fournisseur et passerelle de campagne | Métadonnées de requête et réponse, compteurs avec présence, corrélation des tentatives | Distinguer une sortie coupée, un appel retenu, une perte à la traduction et un refus avant POST |
| P1 | Hôte et politique de fin | État de fin explicite et preuve de disponibilité pour répondre | Distinguer une tâche vérifiée, une réponse ordinaire et un rapport de suspension |
| P1 | Module de travail et journal | Reçu typé par demande et non-application explicite | Identifier la précondition fautive et la suite de chaque refus |
| P2 | Assembleur, projection et instrumentation du fournisseur | Volumes par source et phase de rendu | Mesurer le coût marginal à décisions identiques et le coût complet en mission libre |
| P3 | Harnais de qualification | Profils expérimentaux versionnés et facultatifs | Promouvoir uniquement des réglages qualifiés par le protocole |

## Contraintes d’architecture

**[J]** Garder `defaultConfig()`, les profils existants, `newAgent(config = …)` et les modules explicites. Le rôle ne confère aucun droit. La sélection du fournisseur et ses capacités sont orthogonales au rôle. Aucune fabrique par modèle, éditeur ou métier, aucun second moteur ReAct. Les constructeurs du panel Click restent des consommateurs du SDK. L’hôte possède la définition du succès et l’autorité d’évaluer le dépôt. Le SDK possède les transitions, la sécurité et le journal. Le banc de qualification possède les seuils et l’ordre des essais.

**[J]** Réutiliser les événements et les identifiants en place. Préférer une projection versionnée et un observateur optionnel à la duplication des objets de messages. Ajouter des champs compatibles en lecture, avec absence explicite pour les anciens formats. Une instrumentation désactivée ne doit modifier ni schéma d’outil, rendu, cache, budget d’inférence, permission, ni décision. Vérifier cette invariance avec un fournisseur synthétique.

## 1. Contrat de publication et inventaire

**[J]** Produire un index de qualité distinct de l’archive. Chaque anomalie porte la source figée, le chemin du fichier, la clé de cellule, le numéro de ligne gzip ou JSONL, la phase, le champ, la raison et la conséquence analytique. Distinguer absent du format, non applicable, non lancé, bloqué, tentative incomplète, illisible, masqué, divergent et non vérifiable. Référencer une récupération par deux identifiants de publication reliés à une seule identité d’essai. Conserver les deux valeurs quand deux canaux divergent. Les [écarts de la 549 et du gel](ecarts.jsonl) constituent un exemple en lecture seule.

**[J]** Au stade de publication, construire une projection par liste explicite de champs et d’énumérations. Refuser les clés inconnues, valeurs libres, adresses, chemins locaux, prompts, journaux de messages, arguments, résultats bruts, en-têtes et texte de raisonnement. Limiter les tailles et vérifier les séquences de JSON multilignes avant export. Sur échec, suspendre uniquement la publication de la pièce et indiquer son absence. Ne pas modifier le résultat métier ni réécrire l’original.

**[J]** Sur les diagnostics, utiliser des alias locaux au run pour chemins, révisions et appels. Une empreinte brute d’un fragment court ou confidentiel peut être devinée. Réserver les empreintes publiques aux fichiers et configurations dont la publication est déjà permise. Les témoins de confidentialité utilisent des sentinelles fictives, y compris marqueur de masquage, entrée déjà masquée, valeur coupée entre champs et JSON invalide. Aucun stockage du texte suspect, même quand un contrôle échoue. Voir [revue locale](confidentialite.md).

## 2. Transport et capacité des modèles

**[J]** Points d’extension possibles dans `src/nimagent/providers/base.nim`, `providers/ollama.nim`, `messages.nim`, `scripts/qa/campaign_gateway.py` et `campaign_live.py`. Instrumenter la sortie du constructeur de requête, la sortie validée de la passerelle, l’arrivée de la réponse et la sortie du parseur. Pour chaque frontière, observer uniquement les métadonnées suivantes.

| Groupe | Champs minimaux proposés |
|---|---|
| Identité | Run, essai, étape, action, tentative logique, POST physique éventuel, rang, horodatage monotone, version du contrat et modèle servi si attesté |
| Options | Protocole, mode de flux, fenêtre et génération demandées, effort, présence et valeur de `think`, profil autorisé, refus et phase de refus |
| Réponse | `done`, motif natif sur liste autorisée ou valeur inconnue, motif normalisé, type de message, présence et octets du contenu, nombre d’appels, nombre retenu et raison |
| Raisonnement | Présence distincte de l’absence, type, longueur en octets si exposée, existence d’un compteur attesté. Aucun texte collecté. |
| Outils | Rang de l’appel, identifiant opaque par tour, origine fournie ou synthétique, nom admis, type JSON des arguments, taille, nombre de retours appariés et violations |
| Usage | Présence, valeur et origine pour entrée, génération, raisonnement, cache et total. Séparer total calculé du total fourni, montant réservé du montant réglé. |

**[J]** Réutiliser `TokenUsage.counterPresence` et `hasCounter` dans `src/nimagent/messages.nim` 11–56. Ne jamais déduire les jetons de raisonnement de la différence entre le compteur de sortie et la taille du texte. Conserver une catégorie inconnue. Une erreur de passerelle avant expédition doit porter une tentative sans POST, même si les compteurs physiques précédents sont complets. Permettre aussi plusieurs POST réels pour une tentative relancée.

**[J]** Côté Ollama, garder la différence entre effort omis et effort explicite. Une politique de raisonnement supplémentaire relève des capacités déclarées de l’adaptateur et d’une validation concordante de la passerelle. Ne pas envoyer un paramètre sans support du service. Ne pas forcer `think=false` pour un alias particulier. Si le contrat documenté d’un fournisseur exige une continuité de raisonnement, étudier un mécanisme opaque, éphémère, spécifique à l’adaptateur et exclu du journal. Sans preuve d’exigence et de bénéfice en A/B, aucune réinjection.

**[J]** Appairer les outils par session, tour, rang et identifiant quand il est présent. Distinguer identifiant interne et identifiant requis sur le fil. Vérifier les retours dupliqués, absents, hors ordre et les identifiants synthétiques répétés. Sur ambiguïté, ne pas inventer une association. Conserver l’invariant de zéro effet avant validation d’une réponse complète. Une troncature avec propositions d’outils ne doit jamais provoquer l’exécution de leur préfixe. Toute stratégie de relance reste une option séparée avec budget, limite et preuves propres.

## 3. Contrat de fin

**[J]** Séparer dans le reçu la raison d’entrée dans le dernier tour, le mode `cfmNone/cfmAnswer/cfmReport`, l’exposition des outils, la réponse produite, les appels retenus, l’état de contrôle final, la cause de suspension et l’existence d’un rapport. Conserver les événements de cycle de vie indépendants du succès métier. Voir `src/nimagent/core/execution.nim` et `core/private/execution_loops.nim`.

**[J]** Pour évaluer une autre politique, comparer au témoin actuel une décision facultative de disponibilité de l’hôte, selon les mécanismes génériques déjà présents. L’hôte peut attester une édition connue, un état stable, une vérification publique positive sur cet état et l’absence d’action en attente. Toute nouvelle écriture invalide cette preuve. La décision autorise seulement une tentative de réponse ordinaire dans le budget restant. Les tests cachés restent hors de l’agent. Interdire l’usage de leur résultat comme signal d’arrêt ou de reprise.

**[J]** Conserver la suspension quand la seule autorisation est de produire un rapport budgétaire. Si un outil est demandé pendant la clôture, retenir l’appel, ne produire aucun effet et journaliser le motif. Une reprise éventuelle doit être une transition explicite, bornée et vérifiable. Ne jamais transformer rétrospectivement une suspension en achèvement. Les essais E du protocole constituent les critères de conformité.

## 4. Éditeurs et boucles de correction

**[J]** Étendre les observations du module explicite de travail, `src/nimagent/tools/work_tools.nim` et `edit_formats.nim`, puis la collecte de `tests/campaigns/catalogue_repair_worker.nim`. Relier une demande à son contrat, son résultat et son effet avec l’identifiant d’action existant. Garder les codes actuels en catégorie principale. Les détails complémentaires restent bornés et indépendants de l’oracle.

* **Exact.** Distinguer cible vide, introuvable, unique ou multiple, sans conserver le texte ni une empreinte de celui-ci. Rapporter séparément précondition de révision, autorité et résultat d’application.
* **Hashline.** Conserver catégorie d’ancre, rang du premier intervalle rejeté, sens de l’ordre, chevauchement, présence d’une lecture correspondante et égalité de révision. Ne pas publier de ligne de code ou d’ancre réelle.
* **Les deux.** Distinguer refus de schéma, refus de droit, refus métier par l’outil, état inchangé, effet confirmé, effet inconnu et échec d’application. Le champ `applied` et le changement de révision doivent rester distincts du succès technique de l’outil. Ne jamais remplacer automatiquement une ancre ambiguë ni relâcher les contrôles.
* **Après refus.** Mesurer relecture, rafraîchissement de révision, correction du contrat, nouvel essai, arrêt et résultat au prochain tour. N’évaluer un retour utilisateur plus précis que dans un bras séparé. Le message lui-même modifie le contexte.

## 5. Contexte et volumes

**[J]** Réutiliser le manifeste de l’assembleur, la projection d’outil et le journal. Émettre un relevé avant sélection, après assemblage et au rendu fournisseur. Classer instructions système et hôte, mission utilisateur, texte assistant, appels et arguments, résultat brut et visible de chaque famille, ancrages, indices d’effort, schéma, références, artefacts et enveloppes. Les classes additives d’une même phase doivent être mutuellement exclusives. Une observation brute et sa projection appartiennent à deux phases.

**[J]** Pour une lecture, distinguer préférence, demande explicitement renseignée, plafond, lignes complètes, éventuel fragment final, octets visibles, numéros d’alias et raison d’arrêt. Pour une recherche, compter résultats, extraits et octets. Pour chaque tour, mesurer nouveaux messages, messages conservés, retirés, résumés et externalisés ainsi que l’identité de l’estimateur. Consigner cache et compaction seulement s’ils sont observés. Conserver les totaux d’entrée, les estimations locales et un résidu de rapprochement.

**[J]** Avant toute réduction automatique du contexte, examiner les trajectoires déterministes puis les missions libres. Une économie sur un préfixe peut disparaître si une lecture ou un tour supplémentaire devient nécessaire. Aucune modification globale de la largeur de lecture, du plafond de sortie ou de la stratégie d’édition ne découle de ce document.

## Décisions indépendantes

**[J]** La projection de diagnostic, les politiques expérimentales et un éventuel changement de comportement par défaut doivent faire l’objet de décisions séparées. La première étape peut se limiter à rendre les mesures disponibles sur fixtures synthétiques. Le [protocole](protocole.md) fixe les critères de passage. Aucune autorisation d’implémentation, de dépense, de publication externe ou de fusion n’est déduite des résultats.
