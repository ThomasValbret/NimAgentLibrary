## External-package oracle. Pass a disposable committed sample.txt containing "ready\n".
import std/[os, json]
import nimagent
import corrective_editor

type NoChange = ref object of LLMProvider
  calls: int
  revision: string

method generate(p: NoChange, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, opts: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  case p.calls
  of 1:
    return assistantMsg("", @[ToolCall(id:"read", name:"workRead",
      arguments:"""{"path":"sample.txt"}""")])
  of 2:
    for m in messages:
      if m.toolName == "workRead":
        p.revision = parseJson(m.content)["revision"].getStr
    doAssert p.revision.len > 0
    let args = %*{"path":"sample.txt","expectedRevision":p.revision,
      "oldText":"ready","newText":"ready"}
    return assistantMsg("", @[ToolCall(id:"edit", name:"workEdit", arguments: $args)])
  else:
    doAssert p.calls == 3
    return assistantMsg("reported")

proc runCase(root, required: string): GoalProgress =
  let provider = NoChange(options: defaultGenerationOptions())
  let target = root / "sample.txt"
  doAssert readFile(target) == "ready\n"
  let verifier: GoalVerifier = proc(g: GoalRecord, agent: Agent): GoalCheckOutcome =
    var receipt: string
    for event in agent.journal.events:
      if event.kind == jekPolicyDecision and event.attributes{"code"}.getStr == "no_change":
        doAssert event.attributes{"reaction"}.getStr == "ccVerify"
        receipt = event.attributes["observedAction"].getStr
    doAssert receipt.len > 0
    if required == "":
      return GoalCheckOutcome(unverifiable:true, detail:"No supplied acceptance criterion")
    GoalCheckOutcome(passed: readFile(target) == required, reviewedActions: @[receipt],
      proofRefs: @[provider.revision], detail:"Compared actual file against the host criterion")
  result = editAndCheck(provider, root, "sample.txt", "Check the setting", verifier)
  doAssert provider.calls == 3 and readFile(target) == "ready\n"

let root = absolutePath(paramStr(1))
doAssert runCase(root,"ready\n").attainment == gaVerifiedSuccess
doAssert runCase(root,"done\n").attainment == gaProgressObserved
doAssert runCase(root,"").attainment == gaUnverifiable
echo "PASS identical no-op receipt with three independent business verdicts"
