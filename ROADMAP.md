# nimagent roadmap

## v0.1.0 — Initial public SDK

Delivered:

- Minimal SDK structure.
- Provider support for OpenAI-compatible APIs, Anthropic, Ollama, LM Studio, llama.cpp, and Gemini.
- Tool registry and `llmTool` macro.
- Basic conversation memory.
- Runtime hooks for inference, tool calls, and errors.
- Async compatibility layer.
- Examples and basic unit tests.

## v0.2.0 — Stabilization, Security & Streaming

Delivered:

- Pure `Role` enum (`Role.System`, `Role.User`, `Role.Assistant`, `Role.Tool`) eliminating identifier collisions with `Tool`, plus message helper constructors (`systemMsg`, `userMsg`, `assistantMsg`, `toolMsg`, `encodeImageFile`).
-Unified OpenAI-compatible provider hierarchy (`OllamaProvider`, `LMStudioProvider`, `LlamaCppProvider`) and protocol fixes across Anthropic (`/v1/messages`, merged `tool_result`) and Gemini (`JArray` tools, resolved `functionResponse.name`, header auth).
- Real-time SSE streaming (`generateStream`, `agent.runStream`), HTTP timeouts, exponential backoff retries on `408`/`429`/`5xx`, and cumulative `TokenUsage` accounting.
- Active security enforcement in the ReAct loop (`secStandard`, `secCognitif` LLM supervisor, `secAlways`, `toolSecurity`, async `confirmationHandler`) and automatic JSON Schema argument validation in `ToolRegistry.callTool`.
- Typed Structured Outputs (`schemaForType[T]` + `agent.runStructured[T]`) and concurrent tool execution (`parallelToolCalls`).
- Local `VectorMemory` (chunking, cosine similarity search, disk persistence, RAG prompt injection).
- Hardened built-in tools: recursive-descent `calculatorTool`, `echoTool`, UTC `timeNowTool`, symlink-safe configurable `newWorkspaceTools` + `workspaceSearchTool`, SSRF-protected `httpFetchTool`, and shell-escaped `computer_control`.
- GitHub Actions CI across the current suites and examples. The earlier Nim 1.6.14+ / 2.0+ compatibility claim is retired: the package requires Nim >= 2.4.0.

## v0.3.0 — Local-first runtime & multi-agent workflows

Delivered at reference commit
`2c8972af2daab88616e9e2a824a171e227248229` (merge #62 consolidation). Annotated
tag `v0.3.0` was pushed after owner validation; install from that SHA, not
from a moving `main` tip:

- Model Context Protocol (MCP) client/stdio bridge (protocol 2025-06-18) with governed tool contracts.
- Bounded delegation and scoped subagents with per-dispatch usage attribution.
- Governed session hooks with durable interruption recovery.
- JSONL / SQL journals and an OTEL-aligned trace projection; a complete OTLP exporter remains planned.
- Git-linked session forks, grouped Git tools and a composed interactive terminal host.
- Post-graft consolidation: `optional_tools` frozen outside the façade; model
  suitability preflight; discovery architecture reports; offline
  mission-trace / provider-router examples.

## v0.4.0 — Licence, durable perms, platform matrix & scheduler

Delivered at reference commit
`4088a2566703119edcef134e4a6d2a960e9427cd` (merge #72 L6 finalisation). Package
version `0.4.0`. Annotated tag `v0.4.0` push remains owner-authorized; install
from that SHA, not from a moving `main` tip:

- Apache License 2.0 restored tree-wide (`LICENSE`, `NOTICE`, Nimble `license`).
- Durable POSIX file permissions 0600/0700 for SDK-managed stores and queues.
- `computer_control` argv-direct (no shell) with adversarial offline suite.
- Compile-time platform capabilities (`nimagent/utils/platform`) and
  `compile-platforms` CI matrix; full POSIX qualification remains Linux-only.
- Opt-in durable goal scheduler (`import nimagent/scheduler`) with POSIX leases,
  mission envelopes and wake-after-restart (no resident loop).
- Message codec contract lock for `protocol` / `parts` / `counterPresence`.

## v0.5.0 — Socle agent codeur (context, autonomy, tokens)

Delivered at the Reference commit recorded in `CHANGELOG.md` for 0.5.0
(annotated tag `v0.5.0`). Package version `0.5.0`. Receipt
`docs/qa/release_0.5.0.md`.

- Multi-language symbol adapter registry (Nim/Python/TS/JS/Go/Rust).
- Calibrated `TokenEstimator` (`content-class-v2`) for budget and compaction.
- Repo composition recipe; cache-aware prompt layout; code-oriented compaction.
- Opt-in mission model tools, bounded briefing, offline D3 qualification and
  envelope-bounded real campaign; readable schedule projection.
- Scheduler cost envelope; estimator gap instrumentation + one-shot E4 calibrate.
- Audit residues (MCP version, urandom approvals, sha256 control hashes); lease
  TOCTOU close + off-POSIX degradation; English docs; Nimble index prep.

## v0.5.1 — Post-audit corrections

Delivered at the Reference commit recorded in `CHANGELOG.md` for 0.5.1
(annotated tag `v0.5.1`). Package version `0.5.1`. Receipt
`docs/qa/release_0.5.1.md`. Consolidation
`docs/qa/corrections_post_audit_0_5_0.md`. Tag `v0.5.0` unchanged.

- pkgs2 `nimagent.nimble` path fix (#91); release reference chain (F1).
- Empty-excerpt citation guard (F2); zero-delay heartbeat bound (F3).
- Coder mission recipe (F4); short verified-citation compose (F5).
- Citable snapshot (F6); documentary ingestion (F7).
- Offline multi-model estimator bench, estimator left at v2 (F8).
- Emblematic resume-without-replay proof (F9).

Still planned:

- Optional managed process runner for local `llama-server` / Ollama lifecycles.
- CLI project scaffolding (`nimagent init`).
- Complete OTLP exporter (projection already present).
- Owner-authorized Nimble registry publish of 0.5.1.

This roadmap is refreshed at each release; between releases, the changelog is authoritative.

## Later

Possible future packages may be kept separate from the core SDK so the main repository remains small, dependency-light, and easy to audit.
