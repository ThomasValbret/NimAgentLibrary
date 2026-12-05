## HTTP Compatibility Layer — Resilient async HTTP + SSE Streaming
## =============================================================================
## Provides unified async HTTP GET/POST, per-request header isolation,
## configurable timeouts, exponential backoff retries, and real-time SSE stream
## parsing over std/httpclient (default) or Chronos (-d:useChronos).
##
## Optional exchange capture: `setProviderExchangeCapture` records request/response
## bodies per attemptId without changing POST counts, retries, or reservations.
## Attach a local private-exchange or usage-cost receiver via the hook (or
## `ExchangeCaptureStore` / `attachExchangeCapture` on the journal).

import ./async_compat
import ../runtime/errors
import ./provider_send_registry
import std/[strutils, monotimes, times]

export provider_send_registry

proc remainingTimeoutMs*(deadline: MonoTime, totalMs: int): int =
  ## Milliseconds left until a wall-clock total deadline. 0 means already elapsed.
  if totalMs <= 0:
    return 0
  let left = (deadline - getMonoTime()).inMilliseconds
  if left <= 0: return 0
  if left > high(int): return high(int)
  int(left)

type
  HttpCompatResponse* = object
    code*: int
    body*: string
    is2xx*: bool

  SseDataHandler* = proc(dataPayload: string): Future[void] {.closure.}

  ExchangeCaptureOutcome* = enum
    ecoSent       ## A real POST completed (any HTTP status returned)
    ecoUnknown    ## POST attempted; timeout/network left the outcome unknown
    ecoNotSent    ## Registry refused before any POST (never recorded as sent)

  ProviderExchangeCaptureHook* = proc(
    attemptId: string,
    requestBody: string,
    responseBody: string,
    httpCode: int,
    outcome: ExchangeCaptureOutcome
  ) {.closure.}

var gProviderExchangeCapture {.threadvar.}: ProviderExchangeCaptureHook
var gProviderCaptureRunId {.threadvar.}: string
var gProviderCaptureSessionId {.threadvar.}: string

proc setProviderExchangeCapture*(hook: ProviderExchangeCaptureHook) =
  ## Installs a process/thread-local hook for raw HTTP POST bodies.
  gProviderExchangeCapture = hook

proc clearProviderExchangeCapture*() =
  gProviderExchangeCapture = nil

proc setProviderCaptureRunId*(runId: string) =
  ## Optional correlation id for the active agent run (empty clears).
  gProviderCaptureRunId = runId

proc setProviderCaptureSessionId*(sessionId: string) =
  gProviderCaptureSessionId = sessionId

proc providerCaptureRunId*(): string =
  gProviderCaptureRunId

proc providerCaptureSessionId*(): string =
  gProviderCaptureSessionId

proc noteProviderExchange(
  attemptId: string,
  requestBody: string,
  responseBody: string,
  httpCode: int,
  outcome: ExchangeCaptureOutcome
) =
  ## Records only exchanges that left the wire (`ecoSent`) or whose outcome is
  ## unknown after a reservation (`ecoUnknown`). `ecoNotSent` is never presented
  ## as an emitted exchange.
  if gProviderExchangeCapture == nil:
    return
  if outcome == ecoNotSent:
    return
  try:
    gProviderExchangeCapture(attemptId, requestBody, responseBody, httpCode, outcome)
  except CatchableError:
    discard

proc isRetryableHttpCode*(code: int): bool =
  code in [408, 429, 500, 502, 503, 504]

proc extractSseDataPayloads*(buffer: var string, incomingChunk: string): seq[string] =
  ## Appends `incomingChunk` to `buffer`, extracts all complete lines,
  ## and returns payloads from `data: ...` SSE lines while keeping any
  ## incomplete trailing line in `buffer`.
  result = @[]
  buffer.add(incomingChunk)
  while true:
    let nlPos = buffer.find('\n')
    if nlPos < 0:
      break
    var line = buffer[0 ..< nlPos]
    if line.len > 0 and line[^1] == '\r':
      line.setLen(line.len - 1)
    if nlPos + 1 < buffer.len:
      buffer = buffer[(nlPos + 1) .. ^1]
    else:
      buffer = ""

    let trimmed = line.strip(leading = true, trailing = false)
    if trimmed.startsWith("data:"):
      let payload = trimmed[5 .. ^1].strip()
      if payload.len > 0:
        result.add(payload)

