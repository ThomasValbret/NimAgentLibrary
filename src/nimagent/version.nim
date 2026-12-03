## Package version announced at runtime (MCP clientInfo, diagnostics).
## Prefer NimblePkgVersion when Nimble injects it; otherwise parse nimagent.nimble
## at compile time so `--path:src` builds stay aligned with the manifest.
import std/[os, strutils]

func parseNimbleVersion(content: string): string {.compileTime.} =
  for line in content.splitLines:
    let t = line.strip()
    if t.startsWith("version"):
      let q1 = t.find('"')
      let q2 = t.rfind('"')
      if q1 >= 0 and q2 > q1:
        return t[q1 + 1 ..< q2]
  raise newException(ValueError, "version field missing in nimagent.nimble")

const NimAgentVersion* =
  when declared(NimblePkgVersion):
    NimblePkgVersion
  else:
    parseNimbleVersion(staticRead(currentSourcePath.parentDir() / "../../nimagent.nimble"))
