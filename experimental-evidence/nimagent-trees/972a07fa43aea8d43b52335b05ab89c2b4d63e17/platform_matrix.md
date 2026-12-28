# Receipt: platform matrix (lot L4)

Original frozen base for the lot: `f980ca260f15acb366446fc750511e414790bf87`.
PR tip rebased onto `main` after L1/L2 merges (`cc3c5af…` and successors).
Consigne: `docs/qa/consigne_lots_0_3_1_ordonnanceur.md` §4.

## What this lot changes

- New module `src/nimagent/utils/platform.nim`: compile-time `NimAgentPlatform*`
  constants and derived `NimAgentCap*` capabilities (each documented in-module).
- Call sites under `src/` no longer use `defined(linux|posix|windows|osx|macosx|js)`
  outside `platform.nim`. Hygiene is enforced by `scripts/qa/push_checks.py`
  (empty whitelist).
- CI job `compile-platforms` on `ubuntu-latest`, `windows-latest`, `macos-latest`.

Behaviour when a capability is absent is unchanged: existing runtime errors
(`transport_unavailable`, `unsupported_platform`, …), not a silently stripped
module compile.

## Distinction of evidence

| Kind | Covered here | Not covered here |
|---|---|---|
| Compilation | `nim check` façade with `-d:nimagentProfile=offline` on each matrix OS; module compiles of migrated paths on Linux during development | JS target; full tree on every OS beyond façade + listed suites |
| Simulated / offline unit behaviour | Portable subset: `test_messages`, `test_config`, `test_basic_memory`, `test_run_result` (with `-d:ssl`, not offline profile — `test_run_result` needs OpenAI SSE helpers). On Linux only in this job: L2 `test_durable_file_perms` | Full `nimble test` shards; acceptance harnesses; POSIX-complete suites off Linux |
| Real campaign | None | No paid model calls; no multi-day host campaign |

## Matrix (claims after this lot)

| Surface | Linux (ubuntu CI) | Windows x64 (windows CI) | macOS (macos CI; arch = runner) | JS | Notes |
|---|---|---|---|---|---|
| Façade `nim check` offline | yes (job) | yes (job) | yes (job) | no | Compile-only |
| Portable unit subset above | yes (job) | yes (job) | yes (job) | no | Execute |
| `NimAgentCapWebTransport` | available when network profile | unavailable → `transport_unavailable` | unavailable → same | n/a | Not executed off Linux |
| `NimAgentCapSudoAuth` | available | unavailable (returns false) | unavailable | n/a | Not executed off Linux |
| `NimAgentCapConfinedRunner` | available | unsupported path | unsupported path | n/a | Not executed off Linux |
| `NimAgentCapMcpStdio` / Docworkers / ProcessGroups / FilePerms / SchedulerLeases | POSIX available | absent → existing errors | available at compile; full suites not run in this job | n/a | Full POSIX suites stay Linux acceptance/test jobs |
| ARM64 | not a dedicated Linux ARM job | n/a | covered only if `macos-latest` is ARM64, and only for façade + portable subset | n/a | Do not claim full ARM64 qualification |
| Chronos | excluded | excluded | excluded | n/a | Unchanged |

## Files touched (implementation)

- `src/nimagent/utils/platform.nim` (new)
- Migrated `defined(...)` callers under `src/nimagent/` (web, sudo_auth, confinement,
  mcp, docworkers, process_groups, fingerprint, storage, and remaining historical
  sites so the hygiene whitelist is empty)
- `scripts/qa/push_checks.py`, `.github/workflows/ci.yml`
- Docs: `README.md`, `docs/compiled_agents.md`, `docs/sdk_capabilities.md`, this receipt
- `CHANGELOG.md` (Unreleased)

## Follow-up fix (Windows)

First `compile-platforms` run failed on `windows-latest` during façade
`nim check`: `c_commit(getFileHandle(f))` type mismatch (`FileHandle` vs `cint`)
in `storage/backend.nim`. Fixed with an explicit `cint(...)` cast. That path was
latent until this matrix compiled the façade on Windows.

## Honest limits

- Claims for Windows/macOS hold only after `compile-platforms` is green on those
  runners for the PR tip.
- Portable suite green ≠ full POSIX qualification off Linux.
- No version freeze or tag is part of this lot.
