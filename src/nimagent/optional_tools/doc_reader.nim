## Document reader — Markdown/plain text via stdlib only.
## PDF/DOCX via pandoc remain suspended (see gaps.SuspendedDocReaderPandoc).
import std/[os, strutils]
import ../utils/async_compat
import ../utils/json_compat
import ../core/security
import ../tools/registry
import ../tools/permissions
import ./external_runner

const
  SupportedDocExts* = [".md", ".markdown", ".txt", ".text", ".csv"]

proc isSupportedDocumentPath*(path: string): bool =
  let ext = splitFile(path).ext.toLowerAscii()
  for allowed in SupportedDocExts:
    if ext == allowed: return true
  false

proc readDocumentText*(path: string, maxBytes: int = 1_048_576): string =
  ## Reads a local Markdown/text document. Never invokes pandoc.
  if path.strip().len == 0:
    return outcomeJson(eokFailure, "path is required")
  if containsPathTraversal(path):
    return outcomeJson(eokDenied, "path traversal is not allowed")
  if not isSupportedDocumentPath(path):
    return outcomeJson(
      eokDenied,
      "Unsupported extension for stdlib reader; pandoc PDF/DOCX path is suspended-deps. " &
      "Supported: " & SupportedDocExts.join(", ")
    )
  if not fileExists(path):
    return outcomeJson(eokFailure, "File not found: " & path)
  let size = getFileSize(path)
  if size > maxBytes:
    return outcomeJson(eokFailure, "File exceeds maxBytes=" & $maxBytes)
  let text = readFile(path)
  if text.strip().len == 0:
    return outcomeJson(eokEmptyResult, "Document is empty", "")
  outcomeJson(eokOk, "read", text)

proc readAnyDocumentTool*(maxBytes: int = 1_048_576): Tool =
  ## Public constructor matching origine `readAnyDocument` name, MD/text only.
  let limit = maxBytes
  let schema = %*{
    "type": "object",
    "properties": {
      "path": {"type": "string", "description": "Path to a .md/.txt/.csv document"},
      "maxBytes": {"type": "integer", "description": "Read ceiling (default 1 MiB)"}
    },
    "required": ["path"],
    "additionalProperties": false
  }
  proc action(args: JsonNode): Future[string] {.async.} =
    let path = args{"path"}.getStr("")
    let cap = args{"maxBytes"}.getInt(limit)
    return readDocumentText(path, if cap > 0: cap else: limit)
  Tool(
    name: "readAnyDocument",
    description: "Read a local Markdown or plain-text document into UTF-8 text. " &
      "PDF/DOCX conversion via pandoc is not available in this SDK build.",
    schema: schema,
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: action
  )
