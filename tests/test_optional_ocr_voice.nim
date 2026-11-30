## DEM-6: OCR and voice ergonomics with injectable runners (no real engines required).
import std/[os, json, strutils, unittest, asyncdispatch, tables]
import ../src/nimagent/tools/registry
import ../src/nimagent/optional_tools

proc missingRunner(executable: string, args: seq[string],
    workingDir: string = ""): ExternalRunResult =
  discard args
  discard workingDir
  ExternalRunResult(kind: eokMissingEngine, exitCode: 127,
    detail: "Binary '" & executable & "' not found on PATH")

proc failRunner(executable: string, args: seq[string],
    workingDir: string = ""): ExternalRunResult =
  discard args
  discard workingDir
  ExternalRunResult(kind: eokFailure, exitCode: 1, stdout: "boom",
    detail: "Process '" & executable & "' exited with code 1")

proc emptyOcrRunner(executable: string, args: seq[string],
    workingDir: string = ""): ExternalRunResult =
  discard executable
  discard args
  discard workingDir
  ExternalRunResult(kind: eokOk, exitCode: 0, stdout: "", detail: "ok")

proc textOcrRunner(executable: string, args: seq[string],
    workingDir: string = ""): ExternalRunResult =
  discard executable
  discard args
  discard workingDir
  ExternalRunResult(kind: eokOk, exitCode: 0, stdout: "HELLO OCR", detail: "ok")

proc textWhisperRunner(executable: string, args: seq[string],
    workingDir: string = ""): ExternalRunResult =
  discard executable
  discard args
  discard workingDir
  ExternalRunResult(kind: eokOk, exitCode: 0, stdout: "bonjour", detail: "ok")

proc okSpeakRunner(executable: string, args: seq[string],
    workingDir: string = ""): ExternalRunResult =
  discard executable
  discard args
  discard workingDir
  ExternalRunResult(kind: eokOk, exitCode: 0, detail: "ok")

proc okCaptureRunner(executable: string, args: seq[string],
    workingDir: string = ""): ExternalRunResult =
  discard executable
  discard workingDir
  # Simulate writing the capture file named in args[^1]
  if args.len > 0:
    writeFile(args[^1], "RIFF....WAVE")
  ExternalRunResult(kind: eokOk, exitCode: 0, detail: "ok")

suite "Optional OCR / voice (DEM-6)":
  let img = getTempDir() / ("dem6_ocr_" & $getCurrentProcessId() & ".png")
  let wav = getTempDir() / ("dem6_voice_" & $getCurrentProcessId() & ".wav")

  setup:
    writeFile(img, "fake-png")
    writeFile(wav, "fake-wav")

  teardown:
    if fileExists(img): removeFile(img)
    if fileExists(wav): removeFile(wav)

  test "OCR missing engine":
    var opts = defaultOcrOptions()
    opts.runner = missingRunner
    let node = parseJson(runOcrOnImage(img, opts))
    check node["status"].getStr == "missing_engine"

  test "OCR failure":
    var opts = defaultOcrOptions()
    opts.runner = failRunner
    check parseJson(runOcrOnImage(img, opts))["status"].getStr == "failure"

  test "OCR empty result":
    var opts = defaultOcrOptions()
    opts.runner = emptyOcrRunner
    check parseJson(runOcrOnImage(img, opts))["status"].getStr == "empty_result"

  test "OCR success via injected stdout":
    var opts = defaultOcrOptions()
    opts.runner = textOcrRunner
    let node = parseJson(runOcrOnImage(img, opts))
    check node["status"].getStr == "ok"
    check node["payload"].getStr == "HELLO OCR"

  test "transcribe missing / empty / ok; speak and capture separated":
    var tOpts = defaultTranscribeOptions()
    tOpts.runner = missingRunner
    check parseJson(transcribeAudioFile(wav, tOpts))["status"].getStr == "missing_engine"

    tOpts.runner = emptyOcrRunner
    check parseJson(transcribeAudioFile(wav, tOpts))["status"].getStr == "empty_result"

    tOpts.runner = textWhisperRunner
    check parseJson(transcribeAudioFile(wav, tOpts))["payload"].getStr == "bonjour"

    var sOpts = defaultSpeakOptions()
    sOpts.runner = missingRunner
    check parseJson(speakText("hi", sOpts))["status"].getStr == "missing_engine"
    sOpts.runner = okSpeakRunner
    check parseJson(speakText("hi", sOpts))["status"].getStr == "ok"
    check parseJson(speakText("", sOpts))["status"].getStr == "failure"

    let outWav = getTempDir() / ("dem6_cap_" & $getCurrentProcessId() & ".wav")
    defer:
      if fileExists(outWav): removeFile(outWav)
    var cOpts = defaultCaptureOptions()
    cOpts.runner = missingRunner
    check parseJson(captureAudioFile(outWav, 1, cOpts))["status"].getStr == "missing_engine"
    cOpts.runner = okCaptureRunner
    let cap = parseJson(captureAudioFile(outWav, 1, cOpts))
    check cap["status"].getStr == "ok"
    check fileExists(outWav)

  test "tool names remain distinct":
    let reg = newToolRegistry()
    var o = defaultOcrOptions(); o.runner = textOcrRunner
    var t = defaultTranscribeOptions(); t.runner = textWhisperRunner
    var s = defaultSpeakOptions(); s.runner = okSpeakRunner
    var c = defaultCaptureOptions(); c.runner = okCaptureRunner
    reg.register(ocrTool(o))
    reg.register(transcribeAudioTool(t))
    reg.register(captureVoiceTool(t))
    reg.register(speakTool(s))
    reg.register(captureAudioTool(c))
    check reg.tools.hasKey("ocr")
    check reg.tools.hasKey("transcribeAudio")
    check reg.tools.hasKey("captureVoice")
    check reg.tools.hasKey("speak")
    check reg.tools.hasKey("captureAudio")
