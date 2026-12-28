## Offline trace replay validation — zero API calls, zero inference.
## Replays the event journals captured by live_campaign (journal.jsonl)
## through the SDK's own mission_trace validator.
## Usage: validate_traces JOURNAL.jsonl...   (one report per file + summary)
import std/[os, json, strutils, tables]
import nimagent
import nimagent/mission_trace

proc splitJsonObjects(text: string): seq[JsonNode] =
  ## Extracts successive top-level JSON objects (string-aware brace counting).
  var depth = 0
  var start = -1
  var inStr = false
  var esc = false
  for i, c in text:
    if inStr:
      if esc: esc = false
      elif c == '\\': esc = true
      elif c == '"': inStr = false
      continue
    case c
    of '"': inStr = true
    of '{':
      if depth == 0: start = i
      inc depth
    of '}':
      if depth > 0: dec depth
      if depth == 0 and start >= 0:
        result.add(parseJson(text[start .. i]))
        start = -1
    else: discard
  if depth!=0 or inStr or start>=0:
    raise newException(ValueError,"Incomplete trace object")

proc main(): int =
  if paramCount() < 1:
    stderr.writeLine("Usage: validate_traces JOURNAL.jsonl...")
    return 2
  var counts = initCountTable[string]()
  var files = 0
  var findingsTotal = 0
  for path in commandLineParams():
    var events:seq[JsonNode]
    try:
      events=splitJsonObjects(readFile(path))
    except CatchableError:
      echo path, " CORRUPTED"
      counts.inc("corrupted")
      inc files
      continue
    if events.len == 0:
      echo path, " NO_EVENTS"
      counts.inc("no_events")
      inc files
      continue
    var arr = newJArray()
    for e in events: arr.add(e)
    let report = validateJournalEvents(arr)
    counts.inc($report.decision)
    inc files
    inc findingsTotal, report.findings.len
    if report.decision != trdValid or report.findings.len > 0:
      echo path, " ", $report.decision, " format=", report.format
      for f in report.findings:
        echo "  [", f.severity, "] ", f.path, ": ", f.message
  echo "=== SYNTHESE REJEU DE TRACES ==="
  echo "fichiers: ", files, ", constats: ", findingsTotal
  for k, v in counts: echo "  ", k, ": ", v
  result = if counts.getOrDefault($trdValid) == files and findingsTotal == 0: 0 else: 1

when isMainModule:
  quit(main())
