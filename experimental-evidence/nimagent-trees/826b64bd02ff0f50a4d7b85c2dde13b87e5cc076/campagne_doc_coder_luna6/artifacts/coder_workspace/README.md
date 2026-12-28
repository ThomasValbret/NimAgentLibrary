# Snake en terminal (Nim)

Jeu Snake jouable dans un terminal : mangez `*`, grandissez et évitez les murs et votre corps.

## Prérequis

- Nim 2.0 ou plus récent
- Nimble (fourni avec Nim)

## Compiler et lancer

Depuis la racine du dépôt :

```sh
nimble build
nimble run
```

Alternative directe : `nim c -d:release -o:snake src/main.nim && ./snake`.

Contrôles : `W`, `A`, `S`, `D` pour changer de direction, `Q` pour quitter.

## Scores persistants

À la fin d'une partie, le score est ajouté à `scores.json` à la racine. Ce fichier JSON conserve les dix meilleurs scores et est créé automatiquement.

## Organisation

- `src/main.nim` : boucle principale et clavier
- `src/game.nim` : règles, déplacements et collisions
- `src/render.nim` : affichage terminal
- `src/types.nim` : types partagés
- `src/scores.nim` : lecture/écriture JSON
- `snake.nimble` : paquet Nim et commande Nimble

Le projet utilise uniquement la bibliothèque standard Nim ; la contrainte de dépendance est déclarée dans `snake.nimble`.
