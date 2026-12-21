# Recette: composition de dépôt pour un agent codeur

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`repo_composition_recipe.md`](repo_composition_recipe.fr.md), le texte français fait foi.

Recette **pour intégrateurs**. Elle décrit comment assembler le contexte d’un
dépôt avec les briques SDK déjà présentes: index de symboles (registre C1),
sélection de fichiers/passages, compositeur de décision et manifeste. Elle ne
crée aucun binaire, aucun agent et aucun service.

Prérequis: Nim ≥ 2.4.0, profil offline ou standard, imports publics
`nimagent`, `nimagent/discovery`, `nimagent/workspace/scopes`. Estimation de
budget via le contrat C2 (`TokenEstimator`, défaut `content-class-v2`).

## 1. Entrées

### 1.1 Mandat d’espace de travail (scopes)

L’hôte fixe la racine autorisée et les opérations. Sans `discover` +
`readFile`, l’index et les pins restent vides.

```nim
import nimagent
import nimagent/discovery
import nimagent/workspace/scopes

let auth = newWorkspaceScopes(ScopePolicy(
  mode: singleRoot,
  roots: @[FileGrant(root: repoRoot,
    operations: {discover, FileOperation.readFile})]))
let agent = newAgent(offline = true, config = AgentConfig(enableTracing: false))
auth.bindSession(agent.session)
```

Le « manifeste » d’entrée côté dépôt n’est pas un fichier YAML inventé: ce sont
les grants `WorkspaceScopes` (racines, opérations, éventuel `admit`) plus, après
assemblage, le `ContextManifest` produit par le compositeur.

### 1.2 Index de symboles (registre C1)

```nim
let idx = newDiscoveryIndex(auth, repoRoot)  # defaultLanguageRegistry()
let prep = idx.prepare("compose-repo")
# prep.state ∈ {ready, partial} ; coverage.adapter == "language-registry-v3"
```

- Nim: `nim-declarations-v3` (routines colonne 1 et sections de types globales ;
  plages des déclarations explicites, notamment champs d'objets et membres d'enums).
  `nimSymbolAdapter(false)` reproduit la projection v2 limitée aux routines.
- Python / TS / JS / Go / Rust : filtres ligne bornés (defs, imports, appels locaux).
- C et SQL : déclarations simples sur une ligne (fonctions/prototypes C, CREATE VIEW/TABLE/INDEX/TRIGGER SQL).
  TS v2 reconnaît aussi les alias, interfaces, enums et classes abstraites/déclarées explicites.
- Le compositeur consomme des `DiscoveredSymbol` / passages **sans champ langue**.

### 1.3 Sélection de fichiers et de passages

Trois modes utiles pour un agent codeur, combinables:

| Mode | API | Usage |
|---|---|---|
| Inventaire borné | `idx.authorizedPassages(limit)` | Projection symbole→passage pour aperçu / rapport |
| Recherche ciblée | `idx.search(symbol \| path \| glob \| …, query)` | Trouver une définition ou un chemin |
| Épinglage exact | `hit.exactPin()` + `request.pinnedFragments` | Forcer la plage de signature dans le prompt |

Le store de relecture pour le compositeur est `idx.passageStore()`: vue
read-through, zéro cache de contenu entre préparations. Chaque pin porte
`fragmentId`, `revision` (SHA-256 du contenu) et plage de lignes.

```nim
let hits = idx.search(symbol, "sample.greet", maxResults = 16)
let pin = hits.hits[0].exactPin()
let view = idx.passageStore()
var request = contextRequest(view, "Where is greet defined?", 4096,
  allowedScopes = @[repoRoot])
request.pinnedFragments = @[pin]
```

Pour un dépôt mixte, l’hôte peut épingler plusieurs hits (ex. `sample.greet` Nim
et `sample.helper` Python): le compositeur les traite comme fragments ordinaires.
Quand un nom qualifié apparaît aussi comme `call`, sélectionner le hit de
définition (`kind` = `proc` / `def` / `fn` / …) avant `exactPin`.

## 2. Assemblage

### 2.1 Ordre des segments (compositeur existant, E1 cache-aware)

`prepareContext` / `assembleDecisionContext` construisent une seule requête
d’inférence. Ordre effectif:

**Préfixe invariant** (stable d’un tour à l’autre si briefing et outils inchangés):

1. **Système** — borne de sécurité `<untrusted_data>`, instructions système /
   rôle / mandat (`composeIndispensableBlocks`).
2. **Briefing de mission** (optionnel) — bloc `[MISSION BRIEFING]` dans le même
   message système, texte D2 (`missionBriefing` / `renderMissionBriefing`).
3. **Définitions d’outils** — schéma filtré `toolsSchema` (parallèle aux
   messages; compté dans le budget, pas un segment texte utilisateur).

**Suffixe mutable** (relégué en fin):

4. **Historique conversationnel** retenu (`request.conversation`), séquence
   complète.
5. **En-tête de décision + preuves** — purpose, état de tâche, contradictions /
   conclusions, blocs `<untrusted_data …>`, pointeurs by-reference: dernier
   message utilisateur.

