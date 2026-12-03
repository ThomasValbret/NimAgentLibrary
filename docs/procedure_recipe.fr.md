# Procédures courtes, vérifiables et révisables

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`procedure_recipe.md`](procedure_recipe.fr.md), le texte français fait foi.

Le parcours F3 utilise seulement `import nimagent`. Les contrats `Procedure`,
`ProcedureStep`, `TaskState`, les politiques, les budgets et les checkpoints sont
**déjà implémentés et publics**. Ce lot ajoute une recette plus courte et ses
preuves ; il n’ajoute ni import, ni runtime, ni stockage, ni DSL.

L’[exemple complet](../examples/example_procedure_resume.nim) définit trois outils
et une procédure : hypothèse « cache », observation indépendante « backend », puis
confirmation du backend. La création et l’exécution de l’agent prennent deux lignes :

```nim
let agent = newAgent(offline = true, tools = [diagnoseTool(), verifyDiagnosisTool(), checkBackendTool()])
let result = waitFor agent.runProcedure(newDiagnosticProcedure())
```

Les outils et `newDiagnosticProcedure` sont des fonctions de cet exemple utilisateur,
pas de nouveaux symboles du SDK. Copier l’exemple dans un projet consommateur suffit :

```sh
# Dans un projet extérieur, après installation Nimble du paquet :
nim c -r -d:nimagentProfile=offline example_procedure_resume.nim
```

Aucun import d’un démonstrateur Code Zero, de Deep, d’un moteur vectoriel ou d’un
adaptateur réseau n’est nécessaire. Le profil standard reste utilisable ; le profil
offline retire les adaptateurs inutilisés. Le comptage des modules transitifs se fait
sur le même programme dans la recette consommateur de la vague, pas à partir du seul
nombre de lignes `import`.

## Déclarer les règles de la procédure

`newProcedureStep` contient les trois contrats utiles :

- `isApplicable(view)` est une précondition sur les observations et étapes vérifiées.
- `proposeAction(view)` sélectionne un outil déjà enregistré et des arguments JSON.
  Le runtime utilise le dispatch commun : permissions, schéma, budget et journal.
  L’omettre permet une étape pure de vérification.
- `verify(view, attempt)` produit `passOutcome`, `failCheckOutcome` ou
  `suspendCheckOutcome`, avec les observations et preuves à conserver. Une réponse
  d’outil n’est donc pas automatiquement assimilée à une réussite métier.

Le moteur réévalue les préconditions après chaque action et chaque vérification.
Dans l’exemple, `verify` enregistre l’observation contradictoire et `check_backend`
devient applicable. Si l’observation confirme directement l’hypothèse, cette branche
reste inutile et la procédure se termine après deux outils. Aucune étape de
planification ni inférence n’est imposée au chemin simple.

Vérifier l’étape « hypothèse enregistrée » ne prouve pas que l’hypothèse est vraie.
Le critère `globalVerify` n’accepte le diagnostic qu’après la vérification directe
ou la confirmation de la branche contradictoire. Il permet aussi la clôture quand
une branche optionnelle n’a pas besoin d’être exécutée. Le runtime conserve les
observations précédentes au lieu de réécrire leur histoire.

Si la méthode doit réouvrir une étape déjà vérifiée, une politique existante ou une
sous-classe de `TaskPolicy` retourne les `invalidatedSteps` appropriés dans sa
`PolicyDecision`. Ce mécanisme reste explicite ; une contradiction ne doit pas être
masquée par l’acceptation automatique d’un ancien résultat.

## Demander une décision du modèle seulement lorsqu’elle est nécessaire

`runProcedure` accepte `policy` ; `runTask` accepte en plus un `TaskState` initial.
Une petite politique consommateur peut appeler `LLMProcedurePolicy.decide` pour
l’étape incertaine et `DeterministicPolicy.decide` pour les vérifications. Elle
n’exécute aucun outil elle-même. Les deux décisions rejoignent le même runtime et
partagent le même budget. `newHybridFallbackPolicy` fournit également le basculement
vers une politique déterministe sur indisponibilité identifiée du fournisseur.

