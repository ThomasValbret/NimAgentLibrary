## nimagent - Deterministic Tool Output Projection & Session-Scoped `artifactRead`
## ==============================================================================
## Dual representation for large tool outputs (e.g., 10,000-line compiler logs):
## 1. Full structured output + metadata persisted first in `StorageBackend`.
## 2. Deterministic compact excerpt projected into the LLM context (preserving tool status,
##    `artifactId`, total bytes/lines, diagnostic lines + neighbors, and explicit omission notice).
## 3. Session-scoped paginated `artifactRead` tool (`startLine`, `maxLines`, `maxBytes`, `query`)
##    automatically exposed in effective session tools without mutating shared `ToolRegistry`
##    and without recursive re-externalization.

import std/[strutils, options]
import ../utils/async_compat
import ../utils/json_compat
import ../tools/registry
import ../tools/permissions
import ../core/security
import ./backend

const
  ArtifactReadToolName* = "artifactRead"

type
  ToolProjectionConfig* = object
    artifactThresholdBytes*: int = 4096 ## Externalize when raw output > threshold (default: 4096 bytes = 4 KiB)
    previewMaxLines*: int = 80 ## Preview line ceiling (default: 80 lines; NOT a standalone trigger)
    autoArtifactRead*: bool = true ## Automatically expose `artifactRead` in session effective tools (default: true)
    maxArtifactReadBytes*: int = 4096 ## Hard byte ceiling per `artifactRead` response (default: 4096 bytes)
    maxArtifactReadLines*: int = 80 ## Default/max lines per `artifactRead` page (default: 80 lines)

  ExternalizedToolOutput* = object
    wasExternalized*: bool
    artifactId*: string
    projectedContent*: string
    meta*: StoredArtifactMeta

proc defaultToolProjectionConfig*(): ToolProjectionConfig =
  ToolProjectionConfig(
    artifactThresholdBytes: 4096,
    previewMaxLines: 80,
    autoArtifactRead: true,
    maxArtifactReadBytes: 4096,
    maxArtifactReadLines: 80
  )

proc detectToolStatusAndExitCode*(raw: string): tuple[status: string, exitCode: Option[int]] =
  let trimmed = raw.strip()
  let lower = trimmed.toLowerAscii()
  var code = none(int)

  # Detect explicit JSON or text exitCode patterns (`"exitCode": 1`, `exit code: 2`, `exit_code=1`)
  for marker in ["\"exitcode\":", "exit code:", "exit_code=", "exitcode="]:
    let pos = lower.find(marker)
    if pos >= 0:
      var idx = pos + marker.len
      while idx < lower.len and lower[idx] in {' ', '\t'}:
        inc idx
      var numStr = ""
      if idx < lower.len and lower[idx] == '-':
        numStr.add('-')
        inc idx
      while idx < lower.len and lower[idx] in {'0' .. '9'}:
        numStr.add(lower[idx])
        inc idx
      if numStr.len > 0 and numStr != "-":
        try:
          code = some(parseInt(numStr))
          break
        except ValueError:
          discard

  if code.isSome and code.get() != 0:
    return ("error", code)
  if lower.startsWith("error:") or lower.startsWith("[security blocked]") or
     lower.startsWith("[cognitive security") or lower.startsWith("[denied") or
     lower.startsWith("[confirmation required]"):
    return ("error", code)
  return ("ok", code)

proc isDiagnosticLine(lineLower: string): bool =
  for kw in ["error:", "error[", "fatal:", "exception", "traceback", "panic:", "failed", "segmentation fault", "warning:"]:
    if kw in lineLower:
      return true
  return false