when defined(useChronos):
  import chronos/apps/http/httpclient

  type
    HttpCompatClient* = ref object
      session: HttpSessionRef
      defaultHeaders: seq[(string, string)]

  proc newHttpCompatClient*(defaultHeaders: seq[(string, string)] = @[], followRedirects = true): HttpCompatClient =
    if not followRedirects:
      raise newException(ValueError, "Redirect control unavailable on this transport")
    HttpCompatClient(
      session: HttpSessionRef.new(),
      defaultHeaders: defaultHeaders
    )

  proc close*(client: HttpCompatClient) =
    discard

  proc mergeChronosHeaders(baseHeaders, extraHeaders: seq[(string, string)]): seq[HttpHeaderTuple] =
    result = @[]
    for (k, v) in baseHeaders:
      result.add((k, v))
    for (k, v) in extraHeaders:
      var replaced = false
      for i in 0 ..< result.len:
        if result[i][0].toLowerAscii() == k.toLowerAscii():
          result[i] = (k, v)
          replaced = true
          break
      if not replaced:
        result.add((k, v))

  proc get*(client: HttpCompatClient, url: string,
            headers: seq[(string, string)] = @[],
            timeoutMs: int = 60_000): Future[HttpCompatResponse] {.async.} =
    let headerTuples = mergeChronosHeaders(client.defaultHeaders, headers)
    let requestRes = HttpClientRequestRef.get(client.session, url, headers = headerTuples)
    if requestRes.isErr:
      raiseNetworkError("Invalid HTTP GET request for URL: " & url)
    let request = requestRes.get()
    let response = await request.send()
    let bodyBytes = await response.getBodyBytes()
    let bodyStr = cast[string](bodyBytes)
    let code = response.status
    return HttpCompatResponse(code: code, body: bodyStr, is2xx: code >= 200 and code < 300)

  proc post*(client: HttpCompatClient, url: string, body: string,
             headers: seq[(string, string)] = @[],
             timeoutMs: int = 60_000): Future[HttpCompatResponse] {.async.} =
    let headerTuples = mergeChronosHeaders(client.defaultHeaders, headers)
    let bodyBytes = cast[seq[byte]](body)
    let requestRes = HttpClientRequestRef.post(client.session, url, headers = headerTuples, body = bodyBytes)
    if requestRes.isErr:
      raiseNetworkError("Invalid HTTP POST request for URL: " & url)
    let request = requestRes.get()
    let response = await request.send()
    let respBodyBytes = await response.getBodyBytes()
    let respBodyStr = cast[string](respBodyBytes)
    let code = response.status
    return HttpCompatResponse(code: code, body: respBodyStr, is2xx: code >= 200 and code < 300)

  proc receiveSse(client: HttpCompatClient, url: string, body: string,
                      onData: SseDataHandler,
                      headers: seq[(string, string)] = @[],
                      timeoutMs: int = 60_000,
                      sendRegistry: ProviderSendRegistry = nil,
                      sendId: string = "", cancellation: RunCancellation = nil,
                      captureExchange = true, maxResponseBytes = 0): Future[HttpCompatResponse] {.async.} =
    ## Chronos path: reservation is enforced before POST. Fragment delivery is
    ## buffered after the full response (not incremental on the wire).
    ## `timeoutMs` is accepted for API parity with the standard backend but is
    ## not consumed by Chronos `send`/`getBodyBytes` — there is no wall-clock
    ## deadline for the Chronos POST or buffered SSE body in this backend.
    let attemptId = sendId
    cancellation.raiseIfCancelled()
    try:
      let resp = await client.post(url, body, headers, timeoutMs)
      if maxResponseBytes > 0 and resp.body.len > maxResponseBytes:
        raiseNetworkError("SSE response exceeds configured limit")
      if captureExchange: noteProviderExchange(attemptId, body, resp.body, resp.code, ecoSent)
      if resp.is2xx:
        var buf = ""
        for payload in extractSseDataPayloads(buf, resp.body & "\n"):
          if payload == "[DONE]":
            break
          cancellation.raiseIfCancelled()
          await onData(payload)
      return resp
    except ProviderSendExhaustedError:
      raise
    except CatchableError as e:
      if captureExchange: noteProviderExchange(attemptId, body, "", 0, ecoUnknown)
      raise e

