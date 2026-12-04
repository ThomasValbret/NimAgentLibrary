## Opt-in PNG/page OCR for documentary ingestion. No OCR dependency on import.
## The host selects an engine; the supplied Tesseract adapter uses approved argv.
import std/[json, options, os, strutils, tempfiles, unicode]
import ./[documentary_ingestion, store_contract, citable_snapshot]
import ../memory/editable
import ../workspace/[types, runner]

export documentary_ingestion, citable_snapshot

const
  DefaultOcrMaxBytes* = 8 * 1024 * 1024
  DefaultOcrMaxPixels* = 16_000_000
  DefaultOcrTextBytes* = 65_536
  OcrMetadataPrefix = "OCR_METADATA "

type
  OcrEngine* = proc(relativePath, imageBytes, language: string): string {.closure.}
  OcrCommandApproval* = proc(inputPath, language: string):
    tuple[mandate: WorkspaceMandate, commandId: string] {.closure.}

proc pngUInt(bytes: string, offset: int): uint64 =
  for i in offset .. offset + 3:
    result = (result shl 8) or uint64(ord(bytes[i]))

proc pngDimensions(bytes: string, maxBytes, maxPixels: int): tuple[width, height: uint64] =
  if bytes.len > maxBytes or bytes.len < 33 or
      bytes[0..<8] != "\x89PNG\r\n\x1a\n" or pngUInt(bytes, 8) != 13 or
      bytes[12..<16] != "IHDR":
    raise newException(ValueError, "OCR requires bounded PNG bytes with IHDR")
  result = (pngUInt(bytes, 16), pngUInt(bytes, 20))
  if result.width == 0 or result.height == 0 or
      result.width > uint64(maxPixels) div result.height:
    raise newException(ValueError, "OCR image exceeds pixel bound")

proc validateLanguage(language: string) =
  if language.len notin 1..64 or not language.allCharsInSet(Letters + Digits + {'_', '+'}):
    raise newException(ValueError, "Invalid OCR language code")

proc approvedTesseractEngine*(approve: OcrCommandApproval, executable = "tesseract",
    timeoutMs = 30_000, maxOutputBytes = DefaultOcrTextBytes): OcrEngine =
  ## Trusted host approval returns a mandate containing the exact staged input
  ## path and fixed Tesseract argv. No model-selected command or free shell.
  if approve == nil or executable.len == 0 or timeoutMs <= 0 or maxOutputBytes <= 0:
    raise newException(ValueError, "Explicit bounded OCR approval required")
  result = proc(relativePath, imageBytes, language: string): string =
    validateLanguage(language)
    let dir = createTempDir("nimagent-ocr-", "")
    defer: removeDir(dir)
    let input = dir / "input.png"
    writeFile(input, imageBytes)
    let approved = approve(input, language)
    let found = findApprovedCommand(approved.mandate, approved.commandId)
    if found.isNone:
      raise newException(ValueError, "OCR command not approved")
    let cmd = found.get()
    if cmd.executable != executable or cmd.args != @[input, "stdout", "-l", language] or
        cmd.timeoutMs <= 0 or cmd.timeoutMs > timeoutMs:
      raise newException(ValueError, "OCR approval must bind exact executable, input, stdout, language and timeout")
    let outcome = executeApprovedCommand(approved.mandate, approved.commandId,
      separateOutput = true, maxOutputBytes = maxOutputBytes)
    if outcome.launchFailed or outcome.timedOut or outcome.outputLimitExceeded or
        outcome.exitCode != 0 or not outcome.worktreeExclusiveVerified:
      raise newException(ValueError, "Approved OCR command failed or did not attest immutable workspace")
    return outcome.stdout

proc pngOcrDecoder*(engine: OcrEngine, language = "eng", engineId = "tesseract",
    maxBytes = DefaultOcrMaxBytes, maxPixels = DefaultOcrMaxPixels,
    maxTextBytes = DefaultOcrTextBytes): DocumentDecoder =
  ## Exact raw-byte hash in the admitted text header ensures that a changed
  ## raster supersedes old evidence even if the OCR transcription is identical.
  if engine == nil or maxBytes <= 0 or maxPixels <= 0 or maxTextBytes <= 0 or
      strutils.strip(engineId).len == 0 or engineId.len > 128:
    raise newException(ValueError, "Explicit bounded OCR engine required")
  validateLanguage(language)
  result = proc(relativePath, rawContent: string): string =
    if not relativePath.toLowerAscii().endsWith(".png"):
      if validateUtf8(rawContent) >= 0 or '\0' in rawContent:
        raise newException(ValueError, "Unsupported binary document; OCR accepts PNG pages")
      return rawContent
    let dims = pngDimensions(rawContent, maxBytes, maxPixels)
    let text = engine(relativePath, rawContent, language)
    if text.len > maxTextBytes or validateUtf8(text) >= 0 or '\0' in text or
        strutils.strip(text).len == 0:
      raise newException(ValueError, "OCR output empty, invalid or outside byte bound")
    let metadata = %*{"kind":"ocr", "path":relativePath, "page":1,
      "sourceSha256":computeContentSha256(rawContent), "engine":engineId,
      "language":language, "width":int(dims.width), "height":int(dims.height)}
    return OcrMetadataPrefix & $metadata & "\n\n" & text

proc ocrPassages*(relativePath, content: string): seq[ExtractedPassage] =
  if not relativePath.toLowerAscii().endsWith(".png"):
    return defaultTextExtractor(relativePath, content)
  if not content.startsWith(OcrMetadataPrefix):
    raise newException(ValueError, "Missing OCR provenance header")
  let lines = content.split('\n')
  let metadata = parseJson(lines[0][OcrMetadataPrefix.len..^1])
  for original in defaultTextExtractor(relativePath, content):
    if original.startLine < 3: continue
    var passage = original
    passage.metadata = metadata
    result.add(passage)

proc openOcrIngestion*(corpusDir, storeDir: string, memory: EditableMemory,
    scope: MemoryScope, clock: DocumentaryClockProc, engine: OcrEngine,
    language = "eng", engineId = "tesseract", maxFiles = DefaultMaxFiles,
    maxSourceBytes = DefaultOcrMaxBytes, maxPixels = DefaultOcrMaxPixels,
    maxTextBytes = DefaultOcrTextBytes): DocumentaryIngestion =
  openDocumentaryIngestion(corpusDir, storeDir, memory, scope, clock,
    extractor = ocrPassages, maxFiles = maxFiles,
    decoder = pngOcrDecoder(engine, language, engineId, maxSourceBytes, maxPixels, maxTextBytes),
    maxSourceBytes = maxSourceBytes)
