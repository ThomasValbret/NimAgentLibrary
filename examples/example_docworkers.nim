## Compile two documentary workers and exercise the interrupt recipe offline.
## Usage: after `nimble` path is set, compile then run this example from repo root.
import std/[os, osproc, options]
import nimagent/docworkers

const Doc = """
# Example

Body text.

## Section
"""

proc compileWorker(name: string): string =
  let outDir = getCurrentDir() / "build" / "examples" / "docworkers"
  createDir(outDir)
  let output = outDir / name
  let source = getCurrentDir() / "tools" / "docworkers" / (name & ".nim")
  let (msg, code) = execCmdEx("nim c --path:src -d:release -o:" & output & " " & source)
  if code != 0:
    raise newException(IOError, msg)
  output

proc main() =
  let outline = compileWorker("md_outline")
  let stats = compileWorker("md_stats")
  var limits = defaultDocWorkerLimits()
  limits.requestTimeoutMs = 8_000
  let recipe = runInterruptiblePair(
    "kept", outline, @[], DocJobRequest(id: "o1", doc: Doc, maxOutBytes: 512),
    "cut", stats, @["--delay-ms=1500"], DocJobRequest(id: "s1", doc: Doc, maxOutBytes: 512),
    limits = limits, cancelAfterMs = 80)
  echo "kept status=", recipe.kept.result.get().status, " text=", recipe.kept.result.get().text
  echo "interrupted status=", recipe.interrupted.result.get().status,
    " control=", recipe.interrupted.control

main()
