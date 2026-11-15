# Changelog

All notable changes to this project will be documented in this file.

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
