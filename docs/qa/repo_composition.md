# Receipt: repo composition recipe (C3 / 0.5.0)

**Date:** 2026-12-02  
**Base:** `main` @ `6b9c4f562c855d40b2b88fd0c916df15168d6dff` (C2 merged, PR #75)  
**Branch:** `cursor/c3-repo-composition-a666`  
**Scope:** Documentation recipe for integrators + offline execution receipt. No package version bump. No agent product. No new tests.

## Périmètre livré

1. **Recette** [`docs/repo_composition_recipe.md`](../repo_composition_recipe.md)
   - Entrées: mandat `WorkspaceScopes`, index `DiscoveryIndex` +
     `defaultLanguageRegistry()` (C1), sélection fichiers/passages
     (`search` / `authorizedPassages` / `exactPin`).
   - Assemblage: ordre des segments du compositeur existant
     (`prepareContext` / `assembleDecisionContext`), file de candidats par
     `priorityTier`, budget via `maxContextTokens` + réserve + contrat C2.
   - Sorties: `messages`, `toolsSchema`, `ContextManifest` (audit).
   - Limites connues documentées (Linux discovery, filtres C1, pas d’agent).
2. **Carte capacités** — ligne C3 dans `docs/sdk_capabilities.md`.
3. **Vérification** — exécution de la recette sur l’exemple embarqué
   `tests/fixtures/language_registry/` (six langages), consignée ci-dessous.
   Aucun fichier de test ajouté; script one-shot hors dépôt.

## Écarts à la consigne

Aucun.

## Décisions

- Pas de nouvel exemple sous `examples/`: la recette pointe les fixtures C1 déjà
  dans le dépôt et le parcours `passageStore` + `prepareContext` déjà qualifié
  par le consommateur discovery.
- Pas de binaire / service / agent: seule la documentation + ce récépissé.
- Clarification dans la recette: quand un nom qualifié a aussi un hit `call`,
  épingler le hit de définition (`proc` / `def` / …).

## Vérifications

### Exécution de la recette (preuve C3)

Environnement: Linux x86_64, Nim 2.4.0, profil offline, zéro requête réseau /
modèle. Script temporaire `/tmp/c3_repo_composition_verify.nim` (non livré).

Commande:

```
nim c -d:ssl --path:src -d:nimagentProfile=offline \
  -o:/tmp/c3-out/verify -r /tmp/c3_repo_composition_verify.nim
```

Constat (extrait):

| Étape | Résultat |
|---|---|
| `prepare` sur fixtures copiées | `state=ready`, `extracted=6` |
| `search(symbol, "sample.")` | `outcome=found`, `hits=33`, `coverage.adapter=language-registry-v1` |
| Langues présentes | py, ts, js, go, rs, nim |
| Pins | `sample.greet` (`proc`, L1..1), `sample.helper` (`def`, L8..8) |
| `authorizedPassages` | `state=ready`, 33 hits, sans champ langue |
| `prepareContext` | `ok=true` |
| Budget manifeste | `maxContextTokens=4096`, `usableInputBudget=3584`, `reservedOutputTokens=512`, `indispensableTokens=237`, `estimatedPromptTokens=642` |
| Fragments | `includedFragments=2`, `omittedFragments=0`, raisons `pinned_for_decision` |
| Contenu | signatures `proc greet*` et `def helper` présentes; corps Nim hors pin absent |
| Verdict | `C3_REPO_COMPOSITION_OK` |

### Autres contrôles doc

| Contrôle | Résultat |
|---|---|
| Nouveau test Nim | aucun (conforme consigne) |
| Requête modèle payante | aucune |
| Version paquet | inchangée (`0.4.0` jusqu’au gel 0.5.0) |

## Fichiers touchés

- `docs/repo_composition_recipe.md` (nouveau)
- `docs/qa/repo_composition.md` (ce récépissé)
- `docs/sdk_capabilities.md` (lien C3)