else:
  import std/[httpclient, httpcore, asyncfutures]

  type
    HttpCompatClient* = ref object
      client: AsyncHttpClient
      maxRedirects: int
      defaultHeaders: seq[(string, string)]

  proc newHttpCompatClient*(defaultHeaders: seq[(string, string)] = @[], followRedirects = true): HttpCompatClient =
    let redirects = if followRedirects: 5 else: 0
    HttpCompatClient(
      client: newAsyncHttpClient(maxRedirects = redirects), maxRedirects: redirects,
      defaultHeaders: defaultHeaders
    )

  proc close*(client: HttpCompatClient) =
    if client != nil and client.client != nil:
      client.client.close()

  proc transportForPosts(client: HttpCompatClient, registry: ProviderSendRegistry): HttpCompatClient =
    # A redirect inside std/httpclient would send again below the reservation layer.
    if registry != nil and client.maxRedirects > 0:
      return newHttpCompatClient(client.defaultHeaders, followRedirects = false)
    client

  proc resetConnection(client: HttpCompatClient) =
    client.client.close()
    client.client = newAsyncHttpClient(maxRedirects = client.maxRedirects)

  proc buildMergedHttpHeaders(baseHeaders, extraHeaders: seq[(string, string)]): HttpHeaders =
    ## Builds a fresh per-request HttpHeaders table without mutating shared client state.
    result = newHttpHeaders()
    for (k, v) in baseHeaders:
      result[k] = v
    for (k, v) in extraHeaders:
      result[k] = v

  proc doRawGet(httpClient: AsyncHttpClient, url: string, reqHeaders: HttpHeaders): Future[HttpCompatResponse] {.async.} =
    let response = await httpClient.request(url, httpMethod = HttpGet, headers = reqHeaders)
    let responseBody = await response.body
    return HttpCompatResponse(
      code: int(response.code),
      body: responseBody,
      is2xx: response.code.is2xx
    )

  proc doRawPost(httpClient: AsyncHttpClient, url: string, body: string, reqHeaders: HttpHeaders): Future[HttpCompatResponse] {.async.} =
    let response = await httpClient.request(url, httpMethod = HttpPost, body = body, headers = reqHeaders)
    let responseBody = await response.body
    return HttpCompatResponse(
      code: int(response.code),
      body: responseBody,
      is2xx: response.code.is2xx
    )

  proc get*(client: HttpCompatClient, url: string,
            headers: seq[(string, string)] = @[],
            timeoutMs: int = 60_000): Future[HttpCompatResponse] {.async.} =
    let reqHeaders = buildMergedHttpHeaders(client.defaultHeaders, headers)
    let fut = doRawGet(client.client, url, reqHeaders)
    if timeoutMs > 0:
      let completed = await withTimeout(fut, timeoutMs)
      if not completed:
        client.resetConnection()
        raiseNetworkError("HTTP GET timed out after " & $timeoutMs & "ms: " & url)
    return await fut

  proc post*(client: HttpCompatClient, url: string, body: string,
             headers: seq[(string, string)] = @[],
             timeoutMs: int = 60_000): Future[HttpCompatResponse] {.async.} =
    let reqHeaders = buildMergedHttpHeaders(client.defaultHeaders, headers)
    let fut = doRawPost(client.client, url, body, reqHeaders)
    if timeoutMs > 0:
      let completed = await withTimeout(fut, timeoutMs)
      if not completed:
        client.resetConnection()
        raiseNetworkError("HTTP POST timed out after " & $timeoutMs & "ms: " & url)
    return await fut

  proc receiveSse(client: HttpCompatClient, url: string, body: string,
                      onData: SseDataHandler,
                      headers: seq[(string, string)] = @[],
                      timeoutMs: int = 60_000,
                      sendRegistry: ProviderSendRegistry = nil,
                      sendId: string = "", cancellation: RunCancellation = nil,
                      captureExchange = true, maxResponseBytes = 0): Future[HttpCompatResponse] {.async.} =
    ## Sends an HTTP POST and reads Server-Sent Events (`data: ...`) incrementally.
    ## `timeoutMs` is the total wall-clock budget for connect + body (including error
    ## bodies). Each read also uses the remaining budget as an inactivity ceiling.
    ## Reserves the POST before connect.
    let attemptId = sendId
    let transport = client.transportForPosts(sendRegistry)
    defer:
      if transport != client: transport.close()
    var sseHeaders = headers
    sseHeaders.add(("Accept", "text/event-stream"))
    let reqHeaders = buildMergedHttpHeaders(transport.defaultHeaders, sseHeaders)
    let deadline = if timeoutMs > 0: getMonoTime() + initDuration(milliseconds = timeoutMs)
                   else: MonoTime()
    proc ready[T](pending: Future[T]): Future[bool] {.async.} =
      if cancellation == nil:
        if timeoutMs <= 0: return true
        return await withTimeout(pending, remainingTimeoutMs(deadline, timeoutMs))
      while not pending.finished:
        if cancellation.cancellationRequested():
          transport.resetConnection()
          cancellation.raiseIfCancelled()
        let left = remainingTimeoutMs(deadline, timeoutMs)
        if timeoutMs > 0 and left == 0: return false
        await sleepAsync(if timeoutMs > 0: min(20, left) else: 20)
      cancellation.raiseIfCancelled()
      return true
    try:
      let reqFut = transport.client.request(url, httpMethod = HttpPost, body = body, headers = reqHeaders)
      if not await ready(reqFut):
        transport.resetConnection()
        raiseNetworkError("SSE stream connection timed out after " & $timeoutMs & "ms: " & url)
      let response = await reqFut
      let statusCode = int(response.code)
      if not response.code.is2xx:
        let errFut = response.body
        if not await ready(errFut):
          transport.resetConnection()
          raiseNetworkError("SSE error body timed out after " & $timeoutMs & "ms: " & url)
        let errBody = await errFut
        if captureExchange: noteProviderExchange(attemptId, body, errBody, statusCode, ecoSent)
        return HttpCompatResponse(code: statusCode, body: errBody, is2xx: false)

      var lineBuffer = ""
      var fullRawBody = ""
      while true:
        if timeoutMs > 0 and remainingTimeoutMs(deadline, timeoutMs) <= 0:
          transport.resetConnection()
          raiseNetworkError("SSE stream total timed out after " & $timeoutMs & "ms: " & url)
        let readFut = response.bodyStream.read()
        if not await ready(readFut):
          transport.resetConnection()
          raiseNetworkError("SSE stream read timed out after " & $timeoutMs & "ms: " & url)
        let (hasData, chunk) = await readFut
        if not hasData:
          break
        if maxResponseBytes > 0 and chunk.len > maxResponseBytes - fullRawBody.len:
          transport.resetConnection()
          raiseNetworkError("SSE response exceeds configured limit")
        fullRawBody.add(chunk)
        let payloads = extractSseDataPayloads(lineBuffer, chunk)
        for payload in payloads:
          if payload == "[DONE]":
            if captureExchange: noteProviderExchange(attemptId, body, fullRawBody, statusCode, ecoSent)
            return HttpCompatResponse(code: statusCode, body: fullRawBody, is2xx: true)
          if onData != nil:
            await onData(payload)

      if lineBuffer.strip().len > 0:
        let trailing = extractSseDataPayloads(lineBuffer, "\n")
        for payload in trailing:
          if payload != "[DONE]" and onData != nil:
            await onData(payload)

      if captureExchange: noteProviderExchange(attemptId, body, fullRawBody, statusCode, ecoSent)
      return HttpCompatResponse(code: statusCode, body: fullRawBody, is2xx: true)
    except ProviderSendExhaustedError:
      raise
    except CatchableError as e:
      if captureExchange: noteProviderExchange(attemptId, body, "", 0, ecoUnknown)
      raise e

