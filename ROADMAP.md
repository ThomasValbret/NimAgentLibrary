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
- Compatibility with both Nim 1.6.14+ and Nim 2.0+, plus GitHub Actions CI across 20 test suites and 6 examples.

## v0.3.x — Local-first runtime & multi-agent workflows

Planned candidates:

- Model Context Protocol (MCP) client/stdio bridge for external tool servers.
- Optional managed process runner for local `llama-server` / Ollama lifecycles.
- Structured OpenTelemetry / JSONL trace exporters.
- Lightweight multi-agent handoff and router primitives.
- CLI project scaffolding (`nimagent init`).

## Later

Possible future packages may be kept separate from the core SDK so the main repository remains small, dependency-light, and easy to audit.
