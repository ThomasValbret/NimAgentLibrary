# Receipt: mission briefing (D2 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `a5d3ee6f45bf11485bd9b3bedf3805d32f12679f` (D1 merged, PR #77)  
**Branch:** `cursor/d2-mission-briefing-d1ba`  
**PR:** *(filled after open)*  
**Scope:** Bounded mission briefing reconstructed from the existing session goal fact. No package version bump. No other lots. No agent product. No paid LLM.

## Plan (recorded before implementation)

### 1. Bounded briefing type

Define a `MissionBriefing` projection with sections in this order:

| Section | Source on `GoalRecord` / host | Bounds |
|---|---|---|
| Requested goals | `requested` (+ optional `successCriteria`) | Immutable; never altered by reconstruction |
| Revisable strategy | `strategy` | Ceiling `DefaultMaxStrategyRevisions` (= 8) |
| Constraints | `constraints` | As stored |
| Budget | `maxStrategyRevisions` / `revisionsUsed` plus optional host ceilings (`maxContextTokens`, `maxSteps`) when supplied | Strategy revisions capped at 8 |
| `supplyGoalInformation` contributions | Observations with kind `host_information` only | Bounded by size contract below |

### 2. Reconstruction from session fact

- Read `_nimagent.goals` via existing `loadGoalBoard(session)`.
- No second journal, no new `StoredRecordKind`, no new durable fact key.
- Public entry: reconstruct from `Session` + `goalId` (plus agent convenience that forwards config ceilings).

### 3. Size bound via C2

- Rendered briefing text measured with injectable `TokenEstimator` (`resolveTokenEstimator` / default `content-class-v1`).
- Optional `maxBriefingTokens`: when positive and estimate exceeds, drop oldest `host_information` first, then trim strategy hypotheses / plan text; never drop or rewrite `requested`.
- `truncated` flag + `estimatedTokens` on the result.

### 4. Tests (strict — one only)

One reconstruction test from a fixture session: seed `GoalsFact`, reconstruct, assert requested/strategy/constraints/budget/supplied info and token bound. Nothing else.

### 5. Docs

- This receipt; line in `docs/sdk_capabilities.md`; short note in `docs/autonomy_goals.md`.

## Périmètre livré

*(filled after implementation)*

## Écarts à la consigne

*(filled after implementation)*

## Décisions

*(filled after implementation)*

## Vérifications

*(filled after implementation)*

## Fichiers touchés

*(filled after implementation)*
