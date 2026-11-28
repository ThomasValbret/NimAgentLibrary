## Durable provider HTTP POST reservation registry.
## ================================================
## Caps *real* HTTP POSTs (not `generate` calls, not retries of an unreserved
## attempt). A reservation is keyed by `sendId`:
## - first reserve under the ceiling → may POST once for that id
## - same id after reopen / timeout → 0 new POSTs (`psrAlreadyReserved`)
## - new id when ceiling reached → `psrExhausted`
## Concurrent callers sharing one registry serialize on a lock.

import std/[locks, tables, strutils, json, sysrand]

type
  AttemptPhase* = enum
    apReserved, apNotSent, apResponse, apIndeterminate
  AttemptObserver* = proc(receiptId, reservationId: string, retry: int,
    phase: AttemptPhase, httpCode: int) {.closure.}

  ProviderSendReserveResult* = enum
    psrReservedNew       ## New slot taken; caller may perform exactly one POST for this id
    psrAlreadyReserved   ## Id already reserved (reopen / retry of same logical send) — 0 new POST
    psrExhausted         ## Ceiling reached for a fresh id

  ProviderSendRegistry* = ref object
    maxPosts*: int                 ## 0 = unlimited
    reservedIds: seq[string]       ## Insertion order for durable export
    reservedSet: Table[string, bool]
    persist*: proc(snapshot: JsonNode) {.closure.} ## Must succeed before a POST is allowed
    parent*: ProviderSendRegistry ## Optional explicit provider-wide ceiling
    lock: Lock

  ProviderSendExhaustedError* = object of CatchableError
    sendId*: string

proc newProviderSendRegistry*(maxPosts: int = 0): ProviderSendRegistry =
  if maxPosts < 0:
    raise newException(ValueError, "maxPosts must be >= 0; 0 means unlimited.")
  result = ProviderSendRegistry(
    maxPosts: maxPosts,
    reservedIds: @[],
    reservedSet: initTable[string, bool]()
  )
  initLock(result.lock)

proc reservedCount*(reg: ProviderSendRegistry): int =
  if reg == nil: return 0
  withLock reg.lock:
    result = reg.reservedIds.len

proc hasReservation*(reg: ProviderSendRegistry, sendId: string): bool =
  if reg == nil or sendId.len == 0: return false
  withLock reg.lock:
    result = reg.reservedSet.hasKey(sendId)

proc tryReservePost*(reg: ProviderSendRegistry, sendId: string): ProviderSendReserveResult =
  ## Atomically reserve a POST slot for `sendId`.
  if reg == nil:
    return psrReservedNew
  let id = sendId.strip()
  if id.len == 0:
    raise newException(ValueError, "Provider send id must be non-empty")
  withLock reg.lock:
    if reg.reservedSet.hasKey(id):
      return psrAlreadyReserved
    if reg.maxPosts > 0 and reg.reservedIds.len >= reg.maxPosts:
      return psrExhausted
    if reg.parent != nil and tryReservePost(reg.parent, id) != psrReservedNew:
      return psrExhausted
    reg.reservedSet[id] = true
    reg.reservedIds.add(id)
    if reg.persist != nil:
      reg.persist(%*{"maxPosts": reg.maxPosts, "reservedIds": reg.reservedIds})
    return psrReservedNew

proc tryReservePosts*(reg: ProviderSendRegistry, sendIds: openArray[string]): ProviderSendReserveResult =
  ## Reserve one indivisible batch before launching child work. Capacity or an
  ## existing id refuses the whole batch. Uncertain persistence never frees ids.
  var ids: seq[string] = @[]
  var unique = initTable[string, bool]()
  for raw in sendIds:
    let id = raw.strip()
    if id.len == 0 or unique.hasKey(id):
      raise newException(ValueError, "Batch reservation ids must be non-empty and unique")
    unique[id] = true
    ids.add(id)
  if reg == nil or ids.len == 0: return psrReservedNew
  withLock reg.lock:
    for id in ids:
      if reg.reservedSet.hasKey(id): return psrAlreadyReserved
    if reg.maxPosts > 0 and ids.len > reg.maxPosts - reg.reservedIds.len:
      return psrExhausted
    if reg.parent != nil and reg.parent.tryReservePosts(ids) != psrReservedNew:
      return psrExhausted
    for id in ids:
      reg.reservedSet[id] = true
      reg.reservedIds.add(id)
    if reg.persist != nil:
      reg.persist(%*{"maxPosts": reg.maxPosts, "reservedIds": reg.reservedIds})
    return psrReservedNew

proc toJson*(reg: ProviderSendRegistry): JsonNode =
  if reg == nil:
    return newJNull()
  withLock reg.lock:
    result = %*{
      "maxPosts": reg.maxPosts,
      "reservedIds": reg.reservedIds
    }

proc loadProviderSendRegistry*(node: JsonNode): ProviderSendRegistry =
  ## Reopens a registry from durable JSON. Existing ids authorize 0 new POSTs.
  if node == nil or node.kind != JObject:
    return newProviderSendRegistry()
  let maxPosts = node{"maxPosts"}.getInt(0)
  result = newProviderSendRegistry(maxPosts)
  if node.hasKey("reservedIds") and node["reservedIds"].kind == JArray:
    for item in node["reservedIds"]:
      let id = item.getStr("").strip()
      if id.len == 0: continue
      if not result.reservedSet.hasKey(id):
        result.reservedSet[id] = true
        result.reservedIds.add(id)

proc newProviderSendId*(prefix: string = "psend"): string =
  ## Random 128-bit id; fresh processes cannot collide with recovered reservations.
  let bytes = urandom(16)
  result = prefix & "_"
  for b in bytes:
    result.add(toHex(b, 2))

proc raiseIfNotReservable*(reg: ProviderSendRegistry, sendId: string) =
  ## Reserves or raises. `psrAlreadyReserved` raises exhausted-style so callers
  ## do not issue a duplicate POST for a reopened id.
  let r = tryReservePost(reg, sendId)
  case r
  of psrReservedNew:
    discard
  of psrAlreadyReserved:
    var err = newException(ProviderSendExhaustedError,
      "Provider send id '" & sendId & "' already reserved; 0 new POST allowed.")
    err.sendId = sendId
    raise err
  of psrExhausted:
    var err = newException(ProviderSendExhaustedError,
      "Provider send registry exhausted (maxPosts=" & $reg.maxPosts & ").")
    err.sendId = sendId
    raise err

proc reserveSsePost*(reg: ProviderSendRegistry, sendId: string): string =
  ## Reserves one SSE POST before any bytes leave the process. Returns the id used.
  ## A nil registry leaves streaming uncapped (same contract as JSON `postWithRetry`).
  if reg == nil:
    return sendId
  let id = if sendId.strip().len > 0: sendId.strip() else: newProviderSendId("sse")
  raiseIfNotReservable(reg, id)
  id
