# Receipt: Nimble index preparation (T1 / 0.5.0)

**Date:** 2026-12-03  
**Base:** `main` @ `5a25dae6142cac0f2d7b65e694e28b53e70635ad` (T4 merged, PR #88)  
**Branch:** `cursor/t1-nimble-index-0884`  
**Scope:** Requalify the package for publication on the Nimble index. No new
features. No package version bump to `0.5.0` (owned by the gel lot). Offline
only. Test: local package build + install from the tarball archive.

## Plan (recorded before implementation)

### 1. Package metadata (`nimagent.nimble`)

Audit and complete:

| Field | Current | Action |
|---|---|---|
| `version` | `0.4.0` | **Leave unchanged** — gel 0.5.0 owns the bump |
| `description` | Present | Review for index clarity; adjust only if incomplete |
| Links (`homepage` / docs pointer) | Missing | Add repository homepage (and note doc entry points for the index) |
| `license` | `Apache-2.0` | Confirm agreement with `LICENSE` / `NOTICE` |
| Tasks | Large QA/acceptance set | Confirm present and runnable; no task invention |

Document readiness for a future `0.5.0` Nimble publication without publishing
or tagging in this lot.

### 2. Local build + install from tarball

Step-by-step, recorded in this receipt after execution:

1. Produce the Nimble package archive (`nimble build` / package dump / tarball
   as supported by Nimble 0.26.2 on this toolchain).
2. Install from that archive into an isolated `--nimbleDir`.
3. Confirm the installed package resolves (`nimagent` import path / package
   layout) without `--path:src` from the checkout.
4. Note toolchain: Nim ≥ 2.4.0, Nimble as on PATH for the run.

### 3. README documentation links (Nimble-index reading)

Verify every relative link in `README.md` as it would be followed from the
repository README surfaced on the Nimble package page:

- Target file exists at the linked path.
- Fragment anchors resolve to an existing heading in the target file
  (`#first-steps-with-explicit-construction`,
  `#identified-zip-alternative`).

No new README narrative beyond what metadata readiness requires; do not claim
that a registry release already exists.

### 4. Out of scope

- Gel / version bump to `0.5.0`, annotated tag, registry `nimble publish`.
- Feature code under `src/`.
- Extra automated tests beyond build + install.
- Other lots.

## Delivered

_(filled after implementation)_

## Verifications

_(filled after implementation)_

## Gaps / decisions awaiting mandate

_(filled after implementation)_
