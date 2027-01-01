# Expedition · un agent graphique et en terminal pour les missions longues

[English](expedition.md) · [Fichier Nim de l’agent](../../examples/agents/expedition.nim) · [Test reproductible](../../tests/expedition_acceptance.py) · [Manuel du SDK](sdk.fr.md)

**Lancez l’exécutable pour ouvrir la fenêtre.** Placez votre code dans `project/` et vos textes de référence dans `documents/`. Décrivez le résultat attendu dans votre langue. Si vous préférez tout faire dans le terminal, lancez le même programme avec `--tui`. Pour utiliser le terminal sans quitter la fenêtre, cliquez sur **Terminal**.

Expedition reprend une manière de travailler proche de celle d’Oh My Pi. Un agent local peut planifier une mission, rechercher des preuves, consulter deux sous-agents spécialisés, revoir sa stratégie, modifier les fichiers Git autorisés et montrer les traces de ses actions. Il utilise le terminal, les outils et la fenêtre native du SDK. Il n’importe ni Oh My Pi ni ses extensions. Il ne lance aucun service de flotte et ne contient aucun modèle d’inférence.

[Premier lancement](#premier-lancement) · [Dossiers](#dossiers) · [Fenêtre](#fenetre) · [Apparence](#apparence) · [Missions longues](#missions) · [Exercices](#exercices) · [Terminal](#terminal) · [Composition](#composition) · [Preuves et reprise](#reprise) · [Vérifications](#verification)

<a id="premier-lancement"></a>
## 1. Premier lancement

### Si vous avez reçu un exécutable

1. Placez le programme en dehors des deux dossiers de sources. Utilisez un compte privé et un disque local. L’agent conserve des conversations et des résultats d’outils lisibles sur disque.
2. Installez [Ollama](https://ollama.com/) ou préparez l’accès à un service compatible. L’adresse par défaut est `http://localhost:11434`. Si la variable `OLLAMA_HOST` existe, contrôlez son adresse **avant tout envoi**. Un serveur distant peut recevoir du code, des extraits et l’historique.
3. Pour la configuration initiale, exécutez une fois `ollama pull llama3.2`. Cette commande télécharge le modèle. Vérifiez son nom exact avec `ollama list`. Si le service est arrêté, lancez l’application Ollama ou exécutez `ollama serve` dans un autre terminal. Choisissez un modèle capable d’appeler des outils et prévoyez assez de mémoire pour une fenêtre de 32 768 jetons. Un modèle à l’aise en conversation peut échouer à utiliser les outils.
4. Lancez `expedition` sous Linux ou `Expedition.exe` sous Windows. Vous pouvez explorer l’interface, les réglages et les anciennes traces avant de démarrer le modèle. La première inférence a besoin du service. Linux utilise GTK 3 et une session graphique. Windows utilise Win32. Pour lire une erreur au démarrage, lancez le programme depuis un terminal.
5. Les deux dossiers de sources sont vides lors d’une première installation. Dans **Commandes**, choisissez `progress` puis **Exécuter** pour lire leurs chemins. Copiez un petit texte brut dans `documents/`. Relancez l’agent pour repartir d’un inventaire à jour.
6. Dans **Conversation**, formulez une demande et cliquez sur **Envoyer**. Par exemple, « Retrouve la date d’approbation dans le compte rendu. Cite la phrase, le fichier et la ligne. Si tu ne peux pas ouvrir la source, dis-le. » Vérifiez dans **Traces** qu’une lecture a eu lieu et comparez la citation avec le texte original.

![Fenêtre GTK réelle et réponse documentaire simulée](../assets/expedition/chat.png)

Les captures proviennent de l’application Linux utilisée avec un serveur Ollama simulé. Les lectures documentaires sont réelles. Les réponses, les compteurs de jetons et les dates du cas d’école sont illustratifs.

### Si vous avez le dépôt

Utilisez cette révision de développement. La version publiée v0.5.1 est antérieure à cet exemple. Prévoyez Nim 2.4 ou supérieur, un compilateur C, Git pour l’exercice d’édition et les bibliothèques nécessaires à votre système. Conservez le profil standard du SDK. Le fichier `config.nims` du dépôt active TLS. Aucun contrôleur séparé, navigateur, moteur JavaScript ou paramètre `-d:withCli` n’est requis.

Sous Linux, placez-vous à la racine du dépôt puis exécutez ces commandes.

~~~sh
nim --version
mkdir -p build
nim c --path:src -d:release --opt:size -o:build/expedition examples/agents/expedition.nim
./build/expedition --help
./build/expedition
~~~

Sous Windows, utilisez PowerShell dans un environnement de développement Nim.

~~~powershell
nim --version
New-Item -ItemType Directory -Force build | Out-Null
nim c --path:src -d:release --opt:size -o:build/Expedition.exe examples/agents/expedition.nim
.\build\Expedition.exe --help
.\build\Expedition.exe
~~~

Sous Windows, gardez un exécutable capable d’utiliser la console pour que `--tui` dispose d’une entrée et d’une sortie. Une fenêtre de console peut accompagner le panneau graphique. Pour les fournisseurs distants en HTTPS, installez les bibliothèques OpenSSL compatibles. Consultez la [configuration des fournisseurs](../provider_setup.md) et les [plateformes prises en charge](../reference/platforms.md).

<a id="dossiers"></a>
## 2. Dossiers et options de démarrage

Le dossier de base est `NimAgent/Expedition` dans votre dossier utilisateur. Il reste le même quel que soit le répertoire depuis lequel vous ouvrez le programme. L’agent crée les dossiers manquants. Choisissez une base distincte par client ou par niveau de confidentialité. Voici un exemple une fois les fichiers ajoutés.

~~~text
Expedition/
├── project/                  code et autres fichiers du projet autorisé
│   ├── .git/                 nécessaire pour modifier les fichiers
│   └── app.nim
├── documents/                corpus de référence en lecture seule
│   └── minutes.txt
└── state/
    └── main/                 une session, un seul processus en écriture
        ├── records.jsonl     enregistrements ordonnés du SDK
        ├── artifacts/        preuves et résultats d’outils
        └── index/            état documentaire créé si nécessaire
~~~

| Option | Effet | Exemple |
|---|---|---|
| Aucune | Ouvre la fenêtre avec son onglet Terminal, la session `main` et les sources en lecture seule | `./build/expedition` |
| `--tui` | Démarre directement dans un terminal interactif | `./build/expedition --tui` |
| `--home DIR` | Utilise cette base et ses trois sous-dossiers. Un chemin relatif part du répertoire courant | `--home "./revue A"` |
| `--session ID` | Crée ou rouvre la session choisie. Utilisez de 1 à 100 lettres ASCII, chiffres, tirets ou tirets bas | `--session version_7` |
| `--model NOM` | Choisit le modèle Ollama initial. Donnez son nom local complet | `--model llama3.2:latest` |
| `--edit FICHIER` | Autorise la modification de ce fichier Git pendant la vie du programme. Répétez l’option pour chaque fichier | `--edit src/app.nim --edit tests/app_test.nim` |
| `--nim-check FICHIER` | Sous Linux, autorise aussi la commande fixe `nim check FICHIER` pour un fichier `.nim` déjà indiqué par `--edit` | `--edit app.nim --nim-check app.nim` |
| `--help` | Affiche l’aide puis quitte avant la création des dossiers et de la session | `./build/expedition --help` |

Séparez l’option et sa valeur par une espace. Entourez les chemins contenant des espaces de guillemets. Dans les noms de fichiers à modifier, utilisez `/` sur les deux plateformes. Partez de la racine du projet, sans préfixe `project/` ni `./`. Les chemins absolus d’édition, les composants cachés, les remontées vers un parent et les fichiers manquants sont refusés. Évitez les liens symboliques dans la base, ses enfants et la session. Choisissez des dossiers ordinaires que vous maîtrisez. L’agent peut lire les arborescences autorisées au-delà de la liste des fichiers modifiables. Placez les clés, sauvegardes, journaux et fichiers étrangers à la mission en dehors des deux arborescences.

**Pour travailler sur un dépôt existant**, placez une copie de travail dédiée dans `DIR/project`. Vous pouvez cloner votre dépôt avant de lancer l’agent, par exemple avec `git clone --no-local /chemin/vers/depot "$HOME/revue-A/project"`. Lancez ensuite le programme avec `--home "$HOME/revue-A"`. Les modifications non validées dans le dépôt d’origine seront absentes du clone. Ne clonez rien sur une copie de travail existante. Choisissez une autre base pour un autre projet. Deux identifiants de session séparent les historiques mais gardent accès aux mêmes sources.

<a id="fenetre"></a>
## 3. La fenêtre, de gauche à droite

| Élément | Utilisation |
|---|---|
| **Conversation** | Saisissez une demande ordinaire. **Envoyer** la soumet. **Arrêter** demande une interruption. **Activité** montre les derniers événements. La vue conserve 40 blocs et abrège les longs résultats. |
| **Niveau de détail**, **Appliquer** | Choisissez le réglage à gauche, sa valeur à droite, puis appliquez. Passez à `detailed` ou `expert` pour faire apparaître davantage de commandes. Les droits restent identiques. |
| Ligne du fournisseur et du modèle | Sélectionnez l’adaptateur, tapez l’identifiant exact, puis cliquez sur **Changer de modèle** entre deux tours. Contrôlez l’en-tête et les identifiants de connexion avant tout envoi. |
| **Télémétrie** | Comparez le cumul de session et la dernière exécution. Examinez les appels, durées, résumés, refus, actions incertaines, modèles, jetons et coûts estimés. |
| **Contexte** | Examinez la dernière sélection envoyée au modèle. Vérifiez le budget, la réserve de sortie, les outils, les tours retenus ou écartés, les fragments, les skills et le résumé. |
| **Traces** | Parcourez les événements par pages de cinq. Cet agent autorise l’affichage détaillé. Gardez cette vue privée. |
| **Commandes** | Choisissez `progress`, `mission` ou `advance`. Pour `mission`, entrez l’objectif dans le champ de valeur. Cliquez sur **Exécuter**. Le résultat apparaît dans cet onglet. Le terminal retrouve le même objectif. |
| **Session** | Choisissez des skills Markdown de confiance, sauvegardez ou chargez une copie. Pour un fournisseur distant compatible, saisissez la clé uniquement dans le champ masqué. |
| **Terminal** | Retrouvez le terminal du SDK dans la fenêtre. Essayez `/help` ou `/menu`. **Compléter** propose les commandes disponibles. `/quit` revient à Conversation. |

**Une seule opération à la fois.** Les deux vues partagent la session, le fournisseur, les autorisations, les outils mis en pause et le budget restant. Attendez la fin d’une opération avant d’en démarrer une autre. Vous pouvez consulter la télémétrie, le contexte et les traces pendant une exécution ordinaire. Fermez la fenêtre avant de lancer le terminal autonome sur la même session. Ouvrez une session différente pour une conversation indépendante. Évitez les éditions simultanées d’une même copie de travail.

![Le terminal intégré poursuit la conversation](../assets/expedition/terminal.png)

<a id="apparence"></a>
### Choisir une apparence et explorer les réglages

Le sélecteur du bandeau change la fenêtre et son terminal intégré entre deux tours. **Dune** est le thème initial. Les sept pictogrammes représentent une bulle, un signal, des couches, une page, des curseurs, un dossier et une invite de terminal. Le nom reste affiché à côté de chaque icône. L’onglet sélectionné est aussi souligné.

| Apparence | Repères dans la fenêtre | Commande dans le terminal |
|---|---|---|
| Dune | Gris bleu sombre, texte sable, action dorée, sélection indigo | `/theme dune` |
| [Indigo](../assets/expedition/indigo.png) | Fond indigo, contours plus anguleux, accents lilas et cyan | `/theme indigo` |
| [Papier](../assets/expedition/paper.png) | Ivoire, encre sombre et boutons arrondis | `/theme papier` |

Tapez `/theme` pour lire le choix courant. La préférence reste locale pendant l’exécution. Pour retrouver systématiquement Indigo, définissez `NIMAGENT_THEME=indigo` avant de démarrer. Sur Linux, essayez `NIMAGENT_THEME=indigo ./expedition --tui`. Dans PowerShell, exécutez `$env:NIMAGENT_THEME = "indigo"` puis `.\Expedition.exe --tui`. Les noms admis sont `dune`, `indigo` et `papier`. Dans un terminal autonome, le fond et la police restent ceux de votre émulateur. Utilisez un fond clair avec Papier. `NO_COLOR` désactive les couleurs ANSI.

![Palette du terminal Linux avec une étape sélectionnée](../assets/expedition/palette.png)

**Exercice sans inférence**. Passez du niveau simple au niveau détaillé.

1. Lancez `/palette` dans le terminal autonome et tapez `niveau`. La liste se réduit à mesure que vous écrivez. La dernière ligne indique le nombre de correspondances. La valeur de la ligne sélectionnée apparaît juste au-dessus.
2. Choisissez avec **↑** ou **↓** et validez avec **Entrée**. À l’invite de valeur, saisissez `2` ou `detailed` et validez. Une valeur vide annule le changement.
3. Utilisez **Ctrl+U** pour retirer le filtre. Vérifiez que de nouveaux réglages sont proposés, puis **Échap** pour sortir. `/settings` confirme les valeurs. La commande directe équivalente est `/level detailed`.
4. Dans la fenêtre, dans un petit terminal ou sans couleurs, essayez `/palette niveau`. Tapez `1` pour ouvrir le résultat puis `2` pour le niveau détaillé. Tapez `*` pour tout afficher, `0` pour quitter. `/menu` donne toujours accès à ce mode numéroté.

Pour retrouver une commande, utilisez `/` ou `/commands pro`. Dans **Terminal**, cliquez sur **Compléter** avec un champ vide ou un préfixe comme `/th`. Une correspondance unique remplit le champ. Si plusieurs existent, choisissez une ligne puis **Insérer**. Relisez le texte, ajoutez les paramètres puis validez. Seules les commandes autorisées sont proposées. Le sélecteur de réglages ne demande jamais de clé.

<a id="missions"></a>
## 4. Missions longues

Une **session** conserve l’historique, les objectifs, les preuves et les budgets. Un **objectif** décrit une demande qui survit au redémarrage. Une **exécution** est une tentative bornée. Un **plan** est une réponse du modèle qui oriente les étapes de cette tentative. Utilisez une demande ordinaire pour une petite tâche. Enregistrez une mission si vous avez besoin de retrouver son objectif, ses observations et le déroulement du travail.

### Créer, examiner et faire avancer une mission

1. Définissez le critère de réussite, les éléments modifiables, les citations attendues et les conditions d’arrêt. Pour approuver le plan avant toute modification, **démarrez en lecture seule** et demandez simplement une proposition de plan. La stratégie par défaut enchaîne la planification et l’exécution.
2. Ouvrez **Commandes**, choisissez `mission` et saisissez l’objectif sans barre oblique. Exécutez une fois. Le SDK enregistre l’objectif sans appeler le modèle. Le nouvel objectif devient actif et les précédents restent consultables.
3. Choisissez `progress`. Contrôlez les dossiers, les droits Git, l’objectif, son identifiant et sa phase. Vous verrez aussi la dernière référence d’exécution et la condition de reprise si elles existent.
4. Choisissez `advance`. Cette commande demande une seule progression de l’objectif actif. Elle peut mobiliser de nombreux appels d’outils et d’inférence. Examinez la phase obtenue, le résultat, la réponse et les traces. Le raccourci reste utilisable après un redémarrage avec la même base et la même session.
5. Vérifiez les affirmations importantes. Avant une nouvelle progression, consultez les actions à éclaircir, le budget restant et la phase de l’objectif. Un objectif arrivé à son terme peut restituer le résultat enregistré sans nouvelle inférence.

![Résultat de la commande advance avec la phase de l’objectif et l’identifiant d’exécution](../assets/expedition/mission.png)

Dans le terminal, saisissez ces lignes une par une en attendant chaque fois le retour de l’invite.

~~~text
/mission Compare les notes de version et l’implémentation. Cite les divergences et propose des vérifications. Ne modifie rien.
/progress
/advance
/activity
/goal list
~~~

Pour un ancien objectif, utilisez `/goal show ID` et `/goal advance ID` avec l’identifiant exact obtenu par `/goal list`. `/goal start TEXTE` enregistre un objectif. `/goal cancel ID` l’annule sans revenir sur les actions passées. `/goal inform ID TEXTE` fournit une consigne humaine uniquement après une pause sûre marquée `operator_intervention_required`. Cette commande ne résout ni une écriture incertaine ni un refus d’autorisation.

| Résultat affiché | Décision à prendre |
|---|---|
| `final_answer_received` ou `completed_unverified` | Le modèle a répondu. Comparez les citations, le diff et les tests aux critères de réussite. Relancer `advance` sur cet objectif terminé restitue son état. Créez un objectif de suivi pour un travail supplémentaire. |
| `progress_observed` | Examinez l’observation et l’action suivante. Poursuivez si le travail restant le justifie. |
| `suspended` | Lisez la condition de reprise. Traitez l’information manquante, la répétition, le budget épuisé ou le problème de sûreté. |
| `reconcile_interrupted_run` ou une action indéterminée | Arrêtez les opérations. Inspectez les fichiers réels, les reçus et les artefacts. Conservez l’état d’origine et utilisez les procédures du SDK permettant à l’hôte de lever l’incertitude avant de poursuivre. |
| `failed` ou `cancelled` | Analysez l’échec ou l’annulation. Enregistrez un nouvel objectif lorsque vous êtes prêt. |
| `verified_success` | Il faut un vérificateur disposant de preuves. Expedition ne possède aucun vérificateur universel pour les objectifs libres. Une réponse convaincante ou la réussite d’un outil ne suffit pas. |

**Pour une mission de plusieurs jours**, découpez le travail en livrables. Pour chacun, demandez une note de reprise avec l’objectif, les constats validés, les révisions, les fichiers modifiés, les contrôles exécutés, les incertitudes, les blocages et la prochaine action. Produisez cette note avant d’épuiser le budget. Conservez-en une copie relue hors de la session. Une nouvelle session aura besoin de ses propres consignes. Le programme ne tourne pas en arrière-plan après fermeture et ne promet aucune conclusion autonome.

<a id="exercices"></a>
## 5. Trois exercices

### A. Confronter deux documents

Créez une base ou choisissez-en une sans données sensibles. Dans `documents/`, créez ces deux fichiers UTF-8 avec votre éditeur de texte habituel.

| Fichier | Contenu |
|---|---|
| `brouillon.txt` | L’équipe Orchard a proposé le 12 avril. L’approbation restait en attente. |
| `compte-rendu.txt` | L’approbation d’Orchard a été signée le 16 avril. La date de lancement reste ouverte. |

Utilisez cette consigne dans Conversation ou comme objectif de mission.

> Établis la chronologie d’Orchard. Demande à sourceReview de vérifier ce qui a été signé. Relis toi-même les deux originaux. Fais un tableau distinguant proposition, approbation et lancement. Pour chaque affirmation étayée, indique une courte citation, le fichier, la ligne et la révision. Laisse inconnues les dates sans preuve.

Vérifiez que le 12 avril correspond à la proposition, le 16 avril à l’approbation et qu’aucune date de lancement n’est avancée. Examinez les résultats des outils. Toute citation sans passage correspondant reste à justifier. Pour un PDF scanné, fournissez d’abord une transcription UTF-8 contrôlée. Gardez l’original et une correspondance des pages pour vos vérifications.

### B. Examiner le code puis autoriser une modification précise

L’exercice Linux suivant crée un dépôt jetable avec une identité Git locale valable pour un seul commit, sans serveur distant. Exécutez les commandes dans le même terminal, depuis la racine du dépôt du SDK.

~~~sh
LAB="$(mktemp -d)"
mkdir -p "$LAB/project"
printf 'proc backlog(): int = 3\necho backlog()\n' > "$LAB/project/app.nim"
git -C "$LAB/project" init -q
git -C "$LAB/project" add app.nim
git -C "$LAB/project" -c user.name=Example -c user.email=example@example.org commit -qm baseline
./build/expedition --home "$LAB" --session review
~~~

Demandez « Retrouve la fonction qui renvoie la taille du retard. Consulte codeReview sur les endroits où elle est appelée. Propose la modification minimale pour obtenir 4 et explique comment la vérifier. Ne change rien. » Fermez l’application et vérifiez que `git -C "$LAB/project" diff` n’affiche aucune différence.

Pour autoriser uniquement l’édition, lancez la commande suivante puis donnez la consigne.

~~~sh
./build/expedition --tui --home "$LAB" --session patch --edit app.nim
~~~

> Utilise workRead sur app.nim. Remplace uniquement la valeur de retour de backlog, de 3 à 4. Utilise la révision actuelle, puis relis le fichier. Indique la différence exacte et ce qui reste à tester.

Fermez avec `/quit`. Examinez `git -C "$LAB/project" diff -- app.nim` et `git -C "$LAB/project" diff --check`. Seule la valeur `3` doit être remplacée par `4`. La décision de valider la modification et de créer un commit vous appartient.

**Contrôle Linux facultatif.** Dans un environnement isolé et si vous faites confiance au dépôt et au code candidat, ajoutez `--nim-check app.nim` à la commande de démarrage en édition. Demandez le résultat de `nimCheck`, son code de sortie et ses diagnostics. Le modèle peut sélectionner cette commande fixe plusieurs fois, dans la limite de son budget. Le délai par défaut est de 30 secondes. `nim check` analyse le code Nim et peut exécuter des macros, des scripts de configuration et du code à la compilation. Il ne prouve pas le comportement du programme. L’environnement restreint du processus ne garantit aucune isolation réseau. N’activez cette option que si vous acceptez l’exécution du code candidat. Pour d’autres langages ou des suites complètes, lancez les vérifications appropriées séparément.

### C. Confronter le code et un référentiel sur plusieurs exécutions

1. Préparez une copie de travail propre et le corpus de référence. Démarrez une session neuve en lecture seule.
2. Enregistrez une mission pour lister les exigences avec leur source primaire, leur ligne et leur révision. Demandez à `sourceReview` de relever les formulations contradictoires. Exigez une catégorie « inconnu ».
3. Dans la même session, créez une deuxième mission pour relier chaque exigence aux fonctions et aux tests. Demandez à `codeReview` de chercher un contre-exemple. Attendez un tableau présentant les chemins exacts et les cas sans couverture.
4. Validez le tableau. Relancez l’agent avec les autorisations d’édition correspondant aux seuls fichiers approuvés. Demandez la modification minimale et une note de reprise. Séparez les vérifications vraiment exécutées des suggestions de tests.
5. Contrôlez le diff, lancez des tests indépendants et rapprochez le résultat des exigences d’origine. Fermez le programme en mode édition. Rouvrez-le en lecture seule pour une revue finale. Pour éviter l’influence des réponses précédentes, ouvrez une session neuve et fournissez uniquement les preuves relues.

<a id="terminal"></a>
## 6. Référence du terminal

Ces commandes sont utilisables dans **Terminal** et en mode `--tui`. Dans **Conversation**, formulez vos demandes en langage naturel. L’onglet **Commandes** présente les noms sans barre oblique. Les commandes de lancement s’exécutent dans le terminal du système.

| Commande | Fonction |
|---|---|
| `/theme`, `/theme papier` | Lire ou changer le thème de cette interface. |
| `/palette`, `/palette niveau` | Chercher un réglage visible par nom ou identifiant. |
| `/help`, `/`, `/menu` | Afficher l’aide, retrouver une commande ou modifier les réglages de façon interactive. Entrez `0` pour quitter le menu. |
| `/settings`, `/activity` | Afficher la configuration actuelle ou jusqu’à 12 événements récents. |
| `/level simple`, `/level detailed`, `/level expert` | Commencer avec les choix principaux, faire apparaître la mémoire et les interrupteurs, puis examiner toutes les limites. |
| `/strategy plan` | Produire un plan numéroté sans appeler d’outil, puis travailler avec les outils. Choix initial. Un plan tronqué interrompt l’enchaînement. |
| `/strategy react` | Alterner actions et observations sans requête de planification séparée. Le terminal interactif peut recevoir une réponse progressive. |
| `/strategy direct` | Demander une réponse directe. Convient pour reformuler un texte fourni. Ne vous en servez pas pour attester une nouvelle lecture de fichier. |
| `/steps 16` | Choisir un plafond de 1 à 48 étapes par exécution. Gardez une marge pour la synthèse. |
| `/recent 6` | Privilégier de 1 à 12 tours récents dans le contexte du modèle. L’historique persiste sur disque. |
| `/repeats 3` | Régler le seuil indépendant des lectures identiques entre 2 et 4 tours. La métacognition peut intervenir avant. |
| `/tool-codereview false`, `/tool-sourcereview false` | Suspendre un des sous-agents. Utilisez `true` pour le réactiver. La suspension s’applique aux appels à venir. Elle n’arrête pas un enfant déjà lancé. |
| `/tool-workedit false`, `/tool-workcommand false` | Suspendre une autorisation d’édition ou d’exécution existante. Chaque réglage nécessite le module correspondant au lancement. |
| `/model MODÈLE`, `/provider FOURNISSEUR MODÈLE` | Changer de modèle, ou de fournisseur et de modèle, entre deux tours. Utilisez `/model -- MODÈLE` si un préfixe risque d’être interprété comme un fournisseur. |
| `/mission TEXTE`, `/progress`, `/advance` | Enregistrer un objectif durable, le consulter et le faire avancer une fois. `/goal list` expose les fiches complètes. |
| `/queue`, `/interrupt TEXTE` | Consulter la file ou demander une interruption avec une nouvelle consigne lorsque le terminal le permet. Pour le traitement dédié des interruptions de mission, utilisez `/goal advance ID`. Attendez le résultat. |
| `/clear`, `/quit` | Effacer l’écran ou quitter le terminal. Effacer l’écran conserve la session et son journal. |

Pour une première revue sobre en appels, entrez `/level detailed`, puis `/steps 8`, `/tool-codereview false` et `/tool-sourcereview false`. Contrôlez `/settings`. Vous pourrez ensuite rétablir `/steps 48` et réactiver les sous-agents utiles. Vérifiez les réglages effectifs à chaque redémarrage. Les options de lancement appartiennent au programme. L’historique, les objectifs et les budgets consommés persistent avec la session.

<a id="composition"></a>
## 7. Composition de l’agent

[Ouvrez le fichier source à côté de cette section](../../examples/agents/expedition.nim). Les choix propres à l’application restent dans l’exemple. Le SDK construit un objet `Agent` ordinaire.

### Du lancement à la session

1. `options` interprète les arguments de lancement. `prepare` prépare les dossiers séparés et vérifie les noms de fichiers demandés. Ces étapes n’appellent aucun modèle.
2. `openAgent` assemble une nouvelle liste de modules. `persistentMemory` ouvre un stockage sur fichiers avec la politique de synchronisation `sspFsync` du SDK. L’index documentaire possède un emplacement propre à la session. Une copie chargée utilise son propre emplacement.
3. `missionControls` présente le tableau des objectifs du SDK sous forme de trois commandes locales avec `declareQuery`, `declareControl[string]` et `declareCommand`. Les deux opérations qui modifient un objectif passent par `goalCommand`. Les contrôles, états d’annulation, identifiants d’exécution et journaux restent ceux du SDK.
4. `lifecycle` fixe des limites finies. `planning(planFirst)` choisit la stratégie initiale. `cognitionModule(amExecutive)` ajoute la relecture des observations, la métacognition, l’adaptation de la posture, les calculs bornés et la préparation de la réponse finale. `safeguards` encadre les opérations ayant des effets.
5. `project`, `documents` et deux déclarations `subagentModule` apportent les outils de lecture et les sous-agents. Seule une liste de fichiers modifiables non vide ajoute `editing`. `switchableTools` présente les interrupteurs applicables.
6. En mode graphique, `gui(...)` inclut le terminal du SDK. En mode terminal, `tui(stream = false)` constitue l’unique point d’entrée choisi. Le lanceur appelle `agent.start()` dans les deux cas. Aucun deuxième agent ne se cache derrière la fenêtre.
7. `newAgent` reçoit un fournisseur initial `newOllamaProvider`. `setSystemPrompt` complète les instructions générales du SDK et précise les droits d’édition au modèle. Le texte guide son comportement. Le registre, les droits et la vérification de chaque appel font respecter les limites.
8. Le module graphique active le suivi des prix dès son installation. Le terminal autonome lit le catalogue local au démarrage et installe le même mécanisme. Un bloc `finally` ferme le stockage. Charger une copie reconstruit un agent avec les autorisations du programme en cours.

### Portée des outils

| Outil | Fonctionnement et limites |
|---|---|
| `scopeDiscover`, `scopeReadFile` | Découvrir et lire dans le projet autorisé. Utiliser les chemins et références fournis par les outils. |
| `searchDiscovery` | Inventaire, chemins, motifs, expressions régulières, symboles et contenu littéral réservés au parent. Essayez `{"mode":"glob","query":"*"}`. Examiner la préparation, la couverture et les éventuelles troncatures. |
| `searchRelevantPassages` | Retrouver les routines du projet. Cette composition utilise la recherche locale sans service externe de vectorisation. Exemple de recherche lexicale `{"mode":"lexical","query":"backlog"}`. |
| `searchDocuments` | Retrouver jusqu’à huit références documentaires à partir de mots significatifs. Essayez `{"query":"Orchard"}`. Examiner `corpusComplete` et la liste des résultats. |
| `read_context_fragment` | Utiliser un vrai `fragmentId`, sa révision et la ligne de départ issus d’une recherche de documents ou de passages. Après une découverte, suivre `readRef` et sa plage. Poursuivre la lecture par pages si nécessaire. |
| `cognitiveCompute` | Exécuter un calcul cognitif structuré et borné si la décision courante l’autorise. Aucun code libre. Cet outil peut être absent de la liste présentée au modèle. |
| `codeReview`, `sourceReview` | Déléguer une question ciblée à chaque appel. Contrôler l’état d’exécution, l’arrêt, la réponse et l’indicateur de troncature avant de s’en servir. |
| `workRead`, `workSearch` | En mode édition, lire le texte suivi par Git avec sa révision et ses ancres de lignes, ou le rechercher par sous-chaîne littérale. Contrôler la liste des chemins examinés. |
| `workEdit` | Nécessite `--edit`. Choisir `exact`, `patch` ou `hashline` à chaque appel. Fournir l’empreinte SHA-256 complète de la version actuelle, obtenue par `workRead` ou une recherche valide. |
| `workCommand` | Nécessite `--nim-check`. L’unique appel approuvé est `{"commandId":"nimCheck"}`. L’hôte fixe le programme, les arguments, le dossier et le délai. |

Le SDK peut aussi proposer la consultation interne d’artefacts. La liste **enregistrée** affichée par `/level expert` peut différer de la liste **présentée** dans **Contexte**. La stratégie, la phase cognitive et les pauses déterminent ce que le modèle peut demander. L’absence d’un outil ne donne aucune autorisation implicite de lui en substituer un autre.

### Catalogues et sélection du contexte

Les deux familles de sources utilisent `CatalogueRanking(mode: crmProgressive)`. Un catalogue est une liste limitée d’entrées qui renvoient à des preuves. Les recherches, les lectures précédentes, l’objectif courant et le budget disponible aident à choisir les entrées utiles. Une étiquette du catalogue ne permet pas à elle seule d’établir ce qu’affirme un fichier. Lisez la plage réelle, vérifiez la révision et recommencez si le fichier a changé. Un index incomplet ou une recherche sans résultat ne prouvent pas l’absence d’un élément.

Le module documentaire standard admet jusqu’à 256 fichiers. La limite choisie ici est de 1 048 576 octets par source. Il lit le texte UTF-8 et sépare les paragraphes aux lignes vides. Il ne convertit pas automatiquement les PDF, ne réalise pas d’OCR et ne navigue pas sur le Web. Avec `automaticRetrieval = false`, l’agent recherche explicitement les documents puis parcourt les résultats. Le fournisseur peut néanmoins recevoir les métadonnées du catalogue, les messages et d’anciens résultats d’outils. Ce réglage n’établit aucune séparation confidentielle entre les documents et le modèle.

![Manifeste du dernier contexte avec les deux catalogues progressifs](../assets/expedition/context.png)

Sur cette capture, 32 768 jetons moins 2 048 réservés pour la sortie laissent 30 720 jetons d’entrée. Le bloc fixe comprend déjà les schémas d’outils. Ne les additionnez pas deux fois. Le manifeste estime le contexte sélectionné. La télémétrie mesure ensuite les compteurs communiqués par le fournisseur. Les longs historiques peuvent être résumés ou partiellement écartés. Conserver une session sur disque ne garantit pas que le modèle verra chaque phrase à l’inférence suivante.

### Travailler avec les deux sous-agents

| Sous-agent | Exemple de question | Outils locaux |
|---|---|---|
| `codeReview` | Quelle routine utilise cette valeur et quel cas limite manque dans les tests ? | `searchRelevantPassages` et `read_context_fragment` |
| `sourceReview` | La citation confirme-t-elle la date avancée ou seulement une proposition ? | `searchDocuments` et `read_context_fragment` |

Chaque sous-agent utilise le fournisseur actif au moment de son appel. Sa session, sa question et son registre lui sont propres. Il ne reçoit aucune copie automatique de la conversation du parent. Donnez-lui une question étroite, les noms utiles et les références vérifiées. Le lecteur de fragments commun peut résoudre des références autorisées des deux familles. La spécialisation oriente la recherche sans assurer une séparation confidentielle. Séparez les bases et les processus pour des projets de confidentialité différente.

Chaque délégation utilise un nouveau `requestId` de 1 à 64 lettres, chiffres, tirets ou tirets bas et une question UTF-8 d’au plus 4 096 octets. Le SDK réserve **quatre inférences, quatre requêtes POST et trois appels d’outils de lecture** par délégation. Le délai par défaut est de 120 secondes. L’enfant dispose de 8 192 jetons de contexte dont 1 024 réservés à la sortie. Le parent reçoit un extrait d’au plus 2 048 octets. Une réponse interrompue ou tronquée peut être incomplète. Une demande d’arrêt doit être suivie d’une confirmation d’arrêt. Les enfants ne peuvent ni modifier un fichier, ni exécuter une commande, ni changer de fournisseur, ni déléguer à nouveau. Les réservations inutilisées ne sont pas remboursées.

### Limites et métacognition

| Périmètre | Limite initiale | À surveiller |
|---|---|---|
| Exécution | 48 étapes | La planification, les nouvelles tentatives et la délégation consomment aussi du budget d’inférence. |
| Session | 240 envois d’inférence, 360 requêtes HTTP POST, 160 appels d’outils partagés | Les deux sous-agents puisent dans les mêmes réserves. L’appel du parent et la réservation de l’enfant comptent tous deux. Une reprise ne réapprovisionne pas le budget. |
| Contexte de travail | 12 tours récents privilégiés | Le budget disponible peut écarter des éléments même récents. |
| Tours de lecture identiques | 4 | Le mécanisme métacognitif indépendant peut réagir plus tôt. |

`amExecutive` observe les résultats des outils. Lorsque la même observation de lecture revient, il peut proposer une exploration différente à la deuxième occurrence puis suspendre le travail avec `cognitive_stagnation` à la troisième. Des appels invalides peuvent provoquer une critique puis une suspension. Un refus d’autorisation, un effet incertain ou un budget épuisé appellent une vérification. Ces décisions sont enregistrées dans le journal. Elles ne démontrent pas la véracité de la réponse du modèle.

### Ce que permet une autorisation d’édition

L’autorisation vaut pour toute la durée du processus, sans confirmation à chaque écriture. Les outils Git attendent une vraie copie de travail dédiée, une révision HEAD valide et des fichiers UTF-8 ordinaires suivis en mode `100644`. Écartez les sorties ignorées, les fichiers non suivis et les modifications sans rapport. La lecture reste plus large que l’écriture. Aucun outil ne permet d’ouvrir un shell libre, de supprimer des fichiers, de créer un commit ou de pousser du code.

Pour un remplacement exact, lisez le fichier actuel, fournissez sa révision complète et choisissez un ancien texte qui n’apparaît qu’une fois. Pour un patch, suivez le schéma indiqué. Pour une opération `hashline`, utilisez les ancres de cette même révision. Si un autre programme a changé les octets, la révision périmée est refusée. Relisez le fichier et réévaluez la modification. En cas de succès, contrôlez le reçu, relisez le résultat, examinez le diff et testez séparément le comportement. La vérification d’une écriture prouve la modification du fichier. Elle ne démontre pas la conformité de l’implémentation au besoin.

Normalement, `safeguards()` exige des effets inscrits durablement et contrôlables après l’opération. Le processus externe ne dispose pas d’une telle vérification. Avec l’option explicite `--nim-check` uniquement, l’exemple conserve l’enregistrement durable, autorise cette commande fixe et refuse à la construction tout autre outil dont les effets seraient opaques. Les éditions Git gardent leurs propres contrôles de révision et de résultat. Sans commande approuvée, le lanceur retire `workCommand`. Une interruption pendant une commande peut nécessiter un rapprochement manuel avec l’état réel. Ne répétez jamais automatiquement une commande dont l’effet reste incertain.

### Points d’adaptation pour les développeurs

| Objectif | Modification dans `openAgent` | Vérification |
|---|---|---|
| Modifier la stratégie initiale | Utiliser `planning(actWithTools)` ou la verrouiller avec `planning(planFirst, {planFirst})` | Vérifier les choix du menu. |
| Ajuster la mémoire et l’effort | Modifier ensemble `recentTurns`, `lifecycle` et `ToolBudget` | Essayer une session épuisée et une session neuve. Conserver des plafonds positifs pour la délégation. |
| Alléger la politique de relecture | Remplacer `cognitionModule(amExecutive)` par `reflection()` | Vérifier les lectures répétées et la liste réduite d’outils. Garder un seul module cognitif. |
| Retirer un sous-agent | Retirer sa déclaration, son interrupteur et les consignes correspondantes | Vérifier qu’aucun outil absent ou suspendu ne peut être appelé. |
| Proposer des passages automatiquement | Passer `automaticRetrieval` à `true` | Le contrat de recherche explicite `searchDocuments` change. Adapter ensemble `sourceReview`, les consignes et le test. |
| Réduire les options de l’interface | Retirer les options de clé, de skills ou de traces détaillées de `gui` | Tester les réglages et la reprise de session. Les interrupteurs à l’exécution ne réduisent pas le binaire compilé. |

Conservez des choix explicites de fournisseur et de ressources. Évitez d’ajouter un shell sans restriction pour résoudre un problème de vérification. Consultez le [contrat des outils de travail](../work_tools.fr.md), le [contrat de délégation](../contracts/delegation.md) et la [sélection du contexte](../context_selection.md) avant d’étendre l’exemple.

<a id="reprise"></a>
## 8. Fournisseurs, télémétrie, secrets et reprise

### Modèles et prix

Le profil standard propose `ollama`, `openai`, `anthropic`, `gemini`, `allmodels`, `lmstudio` et `llamacpp`. Chacun a besoin d’un service et d’un modèle adaptés. Pour changer, terminez le tour, vérifiez les sources accessibles puis utilisez la ligne du fournisseur ou `/provider FOURNISSEUR MODÈLE`. Dans l’interface graphique, **Session** propose un champ de clé masqué pour les fournisseurs compatibles. Dans le terminal autonome, utilisez la [configuration d’environnement documentée](../provider_setup.md) avant le démarrage. N’inscrivez jamais de clé dans une demande, une mission, un nom de fichier, un argument de commande ou une skill. Le champ masqué applique la clé en mémoire sans constituer un coffre de clés permanent.

Un changement de fournisseur peut transmettre le contexte existant au nouveau service. Changez de base privée si vous changez de périmètre de confiance. La configuration initiale d’Ollama demande 32 768 jetons pour les appels natifs non progressifs. Un autre adaptateur ou une réponse progressive peuvent utiliser une limite différente. Vérifiez le serveur si les longues demandes semblent tronquées.

![Deux exécutions et six reçus d’inférence simulés](../assets/expedition/telemetry.png)

Le modèle initial, les changements préparés puis appliqués et les reprises pertinentes sont consignés via `model.selection.v1`. Un changement préparé ne prouve pas qu’il a été appliqué. Chaque reçu d’inférence identifie le modèle utilisé à cet instant. Pour AllModels, le calcul exige aussi le fournisseur ayant réellement servi la requête. Un tarif absent, un compteur manquant ou une route non identifiée peuvent laisser le coût inconnu. Ollama n’a pas de tarif public universel. Un tiret indique une donnée absente. Contrôlez le nombre d’appels chiffrés sur le total avant d’exploiter un sous-total. Les estimations de texte excluent certains frais, remises et catégories de facturation.

Le catalogue embarqué fonctionne hors ligne. Pour rafraîchir le cache local, exécutez `python3 scripts/update_model_prices.py` depuis le dépôt. Ajoutez `--watch-hours 24` pour maintenir une mise à jour quotidienne dans un processus séparé. Sous Windows, utilisez `py -3`. Ce programme facultatif récupère des prix publics. Le panneau vérifie le cache environ une fois par minute lorsqu’il est disponible entre les tours. Le terminal autonome le lit au démarrage. Les reçus déjà chiffrés conservent le prix enregistré.

### Skills, sauvegarde, chargement et rejeu

1. Pour ajouter des instructions, choisissez **Session → Dossier de skills**. Sélectionnez un dossier de fichiers Markdown de confiance sans liens symboliques. Limitez-le à 2 Mio. Vérifiez les noms retenus puis consultez **Contexte**. Placez les documents de tiers dans `documents/` pour les traiter comme des sources.
2. Pour une reprise courante, fermez proprement puis relancez avec les mêmes `--home` et `--session`. Contrôlez `/progress`, `/settings` et les dernières traces. Si vous omettez `--edit`, le nouveau processus ne propose aucun outil d’édition.
3. Pour créer une branche de conversation, choisissez **Session → Sauvegarder** et sélectionnez une destination privée existante **en dehors des deux dossiers de sources**. Le SDK recopie les enregistrements et artefacts dans un nouveau dossier `session-…`, puis écrit `COMPLETE` en dernier. Cette copie interactive accepte au plus 50 000 enregistrements et 64 Mio d’artefacts. Sauvegardez séparément le commit Git, le diff local et les versions des documents, absents de la copie de session.
4. Dans **Charger**, choisissez une copie complète et fiable. Elle s’ouvre en écriture avec les autorisations du programme en cours. Elle peut diverger de la session d’origine. Conservez une copie intacte pour l’archivage. Ne chargez jamais de copie fournie par un tiers dans une session autorisée à écrire. Revérifiez modèle, identifiants, permissions et sources.
5. La consultation des traces, la reconstruction du journal et la reprise de conversation sont trois opérations distinctes. La consultation seule ne relance aucun outil. Pour le rejeu, utilisez les fonctions du SDK adaptées au format de trace. Le stockage `records.jsonl` mélange plusieurs types d’enregistrements. Ne le transmettez pas tel quel à un lecteur de traces de mission. Une nouvelle consigne ou progression explicite peut déclencher de nouvelles opérations.

Le journal peut contenir du texte, des arguments, des résultats, des chemins et des preuves. L’affichage complet des traces est autorisé. Protégez la base et ses copies avec les permissions du système et un chiffrement de disque adapté. Aucun serveur distant de télémétrie n’est lancé. Si une session est verrouillée, identifiez d’abord le processus qui l’utilise. Ne supprimez pas le verrou et ne modifiez pas le JSONL pour forcer la reprise.

<a id="verification"></a>
## 9. Diagnostic et vérification

| Symptôme | Action à entreprendre |
|---|---|
| Aucune fenêtre | Lancez depuis un terminal. Sous Linux, vérifiez GTK 3 et la session graphique. Pour travailler dans un terminal interactif, utilisez `--tui`. |
| « Interactive CLI requires a terminal » | Utilisez un vrai terminal ou un pseudo-terminal. Un flux redirigé vers l’entrée standard ne convient pas. |
| Connexion refusée ou modèle introuvable | Vérifiez `OLLAMA_HOST`, `ollama list`, le nom exact du modèle et le démarrage du service. |
| L’agent répond mais ne lit pas les fichiers | Vérifiez `/progress`, `/strategy plan`, la capacité du modèle à appeler des outils, les pauses, le format des sources et **Contexte**. Demandez une recherche précise suivie d’une lecture. |
| Recherche vide ou périmée | Examinez la couverture, la casse et les mots distinctifs. Obtenez une référence actuelle et relisez son contenu. |
| Édition bloquée | Contrôlez `--edit`, la racine Git, le mode du fichier suivi, HEAD et la révision courante. Inspectez la copie de travail sans jeter les modifications. |
| `nimCheck` absent ou en échec | Vérifiez l’option explicite sous Linux, le fichier modifiable correspondant et le compilateur Nim dans le PATH. Lisez la sortie d’erreur et le code de retour. |
| Objectif terminé trop tôt | Une réponse finale peut clôturer un objectif sans vérification. Comparez les critères de réussite et créez une mission ciblée sur les preuves manquantes. |
| Lectures répétées | Posez une question plus précise, apportez une nouvelle source ou changez de stratégie. Examinez le motif de suspension avant de dépenser plus de budget. |
| Coût manquant | Vérifiez les compteurs, l’identité du modèle, la route réellement servie et les tarifs disponibles. Inconnu ne signifie pas gratuit. |

### Reproduire le test d’acceptation

Avec le binaire Linux compilé plus haut, Python 3, Git, Nim et un environnement offrant les pseudo-terminaux, exécutez la commande suivante depuis le dépôt.

~~~sh
python3 tests/expedition_acceptance.py ./build/expedition
~~~

Ce test lance le programme compilé dans un pseudo-terminal, fournit des réponses Ollama déterministes sur l’adresse locale et utilise un dépôt Git jetable. Il contrôle les arguments invalides, les objectifs après redémarrage, la requête de planification, les outils distincts des deux enfants, la pagination des documents, la recherche de code, la modification Git, une vraie commande `nim check`, la reprise sans autorisation d’écriture, la suspension après lectures identiques, la mise en pause d’un sous-agent, le refus d’une révision périmée et la protection d’un fichier Git non autorisé. Un parcours long enchaîne 18 recherches et 18 lectures distinctes en 38 requêtes simulées, plan et synthèse compris. Il vérifie ensuite qu’une reprise de l’objectif terminé n’émet aucun appel supplémentaire. Le test ne demande aucune clé de fournisseur ni téléchargement de modèle.

Pour contrôler l’interface graphique, ouvrez la fenêtre, effectuez l’exercice A, posez une question complémentaire dans **Terminal**, revenez avec `/quit` et consultez **Télémétrie**, **Contexte** et **Traces**. Essayez `mission`, `progress` et `advance` dans **Commandes**. Évaluez ensuite votre vrai modèle sur un exemple sans données sensibles. Comparez ses citations et son diff aux sources avant de lui confier un travail plus long. Le test reproductible vérifie l’intégration et les garde-fous. La qualité du modèle, la facturation réelle et la fiabilité en autonomie nécessitent une évaluation distincte.
