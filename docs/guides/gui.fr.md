# Utiliser un agent dans sa propre fenêtre

[Composer les onglets et widgets du GUI et du TUI](panels.fr.md)

Lancez l’exécutable de votre agent. Il ouvre un panneau local. **Conversation** et **Terminal** utilisent le même agent, la même session, les mêmes budgets et les mêmes droits. Aucun fichier de flotte, port de contrôle ou serveur de télémétrie n’est requis. Pour piloter d’autres machines, utilisez la [console distante](remote.fr.md).

## Essayer sans clé ni réseau

L’[exemple Atelier](../../examples/agents/window.nim) simule 40 réponses. Ses compteurs sont fictifs. Aucun tarif ne lui est attribué. Avec Nim 2.4 ou supérieur, depuis le dépôt, lancez la commande suivante.

~~~sh
nim c -r --path:src -d:release -d:nimagentProfile=offline -d:withSkills examples/agents/window.nim
~~~

Sur Linux, installez GTK 3 et utilisez une session graphique. Sur Windows, utilisez la même commande depuis un terminal de développement Nim. L’interface utilise Win32. Pour ouvrir uniquement la fenêtre avec MinGW, ajoutez `--passL:-Wl,--subsystem,windows` avant le nom du fichier. Le panneau ne demande ni navigateur ni WebView.

1. Envoyez un message dans **Conversation**.
2. Ouvrez **Terminal**, tapez `/menu` et choisissez le niveau détaillé. Tapez `0` pour quitter le menu. `/settings` affiche vos choix. Le bouton **Compléter** propose les commandes disponibles. `/quit` revient à la conversation.
3. Posez une deuxième question, puis ouvrez **Télémétrie**. Les deux tours appartiennent à la même session. Vous pouvez lire le cumul et le dernier tour séparément.
4. Ouvrez **Contexte** pour voir les éléments retenus lors de la dernière préparation. **Traces** permet de parcourir les événements, cinq par page.
5. Ouvrez **Session**, sélectionnez un dossier privé et cliquez sur **Sauvegarder**. Pour reprendre, utilisez **Charger** et choisissez le dossier `session-…` qui contient `COMPLETE`.

## Choisir son apparence

Le sélecteur du bandeau propose **Dune** (gris bleu, sable et or), **Indigo** (angles plus marqués et accents cyan) et **Papier** (fond ivoire et angles arrondis). Les icônes sont dessinées dans le SDK. Les libellés, le contour de sélection et les commandes textuelles restent disponibles. Les boutons et les icônes sont natifs. Sous Windows, le texte du panneau utilise une seule couleur par vue et certains contrôles reprennent les réglages du système.

Dans le terminal intégré, `/theme papier` applique aussi le thème à la fenêtre. La préférence est en mémoire. Pour choisir le thème au démarrage, définissez `NIMAGENT_THEME` sur `dune`, `indigo` ou `papier`. **Compléter** avec un champ vide donne accès aux suggestions. Choisissez une ligne puis **Insérer** avant de valider. Si les réglages sont activés, `/palette niveau` ouvre leur liste filtrée. Tapez `*` pour réinitialiser la recherche ou `0` pour revenir.

## Ce que chaque onglet permet

| Onglet | Utilisation |
|---|---|
| Conversation | Envoyer une demande, demander un arrêt, choisir un niveau, modifier un réglage autorisé, changer de modèle. L’affichage conserve les 40 derniers blocs et abrège les textes longs. |
| Télémétrie | Voir les durées, appels, refus, erreurs, jetons et coûts estimés. Cet onglet reste disponible sans module distant. |
| Contexte | Lire le budget d’entrée, la réserve de sortie, les estimations du bloc fixe et des outils, les tours admis ou écartés, le résumé, les skills, les sources et les fragments. Les schémas sont compris dans le bloc fixe. |
| Traces | Examiner les événements du journal local. Par défaut, la projection affiche leurs métadonnées. Le programme peut autoriser le contenu complet avec `fullTraces = true`. |
| Commandes | Exécuter les commandes ordinaires déclarées pour la fenêtre. Les commandes interactives et secrètes passent par le terminal. |
| Session | Choisir les skills, la sauvegarde ou la reprise selon la composition. Le champ masqué permet de changer la clé du fournisseur actif si le programme l’autorise. |
| Terminal | Utiliser la boucle TUI existante, son menu, les commandes, les confirmations, la saisie masquée, la file et `/interrupt consigne`. Attendre la fin du tour avant de changer d’onglet. |

