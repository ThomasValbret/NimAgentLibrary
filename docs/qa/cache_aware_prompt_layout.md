# Receipt: cache-aware prompt layout (E1 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `cbade5a0e52446a1a7a2fa080fcbb5229ece74b9` (D4 merged, PR #81)  
**Branch:** `cursor/e1-cache-aware-prompt-layout-3333`  
**Scope:** Stabilize prompt segment order for prefix-cache friendliness. No package version bump. No other lots. No agent product. No paid LLM.

## Plan (recorded before implementation)

### 1. Invariant prefix vs mutable suffix

Stabilize `assembleDecisionContext` / `prepareContext` message order so the
prefix that can stay hot in a provider prompt cache is byte-stable across turns
of the same mission when briefing and tools do not change:

| Segment | Kind | Placement | Source |
|---|---|---|---|
| System (security boundary, role, mandate) | invariant | first message | `composeIndispensableBlocks` |
| Mission briefing (D2) | invariant | same system message, labeled block | optional `DecisionContextRequest.missionBriefing` (`renderMissionBriefing`) |
| Tool definitions | invariant | `toolsSchema` (parallel to messages; counted in budget) | filtered schema |
| Retained conversation | mutable | after invariant system message | `request.conversation` (full sequence, no mid-stream sandwich) |
| Decision header + evidence + by-ref | mutable | last user message | purpose / task state / `<untrusted_data>` / pointers |

### 2. Assembler change

- Add optional `missionBriefing*: string` on `DecisionContextRequest`.
- When non-empty, append a fixed `[MISSION BRIEFING]` block inside the system
  content (covered by existing `stablePrefixSha256`).
- Replace the conversation sandwich (`hist-before-last-user` / decision /
  `hist-from-last-user`) with: `[system(+briefing)] + conversation + [decision user]`.
- Keep tool schema filtering and budget accounting unchanged.

### 3. Segment↔invariant mapping (for later lots)

Document the mapping in this receipt (table above). Later lots (E2–E4, compaction)
must not insert mutable content ahead of system / briefing / tools schema.

### 4. Tests (strict — one only)

One segment-order test across two consecutive turns of the same mission:
same briefing + tools, growing conversation; assert invariant prefix
(system+briefing bytes and tool-schema digest) is identical and mutable
segments remain after it. Nothing else.

### 5. Docs

- This receipt; line in `docs/sdk_capabilities.md`; note in
  `docs/repo_composition_recipe.md` segment order; brief pointer from
  `docs/autonomy_goals.md` (briefing feeds the invariant prefix).

## Périmètre livré

*(filled after implementation)*

## Écarts à la consigne

*(filled after implementation)*

## Décisions

*(filled after implementation)*

## Vérifications

*(filled after implementation)*
