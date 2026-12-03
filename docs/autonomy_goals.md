# Goal-driven autonomy (v0)

> **Language.** This is the English translation. The French text in [`autonomy_goals.fr.md`](autonomy_goals.fr.md) is the reference if the two diverge.

Additive API on the existing runtime. A single import is enough:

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

| Notion | Role |
|---|---|
| `requested` | Requested goal, immutable |
| `strategy` | Revisable plan / hypotheses |
| `observations` | Findings (tools, contradictions, proofs) |
| `GoalAttainment` | `gaFinalAnswerReceived` ≠ `gaVerifiedSuccess` |

Persistence: reserved fact `_nimagent.goals` in the session. With
explicit `newFileStorageBackend(...)`, `startGoal` / `advanceGoal` resume
after restart. Without a durable backend: RAM only, no implicit file.

## API

- `startGoal` / `advanceGoal` / `advanceGoalSync` / `runTowardGoalSync`
- `cancelGoal` / `getGoal` / `listGoals`
- `recordContradiction` / `reviseStrategy` / `markStaleProof`
- `supplyGoalInformation` (host); same-named model tools via
  `installMissionModelTools` + `GoalStartOptions.enableModelMissionTools`
  (mission opt-in, never by default)
- `reconstructMissionBriefing` / `renderMissionBriefing`: bounded projection
  from the `_nimagent.goals` fact (immutable requested, strategy capped at 8,
  constraints, budget, `host_information` contributions); size via the C2
  `TokenEstimator` contract; no second journal. The host may pass the rendered text
  via `DecisionContextRequest.missionBriefing` for the cache-aware invariant
  prefix (E1; see `docs/qa/cache_aware_prompt_layout.md`).

An optional procedure reuses `runTask`. An optional business verifier
may attest `gaVerifiedSuccess`; its absence never produces a false
external-effect success.

See `docs/architecture/autonomy_goals_v0.md` and the examples
`example_autonomy_simple.nim` / `example_autonomy_durable.nim`.

## Advance, verify, and resume

`advanceGoalSync(id, options)` runs a bounded pass. Tool
observations contain the journal’s action identifiers. An empty search
result remains an observation of that tool. The application’s verifier
interprets its business meaning. It may supply versioned proof
references, signal an unverifiable result, or name
missing information with `GoalCheckOutcome(needsInformation: "...")`.
In that last case, further advances wait. The host calls
`agent.supplyGoalInformation(id, observation)` to supply the requested finding.

`runTowardGoalSync` continues the revisions requested by its verifier within
the `maxStrategyRevisions` limit. A simple read keeps its call
count. After a potentially mutating effect whose check fails, the
SDK suspends automatic resume. The host can then inspect the business receipt
and the journal. Use a procedure for an automatic resume that requires a
precise effect check. A system proposal waits for an explicit mandate
created by the host. Mission model tools (`recordContradiction`,
`reviseStrategy`, `supplyGoalInformation`) exist only after
`installMissionModelTools` and only for goals started with
`enableModelMissionTools = true`. During the advance of **their** goal, these
model tools may mutate the `_nimagent.goals` fact; the host keeps the
same direct calls, always refused if the session is busy. Offline
qualification (D3) and real-campaign results (Quentin
envelope) are in [qa/offline_qualification.md](qa/offline_qualification.md).

For a procedural resume, supply the procedure and application callbacks
again with `GoalAdvanceOptions`. The backend keeps the data, and the
program supplies the code. Provider quotas remain common to the session.
Procedure steps, attempts, and budgets are specific to each goal.
Goals in a session share the conversational history. Distinct confidential
mandates require distinct sessions. Cancellation via
`cancelGoal` applies between two advances. A busy session refuses this
mutation. The host may use the runtime’s cooperative cancellation control
during a call.

Both examples use the public façade. After compiling
`example_autonomy_durable`, run the binary in two successive processes
with `start DOSSIER` then `resume DOSSIER`. The second process verifies the receipt
and the write counter.

## Reading historical data

The v2 goal registry reads v1 dates that contained the bits of a
float and converts them to Unix milliseconds. The next save writes
version 2. The procedure checkpoint format remains that of the SDK. For a
linked former task, resume accepts the historical checkpoint if its identity
matches. A former active goal without a task identifier may have started
an action before the interruption. Its first read asks for reconciliation.
Keep the session and examine its journal before creating a new goal.

A task identity claimed by several historical records suspends
their resume. An uncertain action from another goal blocks the session
until reconciliation by its owner. If the journal recorded
the effect but the step checkpoint is missing, resume suspends the goal
before any new execution. The host must verify the effect and the checkpoint.
