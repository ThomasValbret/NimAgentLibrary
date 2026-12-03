# Receipt: cache-aware prompt layout (E1 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `cbade5a0e52446a1a7a2fa080fcbb5229ece74b9` (D4 merged, PR #81)  
**Branch:** `cursor/e1-cache-aware-prompt-layout-3333`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/82  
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

1. `DecisionContextRequest.missionBriefing` — optional D2 text folded into the
   system prefix as `[MISSION BRIEFING]`.
2. Assembler render order:
   `[system(+briefing)] + conversation + [decision user]` — no sandwich.
3. Test unique: `tests/test_cache_aware_prompt_layout.nim` (two consecutive turns).
4. Docs: ce récépissé, `docs/repo_composition_recipe.md` §2.1,
   `docs/sdk_capabilities.md`, `docs/autonomy_goals.md`.
5. Entrée `test_cache_aware_prompt_layout` dans `nimagent.nimble`.

## Correspondance segment ↔ invariant (contrat pour lots suivants)

| Segment | Invariant? | Ne pas casser |
|---|---|---|
| System security / role / mandate | oui | Ne pas y injecter d’état de tour, preuves, ni historique |
| `[MISSION BRIEFING]` | oui (tant que le briefing D2 fourni est inchangé) | Ne pas y coller evidence / conversation |
| `toolsSchema` | oui (filtre de noms stable) | Ne pas sérialiser le schéma dans le suffixe mutable |
| Conversation retenue | non | Peut croître ; toujours après le système |
| Header décision + `<untrusted_data>` + by-ref | non | Toujours dernier message utilisateur |

`ContextManifest.stablePrefixSha256` couvre le message système (briefing inclus).
`toolSchemaSha256` couvre le schéma filtré. Les lots E2–E4 et la compaction ne
doivent pas réintroduire de contenu mutable avant ces deux digests.

## Écarts à la consigne

Aucun.

## Décisions

- Briefing passé comme `string` déjà rendu (`renderMissionBriefing`) : l’assembleur
  de contexte n’importe pas `mission_briefing` / `goal` (pas de couplage nouveau).
- Suppression du sandwich conversationnel : l’historique complet précède le
  message de décision/preuves, ce qui aligne l’ordre sur le préfixe croissant
  cache-friendly (instructions → dialogue → données variables).
- Pas de reconstruction automatique du briefing depuis la session dans
  l’assembleur : l’hôte (ou un lot ultérieur) fournit `missionBriefing` quand
  il veut le préfixe invariant. Comportement inchangé si le champ est vide.
- Pas de bump de version de manifeste : digests existants suffisent.

## Vérifications

Environnement local: Linux x86_64, Nim 2.4.0, zéro requête modèle payante.

| Contrôle | Résultat |
|---|---|
| `nim check` `context/task_assembler.nim` | OK |
| `nim check` façade `nimagent.nim` | OK (warnings sha1 préexistants) |
| `test_cache_aware_prompt_layout` | 1/1 OK |
| `test_task_context_v1` (périmètre assembleur) | 21/21 OK |
| `test_session_and_context` | OK |
| `test_context_selection_deep` | OK |
| `test_mission_briefing` (voisin D2) | 1/1 OK |
| Version paquet | inchangée (`0.4.0` jusqu’au gel 0.5.0) |

## Fichiers touchés

- `src/nimagent/context/task_assembler.nim`
- `src/nimagent/context/private/assembler_helpers.nim`
- `src/nimagent/context/private/assembler_pipeline.nim`
- `tests/test_cache_aware_prompt_layout.nim` (nouveau)
- `nimagent.nimble`
- `docs/qa/cache_aware_prompt_layout.md` (ce récépissé)
- `docs/repo_composition_recipe.md`
- `docs/sdk_capabilities.md`
- `docs/autonomy_goals.md`
