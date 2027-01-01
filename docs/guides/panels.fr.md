# Composer les onglets et widgets de son agent

[English](panels.md) · [Exemple complet](../../examples/agents/panels.nim) · [Fenêtre standard](gui.fr.md) · [Terminal standard](tui.md)

## Essayer sans clé

Depuis la racine du dépôt avec Nim 2.4 ou supérieur, compilez cet exemple une fois. Sous Linux, la fenêtre requiert GTK 3 et un affichage. Sous Windows, elle utilise Win32. L’exemple choisit l’interface au lancement et contient donc les deux.

```sh
nim c --path:src -d:nimagentProfile=offline -d:release --opt:size -o:panels examples/agents/panels.nim
./panels
./panels --tui
```

Sous Windows, lancez `.\panels.exe` ou `.\panels.exe --tui`. Chaque lancement crée une session en mémoire indépendante. Les 40 réponses prévues et leurs compteurs sont simulés. Aucune clé ni connexion n’est nécessaire.

![Mission avec une jauge, deux boutons et un réglage dans la fenêtre Linux](../assets/panels.png)

1. Dans **Mission**, cliquez sur **Mode expert**. Le niveau passe à `expert`. Dans le TUI, tapez `/do 1`.
2. Ouvrez **Conversation** avec un clic ou `/tab 2`. Envoyez « Bonjour ». L’exemple répond « Réponse locale 1 ».
3. Passez dans **Terminal** avec `/tab 3`. Tapez `/settings`. Le niveau et les deux messages appartiennent toujours au même agent.
4. Cliquez sur **Télémétrie** ou entrez `/tab 4` dans le TUI autonome. Les 42 jetons d’entrée et 14 de sortie donnent 56 jetons. Aucun prix n’est connu pour ce modèle simulé.
5. Pour accéder à **Réglages** dans la fenêtre, cliquez sur **Autres →**. Dans le TUI, tapez `/tab 8`. Modifiez une limite et vérifiez sa nouvelle valeur. Le plafond de l’hôte reste en vigueur.

## Choisir une formule

**Je veux les réglages habituels.** Conservez `gui()` ou `tui()`. Pour changer seulement le thème, utilisez `gui(theme = indigo)` ou `tui(theme = papier)`. Les fonctions de gestion de session, de clés et de dossiers de skills de la fenêtre standard restent disponibles via [ses paramètres](gui.fr.md).

**Je veux choisir les onglets.** Pour une fenêtre seule, ces deux imports suffisent. La première entrée donne l’onglet initial. Ce programme de démonstration a un agent hors ligne, donc aucune saisie de message à envoyer à un modèle.

```nim
import nimagent
import "nimagent/interface/gui"

let surface = gui(
  theme = dune,
  tabs = [
    conversation(),
    terminal(),
    telemetry(),
    context(),
    traces(),
    providers(),
    settings()
  ]
)
let a = newAgent(offline = true, modules = [memory(), lifecycle(10), surface])
a.start()
```

Pour utiliser un modèle, remplacez `offline = true` par `model = votreFournisseur`. Pour un terminal seul, remplacez l’import graphique par `import "nimagent/interface/terminal"` et `gui(` par `tui(`. Les constructeurs d’onglets sont identiques. Les trois thèmes sont `dune`, `indigo` et `papier`. La préférence choisie en cours de session prend ensuite le dessus.

| Onglet | Ce que vous obtenez |
|---|---|
| `conversation()` | Derniers messages visibles et saisie si un modèle est présent. Les envois passent par `runResult`. |
| `terminal()` | Le TUI complet, avec commandes, saisie protégée, file et interruptions. Par défaut il attend la réponse complète. `terminal(stream = true)` active le flux si le modèle le prend en charge. |
| `telemetry()` | Compteurs, coûts estimés et changements de modèle. `pricePath = ""` garde le catalogue embarqué. Aucun serveur distant n’est ouvert. |
| `context()` | Composition du contexte et raisons des inclusions et omissions. |
| `traces()` | Métadonnées par pages de cinq événements. `traces(full = true)` affiche le détail seulement si l’enregistrement le permet. Le mode anonyme masque la trace. |
| `providers()` | Fournisseur actif et sélections autorisées. Les verrous et le catalogue déclaré s’appliquent à chaque changement. |
| `settings()` | Réglages publics autorisés au niveau courant. `level = dlDetailed` dans `gui` ou `tui` choisit le niveau de départ. |

Chaque onglet accepte `title = "…"`. Utilisez des titres courts et distincts. Un même agencement accepte un terminal et une source de tarifs. Le terminal possède toute sa zone de saisie. Dans une fenêtre qui déclare aussi un module `tui(...)`, l’onglet `terminal()` reprend ce module explicite. Pour retrouver les commandes habituelles dans cette vue, gardez `tui()` ou incluez `terminal()` dans les onglets de votre TUI.

