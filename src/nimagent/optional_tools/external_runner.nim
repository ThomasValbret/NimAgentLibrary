## Shared injectable runner for optional tools that call host binaries.
## Distinguishes missing engine, empty result, and process failure without
## inventing success. Default runner uses findExe + startProcess (no shell).
import std/[json, os, osproc, streams, strutils]

type
  ExternalOutcomeKind* = enum
    eokOk = "ok"
    eokMissingEngine = "missing_engine"
    eokEmptyResult = "empty_result"
    eokFailure = "failure"
    eokDenied = "denied"

  ExternalRunResult* = object
    kind*: ExternalOutcomeKind
    exitCode*: int
    stdout*: string
    stderr*: string
    detail*: string

  ExternalRunner* = proc(executable: string, args: seq[string],
      workingDir: string = ""): ExternalRunResult {.closure.}

proc outcomeJson*(kind: ExternalOutcomeKind, detail: string,
    payload: string = ""): string =
  ## Stable machine-readable envelope for tool string results.
  var node = %*{
    "status": $kind,
    "detail": detail
  }
  if payload.len > 0:
    node["payload"] = %payload
  $node

proc defaultExternalRunner*(executable: string, args: seq[string],
    workingDir: string = ""): ExternalRunResult =
  let path = findExe(executable)
  if path.len == 0:
    return ExternalRunResult(
      kind: eokMissingEngine,
      exitCode: 127,
      detail: "Binary '" & executable & "' not found on PATH"
    )
  try:
    let opts = {poStdErrToStdOut, poUsePath}
    let p =
      if workingDir.len > 0:
        startProcess(path, workingDir = workingDir, args = args, options = opts)
      else:
        startProcess(path, args = args, options = opts)
    let output = p.outputStream.readAll()
    let code = p.waitForExit()
    p.close()
    if code != 0:
      return ExternalRunResult(
        kind: eokFailure,
        exitCode: code,
        stdout: output,
        detail: "Process '" & executable & "' exited with code " & $code
      )
    ExternalRunResult(kind: eokOk, exitCode: 0, stdout: output, detail: "ok")
  except CatchableError as e:
    ExternalRunResult(
      kind: eokFailure,
      exitCode: -1,
      detail: "Failed to start '" & executable & "': " & e.msg
    )

proc textOrEmpty*(raw: string): ExternalOutcomeKind =
  if raw.strip().len == 0: eokEmptyResult else: eokOk
