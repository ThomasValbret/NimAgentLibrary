## Voice tools — transcription, synthesis, and capture stay separate.
## Origine bundled whisper transcription under captureVoice and TTS under speak.
## This port keeps three constructors with injectable runners for offline tests.
import std/[os, strutils]
import ../utils/async_compat
import ../utils/json_compat
import ../core/security
import ../tools/registry
import ../tools/permissions
import ./external_runner

type
  VoiceEngineOptions* = object
    executable*: string
    runner*: ExternalRunner
    language*: string
    model*: string

proc defaultTranscribeOptions*(): VoiceEngineOptions =
  VoiceEngineOptions(executable: "whisper", runner: defaultExternalRunner,
    language: "fr", model: "small")

proc defaultSpeakOptions*(): VoiceEngineOptions =
  VoiceEngineOptions(executable: "espeak", runner: defaultExternalRunner)

proc defaultCaptureOptions*(): VoiceEngineOptions =
  VoiceEngineOptions(executable: "arecord", runner: defaultExternalRunner)

proc transcribeAudioFile*(path: string,
    options: VoiceEngineOptions = defaultTranscribeOptions()): string =
  ## Transcription only (Whisper-class). Does not capture or synthesize.
  if path.strip().len == 0:
    return outcomeJson(eokFailure, "path is required")
  if containsPathTraversal(path):
    return outcomeJson(eokDenied, "path traversal is not allowed")
  if not fileExists(path):
    return outcomeJson(eokFailure, "Audio file not found: " & path)
  let runner = if options.runner != nil: options.runner else: defaultExternalRunner
  let exe = if options.executable.len > 0: options.executable else: "whisper"
  let lang = if options.language.len > 0: options.language else: "fr"
  let model = if options.model.len > 0: options.model else: "small"
  let run = runner(exe, @[path, "--model", model, "--language", lang,
    "--output_format", "txt"], "")
  case run.kind
  of eokMissingEngine:
    return outcomeJson(eokMissingEngine, run.detail)
  of eokFailure, eokDenied:
    return outcomeJson(run.kind, run.detail & (if run.stdout.len > 0: ": " & run.stdout else: ""))
  of eokEmptyResult:
    return outcomeJson(eokEmptyResult, run.detail)
  of eokOk:
    let txtPath = path.changeFileExt("txt")
    var text = ""
    if fileExists(txtPath):
      text = readFile(txtPath).strip()
    elif run.stdout.strip().len > 0:
      text = run.stdout.strip()
    if text.len == 0:
      return outcomeJson(eokEmptyResult, "Transcription produced no text")
    return outcomeJson(eokOk, "transcribed", text)

proc speakText*(text: string,
    options: VoiceEngineOptions = defaultSpeakOptions()): string =
  ## Synthesis only. Does not capture or transcribe.
  if text.len == 0:
    return outcomeJson(eokFailure, "no text provided to speak")
  let runner = if options.runner != nil: options.runner else: defaultExternalRunner
  let exe = if options.executable.len > 0: options.executable else: "espeak"
  let run = runner(exe, @[text], "")
  case run.kind
  of eokMissingEngine:
    return outcomeJson(eokMissingEngine, run.detail)
  of eokFailure, eokDenied, eokEmptyResult:
    return outcomeJson(run.kind, run.detail & (if run.stdout.len > 0: ": " & run.stdout else: ""))
  of eokOk:
    return outcomeJson(eokOk, "spoken", "Audio successfully played.")

