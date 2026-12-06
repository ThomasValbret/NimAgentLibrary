## OCR ergonomics — separate from computer_control mouse/keyboard.
## Default engine is tesseract when present; hosts may inject a runner.
## Tests cover missing engine, empty result, and process failure.
import std/[os, strutils, tempfiles]
import ../utils/async_compat
import ../utils/json_compat
import ../core/security
import ../tools/registry
import ../tools/permissions
import ./external_runner

type
  OcrOptions* = object
    executable*: string
    runner*: ExternalRunner
    language*: string

proc defaultOcrOptions*(): OcrOptions =
  OcrOptions(executable: "tesseract", runner: defaultExternalRunner, language: "eng")

proc runOcrOnImage*(imagePath: string, options: OcrOptions = defaultOcrOptions()): string =
  if imagePath.strip().len == 0:
    return outcomeJson(eokFailure, "imagePath is required")
  if containsPathTraversal(imagePath):
    return outcomeJson(eokDenied, "path traversal is not allowed")
  if not fileExists(imagePath):
    return outcomeJson(eokFailure, "Image file does not exist: " & imagePath)

  let runner =
    if options.runner != nil: options.runner
    else: defaultExternalRunner
  let exe = if options.executable.len > 0: options.executable else: "tesseract"
  let lang = if options.language.len > 0: options.language else: "eng"
  let tempDir = createTempDir("nimagent-ocr-", "")
  defer: removeDir(tempDir)
  let tempBase = tempDir / "output"
  let run = runner(exe, @[imagePath, tempBase, "-l", lang], "")
  case run.kind
  of eokMissingEngine:
    return outcomeJson(eokMissingEngine, run.detail)
  of eokFailure, eokDenied:
    return outcomeJson(run.kind, run.detail & (if run.stdout.len > 0: ": " & run.stdout else: ""))
  of eokEmptyResult:
    return outcomeJson(eokEmptyResult, run.detail)
  of eokOk:
    let txtFile = tempBase & ".txt"
    defer:
      if fileExists(txtFile):
        try: removeFile(txtFile)
        except CatchableError: discard
    var text = ""
    if fileExists(txtFile):
      text = readFile(txtFile).strip()
    elif run.stdout.strip().len > 0:
      # Injected runners may return text on stdout without writing a file.
      text = run.stdout.strip()
    if text.len == 0:
      return outcomeJson(eokEmptyResult, "OCR produced no text")
    return outcomeJson(eokOk, "ocr", text)

proc ocrTool*(options: OcrOptions = defaultOcrOptions()): Tool =
  let opts = options
  let schema = %*{
    "type": "object",
    "properties": {
      "imagePath": {"type": "string", "description": "Local image path for OCR"},
      "language": {"type": "string", "description": "Tesseract language code (default eng)"}
    },
    "required": ["imagePath"],
    "additionalProperties": false
  }
  proc action(args: JsonNode): Future[string] {.async.} =
    var local = opts
    let lang = args{"language"}.getStr("")
    if lang.len > 0: local.language = lang
    return runOcrOnImage(args{"imagePath"}.getStr(""), local)
  Tool(
    name: "ocr",
    description: "Run optical character recognition on a local image. " &
      "Returns structured status for missing engine, empty text, or failure. " &
      "Real-engine recipe: install tesseract and invoke with a PNG/JPEG path.",
    schema: schema,
    securityLevel: secStandard,
    permissions: {tpSafe, tpNoNetwork, tpReadOnly, tpShell},
    action: action
  )
