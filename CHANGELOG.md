# Changelog

All notable changes to this project will be documented in this file.

## Unreleased

### Documentation

- **Nimble index prep (T1):** `nimagent.nimble` description/author/license/tasks
  and intended registry url/web/tags documented for a future 0.5.0 publication;
  version remains `0.4.0` (gel owns the bump). Local tarball install verified.
  Receipt `docs/qa/nimble_index.md`.
- **English guides (T4):** French top-level guides preserved as `docs/*.fr.md`
  (reference on divergence); English translations at primary `docs/*.md` paths;
  README states the bilingual rule. Receipt `docs/qa/english_docs.md`.

### Fixed

- **Scheduler leases (T3):** `releaseLease` verifies owner identity on the open
  inode before unlink (closes the read-then-delete TOCTOU); foreign owner →
  named rejection, file untouched. Off-POSIX hosts keep compiling the module
  but refuse mutating lease APIs when `NimAgentCapSchedulerLeases` is absent —
  no silent Windows lease. Receipt `docs/qa/leases_toctou_posix.md`.

## [0.4.0] - 2026-12-01

**Reference commit:** `4088a2566703119edcef134e4a6d2a960e9427cd` (merge #72 L6 finalisation)
**Toolchain:** Nim `2.4.0`

Gel after lots L1–L5 on `main` (Apache-2.0, durable POSIX perms, adversarial
`computer_control`, compile-time platform matrix, durable scheduler). Annotated
tag `v0.4.0` is intended on this reference commit; push of the tag remains
owner-authorized (Quentin).

### Added

- **Durable scheduler (lot L5):** opt-in `import nimagent/scheduler` wakes
  persistent goals via `advanceGoal` under POSIX `O_EXCL` leases
  (`NimAgentCapSchedulerLeases`), session fact `_nimagent.schedules` schema v1,
  mission envelope, injectable clock, no façade import and no resident loop.
  Guide `docs/durable_scheduler.md`, contract
  `docs/contracts/durable_scheduler.md`, example
  `examples/example_durable_scheduler.nim`, suite
  `tests/test_durable_scheduler.nim`, receipt `docs/qa/durable_scheduler.md`.
- **Compile-time platform matrix (lot L4):** `nimagent/utils/platform.nim` as the
  single OS/capability decision point; callers migrated off scattered
  `defined(linux|posix|…)`; hygiene grep in `scripts/qa/push_checks.py`; CI job
  `compile-platforms` (Windows / Ubuntu / macOS façade offline check + portable
  unit subset). Full POSIX qualification remains Linux-only. Receipt:
  `docs/qa/platform_matrix.md`.
- **Message codec contract lock for `protocol` / `parts` / `counterPresence`:**
  canonical JSON vectors under `tests/fixtures/message_codec/`, suite
  `test_message_codec`, contract `docs/contracts/message_codec.md`, divergence
  registry + CI gate `scripts/qa/domain_divergences.py`. Additive only; pins on
  `2c8972af…` (`v0.3.0`) or earlier are unaffected. Receipt:
  `docs/qa/message_codec_requalification.md`.

### Security

- **computer_control without shell (lot L3):** all desktop automation calls go
  through `runSubprocessArgv` / an injectable argv runner (no `execCmd` /
  `quoteShell`); `enable_stealth` is `secStandard` with confirmation; adversarial
  suite `test_adversarial_computer_control` plus CI grep gate. Receipt:
  `docs/qa/adversarial_computer_control.md`.

### Legal

- **Apache License 2.0 (lot L1):** tree-wide LICENSE restored to Apache-2.0 with
  `Copyright 2026 Quentin Valbret`, `NOTICE` added, Nimble `license` set to
  `Apache-2.0`, interim private-source README/checklist language removed.
  Historical interim notice remains in Git history only. Receipt:
  `docs/qa/licensing_apache.md`. CI gate: `scripts/qa/check_apache_license.py`.

### Changed

- **Durable file permissions (POSIX, lot L2):** SDK-managed session stores,
  artifacts, conversation exports (`MemoryHistory.saveToDisk`), and usage-cost
  queue directories/files are created 0700/0600 via `storage/posix_perms.nim`.
  Opening an existing `FileStorageBackend` also restrings managed paths to those
  modes (behaviour change vs umask-default 0755/0644). Newly created SQLite
  journal / context DB files get 0600; pre-existing host DB files are left
  untouched. Receipt: `docs/qa/durable_file_perms.md`. Linux suite
  `tests/test_durable_file_perms.nim`.

## [0.3.0] - 2026-11-30

**Reference commit:** `2c8972af2daab88616e9e2a824a171e227248229` (merge #62 consolidation)
**Toolchain:** Nim `2.4.0`

This entry consolidates the changes merged to `main` between 2026-11-15 (0.2.1)
and 2026-12-01 (post-merge #62 consolidation), and aligns the package version
with the tag and changelog (the v0.2.1 tag shipped a package that still
declared 0.2.0). The annotated tag `v0.3.0` is intended on this reference
commit; push of the tag remains owner-authorized.

### Added

- **Scoped subagents (`nimagent/delegation/subagent`):** host-configured child agents returning bounded replies through host dispatch, with private scopes, per-dispatch usage attribution and documented failure semantics (`docs/contracts/delegation.md`).
- **Governed session hooks with durable interruption recovery:** `sessionStart` / `sessionResume` / `sessionRecover` / `sessionEnd` utilities and tools; an interruption leaves actions in their last known state.
- **Composed interactive terminal host:** a compiled agent opens directly in its composed terminal with scoped `grep`/`find` over automatically indexed workspace directories, grouped Git tools, Git-linked session forks, observable bounded process output and a configurable local sudo authentication level.
- **Scoped preparation, tool hooks and metatools:** ordered `PreparationStep`s, `attachTool`/`attachUtility` on `beforeTool`/`afterTool`, and `installMetatool` compositions with one-shot continuation tokens and `ownerCompleted` receipts.
- **Durable goals and verification (`nimagent/core/goal`):** immutable requested goal, revisable strategy, observations and proofs with bounded host-triggered advancement; `gaFinalAnswerReceived` stays distinct from `gaVerifiedSuccess`.
- **CI by changed domain on push, full qualification on merge** (`scripts/qa/push_checks.py`), plus independent MCP, PTY and installed-package acceptance harnesses.

### Changed

- Named-agent APIs (`runDeepTask`, `newCodeZeroAgent`, `runCodeZero`) are dissolved into the public workspace, corpus and procedure domains (`docs/workspace_migration.md`); composition is the documented path.
- Diagnostic sinks project payloads in metadata mode by default, and resuming indeterminate tool actions from metadata-projected journals is refused.

### Fixed

- **Artifact retention no longer deletes artifacts still referenced by stored records.** Age-, count- and byte-based retention now treat a live record reference as a retention root. Previously the oldest artifact could be pruned while `records.jsonl` still referenced it, and the next backend open failed with `Dangling artifact reference`, leaving the stored session unreadable. Regression test added in `tests/test_storage_and_artifacts.nim`.

### Consolidation (post-graft)

- Purged bulky `docs/qa` patch/inventory dumps; `skipDirs` excludes docs/tests/examples/scripts from the installed package.
- Mission-trace journal embeds use canonical diagnostic JSON; lab comparison reuses mission-trace compare.
- Model suitability preflight (`adaptation/suitability`), discovery `arch_report`, and a single M4-style `tests/accept_security_corpus.nim`.
- `optional_tools` frozen outside the façade; examples `example_mission_trace` and `example_provider_router`.

## [0.2.1] - 2026-11-15

**Reference commit:** `1b54c63` (from `76be4e0`)  
**Toolchain:** Nim `2.4.0`

### Added
- **Typed Run Outcomes (`nimagent/core/run_result`):** Added `AgentRunResult`, `runDirectResult`, and `runReActLoopResult` to inspect execution status, structured runtime errors, and reported token usage (`isReported`, `cacheTokens`, `reasoningTokens`) without parsing model text (`examples/example_run_result.nim`).
- **Generic Runtime Usage-Cost Telemetry (`nimagent/runtime/usage_costs`, `usage_costs_http`):** Added durable local batch queueing (`schema_version: 2`), strict `run_batch` durable ACK validation (rejecting volatile `mode=memory` ACKs and verifying every `attempt_id` before pruning), automatic legacy batch migration, and automatic redaction of source excerpts (`[source excerpt excluded]`, `[source document excluded]`) and API keys. Configured via `cost_telemetry` runtime config or `NIMAGENT_COSTS_*` environment variables.
- **Code Zero OpenAI-Compatible Provider & Cost Drain:** Wired `openai_compatible` into `code_zero_cli` and `nimagent/codezero` with per-request generation options (`reasoningEffort`, etc.) and usage-cost queue management (`--drain-costs`, `--costs-endpoint`, `--costs-queue-dir`, `--costs-project`, `--no-costs`).
- **Explicit HTTP Exchange Capture (`ExchangeCaptureStore`):** Added opt-in raw HTTP exchange capture correlated with `runId`, `sessionId`, and transport outcome (`ecoSent` vs `ecoUnknown`).
- **QA & Developer Documentation (`docs/qa/`):** Added the provisional developer manual (`manuel_utilisateur_provisoire.md`) and QA client audit baseline (`rapport_audit_client.md`).

### Changed & Fixed
- **Privacy-by-Default Diagnostic Exports:** Diagnostic sinks (`journal`, `journal_http`, `journal_sql`, `trace`) now project payloads in `demMetadata` mode by default, stripping prompts, model responses, and tool arguments unless full capture is explicitly enabled.
- **SQLite Resume Safety Boundary:** `journal_sql` now tags exported payloads with `diagnosticMode` and refuses to resume indeterminate tool actions from metadata-projected journals (`ckProjectedIncomplete` / `sql_projected_incomplete`).
- **Provider Isolation & Session Safety:** Isolated per-request generation options (`requestOptions`) across `anthropic`, `gemini`, `ollama`, and `openai_compatible` providers without mutating shared provider instances, and added concurrency guards on shared sessions.
- **Runtime Reliability Invariants:** Added durable provider POST reservation tracking (`provider_send_registry`), accurate context compaction coverage accounting, and support for importing over-budget task checkpoints.
- **Strict Offline Profile Preservation:** Guarded HTTP capture and usage-cost transport behind `when not defined(nimagentNoNetwork)` so `-d:nimagentNoNetwork -u:ssl` builds remain completely free of HTTP, SQL, and OpenSSL symbols.
- **Documentation Alignment:** Updated `docs/getting_started.md` and `README.md` to reflect the Nim `2.4.0` requirement and specialist opt-in modules.

### Security
- Secret CLI flags (`--costs-token`, `--costs-write-token`) are explicitly rejected by `code_zero_cli`; credentials must be supplied via environment variables (`OPENAI_API_KEY`, `NIMAGENT_COSTS_WRITE_TOKEN`) or an untracked local `.envkey` file.
