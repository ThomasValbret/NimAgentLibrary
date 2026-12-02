## Role-based LLM provider router.
## =================================
## Injectable providers selected by explicit `LLMRole` (`addRole` / `activeRole`).
## Heuristic French prompt keywords from the heritage router are **not** used for
## production selection — they remain test fixtures only.
##
## Fallback: when the selected role fails before any stream chunk is delivered,
## `rFallback` may be tried. Both attempts keep separate usage/cost attribution
## (`lastAttempts`); the returned message usage is their sum when reported.
## After the first stream chunk, fallback is refused and the original error
## propagates.

import std/[tables, json, strutils]
import ../utils/async_compat
import ../messages
import ./base

export base, messages

type
  LLMRole* = enum
    rMain       ## Default / general conversation
    rFallback   ## Used only after a failed non-fallback attempt
    rTool       ## Preferred when a tools schema is present and no explicit role
    rSecurity   ## Host-assigned cognitive / security supervisor
    rCognitive  ## Host-assigned background cognitive work

  RouterAttempt* = object
    role*: LLMRole
    providerKind*: string
    usage*: TokenUsage
    failed*: bool
    error*: string
    streamed*: bool ## True if at least one stream chunk was delivered

  RouterLLMProvider* = ref object of LLMProvider
    providers*: Table[LLMRole, LLMProvider]
    activeRole*: LLMRole ## Explicit host selection; sticky until changed
    fallbackEnabled*: bool
    lastAttempts*: seq[RouterAttempt] ## Cleared and rewritten each generate/stream call

proc newRouterLLMProvider*(mainProvider: LLMProvider): RouterLLMProvider =
  ## Creates a router with `rMain` bound. Other roles are added via `addRole`.
  if mainProvider == nil:
    raise newException(ValueError, "newRouterLLMProvider requires a non-nil main provider")
  noteProviderInstantiated()
  result = RouterLLMProvider(
    providers: initTable[LLMRole, LLMProvider](),
    activeRole: rMain,
    fallbackEnabled: true,
    options: defaultGenerationOptions(),
    lastAttempts: @[]
  )
  result.providers[rMain] = mainProvider

proc addRole*(router: RouterLLMProvider, role: LLMRole, provider: LLMProvider) =
  ## Assigns an injectable provider to a role. Replaces any previous binding.
  if provider == nil:
    raise newException(ValueError, "addRole requires a non-nil provider for role " & $role)
  router.providers[role] = provider

proc setActiveRole*(router: RouterLLMProvider, role: LLMRole) =
  ## Explicit role request for the next (and subsequent) selections.
  router.activeRole = role

proc getTargetProvider*(
  router: RouterLLMProvider,
  messages: seq[Message],
  toolsSchema: JsonNode
): (LLMRole, LLMProvider) =
  ## Resolves the provider for this call.
  ## Priority: explicit `activeRole` (when bound) → tools schema → `rMain`.
  ## `messages` is accepted for signature parity with heritage callers; content
  ## is never scanned for keyword routing.
  discard messages
  var targetRole = rMain
  if router.activeRole != rMain and router.providers.hasKey(router.activeRole):
    targetRole = router.activeRole
  elif toolsSchema != nil and toolsSchema.kind != JNull and
      router.providers.hasKey(rTool):
    targetRole = rTool
  if not router.providers.hasKey(targetRole):
    targetRole = rMain
  if not router.providers.hasKey(targetRole):
    raise newException(ValueError, "Router has no provider for role " & $targetRole)
  (targetRole, router.providers[targetRole])

proc recordAttempt(
  router: RouterLLMProvider,
  role: LLMRole,
  provider: LLMProvider,
  usage: TokenUsage,
  failed: bool,
  error: string,
  streamed: bool
) =
  router.lastAttempts.add(RouterAttempt(
    role: role,
    providerKind: provider.providerKind(),
    usage: usage,
    failed: failed,
    error: error,
    streamed: streamed
  ))

proc sumAttemptUsage(attempts: seq[RouterAttempt]): TokenUsage =
  for a in attempts:
    result = result + a.usage

proc runGenerate(
  router: RouterLLMProvider,
  provider: LLMProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions,
  useRequestOptions: bool
): Future[Message] {.async.} =
  if useRequestOptions:
    return await provider.generate(messages, toolsSchema, forceJson, requestOptions)
  return await provider.generate(messages, toolsSchema, forceJson)

proc runGenerateStream(
  router: RouterLLMProvider,
  provider: LLMProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions,
  useRequestOptions: bool
): Future[Message] {.async.} =
  if useRequestOptions:
    return await provider.generateStream(messages, onChunk, toolsSchema, forceJson, requestOptions)
  return await provider.generateStream(messages, onChunk, toolsSchema, forceJson)

