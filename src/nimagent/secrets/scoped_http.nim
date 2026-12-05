## Optional host-only fixed-destination authenticated JSON POST connector.
## No tools, model, UI, environment credentials, or persistent plaintext.
import std/[uri, strutils, json]
import ../core/features
import ../runtime/errors
import ../utils/[async_compat, http_compat]
import ./broker
export SecretScope, SecretRef, SecretSource, SecretBroker

type
  SecretHttpError* = object of CatchableError
  HeaderSlot = ref object
    active: bool
    value: string
  ScopedSecretHttp* = ref object
    broker: SecretBroker
    reference: SecretRef
    scope: SecretScope
    slot: HeaderSlot

const MaxJsonBytes = 8*1024*1024

proc wipe(value: var string) =
  for i in 0..<value.len: value[i] = '\0'
  value.setLen(0)

proc fail(message: string) {.noreturn.} =
  raise newException(SecretHttpError, message)

proc validDestination(url: string, allowLoopbackHttp: bool): bool =
  if url.len notin 1..2048 or url.contains({'\x00'..' ', '\x7f', '\\', '#', '?', '%'}):
    return false
  try:
    let parsed = parseUri(url)
    if parsed.hostname.len == 0 or parsed.username.len != 0 or parsed.password.len != 0 or
        parsed.path.len == 0 or not parsed.path.startsWith("/"): return false
    # Reject URL userinfo even if parsed username is empty.
    let authority = url.split("://", maxsplit=1)
    if authority.len != 2 or '@' in authority[1].split('/')[0]: return false
    if parsed.scheme == "https": return true
    allowLoopbackHttp and parsed.scheme == "http" and parsed.hostname == "127.0.0.1"
  except CatchableError: false

proc newScopedSecretHttp*(broker: SecretBroker, reference: SecretRef, scope: SecretScope,
    ttlSeconds, maxUses: int, source: SecretSource,
    allowLoopbackHttp = false): ScopedSecretHttp =
  ## The grant is registered only by trusted host assembly. Never from a tool.
  ## HTTPS by default; literal loopback HTTP requires explicit fixture/local opt-in.
  when NimAgentNoNetwork:
    fail("Scoped HTTP unavailable in offline profile")
  if not validDestination(scope.destination, allowLoopbackHttp):
    fail("Secret HTTP destination refused")
  let slot = HeaderSlot()
  broker.registerSecret(reference, scope, ttlSeconds, maxUses, source,
    proc(value: string): bool =
      if not slot.active or slot.value.len > 0 or value.len notin 1..4096: return false
      for c in value:
        if c notin {'a'..'z','A'..'Z','0'..'9','-','.','_','~','+','/','='}: return false
      slot.value = newString(value.len)
      for i in 0..<value.len: slot.value[i] = value[i]
      true)
  ScopedSecretHttp(broker: broker, reference: reference, scope: scope, slot: slot)

proc boundScope*(binding: ScopedSecretHttp): SecretScope =
  if binding == nil: fail("Missing scoped HTTP binding")
  binding.scope

proc sameBinding*(a,b: ScopedSecretHttp): bool = a == b

proc containsCredential(node: JsonNode, value: string): bool =
  if node == nil: return false
  case node.kind
  of JString: return value in node.getStr()
  of JObject:
    for key, child in node.pairs:
      if value in key or containsCredential(child,value): return true
  of JArray:
    for child in node.items:
      if containsCredential(child,value): return true
  else: discard
  false

proc postScopedJson*(binding: ScopedSecretHttp, sessionId, provider, operation,
    destination, body: string, timeoutMs = 60_000,
    registry: ProviderSendRegistry = nil, observer: AttemptObserver = nil,
    cancellation: RunCancellation = nil): Future[JsonNode] {.async.} =
  ## Caller identity comes from trusted host request state. Scope and endpoint
  ## cannot be overridden by a model. One grant use per one possible HTTP POST.
  when NimAgentNoNetwork:
    fail("Scoped HTTP unavailable in offline profile")
  cancellation.raiseIfCancelled()
  if binding == nil or binding.slot.active or timeoutMs <= 0 or
      body.len notin 1..MaxJsonBytes:
    fail("Scoped HTTP preflight refused")
  let scope = SecretScope(sessionId:sessionId, provider:provider,
    operation:operation, destination:destination)
  if scope != binding.scope: fail("Secret HTTP scope denied")
  var request: JsonNode
  try: request = parseJson(body)
  except CatchableError: fail("Scoped HTTP invalid JSON request")
  # Resolve the secret only after all cheap checks; the broker consumer is
  # pre-bound and deposits bytes into a short-lived private slot.
  var credential: string
  block:
    binding.slot.active = true
    defer:
      binding.slot.active = false
      wipe(binding.slot.value)
    let status = binding.broker.useSecret(binding.reference, scope)
    if status != surUsed: fail("Secret HTTP authorization refused: " & $status)
    credential = newString(binding.slot.value.len)
    for i in 0..<credential.len: credential[i] = binding.slot.value[i]
  defer: wipe(credential)
  cancellation.raiseIfCancelled()
  if credential in body or containsCredential(request,credential):
    fail("Credential detected in request body")
  var headers = @[("Content-Type","application/json"),("Authorization","Bearer " & credential)]
  defer: wipe(headers[1][1])
  var response: HttpCompatResponse
  try:
    let client = newHttpCompatClient(followRedirects=false)
    defer: client.close()
    # Do not let raw exchange capture see a possibly credential-echoing body.
    # Preserve the shared POST reservation and metadata observer.
    response = await client.postWithRetry(destination,body,headers=headers,
      timeoutMs=timeoutMs,maxRetries=0,sendRegistry=registry,
      sendId=newProviderSendId("scoped_secret"),attemptObserver=observer,
      captureExchange=false)
  except ProviderSendExhaustedError: raise
  except StorageError:
    raise newException(StorageError,"Scoped HTTP storage failed")
  except RunCancelledError: raise
  except CatchableError:
    fail("Scoped HTTP transport failed")
  cancellation.raiseIfCancelled()
  if not response.is2xx:
    fail("Scoped HTTP request refused: HTTP " & $response.code)
  if response.body.len notin 1..MaxJsonBytes or credential in response.body:
    fail("Scoped HTTP response refused")
  try: result = parseJson(response.body)
  except CatchableError: fail("Scoped HTTP invalid JSON response")
  if containsCredential(result,credential):
    fail("Scoped HTTP response refused")
