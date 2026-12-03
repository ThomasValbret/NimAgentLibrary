# Fiche du premier pilote SDK

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`sdk_pilot.md`](sdk_pilot.fr.md), le texte français fait foi.

Prévoir deux ou trois développeurs qui découvrent NimAgent. Remplir une fiche par personne. Les champs ci-dessous sont vierges. La référence technique est le [main consolidé](https://github.com/ThomasValbret/NimAgentLibrary/commit/4ff0a71e4633d27416b20896d2c0bfd41fa7dd57).

## Déroulement

1. Remettre le checkout identifié et le [guide de démarrage](getting_started.md#first-steps-with-explicit-construction). Noter l’environnement, les prérequis manquants et l’aide donnée. Démarrer le chronomètre lorsque le participant reçoit le guide et l’accès aux sources.
2. Suivre les trois constructions hors checkout. Relever le premier lancement réussi de Slate. Pour le premier appel d’outil, relever le premier résultat vérifié et son origine. Avec Atlas, le témoin est le champ `edition` égal à `v2` après dispatch. Pour l’échange via fournisseur, relever séparément le succès de la fixture Metronome qui vérifie `seconds(3) → 180`.
3. Demander au participant de prédire le résultat d’une tentative de fixer `depth` à 9. Lui faire essayer la commande et relire la valeur de la session. Demander ensuite quelle déclaration permet le choix du rôle d’Atlas et si changer de rôle permet d’acquérir un outil. Après la recette de référence, il peut sélectionner `reader` dans sa copie d’Atlas, ajuster l’assertion du rôle attendu et recompiler.
4. Recueillir les difficultés avant de suggérer une solution. En cas d’abandon ou de blocage, noter l’étape et le temps écoulé. Laisser les mesures non atteintes vides.

Pour essayer le refus dans le même shell que le guide, utiliser le répertoire de session déjà configuré :

```bash
if "$PILOT/bin/metronome" --resume=clock --depth=9; then
  echo "Modification inattendue"
else
  echo "Code de sortie : $?"
fi
"$PILOT/bin/metronome" --resume=clock --show-depth
```

Consigner la prédiction avant l’essai. L’oracle du facilitateur est un refus avec le code 64 et une valeur relue de 4.

## Relevé individuel

| Champ | À renseigner |
|---|---|
| Identifiant du participant, date, familiarité avec Nim/Nimble | |
| OS, architecture, versions Nim/Nimble, compilateur C, SHA | |
| Installation, dépendance manquante, étape ayant nécessité de l’aide | |
| Heure de départ / heure de première compilation réussie de Slate / minutes écoulées | |
| Premier lancement de Slate, sortie observée | |
| Temps jusqu’au premier appel d’outil vérifié, nom, origine, résultat | |
| Temps jusqu’au premier aller-retour outil via la fixture, preuve de réussite | |
| Permissions comprises ? Prédiction, observation, explication dans les mots du participant | |
| Préférence modifiée et relue après reprise ? Valeur avant/après refus | |
| Rôle sélectionné, source révisionnée identifiée, facilité de configuration de 1 à 5 et raison | |
| Erreur exacte, commande, étape, contournement, aide et temps perdu | |
| Capacité réellement manquante, tâche empêchée, API essayée | |
| Fin du parcours ou étape du blocage | |

Conserver uniquement les sorties nécessaires à la reproduction. Retirer secrets, chemins personnels et contenu privé avant partage. L’installation reste locale. La fixture ne requiert aucune dépense ni publication du paquet.

## Synthèse après les sessions

Reporter le nombre de participants ayant atteint chaque étape, les temps individuels, les blocages récurrents et la distinction entre un manque du SDK et une difficulté de documentation. Pour chaque obstacle, associer une commande reproductible ou une observation. Aucune mesure de participant n’est disponible avant le pilote.