Les réglages dépendent des modules présents. **Simple** montre les principaux choix. **Détaillé** ajoute notamment la mémoire. **Expert** expose les limites déclarées. Une demande d’arrêt attend le retour du tour. Une action dont le résultat est incertain doit être vérifiée avant de poursuivre.

## Composer son exécutable

Voici le chemin court pour un serveur Ollama local déjà configuré.

~~~nim
import nimagent
import "nimagent/interface/gui"

let a = newAgent(model = ollama("llama3.2"),
  modules = [memory(), lifecycle(), planning(), gui()])
a.start()
~~~

Avec `gui()` seul, `start()` ouvre le panneau, terminal compris. Un `tui()` explicite personnalise le terminal embarqué. Un `cli()` explicite garde la gestion des arguments. Dans cette composition, appelez `startGui()` au point d’entrée pour imposer la fenêtre. Pour omettre le terminal, utilisez `gui(terminal = false)`. Pour exclure aussi son import, compilez avec `-d:nimagentNoGuiTerminal` et omettez `tui()`. Un programme qui n’importe pas le module graphique ne charge aucun widget.

| Choix du programme | Effet |
|---|---|
| `gui(settings = false)` | Fige la sélection dans la fenêtre et son terminal implicite. Les modules déclarés séparément conservent leurs propres droits. |
| `gui(level = dlDetailed)` | Ouvre les réglages au niveau détaillé. |
| `gui(apiKeys = true)` | Autorise une clé en mémoire sur l’adaptateur actif et modifiable, pour une adresse standard reconnue. |
| `gui(skillFolders = true)` | Accepte un dossier de skills si le profil les compile. Ajouter `-d:withSkills` aux profils réduits. |
| `gui(fullTraces = true)` | Autorise la lecture locale du texte et des arguments du journal détaillé. |
| `gui(save = false)` | Retire le bouton de sauvegarde. |
| `gui(load = atelier)` | Autorise une reprise par la fonction de construction du programme. Voir [l’exemple complet](../../examples/agents/window.nim). |
| `gui(pricePath = "")` | Utilise uniquement le catalogue embarqué. |

### Fournisseurs, clés et changements

Dans **Conversation**, choisissez un fournisseur compilé et indiquez son modèle, ou sélectionnez une paire prédéclarée. Validez, puis ouvrez **Session** pour appliquer une clé au fournisseur actif. La saisie se fait dans le champ masqué. Ne collez jamais de clé dans un message, un paramètre ordinaire, une URL ou un identifiant. Le champ est vidé après validation. La clé reste dans l’adaptateur en mémoire. Les copies de session et les reçus de changement ne la sérialisent pas. Une nouvelle instance peut nécessiter une nouvelle saisie.

Les choix dépendent du profil compilé, des listes et des verrous `lockProvider` et `lockModel`. La fenêtre ne crée aucun serveur et n’accepte pas d’URL libre. Les modules sensibles, outils et décisions de sécurité restent régis par le programme. Un modèle trop petit pour le contexte indispensable peut être refusé.

### Skills et sauvegarde

Choisissez un dossier de confiance. Les fichiers `.md` directement présents alimentent la présentation du prochain tour, dans la limite de 128 fichiers et 2 Mio. Les liens sont refusés. La sélection respecte le filtre de présentation du programme. **Contexte** permet de vérifier ce qui a réellement été retenu. Après reprise, rattachez les mêmes skills lorsque la présentation sauvegardée le demande.

Les copies contiennent l’historique, les enregistrements opérationnels et les artefacts disponibles. Elles sont lisibles sur disque et peuvent contenir des informations privées. Protégez le répertoire. Pour les gros volumes, prévoyez un archivage géré par l’hôte au-delà de 50 000 enregistrements ou 64 Mio d’artefacts. Conservez les copies à leur emplacement initial, car les références natives d’artefacts peuvent comporter des chemins absolus.

La fonction de reprise du programme reçoit le répertoire et l’identifiant vérifiés. Elle reconstruit localement les capacités approuvées avec `persistentMemory(directory, id)`. La copie ne fournit aucun code, outil, droit ou secret. La session chargée devient la session active du panneau et sa copie est ouverte en écriture. Sauvegardez la session courante avant de passer à une autre. Le retour au programme laisse l’agent initial à son propriétaire. Les budgets, verrous, contrôles d’écriture unique et règles de reprise continuent de s’appliquer.

