## nimagent - Base LLM Provider Interface
## Polymorphic contract shared by all hosted and local model providers.
##
## Per-request isolation: first-party adapters accept an explicit
## `GenerationOptions` snapshot via `generate`/`generateStream` overloads.
## Historical adapters that only implement the classic four-argument forms
## keep compiling for ordinary calls. When a classic adapter cannot honor a
## per-request `responseSchema` without mutating shared `provider.options`,
## the overload raises `RequestOptionsUnsupportedError`.

import ../utils/async_compat
import ../runtime/errors
import ../utils/json_compat
import ../utils/provider_send_registry
import ../utils/token_estimator
import ../validation/strict_json
import ../messages
import std/[options, json, strutils, uri]

export options, provider_send_registry, token_estimator

when defined(useChronos):
  type StreamCallback* = proc(chunk: string): Future[void] {.closure, gcsafe.}
else:
  type StreamCallback* = proc(chunk: string): Future[void] {.closure.}

type
  SchemaPolicy* = enum
    spAdapterDefault  ## Preserve the existing adapter behavior.
    spRequireNative   ## Refuse locally if the adapter cannot encode this schema.
    spPreferNative    ## Allow a JSON instruction when native encoding is unavailable.
    spPromptOnly      ## Never request a native schema or JSON mode.

  GenerationOptions* = object
    schemaPolicy*: SchemaPolicy ## Evaluated by the agent, not by low-level HTTP calls.
    cancellation*: RunCancellation ## Per-request interruption, never serialized.
    attemptObserver*: AttemptObserver ## Per-request transport metadata; never receives bodies.
    sendRegistry*: ProviderSendRegistry ## Per-request session budget; never attach it to a shared provider
    hostSessionId*: string ## Trusted per-request identity, overwritten by Agent; never serialized to model wire.
    temperature*: Option[float]
    maxTokens*: Option[int] = some(2048)
    topP*: Option[float]
    stop*: seq[string]
    timeoutMs*: int = 60_000  ## Request timeout in milliseconds (default: 60_000)
    maxRetries*: int = 2      ## Automatic retries on transient errors / 429 / 5xx (default: 2)
    responseSchema*: JsonNode ## Optional strict JSON Schema for Structured Outputs
    schemaName*: string       ## Schema identifier when responseSchema is set
    reasoningEffort*: string  ## "" = omit; OpenAI-compatible Chat Completions `reasoning_effort`
    openAIToolReasoningEffort*: string ## Explicit OpenAI Chat override only when function tools are sent; empty inherits reasoningEffort.
    useMaxCompletionTokens*: bool ## when true with maxTokens, emit `max_completion_tokens` instead of `max_tokens`

  LLMProvider* = ref object of RootObj
    lockProvider*: bool ## Selection control, not a connection freeze or host-code sandbox
    lockModel*: bool
    options*: GenerationOptions
    sendRegistry*: ProviderSendRegistry ## Shared durable POST ceiling (nil = unlimited)
    tokenEstimator*: TokenEstimator ## Optional injection; empty = content-class default

  RequestOptionsUnsupportedError* = object of CatchableError
    ## Raised when a historical provider cannot apply per-request options safely.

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
    maxTokens: some(2048),
    topP: none(float),
    stop: @[],
    timeoutMs: 60_000,
    maxRetries: 2,
    responseSchema: nil,
    schemaName: "structured_output",
    reasoningEffort: "",
    useMaxCompletionTokens: false
  )

proc validateGenerationOptions*(opts: GenerationOptions) =
  if opts.timeoutMs < 0 or opts.maxRetries < 0:
    raise newException(ValueError, "GenerationOptions.timeoutMs/maxRetries must be >= 0; timeoutMs = 0 explicitly disables the timeout, maxRetries = 0 disables retries.")
  if opts.maxTokens.isSome and opts.maxTokens.get <= 0:
    raise newException(ValueError, "GenerationOptions.maxTokens must be > 0, or none(int) for the protocol default.")

proc snapshotGenerationOptions*(opts: GenerationOptions): GenerationOptions =
  ## Deep-enough copy for concurrent request isolation (schema + stop list).
  validateGenerationOptions(opts)
  result = opts
  result.stop = @(opts.stop)
  if opts.responseSchema != nil:
    result.responseSchema = copy(opts.responseSchema)
  else:
    result.responseSchema = nil