## Composer ses widgets

L’extrait suivant remplace la déclaration de `surface` dans le programme précédent. Les widgets sont disposés dans l’ordre indiqué. La fenêtre regroupe les commandes dans la barre d’actions.

```nim
let budget = widget("Suivi", [
  meter("Messages", proc(a: Agent): int = a.session.entries.len, maximum = 20),
  widget("Niveau", proc(a: Agent): string = $a.detailLevel)
])
let mission = tab("Mission", widgets = [
  text("Vérifiez les limites avant un nouveau tour."),
  budget,
  button("Mode expert", "level", "expert"),
  settingEditor("steps")
], icon = iconFolder)
let surface = gui(theme = indigo, tabs = [
  mission, conversation().withWidgets([budget]), traces()
])
```

- `text` affiche une consigne fixe. `widget(titre, lecture)` calcule un texte à chaque consultation. `widget(titre, enfants)` crée un groupe réutilisable.
- `meter` dessine une jauge. Le maximum est visuel et ne modifie aucun budget. Un plafond opérationnel appartient à un module comme `lifecycle(10)`.
- `button(titre, identifiant, valeur)` appelle un contrôle existant. `settingEditor("steps")` montre un sélecteur ou un champ lié à la vraie valeur. `settingEditor()` suit tous les réglages publics visibles.
- `withWidgets` renvoie une copie enrichie. Vous pouvez réutiliser les définitions sur plusieurs agents. Pour des icônes différentes, choisissez `iconChat`, `iconChart`, `iconContext`, `iconTrace`, `iconTools`, `iconFolder` ou `iconTerminal`.

Les lectures sont du code Nim de confiance. Elles doivent rester sans effet et ne renvoyer que des données publiques. Le rendu échappe les séquences de contrôle du terminal. Il ne peut pas identifier une clé que votre propre fonction aurait renvoyée. Les boutons ordinaires excluent les contrôles secrets et ceux qui nécessitent un dialogue dédié. Aucun widget n’accorde un outil, un accès réseau ou une permission.

## Naviguer et contrôler

| Fenêtre | TUI composé |
|---|---|
| Cliquer sur un onglet. Au-delà de sept onglets, **Autres →** fait défiler les groupes de six. | `/tab 2` ou `/tab Mission`, `/next`, `/prev` |
| Cliquer sur un bouton, ou choisir le réglage puis **Appliquer**. | `/do N` pour l’action numérotée. Pour un champ, saisir la valeur demandée ou Entrée pour annuler. |
| **Actualiser**, **Précédent**, **Suivant** | `/refresh`, `/back`, `/forward` |
| Choisir le thème en haut. | `/theme dune`, `/theme indigo` ou `/theme papier` |
| Dans le terminal intégré, cliquer sur un autre onglet ou saisir `/quit` pour le quitter. | Dans l’onglet Terminal, `/tab N` reste disponible. `/quit` ferme le TUI autonome. |

Les commandes de navigation du TUI sont réservées à l’interface. Utilisez **Terminal** pour les autres commandes. Les vues lisent la session sans réexécuter les outils. Les paramètres sont contrôlés de nouveau à l’application. Une action refusée ne fait l’objet d’aucune nouvelle tentative automatique.

## Vérifier ce que contient le binaire

Une liste explicite relie les fonctions des composants référencés. Pour garantir une variante légère, excluez les appels inutiles du programme compilé. Une branche `if` choisie au lancement peut nécessiter les deux variantes. Une branche Nim `when` fixe le choix à la compilation.

```nim
when defined(desk):
  import "nimagent/interface/gui"
  let surface = gui(tabs = [context(), traces()], settings = false)
else:
  import "nimagent/interface/terminal"
  let surface = tui(tabs = [context(), traces()], settings = false)
```

Ajoutez `import nimagent` et le même `newAgent` que plus haut. Compilez avec `-d:desk` pour la fenêtre. Omettre `settings()` retire sa vue. `settings = false` fixe aussi les sélections et retire les réglages gérés par ce canal. Le niveau de détail règle la visibilité. Les permissions restent définies par l’hôte.

Sous Linux avec `nm`, lancez `python3 tests/panel_isolation.py`. Le test vérifie les fonctions présentes et absentes dans sept exécutables de production avant suppression des symboles, puis exécute un tour dans un pseudo-terminal. Le moteur commun et les primitives du moteur d’affichage choisi restent liés. Pour les contrôles de session, exécutez `nim c -r --path:src -d:ssl tests/test_progressive_composition.nim`.