Pour borner la mission, préparer un état avec
`newTaskState(procedure, budget = initTaskBudget(maxSteps = ..., maxToolCalls = ...,
maxInferences = ..., maxTotalTokens = ...))`, puis appeler
`agent.runTask(procedure, policy = policy, state = state)`. Les réservations
`inferenceAttempts` comptent les appels, y compris les échecs ; `TokenUsage` conserve
l’usage rapporté. Ce lot ne prétend pas mesurer un gain de raisonnement réel.

Le test ciblé utilise un fournisseur scripté : une seule décision modèle de diagnostic,
puis trois actions vérifiées déterministiquement ; plafond d’une inférence et de
20 tokens, usage rapporté de 14 tokens. Aucun service externe ni appel payant.

## Arrêter puis reprendre

Les points d’entrée publics sont `runProcedure(..., stopAfterStep = "effect")`,
`exportTaskCheckpoint(state, checkpointPath)` et
`resumeFromCheckpoint(checkpointPath, newProcedureRegistry([procedure]), resumeBaseDir)`.
Le checkpoint conserve état, budget, observations et corrélations d’actions ; la
procédure et les outils sont fournis par le consommateur au processus de reprise.
Une étape confirmée n’est pas rejouée. La procédure doit garder son identifiant et
sa version compatibles, et le `resumeBaseDir` doit correspondre aux artefacts.

Pour les effets qui peuvent être interrompus, utiliser un stockage durable et la
même session. Une action marquée `asStartedIndeterminate` entraîne
`tosNeedsReconciliation`. Elle ne devient pas implicitement un échec réessayable.
Le callback `reconcile` d’une étape peut relire une preuve durable indépendante de
l’exécution ; retourner `none(StepCheckOutcome)` tant que cette preuve ne permet pas
de conclure. Une preuve positive produit `some(passOutcome(...))` et le journal
marque l’action réconciliée sans la répéter. Le simple retour d’un checkpoint n’est
pas une garantie générale « exactly once » pour un système extérieur.

Les plafonds de session ne sont pas contenus dans un checkpoint portable Task v1 :
rouvrir le même `FileStorageBackend` pour préserver leur ledger. Le SDK refuse les
combinaisons de reprise qui perdraient silencieusement ce plafond.

## Preuves F3

`tests/test_simple_procedures.nim` réutilise l’exemple et les API publiques :

| Cas | Contrat vérifié |
|---|---|
| Confirmation directe | Deux outils, aucune inférence, aucun fournisseur instancié |
| Observation contradictoire | La branche backend devient la prochaine action admissible, puis confirmation métier |
| Politique mixte | Une décision modèle scriptée, puis vérification déterministe sous le même budget |
| Arrêt contrôlé/reprise | Checkpoint exporté, stockage fermé puis rouvert ; effet confirmé toujours exécuté une seule fois |
| Crash réel du processus | Sortie `_exit` après l’effet et avant confirmation ; deux reprises restent indéterminées ; une lecture de reçu explicite réconcilie sans nouvel effet |

La suite de crash ciblée nécessite POSIX, comme les recettes terminal/processus
existantes. Les autres cas sont déterministes. Les suites historiques de reprise et
crash détaillées restent dans `test_deterministic_runtime` ; ce lot ne les duplique pas.

Vérification F3 obtenue avec Nim 2.4.0 sous Linux : paquet installé dans un
répertoire Nimble isolé, exemple et suite copiés dans un projet extérieur, puis
compilés et exécutés sans `--path:src` ni import SDK interne. Les deux profils
passent les cinq tests et l’exemple :

| Profil de l’exemple installé | Imports SDK explicites | Modules SDK analysés | Modules totaux |
|---|---:|---:|---:|
| offline (`-d:nimagentProfile=offline -u:ssl`) | 1 | 35 | 122 |
| standard (`-d:ssl`) | 1 | 54 | 155 |

L’inspection des imports offline exclut HTTP/OpenSSL, `sql_store` et
`vector_memory`. Les comptes incluent la stdlib et sont des mesures de ce
programme, pas un coût universel. Le crash vérifie l’arrêt d’un processus et la
relecture d’un reçu local ; il ne simule pas une coupure d’alimentation.
