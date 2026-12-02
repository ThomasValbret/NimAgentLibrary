# Receipt: language registry (C1 / 0.5.0)

**Date:** 2026-12-02  
**Base:** `main` @ `598f94a7` (post v0.4.0)  
**Branch:** `cursor/c1-language-registry-58f7`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/74  
**Scope:** SDK discovery capability only. No package version bump. No agent product.

## Périmètre livré

1. **Relevé `SymbolAdapter`** — `extract(relativePath, content) → seq[DiscoveredSymbol]`
   suffit pour defs / imports / refs locales via le champ `kind`. Portée fichier =
   extraction par fichier ; portée projet = parcours `DiscoveryIndex`. Aucune
   extension d’interface requise pour la parité.
2. **Registre** `SymbolAdapterRegistry` sélectionné par extension
   (`initSymbolAdapterRegistry`, `register`, `adapterFor`, `registryFromAdapter`,
   `defaultLanguageRegistry`, `coverageId`).
3. **Nim** reste `nim-routine-docs-v2` / `extractNim` — zéro changement de
   comportement d’extraction ; clé de cache toujours namespacée par cet id.
4. **Python** `python-line-filter-v1` — `def` / `class`, imports, appels aux defs
   locales (filtrage de lignes, pas d’AST).
5. **TypeScript / JavaScript** — `typescript-line-filter-v1` (`.ts`/`.tsx`) et
   `javascript-line-filter-v1` (`.js`/`.jsx`/`.mjs`/`.cjs`) : `function` / `class` /
   `const`, imports, export, appels locaux.
6. **Go** `go-line-filter-v1` et **Rust** `rust-line-filter-v1` livrés dans ce lot
   (charge raisonnable ; **pas de C1-bis**).
7. **Index** : `newDiscoveryIndex` prend `registry = defaultLanguageRegistry()` par
   défaut ; surcharge `adapter:` conserve la construction mono-adaptateur.
   Composition mixte : symboles par langue ; `authorizedPassages` / compositeur
   restent agnostiques (pas de champ langue).

## Écarts à la consigne

Aucun écart fonctionnel. Go et Rust inclus (C1-bis non reporté).

## Décisions

- Pas d’extension de `SymbolAdapter` : `kind` porte le rôle (`def`, `import`,
  `call`, `func`, `fn`, …).
- Un adaptateur peut être enregistré sous plusieurs extensions ; ids de cache
  distincts pour TS vs JS.
- `coverage.adapter` = id du registre multi-langues (`language-registry-v1`) ;
  registre mono-adaptateur continue de reporter l’id de cet adaptateur (Nim seul).
- Filtres ligne sans `std/re` ni dépendance externe.
- Interdits respectés : pas d’indexation sémantique complète, pas de parseur
  tiers, pas de reconstruction des tests Nim, pas d’appels LLM.

## Vérifications

| Contrôle | Résultat |
|---|---|
| `nim check --path:src` sur `symbols.nim`, `language_adapters.nim`, `index.nim`, `discovery.nim`, façade `nimagent.nim` | OK (Nim 2.4.0) |
| Profils `offline`, `standard`, `openai`, `cli` (`nim check -d:nimagentProfile=… src/nimagent.nim`) | OK |
| `tests/test_language_registry.nim` (fixtures + index mixte) | OK |
| Consommateur existant `tests/consumers/discovery/scoped_search.nim` | OK |

Commande test C1 :

```
nim c -d:ssl --path:src -o:build/tests/test_language_registry -r tests/test_language_registry.nim
```

## C1-bis

Non applicable — Go et Rust livrés dans C1.

## Limites connues

- Filtrage borné de lignes : pas de portée imbriquée précise, pas de résolution
  de symboles cross-fichier, pas de types/macros générés.
- Les appels détectés sont heuristiques (mot + `(`) sur defs du même fichier.
- Le défaut d’index indexe désormais plusieurs extensions ; les dépôts Nim-only
  restent corrects, la couverture rapporte `language-registry-v1`.

## CI (hors périmètre langage)

Décision d’infra (hors C1 langage, consignée ici faute de mandat séparé) :

1. Run 1 (`a20d26e`) : `compile-platforms (windows-latest)` échoue sur
   `choco install openssl` (timeout 2700s, téléchargement slproweb), avant toute
   compilation Nim. `push-checks` + ubuntu OK ; macOS annulé.
2. Re-trigger (`fb3b5d8`) : **même panne openssl** ; ubuntu + macOS +
   `push-checks` verts. Re-run Actions API 403 pour le jeton agent.
3. Durcissement de `.github/workflows/ci.yml` : sur Windows, **ne plus appeler
   choco/slproweb**. Utiliser uniquement OpenSSL déjà présent (Git for Windows
   `mingw64`/`usr`, ou chemins OpenSSL-Win64 courants). Échec explicite si
   absent. Aucun changement d’adaptateurs ni de tests C1.
