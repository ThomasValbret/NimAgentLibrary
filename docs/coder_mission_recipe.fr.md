# Recette: mission de code avec oracle relancé

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la
> traduction anglaise [`coder_mission_recipe.md`](coder_mission_recipe.md), le
> texte français fait foi.

Recette **pour intégrateurs**. Elle compose des primitives SDK **déjà
présentes** en une mission de code qui **force un oracle indépendant après la
dernière édition** et retourne cette preuve via la publication et
l’atteinte du but. Elle n’ajoute ni binaire, ni agent produit, ni second
runtime, ni surface de test SDK nouvelle.

Prérequis: Nim ≥ 2.4.0, Linux pour la qualification discovery / candidat,
profil offline ou standard. Imports publics utilisés ci-dessous:
`nimagent`, `nimagent/tools/work_tools`, `nimagent/workspace/candidate`,
`nimagent/discovery`, `nimagent/workspace/scopes`.

Briques liées: [composition de dépôt (C3)](repo_composition_recipe.fr.md),
[outils de travail / familles d’édition](work_tools.fr.md),
[contrat candidat](contracts/candidate.md),
[objectifs / D1 / D2](autonomy_goals.fr.md).

## 1. Mandat de fichiers et familles d’édition

Fixer un mandat hôte sur le checkout que l’agent peut muter. Choisir une
famille d’édition pour la mission (`esExact`, `esPatch` ou `esHashline`). Le
modèle voit toujours un seul `workEdit`; l’hôte choisit la famille.

```nim
import nimagent
import nimagent/tools/work_tools

let storage = newFileStorageBackend(trialDir / "storage", "coder-mission",
  syncPolicy = sspFsync)   # requis pour publishCandidate
let session = newSession(storage = storage)
var config = defaultConfig()
config.enableTracing = false
config.workspaceRoot = workspace
let agent = newAgent(provider, offline = provider == nil, session = session,
  storage = storage, config = config)
let editor = agent.bindWorkTools(workspace, @["src/prog.nim"], esExact,
  stateDir = trialDir / "work-state")
# Changement optionnel entre deux runs:
# editor.selectEditStrategy(agent, esPatch)
```

`modifiableFiles` est le mandat d’écriture. Ajouter `readableFiles` /
`readablePrefixes` si la lecture doit dépasser ces chemins. Les commandes
approuvées (`approvedCommand`) restent des identifiants déclarés par l’hôte —
jamais un shell libre.

## 2. Contexte de dépôt (C3)

Assembler le contexte de décision avec la recette C3 existante: scopes →
index C1 → pins → `prepareContext` / `ContextManifest`. Pas de second
compositeur.

```nim
import nimagent/discovery
import nimagent/workspace/scopes

let auth = newWorkspaceScopes(ScopePolicy(
  mode: singleRoot,
  roots: @[FileGrant(root: workspace,
    operations: {discover, FileOperation.readFile})]))
auth.bindSession(agent.session)
let idx = newDiscoveryIndex(auth, workspace)
discard idx.prepare("coder-mission")
let hits = idx.search(symbol, "prog.answer", maxResults = 8)
var request = contextRequest(idx.passageStore(),
  "Réparer prog.answer pour que la fixture compile", 4096,
  allowedScopes = @[workspace])
if hits.hits.len > 0:
  request.pinnedFragments = @[hits.hits[0].exactPin()]
let prepared = request.prepareContext()
doAssert prepared.ok
```

Ordre des segments, budgets et limites:
[repo_composition_recipe.fr.md](repo_composition_recipe.fr.md).

## 3. Briefing de mission (D2) et outils modèle (D1)

Démarrer le but durable avec l’opt-in D1. Reconstruire le briefing D2 borné
depuis `_nimagent.goals` et, à l’assemblage du prompt, passer le texte rendu
via `DecisionContextRequest.missionBriefing` (préfixe invariant E1).

```nim
installMissionModelTools(agent)   # enregistre les outils; inactifs par défaut

var start = defaultGoalStartOptions()
start.enableModelMissionTools = true
start.successCriteria = "Oracle de compilation indépendant réussi sur l’arbre candidat final"
start.constraints = @[
  "fournisseur stubbé / hors ligne pour cette recette",
  "oracle = compilation ou test du projet cible",
  "jamais d’autoévaluation du modèle comme succès"
]
# vérificateur assigné au §5 une fois la preuve d’oracle connue, ou en amont
# comme fermeture qui lit le journal pour jekStepVerified.
let goal = agent.startGoal("Faire compiler le programme de fixture", start)

let briefing = reconstructMissionBriefing(agent, goal.id)
let briefingText = renderMissionBriefing(briefing)
# request.missionBriefing = briefingText   # lors de prepareContext / inference
```

Sans `enableModelMissionTools = true`, les outils D1 restent refusés même après
`installMissionModelTools`.

## 4. Édition → candidat → oracle après la dernière édition → publication

Ordre opérationnel sur un essai jetable:

1. Épingler le dépôt de destination et le commit de base (`HEAD^{commit}`).
2. `prepareCandidate` dans un workspace **indépendant** (hors de l’arbre de
   destination). Nommer le contrôle requis (`"oracle"`).
