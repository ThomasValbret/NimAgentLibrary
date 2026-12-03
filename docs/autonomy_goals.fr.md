# Autonomie par objectifs (v0)

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`autonomy_goals.md`](autonomy_goals.fr.md), le texte français fait foi.

API additive sur le runtime existant. Un seul import suffit :

```nim
import nimagent

llmTool "Additionne deux entiers":
  proc add(a, b: int): int = a + b

let agent = newAgent(tools = [addTool()])
let quick = agent.runSync("Calcule 20 + 22 avec add")

let progress = agent.runTowardGoalSync("Calcule 20 + 22 avec add")
# progress.attainment distingue réponse modèle et réussite vérifiée
```

## Concepts

| Notion | Rôle |
|---|---|
| `requested` | Objectif demandé, immuable |
| `strategy` | Plan / hypothèses révisables |
| `observations` | Constats (outils, contradictions, preuves) |
| `GoalAttainment` | `gaFinalAnswerReceived` ≠ `gaVerifiedSuccess` |

Persistance : fait réservé `_nimagent.goals` dans la session. Avec
`newFileStorageBackend(...)` explicite, `startGoal` / `advanceGoal` reprennent
après redémarrage. Sans backend durable : RAM uniquement, aucun fichier implicite.

## API

- `startGoal` / `advanceGoal` / `advanceGoalSync` / `runTowardGoalSync`
- `cancelGoal` / `getGoal` / `listGoals`
- `recordContradiction` / `reviseStrategy` / `markStaleProof`
- `supplyGoalInformation` (hôte) ; outils modèle homonymes via
  `installMissionModelTools` + `GoalStartOptions.enableModelMissionTools`
  (opt-in mission, jamais par défaut)
- `reconstructMissionBriefing` / `renderMissionBriefing` : projection bornée
  depuis le fait `_nimagent.goals` (requested immuable, stratégie plafonnée à 8,
  contraintes, budget, apports `host_information`) ; taille via le contrat C2
  `TokenEstimator` ; pas de second journal. L’hôte peut passer le texte rendu
  via `DecisionContextRequest.missionBriefing` pour le préfixe invariant
  cache-aware (E1 ; voir `docs/qa/cache_aware_prompt_layout.md`).

Une procédure optionnelle réutilise `runTask`. Un vérificateur métier optionnel
peut attester `gaVerifiedSuccess` ; son absence ne produit jamais une fausse
réussite d’effet externe.

Voir `docs/architecture/autonomy_goals_v0.md` et les exemples
`example_autonomy_simple.nim` / `example_autonomy_durable.nim`.

## Avancer, vérifier et reprendre

`advanceGoalSync(id, options)` exécute un passage borné. Les observations
d'outil contiennent les identifiants d'action du journal. Un résultat de
recherche vide reste une observation de cet outil. Le vérificateur de
l'application interprète sa signification métier. Il peut fournir des
références de preuve versionnées, signaler un résultat invérifiable, ou nommer
une information manquante avec `GoalCheckOutcome(needsInformation: "...")`.
Dans ce dernier cas, les avances suivantes attendent. L'hôte appelle
`agent.supplyGoalInformation(id, observation)` pour fournir le constat demandé.

`runTowardGoalSync` poursuit les révisions demandées par son vérificateur dans
la limite de `maxStrategyRevisions`. Une lecture simple conserve son nombre
d'appels. Après un effet potentiellement mutateur dont le contrôle échoue, le
SDK suspend la reprise automatique. L'hôte peut alors contrôler le reçu métier
et le journal. Utiliser une procédure pour une reprise automatique qui exige un
contrôle d'effet précis. Une proposition système attend un mandat explicite
créé par l'hôte. Les outils modèle de mission (`recordContradiction`,
`reviseStrategy`, `supplyGoalInformation`) n'existent qu'après
`installMissionModelTools` et seulement pour les objectifs démarrés avec
`enableModelMissionTools = true`. Pendant l’avance de **leur** objectif, ces
outils modèle peuvent muter le fait `_nimagent.goals` ; l’hôte conserve les
mêmes appels directs, toujours refusés si la session est occupée. La
qualification hors ligne (D3) et les résultats de campagne réelle (enveloppe
Quentin) sont dans [qa/offline_qualification.md](qa/offline_qualification.md).

Pour une reprise procédurale, fournir de nouveau la procédure et les callbacks
applicatifs avec `GoalAdvanceOptions`. Le backend conserve les données, et le
programme fournit le code. Les quotas fournisseur restent communs à la session.
Les étapes, tentatives et budgets de procédure sont propres à chaque objectif.
Les objectifs d'une session partagent l'historique conversationnel. Des mandats
confidentiels distincts nécessitent des sessions distinctes. L'annulation par
`cancelGoal` s'applique entre deux avances. Une session occupée refuse cette
mutation. L'hôte peut utiliser le contrôle d'annulation coopératif du runtime
pendant un appel.

Les deux exemples utilisent la façade publique. Après compilation de
`example_autonomy_durable`, lancer le binaire dans deux processus successifs
avec `start DOSSIER` puis `resume DOSSIER`. Le second processus vérifie le reçu
et le compteur d'écritures.

## Lecture des données historiques

Le registre d'objectifs v2 lit les dates v1 qui contenaient les bits d'un
flottant et les convertit en millisecondes Unix. La sauvegarde suivante écrit la
version 2. Le format des checkpoints de procédure reste celui du SDK. Pour une
ancienne tâche liée, la reprise accepte le checkpoint historique si son identité
correspond. Un ancien objectif actif sans identifiant de tâche a pu commencer
une action avant l'interruption. Sa première lecture demande une réconciliation.
Conserver la session et examiner son journal avant de créer un nouvel objectif.

Une identité de tâche revendiquée par plusieurs fiches historiques suspend
leur reprise. Une action incertaine d’un autre objectif bloque la session
jusqu’à réconciliation par son propriétaire. Si le journal a enregistré
l’effet mais que le checkpoint de l’étape manque, la reprise suspend l’objectif
avant toute nouvelle exécution. L’hôte doit vérifier l’effet et le checkpoint.
