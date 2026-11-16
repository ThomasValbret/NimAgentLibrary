# Provider configuration

`nimagent` exposes provider types inheriting from a unified `LLMProvider` interface supporting `generate`, `generateStream` (SSE), `getEmbedding`, `TokenUsage` tracking, and shared `GenerationOptions` (`temperature`, `maxTokens`, `topP`, `stop`, `timeoutMs`, `maxRetries`, `responseSchema`).

## Default and explicit selection

`newAgent()` constructs `newOllamaProvider()`: model `llama3.2`, endpoint from
`OLLAMA_HOST` or `http://localhost:11434`. The provider's model is sent on the
wire. The historical `defaultConfig().model = "gpt-4o-mini"` is a separate
configuration value and does not change that provider default. Neither value
changes in this delivery. Setting a paid API key does not select that provider.

```nim
let local = newAgent(tools = [myTool()])
let custom = newAgent(newOllamaProvider(model = "my-installed-model"),
  tools = [myTool()])
let studio = newAgent(newLMStudioProvider(), tools = [myTool()])
```

`myTool()` above stands for your generated tool factory. Hosted services below
are explicit opt-ins and may incur charges. An unavailable local provider does
not trigger a hosted fallback. For HTTPS in an external project, compile with
`-d:ssl`; the repository's `config.nims` is not installed into your project.

## OpenAI & OpenAI-compatible APIs

```nim
import std/options
import nimagent

let provider = newOpenAIProvider(
  apiKey = getApiKey("openai"),
  model = "gpt-4o-mini",
  baseUrl = "https://api.openai.com/v1" # Customizable for Groq, Together, vLLM, OpenRouter, etc.
)
provider.options.temperature = some(0.2)
provider.options.timeoutMs = 45_000
provider.options.maxRetries = 2
```

## Anthropic (Claude)

Uses the native `/v1/messages` endpoint with automatic consecutive `tool_result` merging and SSE streaming:

```nim
import nimagent

let provider = newAnthropicProvider(
  apiKey = getApiKey("anthropic"),
  model = "claude-3-5-haiku-latest"
)
```

> Note: Anthropic does not expose a native public embeddings endpoint. Pair an Anthropic chat agent with OpenAI, Gemini, Ollama, or `llama.cpp` when generating embeddings for `VectorMemory`.

## Google Gemini

Uses `v1beta` with `x-goog-api-key` header authentication, native function calling, SSE streaming (`?alt=sse`), and `text-embedding-004` embeddings:

```nim
import nimagent

let provider = newGeminiProvider(
  apiKey = getApiKey("gemini"),
  model = "gemini-2.0-flash"
)
```

## Ollama (Local or Cloud)

Uses native `/api/chat` for non-streaming tool calls; streaming and embeddings
use the OpenAI-compatible `/v1` routes:

```bash
ollama pull llama3.2
```

```nim
import nimagent

let provider = newOllamaProvider(
  model = "llama3.2" # Choose another installed model here
)
```

## LM Studio

Enable the local server in LM Studio, then configure:

```nim
import nimagent

let provider = newLMStudioProvider(
  baseUrl = "http://localhost:1234/v1",
  model = "local-model"
)
```

## llama.cpp (`llama-server`)

Inherits OpenAI-compatible chat/tool/streaming/embeddings plus native `/health` (`isAlive`) and `/props` (`getMaxContextTokens`) introspection:

```nim
import nimagent

let provider = newLlamaCppProvider(
  baseUrl = "http://localhost:8080",
  model = "local-model"
)
```

## Runtime provider reconfiguration

When `cfgProvider` or `cfgModel` is enabled in `agent.allowedRuntimeConfigs`, you can switch endpoints or models dynamically via `agent.applyRuntimeConfig(jsonNode)`.
