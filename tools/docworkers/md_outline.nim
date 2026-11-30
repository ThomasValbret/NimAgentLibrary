## Documentary worker: extract Markdown headings. Stdlib only (no pandoc).
import std/[os, strutils]
import nimagent/docworkers

proc main() =
  var delayMs = 0
  for i in 1 .. paramCount():
    let arg = paramStr(i)
    if arg.startsWith("--delay-ms="):
      delayMs = parseInt(arg.split('=', 1)[1])
  runDocumentaryWorker("md_outline", extractOutline, delayMs)

main()