proc projectToolOutput*(
  raw: string,
  toolName: string,
  artifactId: string,
  status: string,
  exitCode: Option[int],
  cfg: ToolProjectionConfig = defaultToolProjectionConfig(),
  canReadArtifact: bool = true
): string =
  ## Builds a deterministic compact representation of an externalized tool result.
  ## Preserves status/exitCode, `artifactId`, total bytes/lines, high-signal diagnostic
  ## windows (±2 neighbor lines), head/tail anchors, and explicit omission notice.
  let totalBytes = raw.len
  var lines = raw.split('\n')
  if lines.len > 1 and lines[^1].len == 0 and raw.endsWith("\n"):
    lines.setLen(lines.len - 1)
  let totalLines = lines.len

  let maxPreviewLines = max(8, cfg.previewMaxLines)
  let maxPreviewBytes = max(512, cfg.artifactThresholdBytes)

  var selectedFlags = newSeq[bool](totalLines)
  var selectedCount = 0

  proc markLine(idx: int) =
    if idx >= 0 and idx < totalLines and not selectedFlags[idx] and selectedCount < maxPreviewLines:
      selectedFlags[idx] = true
      inc selectedCount

  # 1. Always keep first 5 head lines for command/header context
  for i in 0 ..< min(5, totalLines):
    markLine(i)

  # 2. Deterministically prioritize diagnostic lines + ±2 surrounding lines
  for i in 0 ..< totalLines:
    if selectedCount >= maxPreviewLines - 5:
      break
    if isDiagnosticLine(lines[i].toLowerAscii()):
      for neighbor in max(0, i - 2) .. min(totalLines - 1, i + 2):
        markLine(neighbor)

  # 3. Keep last 5 tail lines (summary / exit summary)
  for i in max(0, totalLines - 5) ..< totalLines:
    markLine(i)

  # 4. If very few diagnostic lines matched, fill additional head lines up to half of `maxPreviewLines`
  let minTarget = min(totalLines, min(25, maxPreviewLines div 2))
  var fillIdx = 0
  while selectedCount < minTarget and fillIdx < totalLines:
    markLine(fillIdx)
    inc fillIdx

  let exitStr = if exitCode.isSome: " | exitCode=" & $exitCode.get() else: ""
  let header =
    "[Tool Output Externalized | tool=" & toolName &
    " | status=" & status & exitStr &
    " | artifactId=" & artifactId &
    " | totalLines=" & $totalLines &
    " | totalBytes=" & $totalBytes & "]"

  let footer =
    if canReadArtifact:
      "[Omitted content stored in artifactId=\"" & artifactId & "\". " &
      "Call " & ArtifactReadToolName & "(artifactId=\"" & artifactId &
      "\", startLine=1, maxLines=" & $cfg.maxArtifactReadLines &
      ", maxBytes=" & $cfg.maxArtifactReadBytes &
      ") or pass `query` for targeted inspection.]"
    else:
      "[Omitted content stored in artifactId=\"" & artifactId & "\". " &
      "Note: targeted artifact re-reading (" & ArtifactReadToolName &
      ") is disabled for this agent; omitted lines cannot be re-read by the model.]"

  let bodyBudgetBytes = max(256, maxPreviewBytes - header.len - footer.len - 64)
  var bodyParts: seq[string] = @[]
  var usedBodyBytes = 0
  var prevIncluded = -1
  var shownLines = 0

  for i in 0 ..< totalLines:
    if not selectedFlags[i]:
      continue
    if prevIncluded >= 0 and i > prevIncluded + 1:
      let gap = i - prevIncluded - 1
      let gapNotice = "  ... [" & $gap & " lines omitted] ..."
      if usedBodyBytes + gapNotice.len + 1 <= bodyBudgetBytes:
        bodyParts.add(gapNotice)
        usedBodyBytes += gapNotice.len + 1

    var cleanLine = lines[i].strip(leading = false, trailing = true, chars = {'\r'})
    if cleanLine.len > 240:
      cleanLine = cleanLine[0 ..< 240] & " ...[line clipped]"
    let numbered = $(i + 1) & ": " & cleanLine
    if usedBodyBytes + numbered.len + 1 > bodyBudgetBytes:
      let remaining = totalLines - i
      bodyParts.add("  ... [" & $remaining & " trailing lines omitted to fit preview byte ceiling] ...")
      prevIncluded = totalLines - 1
      break

    bodyParts.add(numbered)
    usedBodyBytes += numbered.len + 1
    prevIncluded = i
    inc shownLines

  if prevIncluded >= 0 and prevIncluded < totalLines - 1:
    let tailGap = totalLines - 1 - prevIncluded
    bodyParts.add("  ... [" & $tailGap & " lines omitted] ...")

  let omittedLines = max(0, totalLines - shownLines)
  let summaryLine = "[Excerpt showing " & $shownLines & " of " & $totalLines & " lines (" & $omittedLines & " lines omitted)]"
  return header & "\n" & summaryLine & "\n" & bodyParts.join("\n") & "\n" & footer

proc storeAndProjectToolOutput*(
  backend: StorageBackend,
  sessionId, runId, actionId, toolName, raw: string,
  cfg: ToolProjectionConfig = defaultToolProjectionConfig(),
  canReadArtifact: bool = true
): ExternalizedToolOutput =
  ## If `raw.len <= cfg.artifactThresholdBytes`, returns inline without creating an artifact.
  ## Otherwise, publishes the artifact durably to `backend` FIRST, then produces the deterministic excerpt.
  if backend == nil or cfg.artifactThresholdBytes <= 0 or raw.len <= cfg.artifactThresholdBytes:
    return ExternalizedToolOutput(
      wasExternalized: false,
      artifactId: "",
      projectedContent: raw
    )

  let (status, exitCode) = detectToolStatusAndExitCode(raw)
  # CRITICAL INVARIANT: Artifact is completely written and published BEFORE its reference is returned/recorded!
  let meta = backend.putArtifact(
    sessionId = sessionId,
    runId = runId,
    actionId = actionId,
    toolName = toolName,
    rawContent = raw,
    status = status,
    exitCode = exitCode
  )

  let projected = projectToolOutput(
    raw = raw,
    toolName = toolName,
    artifactId = meta.artifactId,
    status = status,
    exitCode = exitCode,
    cfg = cfg,
    canReadArtifact = canReadArtifact
  )

  ExternalizedToolOutput(
    wasExternalized: true,
    artifactId: meta.artifactId,
    projectedContent: projected,
    meta: meta
  )