proc generateWithFallback(
  router: RouterLLMProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions,
  useRequestOptions: bool
): Future[Message] {.async.} =
  router.lastAttempts = @[]
  let (role, provider) = router.getTargetProvider(messages, toolsSchema)
  try:
    result = await runGenerate(router, provider, messages, toolsSchema, forceJson,
                               requestOptions, useRequestOptions)
    recordAttempt(router, role, provider, result.usage, false, "", false)
  except CatchableError as e:
    recordAttempt(router, role, provider, TokenUsage(), true, e.msg, false)
    if router.fallbackEnabled and role != rFallback and
        router.providers.hasKey(rFallback):
      let fb = router.providers[rFallback]
      try:
        result = await runGenerate(router, fb, messages, toolsSchema, forceJson,
                                   requestOptions, useRequestOptions)
        recordAttempt(router, rFallback, fb, result.usage, false, "", false)
        result.usage = sumAttemptUsage(router.lastAttempts)
      except CatchableError as e2:
        recordAttempt(router, rFallback, fb, TokenUsage(), true, e2.msg, false)
        raise e2
    else:
      raise e

proc generateStreamWithFallback(
  router: RouterLLMProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions,
  useRequestOptions: bool
): Future[Message] {.async.} =
  router.lastAttempts = @[]
  let (role, provider) = router.getTargetProvider(messages, toolsSchema)
  var streamed = false
  let wrap: StreamCallback =
    proc(chunk: string): Future[void] {.async.} =
      streamed = true
      if onChunk != nil:
        await onChunk(chunk)
  try:
    result = await runGenerateStream(router, provider, messages, wrap, toolsSchema,
                                     forceJson, requestOptions, useRequestOptions)
    recordAttempt(router, role, provider, result.usage, false, "", streamed)
  except CatchableError as e:
    recordAttempt(router, role, provider, TokenUsage(), true, e.msg, streamed)
    if streamed:
      # Chunks already left the process boundary — do not switch providers.
      raise e
    if router.fallbackEnabled and role != rFallback and
        router.providers.hasKey(rFallback):
      let fb = router.providers[rFallback]
      var fbStreamed = false
      let fbWrap: StreamCallback =
        proc(chunk: string): Future[void] {.async.} =
          fbStreamed = true
          if onChunk != nil:
            await onChunk(chunk)
      try:
        result = await runGenerateStream(router, fb, messages, fbWrap, toolsSchema,
                                         forceJson, requestOptions, useRequestOptions)
        recordAttempt(router, rFallback, fb, result.usage, false, "", fbStreamed)
        result.usage = sumAttemptUsage(router.lastAttempts)
      except CatchableError as e2:
        recordAttempt(router, rFallback, fb, TokenUsage(), true, e2.msg, fbStreamed)
        raise e2
    else:
      raise e

method generate*(
  router: RouterLLMProvider,
  messages: seq[Message],
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  return await generateWithFallback(router, messages, toolsSchema, forceJson,
                                    defaultGenerationOptions(), false)

method generate*(
  router: RouterLLMProvider,
  messages: seq[Message],
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  return await generateWithFallback(router, messages, toolsSchema, forceJson,
                                    requestOptions, true)

method generateStream*(
  router: RouterLLMProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode = nil,
  forceJson: bool = false
): Future[Message] {.async.} =
  return await generateStreamWithFallback(router, messages, onChunk, toolsSchema,
                                          forceJson, defaultGenerationOptions(), false)

method generateStream*(
  router: RouterLLMProvider,
  messages: seq[Message],
  onChunk: StreamCallback,
  toolsSchema: JsonNode,
  forceJson: bool,
  requestOptions: GenerationOptions
): Future[Message] {.async.} =
  return await generateStreamWithFallback(router, messages, onChunk, toolsSchema,
                                          forceJson, requestOptions, true)

method getEmbedding*(router: RouterLLMProvider, text: string): Future[seq[float]] {.async.} =
  let provider = router.providers.getOrDefault(rMain, nil)
  if provider == nil:
    raise newException(CatchableError, "No Main Provider for Embeddings")
  try:
    return await provider.getEmbedding(text)
  except CatchableError as e:
    if router.fallbackEnabled and router.providers.hasKey(rFallback):
      return await router.providers[rFallback].getEmbedding(text)
    raise e

method countTokens*(router: RouterLLMProvider, text: string): int =
  let provider = router.providers.getOrDefault(rMain, nil)
  if provider != nil:
    return provider.countTokens(text)
  let est = resolveTokenEstimator(router.tokenEstimator)
  let n = est.estimateString(text)
  if text.len == 0: return 0
  max(1, n)

method getMaxContextTokens*(router: RouterLLMProvider): Future[int] {.async.} =
  let provider = router.providers.getOrDefault(rMain, nil)
  if provider != nil:
    return await provider.getMaxContextTokens()
  return 8192

method isAlive*(router: RouterLLMProvider): Future[bool] {.async.} =
  let provider = router.providers.getOrDefault(rMain, nil)
  if provider != nil:
    return await provider.isAlive()
  return false

method supportsTools*(router: RouterLLMProvider): bool =
  let provider = router.providers.getOrDefault(rTool,
      router.providers.getOrDefault(rMain, nil))
  if provider != nil:
    return provider.supportsTools()
  false

method supportsVision*(router: RouterLLMProvider): bool =
  let provider = router.providers.getOrDefault(rMain, nil)
  if provider != nil:
    return provider.supportsVision()
  false

method providerKind*(router: RouterLLMProvider): string =
  "RouterLLMProvider"

method resolvedModel*(router: RouterLLMProvider): string =
  let provider = router.providers.getOrDefault(router.activeRole,
      router.providers.getOrDefault(rMain, nil))
  if provider != nil:
    return provider.resolvedModel()
  ""
