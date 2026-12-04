# Ordonnanceur durable (0.4.0)

> **Langue.** Ce fichier est la version de référence. En cas d’écart avec la traduction anglaise [`durable_scheduler.md`](durable_scheduler.fr.md), le texte français fait foi.

Module opt-in : réveil d’objectifs persistants sous bails POSIX, sans boucle
résidente et sans second journal.

```nim
import nimagent
import nimagent/scheduler

let store = newFileStorageBackend(root / "store", "demo", syncPolicy = sspFsync)
let agent = newAgent(offline = true, tools = [writeTool], storage = store)
let goal = agent.startGoal("Persister un reçu")
let entry = agent.defineSchedule(goal.id, ScheduleDefineOptions(
  intervalMs: 60_000,
  nextDueAtMs: nowMs,
  maxAdvances: 3,
  costPerExecution: 1,
  costCeiling: 10
))
let pass = agent.runScheduledSync(ScheduleRunConfig(
  advance: ScheduleAdvanceBundle(procedure: myProcedure)
))
```

## Rôle

L’hôte (timer systemd, cron, boucle applicative) appelle `runScheduled` /
`runScheduledSync`. Chaque passe traite les entrées **actives et dues** dans
l’ordre d’échéance : réconciliation si besoin, acquisition du bail `O_EXCL`,
un seul `advanceGoal`, transitions (échéance, enveloppe, attainment),
libération du bail.

Les jobs (`nimagent/jobs`) restent un module distinct.

## Bails et reprise

Les fichiers de bail vivent sous `<sessionDir>/scheduler/leases/` (0600/0700).
Un bail expiré est constaté (`staleLease`) ; l’avance attend une relance hôte
(`resumeSchedule` + `acknowledgeStaleLease`). Deux superviseurs : un seul
gagne l’`O_EXCL`. La libération vérifie l’identité du bail sur l’inode ouvert
avant `unlink` ; un propriétaire étranger est rejeté sans toucher au fichier.
Hors POSIX (`NimAgentCapSchedulerLeases` absent, typiquement Windows) : le
module compile, mais acquisition / libération / `defineSchedule` / `runScheduled`
refusent explicitement — pas d’émulation de bail.

## Enveloppe de mission

`maxInferences` / `maxProviderPosts` bornent la mission **par-dessus** les
plafonds de session. Épuisement → `seSuspended` / `budget_exhausted` jusqu’à
relance hôte.

`costPerExecution` / `costCeiling` (E2) ajoutent une enveloppe de coût abstraite
par mission. Le plafond est **obligatoire** (`defineSchedule` refuse
`costCeiling <= 0`). Chaque avance réussie ajoute `costPerExecution` à
`costUsed`. Dépassement → `seDone` / `cost_ceiling_exceeded` (arrêt propre,
consigné dans `_nimagent.schedules`, pas de relance silencieuse). Distinct de
`budget_exhausted`.

## Projection lisible (D4)

`projectSchedules(agent, clock)` reconstruit une vue lisible depuis le fait
`_nimagent.schedules` et les fichiers de bail existants : mission (`goalId`),
état, bail (disque ou dernier connu), âge du bail, prochaine échéance.
`renderScheduleProjection` produit un texte stable et diffable. L’horloge
injectable est obligatoire (pas de repli sur l’horloge murale). Aucune nouvelle
persistance.

## Interdits

Pas d’activation autonome de `goSystemProposed`, pas d’octroi d’outil, pas de
sous-agents, pas de boucle résidente, pas de second journal.

Voir le [contrat](contracts/durable_scheduler.fr.md), l’exemple
`examples/example_durable_scheduler.nim`, le reçu
`docs/qa/durable_scheduler.md` et le reçu D4
`docs/qa/schedule_projection.md`.

## Composition autonome opt-in

`newAutonomousAgent(name, options, goal, definition, enabled = true)` arme la mission ; avec `enabled = false`, elle reste dormante jusqu’à `activateAutonomy()`. L’hôte appelle `tickAutonomy()` ou `runAutonomy()` ; aucun appel modèle ni worker implicite lors de la construction. Session fichier dédiée, plafonds finis d’inférences et de POST, échéance et enveloppe de coût positive obligatoires. Le coût abstrait est réservé avant chaque avance et conservé en cas d’issue incertaine ; une avance dont le coût dépasse le reliquat est refusée. Ce n’est pas un plafond monétaire fournisseur. `maxWaitMs` borne l’attente entre passages, pas un appel déjà engagé. Voir [récépissé](qa/autonomy_mechanism.md).
