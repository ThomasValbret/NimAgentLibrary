# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased] / Non publié

Development main after v0.5.1 (baseline #144, `c8d8b77f`); no new package version or tag implied.

- Added an optional [in-process agent window](docs/guides/gui.fr.md) with the existing TUI, local session copies, context and pricing. Model selections now distinguish the initial, prepared, applied and reopened states. AllModels receipts use the responding provider. Extend exhaustive `ControlMode` switches with `cmGraphical`.
- Added [NimAgent Desktop](packages/desktop/README.md), an optional Nimble application for Linux and Windows with a native fleet picker, masked channel credentials and separate desktop preferences. Pass `--desktop` to build a matching graphical companion.
- Added a remote fleet terminal in the companion. `--tui` starts it or attaches to a running Web console. Each interface saves its own per-agent display and calibration defaults. `--gui-only` omits the terminal.
- The [relay console](docs/guides/remote.fr.md#ajouter-un-profil-en-direct) now accepts new named provider profiles and keys during operation. Profiles can stay in memory or persist in the operator’s vault. Activation remains explicit.
- Added live provider and model selection in the local menu and CLI. With `fullConsole(inference = consoleInference())`, operators can switch inference between the agent and named console profiles between turns. Explicit locks remain in force. `relayModel` now accepts explicit `lockProvider` and `lockModel` flags instead of automatically locking the session.
- Remote fleet tabs now isolate each agent’s drafts, calibration plans and telemetry. Optional recording controls retain the operational journal. Named host folders support native session copies.
- Remote connections now start from the agent by default. Use `--direction=controller` for the previous direction or `--setup` for a local choice. Controller and collector routes remain independent.
- Added an opt-in console inference relay. `fullConsole()` selects the companion adapters, while `relayModel(...)` explicitly selects the relay as a provider.
- Added optional HTTP and TCP agent controls and read-only telemetry, per-direction pinned encryption, and a [standalone fleet console](docs/guides/remote.fr.md). `nimble agent` builds matching companions by default, with separate and agent-only modes.
- Added opt-in `newAgent(modules = …)` composition and independent `tui()` and `cli()` modules. Settings reuse typed controls and session receipts. [Four standalone programs](examples/agents/) · [Operator manual](docs/guides/composition.fr.md).
- Added `applicationConfig`, `baseConfig`, `projectSearchModule` and `projectEditModule`. Existing names and the `nimagent/recipes` import continue to work.
- Aligned implicit and explicit workspace tool defaults across builds. Request `workspaceTools = true` with no explicit registry if missing built-ins must fail construction. `newAgent` now exposes the compiled skills and vector memory arguments independently.
- Added an opt-in `nimagent/testing` provider and [tested examples](examples/start/). [SDK manual](docs/guides/sdk.md) · [Manuel en français](docs/guides/sdk.fr.md).

- Optional Linux Landlock/seccomp, Bubblewrap and native namespace execution, delegated cgroup resource limits, candidate lifecycle and recovery.
- Optional Windows AppContainer/LPAC, generic Win32 process runner, private workspace, native locking, durable lease recovery and independent termination witness.
- Exact Git candidate snapshots/publication on Windows, bounded bundle import/export and native storage-writer lock recovery.
- Common opt-in confinement composition (`ConfinementPlan`) and adversarial qualification campaign. Full strict campaigns require provisioned hosts; ordinary CI is not a blanket isolation proof.
- Memory admission and goal information authority tightened; consult current contracts and tests rather than applying these changes to the immutable 0.5.1 tag.
- Documentation navigation, current capability/contract reference, historical archive and version-controlled wiki source.


## [0.5.1] - 2026-12-04

**Reference commit:** `6d840e9838d1bd319f025e2a3ec00f06f9390648` (merge #103 release 0.5.1; annotated tag `v0.5.1`)  
**Toolchain:** Nim `2.4.0`

Post-audit corrections on top of annotated tag `v0.5.0`
(`305f8032c036f052deece66f1fc169297e51905d`). Package bump only; tag
`v0.5.0` is **not** moved. Consolidation gel receipt:
`docs/qa/corrections_post_audit_0_5_0.md`. Release receipt:
`docs/qa/release_0.5.1.md`.

### Fixed

- **PR #91 (post-tag `v0.5.0`):** `src/nimagent/version.nim` — resolve
  `nimagent.nimble` for Nimble pkgs2 installs (manifest one directory up from
  the installed `nimagent/` package layout) while keeping checkout
  `--path:src` and `NimblePkgVersion` injection. Landed on `main` after the
  annotated tag; the tagged tree still has the pre-fix layout. Merge
  `db77025f9e89ab9a614d318e3d1749315a1e17d7`.
- **F2 / PR #93:** empty-excerpt guard in `verifyCorpusCitation`
  (`excerpt_empty`). Receipt `docs/qa/corpus_citation_excerpt.md`.
- **F3 / PR #94:** `heartbeatMs = 0` requires explicit `maxTicks > 0` (refuse
  unbounded zero-delay). Receipt `docs/qa/heartbeat_zero_semantics.md`.

### Added

- **F4 / PR #95:** coder mission recipe with re-run oracle (docs). Receipt
  `docs/qa/coder_mission_recipe.md`.
- **F5 / PR #96:** short verified-citation composition
  (`citation_compose`). Receipt `docs/qa/citation_short_form.md`.
- **F6 / PR #97:** citable snapshot interface. Receipt
  `docs/qa/citable_snapshot.md`.
- **F7 / PR #98:** documentary ingestion chain. Receipt
  `docs/qa/documentary_ingestion.md`.
- **F8 / PR #99:** offline multi-model estimator bench (leave
  `content-class-v2` unchanged). Receipt `docs/qa/estimator_multimodel_bench.md`.
- **F9 / PR #100:** emblematic resume-without-replay proof. Receipt
  `docs/qa/emblematic_resume_proof.md`.

### Documentation

- **F1 / PR #92:** release reference chain — fill 0.5.0 SHA; trace #91.
  Receipt `docs/qa/release_reference_chain.md`.
- Consolidation gel **PR #101** @ `2a5eb12e364c890a7dae3674c1de880fee6d6938`
  (`docs/qa/corrections_post_audit_0_5_0.md`); release receipt
  `docs/qa/release_0.5.1.md`; README / Getting started / ROADMAP /
  PUBLISH_CHECKLIST pins for 0.5.1.

## [0.5.0] - 2026-12-03

**Reference commit:** `305f8032c036f052deece66f1fc169297e51905d` (merge #90 gel 0.5.0; annotated tag `v0.5.0`)  
**Toolchain:** Nim `2.4.0`

Gel after lots C1→T1 on `main` (language registry, token estimator, repo
composition, mission model tools/briefing, D3 offline+campaign, schedule
projection, cache-aware layout, cost envelope, code compaction, E4
calibration, audit residues, lease TOCTOU/off-POSIX, English docs, Nimble
index prep). Annotated tag `v0.5.0` is pushed on the gel merge commit
(authorized by the gel lot + prefs). Receipt: `docs/qa/release_0.5.0.md`.

### Added

- **Language adapter registry (C1):** `SymbolAdapterRegistry` by file extension;
  Nim unchanged; Python / TypeScript / JavaScript / Go / Rust line-filter
  adapters; mixed-repo indexing. Receipt `docs/qa/language_registry.md`.
- **Calibrated TokenEstimator (C2):** injectable `TokenEstimator`; default
  content-class estimator for budget and compaction (replaces decision-path
  `len/4`). Receipt `docs/qa/token_estimator.md`.
- **Repo composition recipe (C3):** `docs/repo_composition_recipe.md` (+ `.fr`).
  Receipt `docs/qa/repo_composition.md`.
- **Mission model tools (D1):** opt-in `recordContradiction` / `reviseStrategy` /
  `supplyGoalInformation` via governed dispatch. Receipt
  `docs/qa/mission_model_tools.md`.
- **Mission briefing (D2):** bounded briefing rebuilt from session fact.
  Receipt `docs/qa/mission_briefing.md`.
- **D3 offline qualification + campaign:** stubbed loop fixtures/tests; real
  campaign under envelope (`gpt-4o-mini`, 7 requests). Receipt
  `docs/qa/offline_qualification.md`, `docs/qa/d3_campaign_report.json`.
- **Schedule projection (D4):** readable diffable projection of schedules/leases.
  Receipt `docs/qa/schedule_projection.md`.
- **Cache-aware prompt layout (E1):** stable invariant prefix, mutable tail.
  Receipt `docs/qa/cache_aware_prompt_layout.md`.
- **Scheduler cost envelope (E2):** per-mission cost ceiling; clean stop on
  overrun. Receipt `docs/qa/scheduler_cost_envelope.md`.
- **Code-oriented compaction (E3):** keep identifiers/paths/signatures; summarize
  prose. Receipt `docs/qa/code_oriented_compaction.md`.
- **Estimator calibration (E4):** gap attributes when usage reported; one-shot
  adjust to `content-class-v2` from D3. Receipt
  `docs/qa/estimator_calibration.md`.
- **English documentation (T4):** French guides as `.fr.md` reference; English
  at primary `docs/*.md`. Receipt `docs/qa/english_docs.md`.
- **Nimble index prep (T1):** metadata/tasks/tarball install path; version bump
  deferred to this gel. Receipt `docs/qa/nimble_index.md`.

### Fixed

- **Audit residues (T2):** MCP `clientInfo` follows package version; approval
  tokens via urandom; provider `modelSelectionId` → sha256; choosenim proxy
  resolution for lab suites. Receipt `docs/qa/audit_residues.md`.
- **Scheduler leases (T3):** `releaseLease` identity check on open inode;
  off-POSIX mutating lease APIs refuse when capability absent. Receipt
  `docs/qa/leases_toctou_posix.md`.
- **Gel suite hygiene:** `content-class-v2` filler/ratio recalibration in
  `test_context_selection_api` / `test_context_relations`; discovery search
  always re-lists directories so same-second creates report `filesPending`.

### Documentation

- Release receipt `docs/qa/release_0.5.0.md`; README / Getting started / ROADMAP /
  PUBLISH_CHECKLIST pins for 0.5.0.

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