method nativeSchemaIssue*(provider: LLMProvider, schema: JsonNode, streaming = false): string {.base.} =
  ## Pure local check on an already validated schema. Empty means the adapter
  ## can encode it, not that any particular remote model will accept it.
  "native_schema_undeclared"

method reasoningEfforts*(provider: LLMProvider): seq[string] {.base.} = @[]

method resolvedModel*(provider: LLMProvider): string {.base.} =
  ## Model id that will be sent on the wire for this provider instance.
  ""

method providerKind*(provider: LLMProvider): string {.base.} =
  ## Stable provider family label for journal / diagnostics metadata.
  "LLMProvider"

proc validateModelId*(model: string) =
  if model.len == 0 or model != model.strip():
    raise newException(ValueError, "model must be a non-empty provider model id without surrounding whitespace; use the id published by your server.")
  for c in model:
    if c <= ' ' or c == '\x7f':
      raise newException(ValueError, "model must not contain whitespace/control characters; use a provider model id.")

proc validateBaseUrl*(url: string) =
  let parsed = parseUri(url)
  if parsed.scheme notin ["http", "https"] or parsed.hostname.len == 0:
    raise newException(ValueError, "provider.baseUrl expects an absolute http:// or https:// server URL.")

method validateConfiguration*(provider: LLMProvider) {.base.} =
  validateGenerationOptions(provider.options)
  if provider.resolvedModel().len > 0: validateModelId(provider.resolvedModel())

method supportsProgressiveTransmission*(provider: LLMProvider): bool {.base.} =
  ## Hosts must refuse progressive transmission before the first provider send when false.
  true

method progressiveRefusalReason*(provider: LLMProvider): string {.base.} =
  ## Machine-readable reason when `supportsProgressiveTransmission` is false.
  ""

method generate*(
  provider: LLMProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.base, async.} =
  ## Classic non-streaming generation (historical signature).
  raise newException(CatchableError, "generate() not implemented for this provider.")

method generate*(
  provider: LLMProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.base, async.} =
  ## Per-request options overload. Historical providers that do not override this
  ## reject an explicit `responseSchema` (cannot apply without shared mutation)
  ## and otherwise fall back to the classic `generate` entry.
  if requestOptions.sendRegistry != nil and requestOptions.sendRegistry.maxPosts > 0:
    raise newException(RequestOptionsUnsupportedError, "Historical provider cannot enforce a per-session HTTP POST ceiling; implement the requestOptions overload and forward sendRegistry.")
  if requestOptions.schemaPolicy in {spPromptOnly, spPreferNative} and
      provider.options.responseSchema != nil:
    raise newException(RequestOptionsUnsupportedError,
      "Historical adapter cannot suppress its shared response schema.")
  if requestOptions.responseSchema != nil or
     requestOptions.reasoningEffort.len > 0 or
     requestOptions.openAIToolReasoningEffort.len > 0 or
     requestOptions.useMaxCompletionTokens:
    raise newException(
      RequestOptionsUnsupportedError,
      "Provider does not support per-request responseSchema/reasoningEffort/openAIToolReasoningEffort/useMaxCompletionTokens without mutating shared options."
    )
  return await provider.generate(messages, toolsSchema, forceJson)

method generateStream*(
  provider: LLMProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.base, async.} =
  ## Classic streaming generation (historical signature).
  raise newException(CatchableError, "Streaming not implemented for this provider.")

method generateStream*(
  provider: LLMProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.base, async.} =
  if requestOptions.sendRegistry != nil and requestOptions.sendRegistry.maxPosts > 0:
    raise newException(RequestOptionsUnsupportedError, "Historical provider cannot enforce a per-session HTTP POST ceiling; implement the requestOptions overload and forward sendRegistry.")
  if requestOptions.schemaPolicy in {spPromptOnly, spPreferNative} and
      provider.options.responseSchema != nil:
    raise newException(RequestOptionsUnsupportedError,
      "Historical adapter cannot suppress its shared response schema.")
  if requestOptions.responseSchema != nil or
     requestOptions.reasoningEffort.len > 0 or
     requestOptions.useMaxCompletionTokens:
    raise newException(
      RequestOptionsUnsupportedError,
      "Provider does not support per-request responseSchema/reasoningEffort/openAIToolReasoningEffort/useMaxCompletionTokens without mutating shared options."
    )
  return await provider.generateStream(messages, onChunk, toolsSchema, forceJson)