Le niveau anonyme masque les événements et les boutons de copie. Il conserve les compteurs agrégés, le journal opérationnel requis et les garanties de reprise. Une trace complète peut contenir tout texte envoyé au modèle et les données de vos outils. N’y entrez aucune donnée secrète hors des mécanismes de saisie dédiés.

## Comprendre le coût

Le manifeste indique une **estimation avant envoi**. La télémétrie affiche les compteurs **déclarés en réponse**. Un tiret indique un compteur absent. Un zéro n’est affiché comme prix que si les données permettent de le calculer. Le cumul précise la part des appels chiffrés. Les totaux de fin de tour ne sont pas ajoutés une deuxième fois.

Les agents composés avec interface consignent le modèle initial et les changements dans `model.selection.v1`. La phase `prepared` enregistre une tentative, `applied` le changement effectif, `reopened` une sélection différente lors d’une reprise. Un échec après préparation ne prouve aucun changement. Chaque reçu d’inférence porte sa propre sélection. Le module graphique y fixe aussi le tarif utilisé, la date du catalogue, la source et le résultat en USD. La mise à jour du catalogue ne recalcule pas ces reçus. Une trace ancienne dépourvue d’identité exploitable reste non chiffrée.

Le calcul utilise les tarifs texte par million de jetons, les lectures de cache, les paliers de contexte et, chez Gemini, les jetons de réflexion déclarés séparément. Chez Anthropic, le cache lu s’ajoute à l’entrée ordinaire. Les écritures de cache non déclarées, images, recherches, outils facturés séparément, abonnements, tarifs négociés et tentatives sans reçu n’entrent pas dans cette estimation. Pour rapprocher la facture, consultez aussi le relevé du fournisseur.

**AllModels** publie des [tarifs par fournisseur et modèle](https://api.allmodels.io/or/endpoints). Une même référence peut changer de prix entre deux appels. Le calcul associe chaque réponse à son `servedProvider`, y compris pour les variantes de routage `:floor` et `:nitro`. Une préférence de routage, un prix minimal ou un alias de console ne suffisent pas. Une route non reconnue reste sans montant. Voir [les règles de routage](https://allmodels.io/llm/docs/providers).

Les autres tarifs proviennent de [models.dev](https://models.dev/api.json), complétés par [LiteLLM](https://github.com/BerriAI/litellm/blob/main/model_prices_and_context_window.json). Seules les familles et adresses standard identifiées sont tarifées automatiquement. Les déploiements privés, Ollama, LM Studio et llama.cpp n’ont pas de prix public universel. Le [catalogue embarqué](../../src/nimagent/diagnostics/prices.json) et les [mentions des sources](../../src/nimagent/diagnostics/PRICE_NOTICES.txt) accompagnent le SDK.

### Actualiser les prix

L’agent n’interroge aucun site de tarification. Le [programme de mise à jour](../../scripts/update_model_prices.py) utilise Python 3.9 ou supérieur. Il ne demande ni clé ni inférence. Exécutez la première commande une fois, ou laissez la seconde active pour actualiser les prix chaque jour.

~~~sh
python3 scripts/update_model_prices.py
python3 scripts/update_model_prices.py --watch-hours 24
~~~

Sous Windows, remplacez `python3` par `py -3`. Le fichier est écrit dans `$XDG_CONFIG_HOME/nimagent/prices.json`, par défaut `~/.config/nimagent/prices.json`, ou `%APPDATA%\nimagent\prices.json`. Pour un emplacement particulier, utilisez `--output` et indiquez le même chemin à `gui(pricePath = …)`. L’actualisation écrit le fichier en une seule opération après validation. Une erreur laisse la copie précédente en place. Le panneau vérifie le cache à l’ouverture puis chaque minute entre deux tours. Les nouveaux prix s’appliquent aux appels suivants. Le service périodique doit être relancé après redémarrage de la machine ou enregistré dans le planificateur du système.

Pour un agent sans fenêtre, importez `nimagent/diagnostics/pricing` et appelez `a.trackPrices(bundledPrices())` avant les inférences. `book.usageEstimate(a.journal)` donne les sous-totaux connus et le nombre d’appels sans prix. La collecte distante reste un module indépendant.
