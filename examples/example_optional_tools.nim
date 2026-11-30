## Offline exercise of optional tools (DEM-6). No pandoc/tesseract/whisper required.
import std/[os, json, strutils]
import nimagent
import nimagent/optional_tools
import nimagent/skills/config_packs

proc main() =
  let fixture = "tests/fixtures/optional_tools"
  let doc = readDocumentText(fixture / "docs" / "sample.md")
  echo "doc_reader: ", parseJson(doc)["status"].getStr

  var ocrOpts = defaultOcrOptions()
  ocrOpts.runner = proc(executable: string, args: seq[string],
      workingDir: string = ""): ExternalRunResult =
    discard executable; discard args; discard workingDir
    ExternalRunResult(kind: eokMissingEngine, exitCode: 127, detail: "tesseract absent (demo)")
  echo "ocr missing: ", parseJson(runOcrOnImage(fixture / "docs" / "sample.md", ocrOpts))["status"].getStr

  let packs = loadDistinctConfigPacks(ConfigPackRoots(
    skills: fixture / "skills",
    prompts: fixture / "prompts",
    profiles: fixture / "profiles"
  ))
  echo "config_packs skills=", packs.skills.skills.len,
    " prompts=", packs.prompts.entries.len,
    " profiles=", packs.profiles.profiles.len

  let agent = newAgent(offline = true)
  let tools = missionGoalTools(agent)
  let reg = newToolRegistry()
  for t in tools: reg.register(t)
  let added = waitFor reg.invokeToolRaw("add_mission",
    $(%*{"objective": "Optional tools witness", "makeActive": true}))
  echo "mission_goal: ", parseJson(added)["status"].getStr

  echo "gaps:"
  for g in optionalToolGapReasons():
    echo "  - ", g.id

when isMainModule:
  main()
