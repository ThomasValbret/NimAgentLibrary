## Optional generation adapter. No upstream API key, vault or HTTP provider on the agent.
import std/[asyncdispatch, json, os, options, strutils]
import ../providers/base
import ../core/config
import ../runtime/errors
import ../utils/digest
import ../messages
import ../memory/session
import ./transport

type RelayModel* = ref object of LLMProvider
  peer: RemotePeer
  model, identity, profile, family, pricedFamily: string
  capacity: int

proc adapter(model, id, host: string, port: int, tokenEnv: string, transport: Transport,
    crypto: RemoteCrypto, contextTokens, maxTokens: int, profile = "", family = "",
    lockProvider = false, lockModel = false): RelayModel =
  validateModelId(model)
  if contextTokens <= 0 or maxTokens notin 1..contextTokens:
    raise newException(ValueError, "Check relay token limits")
  let target = parseAddress(host, transport, port)
  let peer = remotePeer(id, rkInference, transport, getEnv(tokenEnv), target.host, target.port, crypto)
  var opts = defaultGenerationOptions()
  opts.maxRetries = 0
  opts.maxTokens = some(maxTokens)
  noteProviderInstantiated()
  let key = %*["ConsoleRelay", id, target.host, target.port, $transport, model]
  if profile.len > 0:
    key.add(%profile)
    key.add(%family)
  RelayModel(peer: peer, model: model, identity: sha256Hex($key), capacity: contextTokens,
    profile: profile, family: family, options: opts, lockModel: lockModel, lockProvider: lockProvider)

proc relayModel*(model: string, id = "agent", host = "127.0.0.1", port = -1,
    tokenEnv = "NIMAGENT_RELAY_TOKEN", transport = viaHttp, crypto = RemoteCrypto(),
    contextTokens = 8192, maxTokens = 2048, lockProvider = false, lockModel = false): RelayModel =
  ## Fixed model. The host can allow a return to another named adapter.
  adapter(model, id, host, port, tokenEnv, transport, crypto, contextTokens, maxTokens,
    lockProvider = lockProvider, lockModel = lockModel)

proc consoleInference*(id = "agent", host = "127.0.0.1", port = -1,
    tokenEnv = "NIMAGENT_RELAY_TOKEN", transport = viaHttp, crypto = RemoteCrypto(),
    profiles: seq[string] = @[]): InferenceResolver =
  ## No connection or token required until the operator explicitly delegates.
  ## Resolve public metadata over the pinned inference channel, never via control.
  let target = parseAddress(host, transport, port)
  for name in profiles:
    if name.len notin 1..48 or not name.allCharsInSet(IdentChars + {'-'}) or name in result.profiles:
      raise newException(ValueError, "Invalid or duplicate inference profile")
    result.profiles.add(name)
  result.resolve = proc(profile: string): Future[LLMProvider] {.async.} =
    let peer = remotePeer(id, rkInference, transport, getEnv(tokenEnv), target.host, target.port, crypto)
    let data = await peer.call("profile", %*{"name": profile})
    let family = data{"family"}.getStr
    if data{"name"}.getStr != profile or family.len notin 1..48 or not family.allCharsInSet(IdentChars):
      raise newException(ValueError, "Unexpected inference profile")
    let selected = adapter(data{"model"}.getStr, id, host, port, tokenEnv, transport, crypto,
      data{"contextTokens"}.getInt, data{"maxTokens"}.getInt, profile, family)
    if data{"publicRates"}.getBool() and family in ["openai","allmodels","anthropic","gemini"]:
      selected.pricedFamily = family
    return selected

method relayPriceFamily*(p: RelayModel): string = p.pricedFamily
method providerKind*(p: RelayModel): string = "ConsoleRelay"
method resolvedModel*(p: RelayModel): string = p.model
method knownContextTokens*(p: RelayModel): int = p.capacity
method getMaxContextTokens*(p: RelayModel): Future[int] {.async.} = return p.capacity
method supportsProgressiveTransmission*(p: RelayModel): bool = false
method modelSelectionId*(p: RelayModel): string = p.identity
method sameModelSelection*(p: RelayModel, candidate: LLMProvider): bool = LLMProvider(p) == candidate

method generate*(p: RelayModel, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  let opts = snapshotGenerationOptions(requestOptions)
  opts.cancellation.raiseIfCancelled()
  if opts.maxRetries != 0 or opts.timeoutMs notin 1..120_000 or opts.maxTokens.isNone or
      opts.maxTokens.get > p.options.maxTokens.get or opts.reasoningEffort.len > 0 or
      opts.openAIToolReasoningEffort.len > 0:
    raise newException(ValueError, "Unsupported relay settings")
  let payload = %*{"model": p.model, "messages": [], "tools": (if toolsSchema == nil: newJNull() else: toolsSchema),
    "forceJson": forceJson, "schema": (if opts.responseSchema == nil: newJNull() else: opts.responseSchema), "schemaName": opts.schemaName,
    "maxTokens": opts.maxTokens.get, "timeoutMs": opts.timeoutMs, "stop": opts.stop,
    "temperature": opts.temperature, "topP": opts.topP, "completionLimit": opts.useMaxCompletionTokens}
  if p.profile.len > 0:
    payload["profile"] = %p.profile
    payload["family"] = %p.family
  for msg in messages: payload["messages"].add(messageToJson(msg))
  # A single upstream POST can follow. Reserve first, including across restart.
  let registry = if opts.sendRegistry != nil: opts.sendRegistry else: p.sendRegistry
  let id = newProviderSendId("relay")
  let receipt = newProviderSendId("receipt")
  registry.raiseIfNotReservable(id)
  if opts.attemptObserver != nil: opts.attemptObserver(receipt, id, 0, apReserved, 0)
  var data: JsonNode
  try:
    opts.cancellation.raiseIfCancelled()
    data = await p.peer.call("generate", payload)
    if data{"role"}.getStr != "Assistant": raise newException(ValueError, "Invalid relay response")
    result = messageFromJson(data)
  except CatchableError:
    if opts.attemptObserver != nil: opts.attemptObserver(receipt, id, 0, apIndeterminate, 0)
    opts.cancellation.raiseIfCancelled()
    raise newException(IOError, "Console inference unavailable. Check the relay and final receipt.")
  if opts.attemptObserver != nil: opts.attemptObserver(receipt, id, 0, apResponse, 200)
  opts.cancellation.raiseIfCancelled()

method generate*(p: RelayModel, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson = false): Future[Message] {.async.} =
  return await p.generate(messages, toolsSchema, forceJson, p.options)
