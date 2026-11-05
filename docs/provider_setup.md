# Provider configuration

`nimagent` exposes provider types inheriting from a unified `LLMProvider` interface supporting `generate`, `generateStream` (SSE), `getEmbedding`, `TokenUsage` tracking, and shared `GenerationOptions` (`temperature`, `maxTokens`, `topP`, `stop`, `timeoutMs`, `maxRetries`, `responseSchema`).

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

Inherits full OpenAI-compatible `/v1/chat/completions`, tool calling, SSE streaming, and `/v1/embeddings` support:

```bash
ollama run llama3.2
```

```nim
import nimagent

let provider = newOllamaProvider(
  baseUrl = getOllamaHost(),
  model = "llama3.2",
  temperature = 0.7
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