proc captureAudioFile*(outputPath: string, durationSec: int = 3,
    options: VoiceEngineOptions = defaultCaptureOptions()): string =
  ## Capture only (microphone → file). Does not transcribe or synthesize.
  if outputPath.strip().len == 0:
    return outcomeJson(eokFailure, "outputPath is required")
  if containsPathTraversal(outputPath):
    return outcomeJson(eokDenied, "path traversal is not allowed")
  if durationSec <= 0 or durationSec > 120:
    return outcomeJson(eokFailure, "durationSec must be in 1..120")
  let runner = if options.runner != nil: options.runner else: defaultExternalRunner
  let exe = if options.executable.len > 0: options.executable else: "arecord"
  let run = runner(exe, @["-d", $durationSec, "-f", "cd", outputPath], "")
  case run.kind
  of eokMissingEngine:
    return outcomeJson(eokMissingEngine, run.detail)
  of eokFailure, eokDenied:
    return outcomeJson(run.kind, run.detail & (if run.stdout.len > 0: ": " & run.stdout else: ""))
  of eokEmptyResult, eokOk:
    if fileExists(outputPath) and getFileSize(outputPath) > 0:
      return outcomeJson(eokOk, "captured", outputPath)
    if run.kind == eokOk and run.stdout.strip().len > 0:
      # Injected runner may report a synthetic path/payload.
      return outcomeJson(eokOk, "captured", run.stdout.strip())
    return outcomeJson(eokEmptyResult, "Capture produced an empty or missing file")

proc transcribeAudioTool*(options: VoiceEngineOptions = defaultTranscribeOptions()): Tool =
  let opts = options
  let schema = %*{
    "type": "object",
    "properties": {
      "path": {"type": "string"},
      "language": {"type": "string"},
      "model": {"type": "string"}
    },
    "required": ["path"],
    "additionalProperties": false
  }
  proc action(args: JsonNode): Future[string] {.async.} =
    var local = opts
    let language = args{"language"}.getStr("")
    let model = args{"model"}.getStr("")
    if language.len > 0: local.language = language
    if model.len > 0: local.model = model
    return transcribeAudioFile(args{"path"}.getStr(""), local)
  Tool(
    name: "transcribeAudio",
    description: "Transcribe an audio file to text (Whisper-class). Separate from speak and capture. " &
      "Real-engine recipe: install openai-whisper and pass a WAV/MP3 path.",
    schema: schema,
    securityLevel: secStandard,
    permissions: {tpSafe, tpNoNetwork, tpReadOnly, tpShell},
    action: action
  )

proc captureVoiceTool*(options: VoiceEngineOptions = defaultTranscribeOptions()): Tool =
  ## Compatibility alias for origine `captureVoice` = transcription of an existing file.
  result = transcribeAudioTool(options)
  result.name = "captureVoice"
  result.description = "Transcribe an existing audio file (origine captureVoice). " &
    "Does not record from the microphone; use captureAudio for recording."

proc speakTool*(options: VoiceEngineOptions = defaultSpeakOptions()): Tool =
  let opts = options
  let schema = %*{
    "type": "object",
    "properties": {
      "text": {"type": "string"}
    },
    "required": ["text"],
    "additionalProperties": false
  }
  proc action(args: JsonNode): Future[string] {.async.} =
    return speakText(args{"text"}.getStr(""), opts)
  Tool(
    name: "speak",
    description: "Speak text with a local TTS engine (espeak/say). Separate from transcription and capture. " &
      "Real-engine recipe: install espeak (Linux) or use host-injected runner.",
    schema: schema,
    securityLevel: secStandard,
    permissions: {tpDangerous, tpRequiresConfirmation, tpNoNetwork, tpShell},
    action: action
  )

proc captureAudioTool*(options: VoiceEngineOptions = defaultCaptureOptions()): Tool =
  let opts = options
  let schema = %*{
    "type": "object",
    "properties": {
      "outputPath": {"type": "string"},
      "durationSec": {"type": "integer"}
    },
    "required": ["outputPath"],
    "additionalProperties": false
  }
  proc action(args: JsonNode): Future[string] {.async.} =
    let duration = args{"durationSec"}.getInt(3)
    return captureAudioFile(args{"outputPath"}.getStr(""), duration, opts)
  Tool(
    name: "captureAudio",
    description: "Record microphone audio to a local file. Separate from transcription and speak. " &
      "Real-engine recipe: install arecord/sox and supply an output WAV path.",
    schema: schema,
    securityLevel: secStandard,
    permissions: {tpDangerous, tpRequiresConfirmation, tpNoNetwork, tpShell, tpWriteOnly},
    action: action
  )
