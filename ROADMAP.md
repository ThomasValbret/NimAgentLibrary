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

Delivered in main (release pending):

- Model Context Protocol (MCP) client/stdio bridge (protocol 2025-06-18) with governed tool contracts.
- Bounded delegation and scoped subagents with per-dispatch usage attribution.
- Governed session hooks with durable interruption recovery.
- JSONL / SQL journals and an OTEL-aligned trace projection; a complete OTLP exporter remains planned.
- Git-linked session forks, grouped Git tools and a composed interactive terminal host.

Still planned:

- Optional managed process runner for local `llama-server` / Ollama lifecycles.
- CLI project scaffolding (`nimagent init`).
- Durable mission scheduler around goals: wake-after-restart, leases and deadlines.

Post-graft consolidation (in progress on mainline candidates):

- `optional_tools` remains frozen; new integrations via MCP client or external packages.
- Model suitability preflight, discovery architecture reports, and mission-trace /
  provider-router offline examples are available as opt-in modules.

This roadmap is refreshed at each release; between releases, the changelog is authoritative.

## Later

Possible future packages may be kept separate from the core SDK so the main repository remains small, dependency-light, and easy to audit.
