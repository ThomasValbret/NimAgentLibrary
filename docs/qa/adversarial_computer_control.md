# Receipt: adversarial computer_control (lot L3)

**Base figée:** `f980ca260f15acb366446fc750511e414790bf87`  
**Branche:** `cursor/l3-adversarial-computer-control-1ca9`  
**Campagne:** hors ligne uniquement (exécuteur injecté; aucun binaire X11 requis).

## Distinction des preuves

| Couche | Statut | Périmètre |
|--------|--------|-----------|
| Compilation | couverte | `nim c --path:src` du module et de `tests/test_adversarial_computer_control.nim` |
| Comportement simulé | couverte | suite adversariale contre runner injecté capturant les argv |
| Campagne réelle (xdotool/scrot/tesseract sur un bureau) | non couverte | hors enveloppe; non exécutée |

## Changement de surface de confiance

Avant: chaque action assemblait une chaîne shell (`execCmdEx` + `quoteShell`); la confiance reposait sur « quoteShell est correct partout ».  
Après: chaque appel est `(binaire, argv)` via `runSubprocessArgv` (défaut) ou un `ComputerControlRunner` injectable; **il n'y a pas de shell**. Les méta-caractères restent des octets d'argument, jamais des opérateurs de `/bin/sh`.

## Vecteurs observés (suite simulée)

1. **keyboard_type** (`; rm -rf /`, `$(id)`, backticks, `| cat /etc/passwd`, saut de ligne, guillemets): un seul argv `xdotool type --delay 10 -- <text>`; texte intact; aucun `/bin/sh`.
2. **keyboard_key** (`Return;xdotool type pwned`, `ctrl+c && echo`): un seul argv `key -- <token>`; token entier.
3. **window_focus** (nom avec espaces et méta-caractères): argv `search --name <name> windowactivate` intact.
4. **take_screenshot**: refus avant lancement pour traversal (`../escape.png`), chemin interdit (`/etc/x.png`), extension non image; chemin valide sous `getVisionTempDir()` → argv `scrot -z -o <path>` uniquement.
5. **mouse_scroll**: `clampScrollAmount` borne à `[1, 50]`; argv sans valeur négative.
6. **enable_stealth**: `secStandard` + `tpRequiresConfirmation`; refus sans approbation; effet après `confirmationHandler` positif.
7. **Non-régression source + CI:** la suite lit le source et échoue si `execCmd` / `execCmdEx` / `quoteShell` réapparaissent; `scripts/qa/push_checks.py` applique la même grep sur le module.

## Fichiers touchés

- `src/nimagent/tools/builtin/computer_control.nim`
- `tests/test_adversarial_computer_control.nim`
- `tests/test_builtin_tools.nim` (builders argv)
- `nimagent.nimble`, `scripts/qa/push_checks.py`, `CHANGELOG.md`
- `docs/qa/consigne_lots_0_3_1_ordonnanceur.md` (consignation préalable)
- `docs/qa/adversarial_computer_control.md` (ce reçu)

## Limites explicites

- Pas de qualification sur un vrai serveur X11 ni sur des binaires absents du PATH CI.
- Le runner par défaut résout encore les binaires via `findExe` à l'exécution réelle; les tests n'exercent que le chemin injecté.
