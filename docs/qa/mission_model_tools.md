# Receipt: mission model tools (D1 / 0.5.0)

**Date:** 2026-12-02  
**Base:** `main` @ `bf5a5005c80a9cd48e387a890addabe84dd5bafe` (C3 merged, PR #76)  
**Branch:** `cursor/d1-mission-model-tools-3829`  
**Scope:** Opt-in model tools for existing host Goal APIs only. No package version bump. No other lots. No agent product.

## Plan (recorded before implementation)

### 1. Inventory (host APIs)

| API | Signature (essence) | Semantics | Preconditions |
|---|---|---|---|
| `reviseStrategy` | `(goal, planSummary, nextAction, invalidateHypothesisIds=, newHypothesis=): bool` | Mutates revisable strategy only; never `requested` | Revision ceiling (`maxStrategyRevisions`); returns `false` when exhausted |
| `recordContradiction` | `(agent, goalId, hypothesisIdOrText, observationSummary, nextAction=): GoalProgress` | Appends contradiction observation + revises strategy | Idle session; known goal; may suspend at revision limit |
| `supplyGoalInformation` | `(agent, goalId, observation): GoalRecord` | Bounded briefing addition (`host_information`); resumes from `awaiting_info` | Idle session; user-explicit goal in `gpAwaitingInfo`; non-empty observation |

### 2. Exposure (opt-in, governed dispatch)

- Add `installMissionModelTools(agent)` that registers three tools of the same names through the existing tool registry.
- Activation requires mission configuration: `GoalStartOptions.enableModelMissionTools = true` (default **false**), persisted on `GoalRecord`.
- Tools run only via `dispatchToolCall` / normal model path; same permission / authorization gates as other tools.
- Never registered by `newAgent` / builtins / façade defaults.

### 3. Host prerogative

- Host procs stay callable unchanged; model tools call into them (or the same board mutations) and add no privilege the host lacks.

### 4. Bounds

- `reviseStrategy` touches strategy only; `requested` stays immutable.
- `supplyGoalInformation` remains a bounded observation + phase resume, not a new mandate.

### 5. Tests (strict — four only)

1. `recordContradiction` dispatch → execution  
2. `reviseStrategy` dispatch → execution  
3. `supplyGoalInformation` dispatch → execution  
4. Rejection when mission opt-in is off  

### 6. Docs

- Receipt (this file), capabilities map line, autonomy_goals note that model tools exist only when opted in.

## Périmètre livré

*(filled after implementation)*

## Écarts à la consigne

*(filled after implementation)*

## Décisions

*(filled after implementation)*

## Vérifications

*(filled after implementation)*
