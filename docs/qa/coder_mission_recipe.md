# Receipt: coder mission recipe with re-run oracle (F4)

**Date:** 2026-12-03  
**Base at start:** `main` @ `b461ff8e2ff3ababe675fc73e5e3de1781cc0327` (merge #94 / F3)  
**Audit tip (consigne):** `db77025f` — main advanced by F1–F3; F4 starts from F3 merge tip  
**Branch:** `cursor/f4-coder-mission-recipe-37fc`  
**PR:** _(filled after open)_  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0`

## Scope

Lot F4 only: integrator recipe that composes existing coder-mission
primitives and **forces an independent oracle after the last edit**, then
returns that proof through `publishCandidate` and a goal verifier ending in
`gaVerifiedSuccess`. No new SDK runtime, loop, or product agent. No new SDK
test. No version bump. No paid model calls. F5+ out of scope.

## Plan (committed before implementation)

1. Write `docs/coder_mission_recipe.md` (English primary) and
   `docs/coder_mission_recipe.fr.md` (French reference, T4), covering in order:
   - file mandate via `bindWorkTools` and edit-format families
     (`esExact` / `esPatch` / `esHashline`);
   - repository context assembly per C3 (`docs/repo_composition_recipe.md`);
   - D2 briefing (`reconstructMissionBriefing` / `renderMissionBriefing`);
   - D1 opt-in (`installMissionModelTools` +
     `GoalStartOptions.enableModelMissionTools = true`);
   - chain: edit → `prepareCandidate` → `verifyCandidate` on the final tree →
     **oracle re-run after the last edit** → `publishCandidate` with that proof →
     `GoalVerifier` tied to the proof → normal terminal `gaVerifiedSuccess`.
2. Document the oracle contract: independent compile or test of the target
   project (never model self-evaluation); `gaVerifiedSuccess` is the normal
   terminal.
3. Execute the recipe offline once: disposable fixture Git repo, stubbed
   provider, real local oracle (compile a small fixture Nim program with the
   toolchain). Record command, output, and proof in this receipt. One-shot
   script under `/tmp` — not committed; no new SDK test.
4. Add a C3-style capabilities-map line for this recipe (documentation only).
5. One PR; merge when required CI is green.

## Decision (chosen before code)

| Decision | Choice | Rationale |
|---|---|---|
| Oracle kind for the offline proof | **Real `nim c` of a disposable fixture program** | Matches the consigne (“compile or test of the target project”); independent of the stubbed provider; no paid model call. |
| Where the host edits before `prepareCandidate` | **Direct write into the candidate workspace after `prepareCandidate`, or mandate edit then candidate from the edited tree — recipe documents both; offline proof uses host write into the prepared candidate workspace** | Keeps the offline run deterministic without inventing a new edit API; still runs `verifyCandidate` / oracle **after** the last edit on the final tree. |
| Goal verifier binding | **`GoalVerifier` requires the latest successful `jekStepVerified` event for the named oracle on the published candidate identity / tree (proof `eventId` + `proofRefs`)** | Ties `gaVerifiedSuccess` to the independent oracle proof, not to model text. |
| Deliverable shape | **Docs recipe + QA receipt only** | Consigne forbids a new SDK runtime/test; same pattern as C3. |

## Recorded facts at open

| Fact | Value |
|---|---|
| Main tip at start | `b461ff8e2ff3ababe675fc73e5e3de1781cc0327` (merge #94) |
| Tip vs audit `db77025f` | Advanced by F1 + F2 + F3 |
| Gap named by audit | Primitives exist (mandate, Exact/Patch/Hashline, candidate chain, `GoalStartOptions.verifier`, D1/D2, C3) but no recipe forces the oracle after the last edit and returns its proof |
| Candidate contract | `docs/contracts/candidate.md` — `prepareCandidate` / `verifyCandidate` / `publishCandidate` |
| C3 recipe | `docs/repo_composition_recipe.md` |

## Delivered

_(filled after implementation)_

## Verification

_(filled after local offline proof and CI)_