3. Effectuer la **dernière édition** sur ce workspace candidat (via `workEdit`
   sous mandat, ou un changement hôte équivalent).
4. **Relancer l’oracle indépendant** via `verifyCandidate` sur l’arbre final.
   L’oracle doit compiler ou tester le projet cible. Il ne doit pas demander
   au modèle si le changement « a l’air bon ».
5. `publishCandidate` avec cette preuve (journal fsync ouvert, ref autorisée
   `refs/nimagent/candidates/…`).

```nim
import nimagent/workspace/candidate
import nimagent/workspace/fingerprint

const PublishRef = "refs/nimagent/candidates/coder-mission-demo"

let base = runGit(repo, ["rev-parse", "HEAD"]).output.strip()
let candidate = prepareCandidate(repo, base, trialDir / "workspace",
  @["src/prog.nim"], publishRef = PublishRef,
  requiredChecks = @["oracle"])

# Dernière édition sur l’arbre candidat (exemple: correction Exact).
writeFile(candidate.workspace / "src" / "prog.nim",
  "proc answer*(): int = 42\necho answer()\n")

proc compileOracle(projection: string): bool =
  ## Contrôle toolchain indépendant. Les scratchs compilateur restent hors projection.
  let outDir = createTempDir("coder-oracle-", "")
  defer: removeDir(outDir)
  let run = runSubprocessArgv(
    "nim",
    @["c", "--hints:off", "--warnings:off",
      "-o:" & (outDir / "prog"),
      projection / "src" / "prog.nim"],
    timeoutMs = 60_000)
  run.exitCode == 0 and not run.timedOut and not run.launchFailed

# Oracle APRÈS la dernière édition — preuve que la recette force.
let proof = candidate.verifyCandidate(agent.journal, "oracle", compileOracle)
doAssert proof.passed, proof.reason

let receipt = candidate.publishCandidate(agent.journal, proof)
doAssert receipt.published, receipt.reason
```

`verifyCandidate` matérialise une projection privée des octets du candidat,
exécute l’oracle sur cette projection, et journalise `jekStepVerified` avec
l’id d’arbre, le nom du contrôle et le verdict. Une mutation pendant la
vérification invalide la preuve. La publication exige le(s) dernier(s)
contrôle(s) réussi(s) sur le même arbre et l’`eventId` de preuve courant.

## 5. Vérificateur du but lié à la preuve d’oracle

`gaFinalAnswerReceived` n’est pas un succès. Relier `GoalVerifier` à la
preuve indépendante (et, le cas échéant, au reçu de publication), puis
avancer le but. `gaVerifiedSuccess` est le **terminal normal**.

```nim
let oracleProofId = proof.eventId
let publishedCommit = receipt.commit

start.verifier = proc(g: GoalRecord, a: Agent): GoalCheckOutcome =
  for ev in a.journal.events:
    if ev.kind == jekStepVerified and
        ev.eventId == oracleProofId and
        ev.attributes{"name"}.getStr == "oracle" and
        ev.attributes{"passed"}.getBool and
        ev.attributes{"candidate"}.getStr.len > 0:
      return GoalCheckOutcome(
        passed: true,
        detail: "preuve oracle " & oracleProofId & " ; publié " & publishedCommit,
        proofRefs: @[oracleProofId, publishedCommit])
  GoalCheckOutcome(detail: "preuve oracle absente du journal")

let progress = agent.advanceGoalSync(goal.id, GoalAdvanceOptions(verifier: start.verifier))
doAssert progress.attainment == gaVerifiedSuccess
```

Si le vérificateur s’exécute avant l’oracle, il doit renvoyer un non-succès
(progression / information manquante) — jamais inventer un succès à partir du
texte du modèle.

## 6. Exécution hors ligne

La qualification de cette recette est une **exécution hors ligne consignée**,
pas un nouveau test SDK:

1. Créer un dépôt Git jetable (petit programme Nim qui ne compile pas).
2. Utiliser un fournisseur stubbé / scripté (zéro appel modèle payant).
3. Suivre les §§1–5 avec un **vrai oracle local** (`nim c` sur la fixture).
4. Consigne commande, extrait de sortie, `eventId` de preuve, commit publié et
   `gaVerifiedSuccess` dans [qa/coder_mission_recipe.md](qa/coder_mission_recipe.md).

## 7. Limites connues

- Qualification candidat + discovery orientée Linux (comme C3 / contrat
  candidat).
- `publishCandidate` exige un journal durable ouvert avec `sspFsync`.
- L’oracle relève de l’hôte: compiler, tester, ou les deux; garder les
  scratchs hors de la projection de vérification.
- Cette recette ne livre pas d’agent codeur produit. Les exemples sous
  `examples/` peuvent illustrer des assemblages; ce n’est pas le livrable de
  ce lot.
- Pas de second journal: les preuves vivent dans le journal d’exécution et
  les refs Git existants.

## 8. Ce que ce lot n’ajoute pas

Pas de nouvelle boucle runtime, pas de nouvelle machine à états de but, pas
de nouveau fichier de test SDK, pas de bump de version, pas de campagne
payante. Composition des API déjà cartographiées dans
[sdk_capabilities.md](sdk_capabilities.md).