proc artifactReadSchema*(): JsonNode =
  %*{
    "type": "object",
    "properties": {
      "artifactId": {
        "type": "string",
        "description": "Identifier of the session artifact to inspect (e.g. art_0001)."
      },
      "startLine": {
        "type": "integer",
        "description": "1-based starting line number (default: 1)."
      },
      "maxLines": {
        "type": "integer",
        "description": "Maximum number of lines to return in this page (default: 80)."
      },
      "maxBytes": {
        "type": "integer",
        "description": "Maximum byte size of returned content (default: 4096)."
      },
      "query": {
        "type": "string",
        "description": "Optional case-insensitive substring filter over lines from startLine onward."
      }
    },
    "required": ["artifactId"]
  }

proc executeSessionArtifactRead*(
  backend: StorageBackend,
  sessionId: string,
  allowedArtifactIds: seq[string],
  args: JsonNode,
  cfg: ToolProjectionConfig = defaultToolProjectionConfig()
): string =
  ## Executes a bounded, paginated read of an artifact strictly owned by `sessionId`.
  if backend == nil:
    return "Error: No storage backend available for artifactRead."
  if args == nil or args.kind != JObject or not args.hasKey("artifactId") or args["artifactId"].kind != JString:
    return "Error: Missing required string parameter 'artifactId'."

  let artId = args["artifactId"].getStr().strip()
  if artId.len == 0:
    return "Error: 'artifactId' must not be empty."

  if artId notin allowedArtifactIds:
    return "Error: Artifact '" & artId & "' is not accessible in session '" & sessionId & "'."

  let metaOpt = backend.getArtifactMeta(artId)
  if metaOpt.isNone:
    return "Error: Artifact '" & artId & "' no longer exists in storage (may have expired under retention policy)."

  let meta = metaOpt.get()
  if meta.sessionId.len > 0 and meta.sessionId != sessionId:
    return "Error: Artifact '" & artId & "' belongs to a different session and cannot be read."

  let startLine = if args.hasKey("startLine") and args["startLine"].kind == JInt: max(1, args["startLine"].getInt()) else: 1
  let reqLines = if args.hasKey("maxLines") and args["maxLines"].kind == JInt: args["maxLines"].getInt() else: cfg.maxArtifactReadLines
  let maxLines = max(1, min(reqLines, max(200, cfg.maxArtifactReadLines * 2)))
  let reqBytes = if args.hasKey("maxBytes") and args["maxBytes"].kind == JInt: args["maxBytes"].getInt() else: cfg.maxArtifactReadBytes
  let maxBytes = max(128, min(reqBytes, max(8192, cfg.maxArtifactReadBytes * 2)))
  let query = if args.hasKey("query") and args["query"].kind == JString: args["query"].getStr() else: ""

  let slice = backend.readArtifactSlice(
    artifactId = artId,
    startLine = startLine,
    maxLines = maxLines,
    maxBytes = maxBytes,
    query = query
  )

  let filterTag = if query.len > 0: " | query=\"" & query & "\"" else: ""
  let header =
    "[Artifact " & artId &
    " | tool=" & meta.toolName &
    " | readLines=" & $slice.startLine & ".." & $slice.endLine & " of " & $slice.totalLines &
    " | returnedBytes=" & $slice.returnedBytes & " of " & $slice.totalBytes &
    filterTag & "]"

  let footer =
    if slice.truncatedMidLine and slice.endLine >= slice.totalLines:
      "[Line " & $slice.endLine & " was truncated at maxBytes=" & $maxBytes &
      "; call " & ArtifactReadToolName & "(artifactId=\"" & artId &
      "\", startLine=" & $slice.endLine & ", maxBytes=" & $(maxBytes * 2) & ") to read further into this line.]"
    elif slice.hasMore:
      "[More content available: call " & ArtifactReadToolName & "(artifactId=\"" & artId &
      "\", startLine=" & $slice.nextStartLine &
      ", maxLines=" & $maxLines &
      ", maxBytes=" & $maxBytes &
      (if query.len > 0: ", query=\"" & query & "\"" else: "") & ") to continue.]"
    else:
      "[End of artifact " & artId & "]"

  if slice.content.len == 0:
    return header & "\n(No matching lines in requested range)\n" & footer
  return header & "\n" & slice.content & "\n" & footer

proc buildSessionArtifactReadTool*(
  backend: StorageBackend,
  sessionId: string,
  getAllowedIds: proc(): seq[string] {.closure.},
  cfg: ToolProjectionConfig = defaultToolProjectionConfig()
): Tool =
  ## Builds a `Tool` wrapper bound to a specific session's allowed artifacts.
  Tool(
    name: ArtifactReadToolName,
    description: "Read a paginated line/byte slice or search lines inside a large tool output artifact stored in the current session.",
    schema: artifactReadSchema(),
    securityLevel: secNone,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let allowed = if getAllowedIds != nil: getAllowedIds() else: @[]
      return executeSessionArtifactRead(backend, sessionId, allowed, args, cfg)
  )
