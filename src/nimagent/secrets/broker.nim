## Optional host-only credential broker. No Agent, model, UI or storage imports.
## The host owns the callbacks and serializes access on one execution owner.
import std/[tables, strutils, monotimes, times]

type
  SecretRef* = distinct string
  SecretScope* = object
    sessionId*, provider*, operation*, destination*: string
  SecretUseResult* = enum
    surUsed, surUnavailable, surScopeDenied, surExpired, surExhausted,
    surSourceFailed, surConsumerFailed
  SecretSource* = proc(): string {.closure.}
  SecretConsumer* = proc(value: string): bool {.closure.}
  SecretClock* = proc(): MonoTime {.closure.}
  SecretGrant = object
    scope: SecretScope
    generation: uint64
    expires: MonoTime
    remaining: int
    source: SecretSource
    consumer: SecretConsumer
  SecretBroker* = ref object
    grants: Table[string, SecretGrant]
    generation: uint64
    clock: SecretClock

proc validReference(value: string): bool =
  if not value.startsWith("secret://") or value.len notin 10..137: return false
  for c in value[9..^1]:
    if c notin {'a'..'z', 'A'..'Z', '0'..'9', '/', '-', '_', '.'}: return false
  true

proc secretRef*(value: string): SecretRef =
  ## Symbolic name, not a bearer token. Knowing it grants no authority.
  if not validReference(value): raise newException(ValueError, "Invalid secret reference")
  SecretRef(value)

proc referenceText*(reference: SecretRef): string = string(reference)

proc validScope(scope: SecretScope): bool =
  for field in [scope.sessionId, scope.provider, scope.operation, scope.destination]:
    if field.len notin 1..2048: return false
    for c in field:
      if ord(c) < 33 or ord(c) == 127: return false
  true

proc newSecretBroker*(clock: SecretClock = nil): SecretBroker =
  result = SecretBroker(grants: initTable[string, SecretGrant](), clock: clock)
  if result.clock == nil:
    result.clock = proc(): MonoTime = getMonoTime()

proc registerSecret*(broker: SecretBroker, reference: SecretRef, scope: SecretScope,
    ttlSeconds, maxUses: int, source: SecretSource, consumer: SecretConsumer) =
  ## Host-only registration. Destination is the exact canonical identity of the
  ## already-bound adapter, not an arbitrary URL supplied by a model.
  if broker == nil or not validReference(string(reference)) or not validScope(scope) or
      ttlSeconds notin 1..86400 or maxUses <= 0 or source == nil or consumer == nil:
    raise newException(ValueError, "Invalid secret grant")
  let key = string(reference)
  if broker.grants.hasKey(key):
    raise newException(ValueError, "Secret grant already exists; revoke first")
  if broker.generation == high(uint64):
    raise newException(ValueError, "Secret grant generation exhausted")
  inc broker.generation
  broker.grants[key] = SecretGrant(scope: scope, generation: broker.generation,
    expires: broker.clock() + initDuration(seconds = ttlSeconds),
    remaining: maxUses, source: source, consumer: consumer)

proc revokeSecret*(broker: SecretBroker, reference: SecretRef) =
  if broker != nil: broker.grants.del(string(reference))

proc useSecret*(broker: SecretBroker, reference: SecretRef,
    scope: SecretScope): SecretUseResult =
  ## Trusted outbound use site only. Never register as an LLM tool.
  ## Reserve before callbacks, including on failure; no automatic retry.
  ## No callback can return plaintext through this API.
  let key = string(reference)
  if broker == nil or not validReference(key) or not broker.grants.hasKey(key):
    return surUnavailable
  let grant = broker.grants[key]
  if not validScope(scope) or scope != grant.scope: return surScopeDenied
  if broker.clock() >= grant.expires: return surExpired
  if grant.remaining <= 0: return surExhausted
  broker.grants[key].remaining = grant.remaining - 1
  var value: string
  defer:
    # Best effort for this local buffer only; no claim about GC, callback,
    # transport, OS or compiler copies.
    for i in 0..<value.len: value[i] = '\0'
    value.setLen(0)
  try:
    value = grant.source()
  except CatchableError:
    return surSourceFailed
  if value.len == 0: return surSourceFailed
  # The source is host code but may re-enter the broker or take time.
  # Revalidate before handing the value to the bound consumer.
  if not broker.grants.hasKey(key): return surUnavailable
  if broker.grants[key].generation != grant.generation: return surScopeDenied
  if broker.clock() >= grant.expires: return surExpired
  try:
    if grant.consumer(value): return surUsed
  except CatchableError:
    discard # Never propagate adapter exception text.
  surConsumerFailed