# =============================================================================
# JSON & Retry Helpers
# =============================================================================

proc newJsonHeaders*(): seq[(string, string)] =
  @[("Content-Type", "application/json")]

proc postJson*(
  client: HttpCompatClient,
  url: string,
  jsonBody: string,
  extraHeaders: seq[(string, string)] = newJsonHeaders(),
  timeoutMs: int = 60_000
): Future[HttpCompatResponse] {.async.} =
  return await client.post(url, jsonBody, extraHeaders, timeoutMs)

proc reserveObserved(registry: ProviderSendRegistry, id, receiptId: string, retry: int,
                     observer: AttemptObserver): string =
  try:
    result = reserveSsePost(registry, id)
  except ProviderSendExhaustedError as err:
    if observer != nil: observer(receiptId, err.sendId, retry, apNotSent, 0)
    raise
  if registry != nil and observer != nil: observer(receiptId, result, retry, apReserved, 0)

proc postSseStream*(client: HttpCompatClient, url, body: string, onData: SseDataHandler,
                    headers: seq[(string, string)] = @[], timeoutMs = 60_000,
                    sendRegistry: ProviderSendRegistry = nil, sendId = "",
                    attemptObserver: AttemptObserver = nil, cancellation: RunCancellation = nil,
                    captureExchange = true, maxResponseBytes = 0): Future[HttpCompatResponse] {.async.} =
  let receiptId = if attemptObserver == nil: "" else: newProviderSendId("receipt")
  cancellation.raiseIfCancelled()
  let id = reserveObserved(sendRegistry, sendId, receiptId, 0, attemptObserver)
  try:
    result = await client.receiveSse(url, body, onData, headers, timeoutMs, sendRegistry, id, cancellation,
      captureExchange, maxResponseBytes)
  except CatchableError:
    if attemptObserver != nil: attemptObserver(receiptId, id, 0, apIndeterminate, 0)
    raise
  if attemptObserver != nil: attemptObserver(receiptId, id, 0, apResponse, result.code)

