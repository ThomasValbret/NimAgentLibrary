# Receipt: code-oriented compaction (E3 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `e9aeda32a12789aad16c5ab22dce856ab5335d3b` (E2 merged, PR #83)  
**Branch:** `cursor/e3-code-oriented-compaction-730b`  
**PR:** _(filled after open)_  
**Scope:** Compaction keeps code references (identifiers, paths, signatures, citations); thresholds use C2 `TokenEstimator`. No package version bump. No other lots. No agent product. No paid LLM.

## Plan (recorded before implementation)

### 1. Code-oriented summarizer contract

Tighten compaction so a coding conversation is compacted without losing referents:

| Keep verbatim | Summarize | Never do |
|---|---|---|
| Identifiers, file paths, function/type signatures, backtick citations, `artifactId` / `artifactRef` | Prose (objectives, decisions, outcomes, open questions) | Paraphrase fenced/code bodies so names/paths/signatures disappear |

Mechanics (deterministic, offline-safe):

1. Extract anchors from the bounded compaction input (paths, signatures, backtick citations, artifact refs).
2. Skeletonize fenced code blocks in the summarizer *input*: keep language tag + signature-like lines; omit paraphraseable bodies (references retained via anchors).
3. Update the summarizer system prompt for code-oriented rules (prose only; preserve anchors verbatim).
4. After the summarizer returns, `ensurePreservedReferences` merges any missing anchors into a `[Preserved references]` trailer so references survive even if the model drops them.

Does not insert mutable content into the E1 invariant prompt prefix (system/briefing/tools); compaction remains a session-summary side channel.

### 2. Thresholds consume C2 (not raw `len/4`)

Confirm and keep: trigger/target selection, turn costs, and bounded-input clipping all go through `estimateTextTokens` / `estimateTurnTokens` / `effectiveTokenEstimator` → injectable `TokenEstimator` (default `content-class-v1`). No decision path reintroduces a bare `len/4` heuristic. Legacy `legacy-char-div4-v1` remains opt-in only.

### 3. Tests (strict — one only)

One compaction test on a fixture conversation that contains code (paths, signatures, backtick citations). Mock summarizer returns prose that omits those anchors; assert the recorded `SummaryRecord` still contains them. Nothing else.

### 4. Docs

- This receipt; `docs/sdk_capabilities.md` row for code-oriented compaction (E3).

## Périmètre livré

_(filled after implementation)_

## Écarts à la consigne

_(filled after implementation)_

## Décisions

_(filled after implementation)_

## Vérifications

_(filled after implementation)_
