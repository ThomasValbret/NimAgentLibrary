# Provider configuration

`nimagent` exposes provider types inheriting from a unified `LLMProvider` interface supporting `generate`, `generateStream` (SSE), `getEmbedding`, `TokenUsage` tracking, and shared `GenerationOptions` (`temperature`, `maxTokens`, `topP`, `stop`, `timeoutMs`, `maxRetries`, `responseSchema`).

> Model identifiers in examples are illustrative, not a supported-model catalog. Choose an identifier actually available from your configured provider; check model tool/vision/embedding support separately. The compatibility Ollama default is an SDK setting, not a remote availability guarantee.

## Default and explicit selection

`newAgent()` constructs `newOllamaProvider()`: model `llama3.2`, endpoint from
`OLLAMA_HOST` or `http://localhost:11434`. The provider's model is sent on the
wire. `baseConfig().model = ""` now inherits the provider model, and
`agent.config.model` reports the effective choice. An explicit config model selects
an isolated copy of the provider configuration. The Ollama default is unchanged.
Setting a paid API key does not select that provider.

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
  model = "your-openai-model",
  baseUrl = "https://api.openai.com/v1" # Customizable for Groq, Together, vLLM, OpenRouter, etc.
)
provider.options.temperature = some(0.2)
provider.options.timeoutMs = 45_000
provider.options.maxRetries = 2
```

## AllModels (OpenAI-compatible routed LLMs)

Available with the OpenAI adapter (standard, cli or openai profile). Explicitly
select a model from the [AllModels catalog](https://allmodels.io/llm/docs/models).
Set `ALLMODELS_API_KEY`; credentials are never borrowed from OpenAI.

```nim
import std/options
import nimagent

var route = defaultAllModelsRouting() # ZDR required by default
route.only = @["YOUR_PROVIDER_ID"] # IDs from the selected model's catalog
route.allowFallbacks = some(false)
route.sortByPrice = true
route.maxPromptPrice = some(1.0)
route.maxCompletionPrice = some(3.0)
let provider = newAllModelsProvider(model = "YOUR_MODEL_ID", routing = route)
let agent = newAgent(provider)
```

The `provider` object accompanies JSON and SSE Chat Completions requests to
`https://api.allmodels.io/oai/chat/completions`. The host may also set
`order`, `ignore` and `zdr` (including an explicit opt-out). Routing is snapshotted
at construction, included in model-selection identity, and preserved across model
copies; changing it requires a new host-configured provider. The optional
`Message.servedProvider` field records the reported upstream, not the requested
route; absence remains unknown. No automatic external service fallback is added.
Provider prices are USD per million tokens, including the router margin.
These are rate ceilings, not a total spend limit: configure an API-key guardrail
on the service and SDK token/POST ceilings separately. ZDR is the service's
upstream filter, not an independent privacy attestation or control over local
session storage. Consult the current policies before sending sensitive content.

The first adapter covers Chat Completions, not Responses, audio, embeddings
or route-specific vision. The context capacity is deliberately unknown until
the host sets a locally verified envelope. No automatic model selection or paid
probe occurs. See [provider routing](https://allmodels.io/llm/docs/providers),
[privacy](https://allmodels.io/fr/zdr) and [key spend limits](https://allmodels.io/docs/spend-limits).

## Anthropic (Claude)

Uses the native `/v1/messages` endpoint with automatic consecutive `tool_result` merging and SSE streaming:

```nim
import nimagent

let provider = newAnthropicProvider(
  apiKey = getApiKey("anthropic"),
  model = "your-anthropic-model"
)
```

> Note: Anthropic does not expose a native public embeddings endpoint. Pair an Anthropic chat agent with OpenAI, Gemini, Ollama, or `llama.cpp` when generating embeddings for `VectorMemory`.

## Google Gemini

Uses `v1beta` with `x-goog-api-key` header authentication, native function calling, SSE streaming (`?alt=sse`), and the adapter's configured embeddings path (subject to endpoint/model support):

```nim
import nimagent

let provider = newGeminiProvider(
  apiKey = getApiKey("gemini"),
  model = "your-gemini-model"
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

For native, non-streaming chat, hosts can set `provider.nativeThink` to an
explicit boolean or level using the `OllamaThink` values from
`nimagent/providers/ollama`. Choose a value supported by the configured model
and endpoint. The optional `provider.transportObserver` receives metadata
without prompts, tool arguments or reasoning text. The campaign gateway
continues to enforce its frozen profile. [Native chat contract](contracts/ollama_native_transport.md) · [Offline qualification](qa/c08a_ollama_transport.md)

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

## Session selection and locks

Provider constructors accept `lockProvider = false` and `lockModel = false`.
Use `agent.setModel("server-model-id")` or
`agent.setProvider(newOllamaProvider(model = "installed-model"))` at an idle
session boundary. `cfgProvider` and `cfgModel` are enabled by default; removing
them restricts the corresponding operation. Nested JSON `provider.model` and CLI
startup flags obey the same model lock. Connection updates do not freeze with
`lockProvider`; they are isolated copies and still require `cfgProvider`.

A locked model refuses cross-provider or cross-endpoint transitions even with equal model strings:
this SDK cannot establish cross-server model identity. History, tool outcomes,
working state and session request ceilings remain in place. Pending tools,
incompatible vision/context and unavailable adapters are refused before changing
the active provider. No discovery or validation inference is sent. Capacity checks
use local adapter estimates, not a remotely verified catalog. LM Studio/llama.cpp
need a server-confirmed `config.maxContextTokens` to switch with retained history.

With `newAgent(model = ..., modules = [tui(), cli()])`, each local interface
with settings enabled can select compiled adapters. `providers = [...]`
restricts selection to named pairs. The TUI menu and CLI flags use the same
host policy. Remote selection requires explicit host entries. An optional
[console resolver](guides/remote.fr.md#changer-de-fournisseur-entre-deux-tours)
can return to the original agent adapter after a delegated turn.

Use `-d:nimagentProfile=cli` for `/model provider:model` and the multi-adapter CLI.
`/model MODEL_ID` changes the model on the current connection. A tagged Ollama id can
be written `/model ollama:llama3.2:latest`. Selective applications use one adapter
profile; see [compiled agents](compiled_agents.md).

`provider.options.maxTokens` now defaults to `some(2048)`; `none(int)` omits the cap in OpenAI/Ollama/Gemini requests;
Anthropic requires `max_tokens` and retains its 4,096-token fallback. Timeouts/retries retain their previous values.
Custom adapters retain classic generation signatures; isolated model changes
require `copyWithModel` plus `resolvedModel`. Enforcing a session POST cap requires
forwarding `GenerationOptions.sendRegistry` in request-options overloads. Unsupported
classic adapters are refused, rather than pretending to enforce the cap. Locks
are host application controls, not a sandbox against host code.

## Role router and suitability (opt-in)

`import nimagent/providers/router` exposes `RouterLLMProvider` for explicit
role selection (`rMain` / `rTool` / `rFallback` / …). Fallback never fires after
the first stream chunk; both attempts keep separate usage attribution.

Pair with `nimagent/adaptation/suitability` for a fail-fast, zero-token model
preflight (`toolCalling`, minimum context window, unsupervised jobs) before any
provider send. See `examples/example_provider_router.nim`.
