## nimagent - Standalone HTTP Control-Tower Sink for `ExecutionJournal`
## ====================================================================
## Opt-in module (`import nimagent/runtime/journal_http`).
## NOT imported by `nimagent/runtime/journal` or `nimagent` by default, so agents
## that do not import this module never instantiate or link an HTTP telemetry client.
##
## Serializes events via `eventToDiagnosticJson` (default `demMetadata`) and
## checkpoints via `checkpointToJson` (zero duplicated serializers).

import std/[httpclient, json, net, strutils]
import ./errors
import ./journal

export journal

type
  HttpJournalTransport* = proc(
    url: string,
    headers: seq[(string, string)],
    body: string,
    timeoutMs: int
  ): tuple[code: int, body: string] {.closure.}

  HttpJournalSink* = ref object of JournalSink
    endpointUrl*: string
    headers*: seq[(string, string)]
    batchSize*: int
    timeoutMs*: int
    includeCheckpoints*: bool
    transport*: HttpJournalTransport
    buffer*: seq[JsonNode]
    sentBatches*: int
    sentRecords*: int
    closed*: bool

proc defaultHttpJournalTransport(
  url: string,
  headers: seq[(string, string)],
  body: string,
  timeoutMs: int
): tuple[code: int, body: string] =
  when defined(ssl):
    var sslCtx: SslContext = nil
    if url.toLowerAscii().startsWith("https://"):
      sslCtx = newContext()
    defer:
      if sslCtx != nil:
        sslCtx.destroyContext()
    let client = newHttpClient(timeout = max(100, timeoutMs), sslContext = sslCtx)
  else:
    let client = newHttpClient(timeout = max(100, timeoutMs))
  defer: client.close()
  var httpHeaders = newHttpHeaders()
  for (k, v) in headers:
    httpHeaders[k] = v
  let resp = client.request(url, httpMethod = HttpPost, body = body, headers = httpHeaders)
  return (int(resp.code), resp.body)

proc newHttpJournalSink*(
  endpointUrl: string,
  bearerToken: string = "",
  headers: seq[(string, string)] = @[],
  batchSize: int = 1,
  timeoutMs: int = 5_000,
  includeCheckpoints: bool = true,
  mode: JournalSinkMode = jsmBestEffort,
  minKindFilter: set[JournalEventKind] = {},
  transport: HttpJournalTransport = nil,
  exportMode: DiagnosticExportMode = demMetadata
): HttpJournalSink =
  let trimmedUrl = endpointUrl.strip()
  if trimmedUrl.len == 0:
    raise newException(StorageError, "HttpJournalSink requires a non-empty endpointUrl.")

  var finalHeaders: seq[(string, string)] = @[("Content-Type", "application/json")]
  if bearerToken.strip().len > 0:
    finalHeaders.add(("Authorization", "Bearer " & bearerToken.strip()))
  for (k, v) in headers:
    var replaced = false
    for i in 0 ..< finalHeaders.len:
      if finalHeaders[i][0].toLowerAscii() == k.toLowerAscii():
        finalHeaders[i] = (k, v)
        replaced = true
        break
    if not replaced:
      finalHeaders.add((k, v))

  HttpJournalSink(
    name: "http",
    mode: mode,
    enabled: true,
    minKindFilter: minKindFilter,
    exportMode: exportMode,
    endpointUrl: trimmedUrl,
    headers: finalHeaders,
    batchSize: max(1, batchSize),
    timeoutMs: max(100, timeoutMs),
    includeCheckpoints: includeCheckpoints,
    transport: (if transport != nil: transport else: defaultHttpJournalTransport),
    buffer: @[],
    sentBatches: 0,
    sentRecords: 0,
    closed: false
  )

proc flushBufferNow(sink: HttpJournalSink) =
  if sink == nil or sink.buffer.len == 0:
    return
  var arr = newJArray()
  for item in sink.buffer:
    arr.add(item)
  let count = sink.buffer.len
  let envelope = %*{
    "schemaVersion": JournalSchemaVersion,
    "count": count,
    "records": arr
  }
  let payload = $envelope
  try:
    let (code, respBody) = sink.transport(sink.endpointUrl, sink.headers, payload, sink.timeoutMs)
    if code < 200 or code >= 300:
      raise newException(
        StorageError,
        "HttpJournalSink POST to '" & sink.endpointUrl & "' returned HTTP " & $code &
        (if respBody.len > 0: ": " & respBody else: "")
      )
    sink.buffer.setLen(0)
    inc sink.sentBatches
    sink.sentRecords += count
  except StorageError:
    if sink.mode == jsmBestEffort:
      sink.buffer.setLen(0)
    else:
      raise
  except CatchableError as e:
    if sink.mode == jsmBestEffort:
      sink.buffer.setLen(0)
    else:
      raise newException(
        StorageError,
        "HttpJournalSink transport error for '" & sink.endpointUrl & "': " & e.msg
      )

method writeEvent*(sink: HttpJournalSink, ev: JournalEvent) =
  if sink == nil or not sink.enabled or sink.closed:
    return
  sink.buffer.add(%*{
    "recordType": "event",
    "event": eventToDiagnosticJson(ev, sink.exportMode)
  })
  let isTerminalRunEvent = ev.kind in {jekRunCompleted, jekRunFailed, jekTaskSuspended}
  if sink.buffer.len >= sink.batchSize or isTerminalRunEvent:
    sink.flushBufferNow()

method writeCheckpoint*(sink: HttpJournalSink, cp: RunCheckpoint) =
  if sink == nil or not sink.enabled or sink.closed or not sink.includeCheckpoints:
    return
  sink.buffer.add(%*{
    "recordType": "checkpoint",
    "checkpoint": checkpointToJson(cp)
  })
  if sink.buffer.len >= sink.batchSize:
    sink.flushBufferNow()

method flush*(sink: HttpJournalSink) =
  if sink == nil or sink.closed:
    return
  sink.flushBufferNow()

method close*(sink: HttpJournalSink) =
  if sink == nil or sink.closed:
    return
  try:
    sink.flushBufferNow()
  finally:
    sink.closed = true
    sink.enabled = false
