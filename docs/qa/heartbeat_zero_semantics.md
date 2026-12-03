# Receipt: heartbeatMs zero semantics (F3)

**Date:** 2026-12-03  
**Base at start:** `main` @ `d1f9f4fa5847a4694a26d54880e6a4f91ff1f737` (merge #93 / F2)  
**Audit tip (consigne):** `db77025f` — main advanced by F1 then F2; F3 starts from F2 merge tip  
**Branch:** `cursor/f3-heartbeat-zero-semantics-a7ae`  
**PR:** #94  
**Package version:** unchanged (`0.5.0`)  
**Toolchain:** Nim `2.4.0`

## Scope

Lot F3 only: clarify `heartbeatMs = 0` and remove silent wait-free
`runHeartbeat` loops. No version bump. No paid model calls. One targeted
test. F4+ out of scope.

## Plan (committed before implementation)

1. Clarify the field comment in `src/nimagent/core/config.nim`: value `0`
   disables automatic background checking (not a silent busy loop).
2. In `runHeartbeat`: **require an explicit pass bound (`maxTicks > 0`)
   when the delay is zero**. Refuse unbounded zero-delay entry with a clear
   `ValueError`. Positive `heartbeatMs` keeps the existing sleep between
   ticks; bounded positive delay continues to progress normally.
3. One test: zero delay without bound → refused; zero delay with explicit
   bound → runs that many ticks; positive bounded delay → normal progress.
4. Update runtime docs (`docs/runtime_composition.md` and French reference
   `docs/runtime_composition.fr.md`) plus the `runHeartbeat` docstring and
   the `applyRuntimeConfig` wording for `heartbeatMs`.
5. One PR; merge when required CI is green.

## Decision (chosen before code)

| Decision | Choice | Rationale |
|---|---|---|
| Zero-delay policy in `runHeartbeat` | **Require explicit `maxTicks > 0` when `heartbeatMs == 0`** | Config `0` means automatic background checking is off; an explicit host call may still run a **bounded** wait-free pass list. Refusing all zero-delay entry would conflate “disabled automatic” with “cannot runHeartbeat”. An unbounded zero-delay loop stays forbidden. |

## Recorded facts at open

| Fact | Value |
|---|---|
| Main tip at start | `d1f9f4fa5847a4694a26d54880e6a4f91ff1f737` (merge #93) |
| Tip vs audit `db77025f` | Advanced by F1 + F2 |
| Pre-fix behaviour | `delayMs = max(0, heartbeatMs)`; when `0`, sleep is skipped → silent wait-free loop if `maxTicks <= 0` |
| Config comment | `Background check interval in ms (0 = disabled)` |

## Delivered

| Change | Detail |
|---|---|
| `core/config.nim` comment | `0` disables automatic background checking; not a silent busy loop |
| `runHeartbeat` | When `delayMs == 0` and `maxTicks <= 0`, raises `ValueError` before entering the loop; bounded zero-delay and positive delay unchanged |
| Docstring / `applyRuntimeConfig` | Document the bound requirement; “disable automatic background checking” wording |
| Runtime docs | New daemon-heartbeat section in `docs/runtime_composition.md` and `.fr.md` |
| Test | `tests/test_core_and_cli.nim`: one case — refuse unbounded zero; allow bound at zero; positive bounded progress |

## Verification

| Check | Result |
|---|---|
| Compile + run `tests/test_core_and_cli.nim` (Nim 2.4.0) | Suite OK — including new zero-delay / positive-delay case |
| Required CI on PR #94 | _(filled after green)_ |