method behaviorSettings*(provider: LLMProvider): JsonNode {.base.} =
  ## Local reproducibility inputs. Excludes credentials, headers and budget registries.
  let opts = provider.options
  result = %*{"temperature": opts.temperature, "maxTokens": opts.maxTokens, "topP":opts.topP,
     "stop": opts.stop, "timeoutMs":opts.timeoutMs, "retries":opts.maxRetries,
     "reasoning":opts.reasoningEffort, "completionLimit":opts.useMaxCompletionTokens,
     "schemaName":opts.schemaName, "schema":(if opts.responseSchema == nil: newJNull() else: opts.responseSchema)}
  if opts.schemaPolicy != spAdapterDefault:
    result["schemaPolicy"] = %($opts.schemaPolicy)
  if opts.openAIToolReasoningEffort.len>0:
    result["openAIToolReasoningEffort"] = %opts.openAIToolReasoningEffort

method modelSelectionId*(provider: LLMProvider): string {.base.} =
  ## Local opaque identity for the selected endpoint/model; empty means unknown.
  ""

method sameModelSelection*(provider: LLMProvider, candidate: LLMProvider): bool {.base.} =
  ## Evidence available without a validation call; custom adapters may refine it.
  provider == candidate and provider.resolvedModel() == candidate.resolvedModel()

method copyWithModel*(provider: LLMProvider, model: string): LLMProvider {.base.} =
  ## Custom adapters may opt into isolated model selection. No shared instance mutation.
  raise newException(RequestOptionsUnsupportedError,
    "adapter cannot copy its configuration for model selection; implement copyWithModel or pass a new configured provider to agent.setProvider.")

method getEmbedding*(provider: LLMProvider, text: string): Future[seq[float]] {.base, async.} =
  ## Transforms text into a dense float vector for semantic search / RAG.
  raise newException(CatchableError, "getEmbedding() not implemented for this provider.")

method getEmbedding*(provider: LLMProvider, text: string,
                     requestOptions: GenerationOptions): Future[seq[float]] {.base, async.} =
  if requestOptions.sendRegistry != nil and requestOptions.sendRegistry.maxPosts > 0:
    raise newException(RequestOptionsUnsupportedError, "Historical embedding adapter cannot enforce a per-session POST ceiling; forward requestOptions.sendRegistry in the adapter.")
  return await provider.getEmbedding(text)

proc safeGetEmbedding*(provider: LLMProvider, text: string,
                       requestOptions: GenerationOptions): Future[seq[float]] {.async.} =
  try:
    return await provider.getEmbedding(text, requestOptions)
  except ProviderSendExhaustedError:
    raise
  except RequestOptionsUnsupportedError:
    raise
  except CatchableError:
    return @[]

proc safeGetEmbedding*(provider: LLMProvider, text: string): Future[seq[float]] {.async.} =
  ## Safe wrapper around `getEmbedding` returning `@[]` on failure instead of raising.
  try:
    return await provider.getEmbedding(text)
  except Exception:
    return @[]

method countTokens*(provider: LLMProvider, text: string): int {.base.} =
  ## Budget estimate via injectable `TokenEstimator` (default: content-class-v2).
  ## Not exact provider billing tokens. Legacy len/4 is `newLegacyCharDiv4TokenEstimator` only.
  let est = resolveTokenEstimator(provider.tokenEstimator)
  let n = est.estimateString(text)
  if text.len == 0:
    return 0
  return max(1, n)

method knownContextTokens*(provider: LLMProvider): int {.base.} =
  ## Locally declared/estimated capacity. 0 = unknown; never makes a network call.
  0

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

proc outgoingObjectArguments*(call: ToolCall): JsonNode =
  ## Object-wire protocols cannot losslessly serialize malformed history as an object.
  try:
    result = parseStrictObject(call.arguments, preserveDecimals = true)
  except ValueError:
    raise newException(ValueError, "Unrepresentable tool arguments in outgoing history")

proc checkAssistantRole*(message: JsonNode) =
  if message == nil or message.kind != JObject or
      (message.hasKey("role") and message["role"].getStr != "assistant"):
    raise newException(ValueError, "Expected an assistant response")
