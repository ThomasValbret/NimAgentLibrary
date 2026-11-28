## examples/nimred_state_lab.nim - NimRed applicable-state reconstruction, native No-SQL profile
##
## Built with `-d:release -d:nimagentNoNetwork -u:ssl` this binary links ZERO SQL, ZERO HTTP client
## and calls ZERO model: observations arrive in every order, the local rule rebuilds the applicable
## state (also after a restart: index and relations are reloaded from durable storage only).
##
##   nim c -r -d:release -d:nimagentNoNetwork -u:ssl --path:src examples/nimred_state_lab.nim

import std/[json, os, times]
import nimagent/lab/context_lab
import ./context_lab/scenarios_nimred

proc main() =
  let base = getTempDir() / ("nimred_state_lab_" & $getCurrentProcessId())
  createDir(base)
  defer: removeDir(base)
  let rows = runNimRed(base)
  var arr = newJArray()
  var okByVariant = newJObject()
  var totals = newJObject()
  for r in rows:
    arr.add(rowToJson(r))
    if not totals.hasKey(r.variant): totals[r.variant] = %0
    if not okByVariant.hasKey(r.variant): okByVariant[r.variant] = %0
    totals[r.variant] = %(totals[r.variant].getInt() + 1)
    if r.verdictOk: okByVariant[r.variant] = %(okByVariant[r.variant].getInt() + 1)
  echo $(%*{
    "demo": "nimred_state_lab", "sqlLinked": false, "networkUsed": false, "llmUsed": false,
    "rows": arr, "correctByVariant": okByVariant, "totalByVariant": totals
  })

main()
