## A fixed, two-edit script uses the feedback when present and otherwise rereads.
import std/[os, json, tempfiles, strutils]
import nimagent
import nimagent/tools/work_tools
import nimagent/workspace/fingerprint

let root = createTempDir("feedback-", "")
proc git(args: openArray[string]) =
  let r = runGit(root,args)
  doAssert r.exitCode == 0,r.output
git(["init","-q"])
const path = "example.txt"
const original = "one\ntwo\nthree\n"
writeFile(root / path,original)
git(["add",path])
git(["-c","user.email=test@invalid","-c","user.name=fixture","commit","-qm","base"])
for strategy in [esExact,esPatch,esHashline]:
  for enriched in [false,true]:
    writeFile(root / path,original)
    let agent = newAgent(offline = true)
    var limits = defaultWorkToolLimits()
    limits.enrichedFeedback = enriched
    agent.bindWorkTools(root, @[path], strategy, limits=limits,stateDir=root.parentDir / (root.lastPathPart & "-state"))
    var reads, edits, toolBytes: int
    proc call(name:string,args:JsonNode): JsonNode =
      let d = waitFor agent.dispatchToolCall(ToolCall(id:name,name:name,arguments: $args),"feedback","fixture")
      doAssert d.state == asCompleted,d.rawOutput
      toolBytes += d.rawOutput.len
      if name == WorkReadToolName: inc reads else: inc edits
      parseJson(d.rawOutput)
    var view = call(WorkReadToolName,%*{"path":path})
    var rev = view["revision"]
    var anchor = if strategy == esHashline: view["anchors"][1].getStr else: ""
    for turn in 0..1:
      let originalLine = ["two","deux"][turn]
      let next = ["deux","zwei"][turn]
      var proposal = %*{"path":path,"expectedRevision":rev}
      case strategy
      of esExact:
        proposal["oldText"] = %originalLine
        proposal["newText"] = %next
      of esPatch:
        proposal["patch"] = %("diff --git a/example.txt b/example.txt\n--- a/example.txt\n+++ b/example.txt\n@@ -1,3 +1,3 @@\n one\n-" & originalLine & "\n+" & next & "\n three\n")
      of esHashline:
        proposal["edits"] = %*[{"op":"replace","first":anchor,"last":anchor,"text":next & "\n"}]
        if turn == 0:
          let bad = proposal.copy
          bad["edits"][0]["first"] = %"2:00000000"
          let denied = call(WorkEditToolName,bad)
          doAssert denied["code"].getStr == "invalid_anchor"
          if enriched: doAssert denied["diagnostic"]["candidates"].len == 3
          doAssert readFile(root / path) == original
      of esDeclared: doAssert false
      let output = call(WorkEditToolName,proposal)
      doAssert output{"applied"}.getBool,$output
      rev = output["revision"]
      if enriched:
        let region = output["feedback"]["regions"][0]
        doAssert region["after"][1]["text"].getStr == next & "\n"
        if strategy == esHashline: anchor = region["after"][1]["anchor"].getStr
      elif turn == 0:
        view = call(WorkReadToolName,%*{"path":path})
        if strategy == esHashline: anchor = view["anchors"][1].getStr
    doAssert readFile(root / path) == "one\nzwei\nthree\n"
    echo $(%*{"strategy": $strategy,"enriched":enriched,"reads":reads,"proposals":edits,
      "toolResultBytes":toolBytes,"verified":true,"sends":0,"modelQuality":newJNull()})
removeDir(root)
removeDir(root.parentDir / (root.lastPathPart & "-state"))
