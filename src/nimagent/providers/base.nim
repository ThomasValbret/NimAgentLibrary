## nimagent - Base LLM Provider Interface
## Polymorphic contract shared by all hosted and local model providers.

import ../utils/async_compat
import ../utils/json_compat
import ../messages
import std/options

export options

when defined(useChronos):
  type StreamCallback* = proc(chunk: string): Future[void] {.closure, gcsafe.}
else:
  type StreamCallback* = proc(chunk: string): Future[void] {.closure.}

type
  GenerationOptions* = object
    temperature*: Option[float]
    maxTokens*: Option[int]
    topP*: Option[float]
    stop*: seq[string]
    timeoutMs*: int           ## Request timeout in milliseconds (default: 60_000)
    maxRetries*: int          ## Automatic retries on transient errors / 429 / 5xx (default: 2)
    responseSchema*: JsonNode ## Optional strict JSON Schema for Structured Outputs
    schemaName*: string       ## Schema identifier when responseSchema is set
    reasoningEffort*: string  ## "" = omit; OpenAI-compatible Chat Completions `reasoning_effort`
    useMaxCompletionTokens*: bool ## when true with maxTokens, emit `max_completion_tokens` instead of `max_tokens`

  LLMProvider* = ref object of RootObj
    options*: GenerationOptions

var gProviderInstantiationCount {.threadvar.}: int

proc noteProviderInstantiated*() =
  ## Increments thread-local diagnostic counter whenever a concrete `LLMProvider` is allocated.
  inc gProviderInstantiationCount

proc providerInstantiationCount*(): int =
  ## Returns how many `LLMProvider` instances have been allocated in this thread since reset.
  gProviderInstantiationCount

proc resetProviderInstantiationCount*() =
  ## Resets the thread-local `LLMProvider` instantiation counter to zero.
  gProviderInstantiationCount = 0

proc defaultGenerationOptions*(): GenerationOptions =
  GenerationOptions(
    temperature: none(float),
    maxTokens: none(int),
    topP: none(float),
    stop: @[],
    timeoutMs: 60_000,
    maxRetries: 2,
    responseSchema: nil,
    schemaName: "structured_output",
    reasoningEffort: "",
    useMaxCompletionTokens: false
  )

method generate*(
  provider: LLMProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.base, async.} =
  ## Base non-streaming generation method implemented by concrete providers.
  raise newException(CatchableError, "generate() not implemented for this provider.")

method generateStream*(
  provider: LLMProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.base, async.} =
  ## Streaming generation method. Emits incremental text tokens via `onChunk`
  ## and returns the complete assembled `Message` (including toolCalls and usage).
  raise newException(CatchableError, "Streaming not implemented for this provider.")

method getEmbedding*(provider: LLMProvider, text: string): Future[seq[float]] {.base, async.} =
  ## Transforms text into a dense float vector for semantic search / RAG.
  raise newException(CatchableError, "getEmbedding() not implemented for this provider.")

proc safeGetEmbedding*(provider: LLMProvider, text: string): Future[seq[float]] {.async.} =
  ## Safe wrapper around `getEmbedding` returning `@[]` on failure instead of raising.
  try:
    return await provider.getEmbedding(text)
  except Exception:
    return @[]

method countTokens*(provider: LLMProvider, text: string): int {.base.} =
  ## Fast heuristic for token estimation (~4 chars/token).
  return text.len div 4

method getMaxContextTokens*(provider: LLMProvider): Future[int] {.base, async.} =
  ## Returns the maximum context window size for the active model.
  return 8192

# =============================================================================
# Capabilities Introspection
# =============================================================================

method supportsTools*(provider: LLMProvider): bool {.base.} =
  return true

method supportsVision*(provider: LLMProvider): bool {.base.} =
  return false

method isAlive*(provider: LLMProvider): Future[bool] {.base, async.} =
  return true

method getAvailableModels*(provider: LLMProvider): Future[seq[string]] {.base, async.} =
  return @[]

# =============================================================================
# Runtime Configuration Setters
# =============================================================================

method setBaseUrl*(provider: LLMProvider, url: string) {.base.} =
  discard

method setApiKey*(provider: LLMProvider, key: string) {.base.} =
  discard

method setModel*(provider: LLMProvider, model: string) {.base.} =
  discard
