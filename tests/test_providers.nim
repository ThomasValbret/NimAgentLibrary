## test_providers.nim
## Unit tests for all 6 LLM providers: base contract, OpenAI, Ollama, Anthropic, Gemini, LMStudio, LlamaCpp.

import std/[asyncdispatch, unittest, json]
import nimagent/providers/base
import nimagent/providers/openai_compatible
import nimagent/providers/ollama
import nimagent/providers/anthropic
import nimagent/providers/gemini
import nimagent/providers/lmstudio
import nimagent/providers/llamacpp
import nimagent/messages

type
  MockProvider = ref object of LLMProvider
    responses: seq[Message]
    callIndex: int
    embedResponse: seq[float]

  FailingEmbeddingProvider = ref object of LLMProvider

method generate*(p: MockProvider, messages: seq[Message],
    toolsSchema: JsonNode = nil, forceJson: bool = false): Future[Message] {.async.} =
  let idx = p.callIndex
  p.callIndex += 1
  if idx < p.responses.len:
    return p.responses[idx]
  return Message(role: Role.Assistant, content: "Default")

method getEmbedding*(p: MockProvider, text: string): Future[seq[float]] {.async.} =
  return p.embedResponse

method getEmbedding*(p: FailingEmbeddingProvider, text: string): Future[seq[float]] {.async.} =
  raise newException(IOError, "embedding service unavailable")

proc newMockProvider(responses: seq[Message] = @[],
                     embedResponse: seq[float] = @[]): MockProvider =
  MockProvider(responses: responses, callIndex: 0, embedResponse: embedResponse, options: defaultGenerationOptions())

suite "Base Provider":
  test "generate returns preset response":
    let provider = newMockProvider(@[
      Message(role: Role.Assistant, content: "Hello from mock")
    ])
    let result = waitFor provider.generate(@[])
    check result.content == "Hello from mock"

  test "countTokens uses content-class TokenEstimator by default":
    let provider = newMockProvider()
    check provider.tokenEstimator.id.len == 0 # unset → resolve to default
    check provider.countTokens("") == 0
    let short = provider.countTokens("abcd")
    let longer = provider.countTokens("abcdefgh")
    check short >= 1
    check longer >= short
    check longer <= "abcdefgh".len
    # Explicit named legacy fallback still available when injected.
    provider.tokenEstimator = newLegacyCharDiv4TokenEstimator()
    check provider.countTokens("abcdefgh") == 2

  test "getMaxContextTokens fallback is 8192":
    let provider = newMockProvider()
    check (waitFor provider.getMaxContextTokens()) == 8192

  test "supportsTools default is true and supportsVision default is false":
    let provider = newMockProvider()
    check provider.supportsTools() == true
    check provider.supportsVision() == false

  test "safeGetEmbedding handles success and failure":
    let pOk = newMockProvider(embedResponse = @[0.1, 0.2, 0.3])
    check (waitFor safeGetEmbedding(pOk, "hello")).len == 3
    let pFail = FailingEmbeddingProvider()
    check (waitFor safeGetEmbedding(pFail, "hello")).len == 0

suite "OpenAI Provider":
  test "newOpenAIProvider with zero-arg defaults and runtime setters":
    let pZero = newOpenAIProvider()
    check pZero.model == "gpt-4o-mini"
    check pZero.baseUrl == "https://api.openai.com/v1"

    let p = newOpenAIProvider("sk-test")
    check p.apiKey == "sk-test"
    check p.model == "gpt-4o-mini"
    check p.baseUrl == "https://api.openai.com/v1"
    check p.resolveEndpointUrl("/chat/completions") == "https://api.openai.com/v1/chat/completions"
    p.setModel("gpt-4o")
    check p.supportsVision() == true
    check (waitFor p.getMaxContextTokens()) == 128_000

suite "Ollama, LMStudio & LlamaCpp Providers":
  test "newOllamaProvider defaults and endpoint resolution":
    let pZero = newOllamaProvider()
    check pZero.model == "llama3.2"

    let p = newOllamaProvider(baseUrl = "http://localhost:11434/")
    check p.baseUrl == "http://localhost:11434"
    check p.model == "llama3.2"
    check p.temperature == 0.7
    check p.maxRetries == 3
    check p.supportsVision() == false
    check p.resolveEndpointUrl("/chat/completions") == "http://localhost:11434/v1/chat/completions"
    p.setModel("llava:latest")
    check p.supportsVision() == true

  test "newLMStudioProvider & newLlamaCppProvider":
    let lms = newLMStudioProvider()
    check lms.resolveEndpointUrl("/chat/completions") == "http://localhost:1234/v1/chat/completions"
    lms.setBaseUrl("http://127.0.0.1:5000")
    check lms.resolveEndpointUrl("/chat/completions") == "http://127.0.0.1:5000/v1/chat/completions"

    let lcp = newLlamaCppProvider()
    check lcp.resolveEndpointUrl("/chat/completions") == "http://localhost:8080/v1/chat/completions"
    check lcp.supportsVision() == false

suite "Anthropic & Gemini Providers":
  test "AnthropicProvider zero-arg defaults and setters":
    let aZero = newAnthropicProvider()
    check aZero.model == "claude-3-5-haiku-latest"
    let a = newAnthropicProvider("sk-ant-123")
    check a.baseUrl == "https://api.anthropic.com"
    check a.supportsVision() == true
    check (waitFor a.getMaxContextTokens()) == 200_000
    a.setModel("claude-3-7-sonnet-latest")
    check a.model == "claude-3-7-sonnet-latest"

  test "GeminiProvider zero-arg defaults and setters":
    let gZero = newGeminiProvider()
    check gZero.model == "gemini-2.0-flash"
    let g = newGeminiProvider("gem-key")
    check g.baseUrl == "https://generativelanguage.googleapis.com/v1beta"
    check g.supportsVision() == true
    check (waitFor g.getMaxContextTokens()) == 1_000_000
    g.setModel("gemini-2.5-pro")
    check g.model == "gemini-2.5-pro"
