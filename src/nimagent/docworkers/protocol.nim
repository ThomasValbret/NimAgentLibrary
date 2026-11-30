## Framed NDJSON stdin/stdout protocol for documentary mini-executables.
## Diagnostics stay on stderr. Control vocabulary mirrors DelegationControl
## semantics (request ≠ confirmed stop) without importing the LLM delegation stack.
import std/[json, unicode]

const
  DocWorkerProtocolVersion* = 1
  DocWorkerMaxIdBytes* = 64
  DefaultMaxMessageBytes* = 65_536
  DefaultMaxStderrBytes* = 16_384
  DefaultMaxDocBytes* = 32_768
  DefaultMaxOutBytes* = 8_192

type
  DocWorkerControl* = enum
    ## Parallel to DelegationControl for process children.
    dwcRunning,
    dwcCancellationRequested,
    dwcStoppedConfirmed,
    dwcIndeterminate

  DocWorkerLimits* = object
    maxMessageBytes*: int
    maxStderrBytes*: int
    maxDocBytes*: int
    maxOutBytes*: int
    requestTimeoutMs*: int
    stopTimeoutMs*: int

  DocJobRequest* = object
    id*: string
    doc*: string
    maxOutBytes*: int

  DocJobResult* = object
    id*: string
    status*: string ## "ok" | "cancelled" | "error"
    code*: string
    text*: string
    message*: string
    truncated*: bool

  DocWorkerProtocolError* = object of CatchableError
    code*: string

proc defaultDocWorkerLimits*(): DocWorkerLimits =
  DocWorkerLimits(
    maxMessageBytes: DefaultMaxMessageBytes,
    maxStderrBytes: DefaultMaxStderrBytes,
    maxDocBytes: DefaultMaxDocBytes,
    maxOutBytes: DefaultMaxOutBytes,
    requestTimeoutMs: 5_000,
    stopTimeoutMs: 1_500)

proc protocolError(code, message: string): ref DocWorkerProtocolError =
  result = newException(DocWorkerProtocolError, message)
  result.code = code

proc isKind(value: JsonNode, expected: JsonNodeKind): bool =
  value != nil and value.kind == expected

proc validId*(value: string): bool =
  if value.len < 1 or value.len > DocWorkerMaxIdBytes: return false
  for ch in value:
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}: return false
  true

proc boundUtf8*(text: string, maxBytes: int): tuple[text: string, truncated: bool] =
  if maxBytes <= 0:
    return ("", text.len > 0)
  if text.len <= maxBytes:
    return (text, false)
  var stop = maxBytes
  while stop > 0 and (ord(text[stop]) and 0xC0) == 0x80: dec stop
  (text[0..<stop], true)

proc encodeReady*(role: string): string =
  $(%*{"v": DocWorkerProtocolVersion, "kind": "ready", "role": role}) & "\n"

proc encodeJob*(job: DocJobRequest): string =
  $(%*{"v": DocWorkerProtocolVersion, "kind": "job", "id": job.id,
    "doc": job.doc, "maxOutBytes": job.maxOutBytes}) & "\n"

proc encodeCancel*(id: string): string =
  $(%*{"v": DocWorkerProtocolVersion, "kind": "cancel", "id": id}) & "\n"

proc encodeShutdown*(): string =
  $(%*{"v": DocWorkerProtocolVersion, "kind": "shutdown"}) & "\n"

proc encodeResult*(res: DocJobResult): string =
  $(%*{"v": DocWorkerProtocolVersion, "kind": "result", "id": res.id,
    "status": res.status, "code": res.code, "text": res.text,
    "message": res.message, "truncated": res.truncated}) & "\n"

proc encodeError*(id, code, message: string): string =
  $(%*{"v": DocWorkerProtocolVersion, "kind": "error", "id": id,
    "code": code, "message": message}) & "\n"

proc parseEnvelope*(raw: string, limits: DocWorkerLimits): JsonNode =
  if raw.len == 0:
    raise protocolError("empty_message", "Empty protocol line")
  if raw.len > limits.maxMessageBytes:
    raise protocolError("message_limit", "Protocol line exceeds maxMessageBytes")
  if validateUtf8(raw) >= 0:
    raise protocolError("invalid_utf8", "Protocol line is not valid UTF-8")
  try:
    result = parseJson(raw)
  except CatchableError:
    raise protocolError("malformed_json", "Protocol line is not JSON")
  if result.kind != JObject or result{"v"}.getInt(-1) != DocWorkerProtocolVersion:
    raise protocolError("bad_version", "Expected protocol version " & $DocWorkerProtocolVersion)
  if not result{"kind"}.isKind(JString):
    raise protocolError("missing_kind", "Protocol message requires kind")

proc parseJob*(node: JsonNode, limits: DocWorkerLimits): DocJobRequest =
  if node{"kind"}.getStr() != "job":
    raise protocolError("not_job", "Expected kind=job")
  let id = node{"id"}.getStr()
  if not validId(id):
    raise protocolError("bad_id", "Job id must be 1..64 letters, digits, _ or -")
  if not node{"doc"}.isKind(JString):
    raise protocolError("bad_doc", "Job requires a string doc")
  let doc = node["doc"].getStr()
  if doc.len > limits.maxDocBytes:
    raise protocolError("doc_limit", "Document exceeds maxDocBytes")
  if validateUtf8(doc) >= 0:
    raise protocolError("invalid_doc_utf8", "Document is not valid UTF-8")
  var maxOut = node{"maxOutBytes"}.getInt(limits.maxOutBytes)
  if maxOut <= 0 or maxOut > limits.maxOutBytes:
    maxOut = limits.maxOutBytes
  DocJobRequest(id: id, doc: doc, maxOutBytes: maxOut)

proc parseResult*(node: JsonNode): DocJobResult =
  let kind = node{"kind"}.getStr()
  if kind == "result":
    result = DocJobResult(
      id: node{"id"}.getStr(),
      status: node{"status"}.getStr(),
      code: node{"code"}.getStr(),
      text: node{"text"}.getStr(),
      message: node{"message"}.getStr(),
      truncated: node{"truncated"}.getBool(false))
  elif kind == "error":
    result = DocJobResult(
      id: node{"id"}.getStr(),
      status: "error",
      code: node{"code"}.getStr(),
      message: node{"message"}.getStr())
  else:
    raise protocolError("not_result", "Expected kind=result or kind=error")
  if not validId(result.id):
    raise protocolError("bad_id", "Result id is invalid")