Avec les contributions catalogue explicitement déclarées (C05f), une zone
de navigation passive précède par défaut le premier message utilisateur
textuel retenu, ou se place près du dernier message/de la décision selon la
configuration hôte. Elle utilise un budget résiduel borné après les preuves
ordinaires ; aucun faux tour ni ajout aux instructions système.
Voir le [placement du catalogue](guides/context-memory.md#dedicated-catalogue-placement-c05f)
et le [récépissé E1](qa/cache_aware_prompt_layout.md) pour la correspondance
historique segment ↔ invariant. Les mémoires de travail et résumés déjà dans
le système peuvent faire varier le préfixe.

### 2.2 Priorité des candidats (avant rendu)

File d’attente triée par `priorityTier` puis score:

| Tier | Source |
|---|---|
| 0 | Contradictions ouvertes **pertinentes** (ledger) |
| 1 | Pins explicites (`pinnedFragments` / contributions requises) |
| 2 | Contributions hôte non requises |
| 3 | Hits de recherche / liens observés |
| 4 | Contradictions hors sujet (toujours listées en en-tête) |

Politique par défaut des helpers publics: `cspTargetedPassages` (signaux exacts
dominent le lexical).

### 2.3 Budget d’assemblage

- `maxContextTokens` = fenêtre totale configurée (inclut la réserve de sortie).
- Réserve effective: `provider.options.maxTokens` si posé, sinon
  `reservedOutputTokens` de la requête (défaut helper: 512), plafonnée à 25 % de
  la fenêtre.
- `usableInputBudget = maxContextTokens − réserve`.
- Les **indispensables** (système + en-tête + conversation + schéma outils) sont
  réservés d’abord. S’ils dépassent le budget: `ok = false`,
  `indispensable_context_exceeds_budget`, **aucun** message utile.
- Les fragments sont admis ensuite tant que l’estimation tient; le rendu final
  peut encore retirer des blocs / pointeurs (`final_render_budget_exceeded`).
- Compteurs: contrat `TokenEstimator` (C2). Défaut `content-class-v2`,
  volontairement sur-conservatif. Voir [qa/token_estimator.md](qa/token_estimator.md).

```nim
let prepared = request.prepareContext()
doAssert prepared.ok
echo prepared.manifest.usableInputBudget
echo prepared.manifest.estimatedPromptTokens
echo prepared.manifest.includedFragments.len
```

## 3. Sorties

| Artefact | Contenu | Destination modèle |
|---|---|---|
| `prepared.messages` | Snapshot d’inférence (système + user + historique) | oui |
| `prepared.toolsSchema` | Schéma JSON filtré (copie détachée) | oui (API outils) |
| `prepared.manifest` (`ContextManifest`) | IDs, révisions, plages, raisons d’inclusion/omission, budget | **non** (audit / session) |

Champs utiles du manifeste pour un intégrateur codeur:

- `includedFragments[]`: `sourceUri`, `revision`, `startLine`/`endLine`,
  `selectionReason`, `completeLines` / `completeSource`
- `omittedFragments[]`: `omissionReason` (scope, révision, budget, …)
- `usableInputBudget`, `indispensableTokens`, `estimatedPromptTokens`
- `budgetFailureCode` si échec

Persistance optionnelle: enregistrement `srkContextManifest` quand une `Session`
avec stockage est passée à `prepareContext`.

## 4. Limites connues

- Discovery (parcours disque + index) est **Linux** dans la qualification
  courante; hors Linux, compiler/exécuter cette recette n’est pas garanti.
- Indexation C1 = filtres bornés, pas d’AST ni résolution cross-fichier.
- `authorizedPassages` / recherche symbolique ne remplacent pas une lecture
  complète du fichier: seuls les passages admis / épinglés entrent dans le prompt.
- Le compositeur est agnostique à la langue: pas de segment « Python » vs
  « Nim »; la langue n’apparaît que via l’extension dans l’URI.
- Estimations de tokens ≠ facturation fournisseur; stabilité des décisions
  budget uniquement.
- Cette recette **n’attache pas** d’agent, n’enregistre pas d’outils métier et
  n’ouvre pas de boucle d’inférence: `prepareContext` s’arrête au snapshot.
- Pas de second journal ni de service de composition: tout passe par l’index et
  l’assembleur existants.

## 5. Exemple embarqué (vérification)

Exemple fourni dans le dépôt:
[`tests/fixtures/language_registry/`](../tests/fixtures/language_registry/)
(six fichiers sample.{nim,py,ts,js,go,rs}). Exécution consignable:

1. Copier les fixtures dans une racine temporaire (ou pointer l’index dessus).
2. `newDiscoveryIndex` + `prepare` → couverture `language-registry-v3`.
3. `search(symbol, "sample.")` → hits multi-langues.
4. Épingler au moins un symbole Nim et un symbole Python via `exactPin`.
5. `contextRequest` + `prepareContext` → `ok`, fragments inclus avec plages de
   signature, texte signature visible, corps hors plage absent quand la pin est
   exacte.

Preuve d’exécution: [qa/repo_composition.md](qa/repo_composition.md).

Liens: [targeted_context_recipe.md](targeted_context_recipe.md) (helpers
génériques), [qa/language_registry.md](qa/language_registry.md) (C1),
[context_selection.md](context_selection.md) (politique de passages).