proc postWithRetry*(
  client: HttpCompatClient,
  url: string,
  body: string,
  headers: seq[(string, string)] = newJsonHeaders(),
  timeoutMs: int = 60_000,
  maxRetries: int = 2,
  baseBackoffMs: int = 500,
  sendRegistry: ProviderSendRegistry = nil,
  sendId: string = "",
  attemptObserver: AttemptObserver = nil,
  captureExchange = true
): Future[HttpCompatResponse] {.async.} =
  ## Executes an HTTP POST with exponential backoff on network errors and 429/5xx codes.
  ## When `sendRegistry` is set, every real POST consumes a durable reservation:
  ## attempt 0 uses `sendId`; subsequent retries use `sendId#rN` and stop without
  ## posting when the shared ceiling is exhausted (reservation from prior attempts kept).
  when defined(useChronos):
    let transport = client
  else:
    let transport = client.transportForPosts(sendRegistry)
    defer:
      if transport != client: transport.close()
  let attempts = max(1, maxRetries + 1)
  var lastException: ref CatchableError = nil
  var lastResp: HttpCompatResponse
  var haveResp = false
  let baseId = if sendId.len > 0: sendId else: (if sendRegistry != nil: newProviderSendId() else: "")

  for attempt in 0 ..< attempts:
    let id = if attempt == 0 or baseId.len == 0: baseId else: baseId & "#r" & $attempt
    let receiptId = if attemptObserver == nil: "" else: newProviderSendId("receipt")
    let attemptId = reserveObserved(sendRegistry, id, receiptId, attempt, attemptObserver)
    var received = false
    try:
      lastResp = await transport.post(url, body, headers, timeoutMs)
      received = true
      haveResp = true
    except ProviderSendExhaustedError:
      raise
    except CatchableError as e:
      if captureExchange: noteProviderExchange(attemptId, body, "", 0, ecoUnknown)
      if attemptObserver != nil: attemptObserver(receiptId, attemptId, attempt, apIndeterminate, 0)
      lastException = e
      if attempt == attempts - 1: raise e
    if received:
      if captureExchange: noteProviderExchange(attemptId, body, lastResp.body, lastResp.code, ecoSent)
      if attemptObserver != nil: attemptObserver(receiptId, attemptId, attempt, apResponse, lastResp.code)
      if lastResp.is2xx or not isRetryableHttpCode(lastResp.code) or attempt == attempts - 1:
        return lastResp

    let delayMs = baseBackoffMs * (1 shl attempt)
    await sleepAsync(delayMs)

  if lastException != nil:
    raise lastException
  if haveResp:
    return lastResp
  raiseNetworkError("HTTP POST failed after " & $attempts & " attempts: " & url)

proc getWithRetry*(
  client: HttpCompatClient,
  url: string,
  headers: seq[(string, string)] = @[],
  timeoutMs: int = 60_000,
  maxRetries: int = 2,
  baseBackoffMs: int = 500
): Future[HttpCompatResponse] {.async.} =
  ## Executes an HTTP GET with exponential backoff on network errors and 429/5xx codes.
  let attempts = max(1, maxRetries + 1)
  var lastException: ref CatchableError = nil

  for attempt in 0 ..< attempts:
    try:
      let resp = await client.get(url, headers, timeoutMs)
      if resp.is2xx or not isRetryableHttpCode(resp.code) or attempt == attempts - 1:
        return resp
    except CatchableError as e:
      lastException = e
      if attempt == attempts - 1:
        raise e

    let delayMs = baseBackoffMs * (1 shl attempt)
    await sleepAsync(delayMs)

  if lastException != nil:
    raise lastException
  raiseNetworkError("HTTP GET failed after " & $attempts & " attempts: " & url)
