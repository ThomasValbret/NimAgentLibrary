# Receipt: English documentation (T4 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `76e30b4be3ba52da9b7a2208577bf24fa7bb3214` (T3 merged, PR #87)  
**Branch:** `cursor/t4-english-docs-4214`  
**PR:** https://github.com/ThomasValbret/NimAgentLibrary/pull/88  
**Scope:** Translate README and user guides into English. Translation of existing content only — no new technical content. French remains the reference on divergence; both versions state that explicitly. No package version bump. No other lots. Offline only. Test: none (cross-reading recorded here).

## Plan (recorded before implementation)

### 1. Perimeter — what counts as “README and guides”

**In scope**

| Path | Current language | Action |
|---|---|---|
| `README.md` | English | Keep; add bilingual policy notice only |
| French top-level guides under `docs/*.md` (19 files, see inventory) | French | Preserve French as `docs/<name>.fr.md`; replace `docs/<name>.md` with a faithful English translation |

**French guides inventory (source → FR sibling after move)**

- `docs/agent_composition.md`
- `docs/autonomy_goals.md`
- `docs/coder_tools.md`
- `docs/compiled_control.md`
- `docs/composition.md`
- `docs/durable_scheduler.md`
- `docs/local_agent_modules.md`
- `docs/mcp_local.md`
- `docs/mission_trace.md`
- `docs/optional_tools.md`
- `docs/parallel_development.md`
- `docs/procedure_recipe.md`
- `docs/repo_composition_recipe.md`
- `docs/runtime_composition.md`
- `docs/sdk_capabilities.md`
- `docs/sdk_pilot.md`
- `docs/sdk_simple_api.md`
- `docs/work_tools.md`
- `docs/workspace_migration.md`

**Out of scope (not “guides” for this lot)**

- `docs/qa/**` receipts and evidence
- `docs/contracts/**` formal contracts
- `docs/architecture/**` architecture notes
- `docs/legal/**`
- `AGENTS.md` / contributor ops text
- Already-English guides at `docs/*.md` (`getting_started`, `provider_setup`, `tools`, `compiled_agents`, `adaptation`, …): no French source to translate from; do not invent French. Add the same bilingual policy notice where a FR/EN pair exists only.

### 2. Layout and reference rule

- French text stays the **reference** when FR and EN diverge.
- After the move: `docs/<name>.fr.md` = French reference; `docs/<name>.md` = English translation (so existing README / English links keep working for public readers and for T1).
- Each FR and EN pair opens with an explicit notice:
  - English: French sibling is the reference on divergence; link to `.fr.md`.
  - French: this file is the reference on divergence; link to the English `.md`.
- `README.md` states the same rule for paired documents.
- Relative links inside translations are preserved (same directory depth). Code blocks, identifiers, paths, and SHA pins are not paraphrased.

### 3. Verification (no automated test)

- Cross-read every FR/EN pair section-by-section: headings, lists, tables, code fences, links.
- Confirm no new technical claims vs the French source.
- Confirm notices present on both sides + README.
- `nim check` / test suites: not required (docs-only lot; consigne “test: aucun”).

### 4. Out of scope

- T1 Nimble index, version bump, contracts/architecture/qa translation, paid campaigns, inventing French for historically English-only guides.

## Delivered

1. **French preserved** as 19× `docs/<name>.fr.md` with reference notices.
2. **English translations** at the 19 primary `docs/<name>.md` paths, each with the Language notice pointing at the `.fr.md` sibling.
3. **`README.md`** bilingual policy notice (French is reference on divergence for paired guides).
4. **Cross-guide links:** English fragment targets retargeted to English heading anchors (2 fixes in `sdk_capabilities.md`). French guides retarget links to other translated guides toward `.fr.md` (49) so French anchors keep resolving inside the French corpus.
5. **CHANGELOG** Unreleased note for T4.
6. **This receipt.**

No `src/` changes. No version bump. No other lots.

## Verifications

| Check | Result |
|---|---|
| Heading count FR vs EN (19 pairs) | Equal for every pair |
| Code-fence marker count FR vs EN | Equal for every pair |
| Language / Langue notices on both sides + README | Present |
| Residual French prose scan on EN (accented leftovers) | Only `façade` (loanword) in two guides; no untranslated sections |
| Spot cross-read | `mission_trace`, `optional_tools`, `durable_scheduler`, `workspace_migration`, `parallel_development` intro + table, `sdk_capabilities` intro + A2/C3 rows, `repo_composition_recipe` §1, `work_tools` edit-format section |
| Automated tests | None (consigne) |

## Gaps / decisions awaiting mandate

- Historically English-only guides (`getting_started`, `provider_setup`, `tools`, `compiled_agents`, `adaptation`, `bounded_delegation`, `editable_memory`, `context_selection`, `targeted_context_recipe`, `confinement`, `docworkers`, `background_jobs`, `memory_candidates`, `explicit_execution`, `runtime_hooks`, …) have no French source; no French invented in this lot.
- `docs/qa`, `docs/contracts`, `docs/architecture` not translated (out of perimeter).
- Heading translations change GitHub anchors on primary paths; English cross-links updated. External bookmarks to former French anchors on `docs/*.md` will need the English fragment or the `.fr.md` path.
