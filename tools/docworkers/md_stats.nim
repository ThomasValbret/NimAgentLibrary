## Documentary worker: count lines/words/headings in Markdown/text. Stdlib only.
import std/[os, strutils]
import nimagent/docworkers

proc main() =
  var delayMs = 0
  for i in 1 .. paramCount():
    let arg = paramStr(i)
    if arg.startsWith("--delay-ms="):
      delayMs = parseInt(arg.split('=', 1)[1])
  runDocumentaryWorker("md_stats", documentStats, delayMs)

main()
