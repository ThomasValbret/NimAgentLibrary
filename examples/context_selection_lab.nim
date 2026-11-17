## examples/context_selection_lab.nim - reproducible offline comparison (variants A/B/C/D)
##
##   nim c -r -d:ssl --path:src examples/context_selection_lab.nim --out=/tmp/lab_report.json
##
## No model, no network, no SQL. Tokens are ESTIMATES (provider-less chars/4).

import std/[json, os, strutils]
import nimagent/lab/context_lab
import nimagent/lab/scenarios_deep
import nimagent/lab/scenarios_nimred
import nimagent/lab/scenarios_codezero
import nimagent/lab/scenarios_deep_mission
import nimagent/lab/scenarios_refresh

proc fmtRow(r: LabRow): string =
  alignLeft(r.scenario, 26) & " " & alignLeft(r.variant, 22) & " " & alignLeft(r.budget, 7) &
  " proof=" & (if r.proofVisible: "Y" else: "n") &
  " ok=" & (if r.verdictOk: "Y" else: "n") &
  " verdict=" & alignLeft(r.verdict, 21) &
  " blocks=" & align($r.blocks, 2) & " distr=" & $r.distractorBlocks &
  " irrContra=" & $r.irrelevantContradictionBlocks &
  " tok~" & align($r.estimatedPromptTokens, 5) & "/" & $r.usableBudgetTokens &
  " env~" & $r.envelopeTokens & " leaks=" & $r.leaks & " stale=" & $r.stalePresentedAsCurrent

proc main() =
  var outPath = ""
  for a in commandLineParams():
    if a.startsWith("--out="): outPath = a["--out=".len .. ^1]
  let base = getTempDir() / ("nimagent_ctx_lab_" & $getCurrentProcessId())
  createDir(base)
  defer: removeDir(base)

  var rows: seq[LabRow] = @[]
  rows.add(runDeepLateProof(base / "d1"))
  rows.add(runDeepControl(base / "d2"))
  rows.add(runDeepRevisionChange(base / "d3"))
  rows.add(runDeepInaccessible(base / "d4"))
  rows.add(runDeepLinkOneHop(base / "d5"))
  rows.add(runDeepLinkTwoHops(base / "d6"))
  rows.add(runDeepLinkForbidden(base / "d7"))
  rows.add(runDeepRealMission(base / "d8"))
  rows.add(runNimRed(base / "n1"))
  rows.add(runRefreshComparison(base / "r1"))
  rows.add(runCodeZeroCrossSession(base / "c1"))
  rows.add(runCodeZeroForeignRepo(base / "c2"))

  for r in rows:
    echo fmtRow(r)
  if outPath.len > 0:
    var arr = newJArray()
    for r in rows: arr.add(rowToJson(r))
    writeFile(outPath, pretty(%*{"schemaVersion": 1, "tokensAreEstimates": true, "rows": arr}) & "\n")
    echo "report: ", outPath

main()
