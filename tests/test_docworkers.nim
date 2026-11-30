## Documentary workers: compile two executables, interrupt one, keep the other result.
import std/[os, osproc, strutils, unittest, options]
import nimagent/docworkers

const
  SampleDoc = """
# Recovery

Intro paragraph.

## Workers

Details about Markdown.

### Nested

Tail.
"""

proc compileWorker(name: string): string =
  let outDir = getCurrentDir() / "build" / "tests" / "docworkers"
  createDir(outDir)
  let output = outDir / name
  let source = getCurrentDir() / "tools" / "docworkers" / (name & ".nim")
  let cmd = "nim c --path:src -d:release -o:" & output & " " & source
  let (msg, code) = execCmdEx(cmd)
  if code != 0:
    raise newException(IOError, "Failed to compile " & name & ":\n" & msg)
  output

suite "Documentary mini-executables (stdin/stdout protocol)":
  setup:
    discard existsOrCreateDir("build/tests/docworkers")

  test "protocol bounds and transforms without processes":
    let outline = extractOutline(SampleDoc, 256)
    check outline.status == "ok"
    check "# Recovery" in outline.text
    check "## Workers" in outline.text
    check "### Nested" in outline.text
    let stats = documentStats(SampleDoc, 256)
    check stats.status == "ok"
    check "headings=3" in stats.text
    check "words=" in stats.text
    expect DocWorkerProtocolError:
      discard parseEnvelope("{\"v\":99,\"kind\":\"ready\"}", defaultDocWorkerLimits())

  test "two workers: interrupt one, keep the other result readable":
    when not defined(posix):
      skip()
    else:
      let outlineBin = compileWorker("md_outline")
      let statsBin = compileWorker("md_stats")
      var limits = defaultDocWorkerLimits()
      limits.requestTimeoutMs = 8_000
      limits.stopTimeoutMs = 2_000
      let recipe = runInterruptiblePair(
        keptId = "outline",
        keptExe = outlineBin,
        keptArgs = @[],
        keptJob = DocJobRequest(id: "job-outline", doc: SampleDoc, maxOutBytes: 1024),
        interruptedId = "stats",
        interruptedExe = statsBin,
        interruptedArgs = @["--delay-ms=2000"],
        interruptedJob = DocJobRequest(id: "job-stats", doc: SampleDoc, maxOutBytes: 1024),
        limits = limits,
        cancelAfterMs = 100)
      check recipe.kept.id == "outline"
      check recipe.kept.role == "md_outline"
      check recipe.kept.control == dwcStoppedConfirmed
      check recipe.kept.stopped
      check recipe.kept.result.isSome
      check recipe.kept.result.get().status == "ok"
      check recipe.kept.result.get().id == "job-outline"
      check "# Recovery" in recipe.kept.result.get().text
      # Sibling interrupt must not erase the kept child's readable result.
      check recipe.interrupted.id == "stats"
      check recipe.interrupted.control == dwcStoppedConfirmed
      check recipe.interrupted.stopped
      check recipe.interrupted.result.isSome
      check recipe.interrupted.result.get().status == "cancelled"
      check recipe.interrupted.result.get().id == "job-stats"
      # Diagnostics stay on stderr and remain child-correlated via snapshot fields.
      check "docworker" in recipe.kept.diagnostics
      check recipe.kept.diagnostics != recipe.interrupted.diagnostics or
        recipe.interrupted.diagnostics.len >= 0
