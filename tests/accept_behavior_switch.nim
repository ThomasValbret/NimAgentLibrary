## Offline installed-package acceptance. Supply an isolated, clean Git fixture
## with an editable sample.txt containing "repeated\nrepeated\n".
import std/[json, os, asyncdispatch]
import nimagent
import nimagent/adaptation/editing

type Scripted = ref object of LLMProvider
  calls: int

method resolvedModel(p: Scripted): string = "fixture-v1"
method providerKind(p: Scripted): string = "synthetic"
method modelSelectionId(p: Scripted): string = "local-fixture"

method generate(p: Scripted, messages: seq[Message], schema: JsonNode, forceJson: bool,
    opts: GenerationOptions): Future[Message] {.async.} =
  inc p.calls
  var contract: JsonNode
  for tool in schema:
    if tool["function"]["name"].getStr == "workEdit":
      doAssert contract == nil
      contract = tool["function"]["parameters"]["properties"]
  doAssert contract != nil
  if p.calls in [1,5]:
    if p.calls == 5: doAssert contract.hasKey("edits") and not contract.hasKey("oldText")
    return assistantMsg("", @[ToolCall(id: "read" & $p.calls, name:"workRead",arguments: """{"path":"sample.txt"}""")])
  var read: JsonNode
  for message in messages:
    if message.toolName == "workRead": read = parseJson(message.content)
  if p.calls in [2,3,4]:
    doAssert contract.hasKey("oldText")
    let args = %*{"path":"sample.txt","expectedRevision":read["revision"],"oldText":"repeated","newText":"changed"}
    return assistantMsg("", @[ToolCall(id: "bad" & $p.calls,name:"workEdit",arguments: $args)])
  if p.calls == 6:
    let anchor = read["anchors"][1].getStr
    let args = %*{"path":"sample.txt","expectedRevision":read["revision"],
      "edits":[{"op":"replace","first":anchor,"last":anchor,"text":"changed\n"}]}
    return assistantMsg("", @[ToolCall(id:"target",name:"workEdit",arguments: $args)])
  doAssert p.calls == 7
  return assistantMsg("reported")

let root = absolutePath(paramStr(1))
let source = root / "sample.txt"
doAssert readFile(source) == "repeated\nrepeated\n"
let p = Scripted(options: defaultGenerationOptions())
var cfg = defaultConfig()
cfg.maxProviderSends = 7
cfg.enableTracing = false
let agent = newAgent(p, config=cfg)
let editor = agent.bindWorkTools(root, @["sample.txt"])
let profile = profileOf(p, snapshot="fixture-v1", protocol="fixture-structured")
var policy = AdaptivePolicy(mode: pmReactive)
let task = observeEditTask(readFile(source))
doAssert agent.configureEditing(editor,policy,task,profile).technique == "exact"
let refused = agent.runSync("Update the second occurrence")
doAssert refused.code == "stagnation" and p.calls == 4
doAssert readFile(source) == "repeated\nrepeated\n"
let revised = agent.observedTask(task, refused.runId)
let repeated = TaskFact(name:"repeatedRefusal",value:"true",source:tsObserved)
doAssert repeated in revised.facts
policy.allowExperimental = true
policy.qualifications.add Qualification(identityKey:profile.identity.identityKey, domain:"editing",
  technique:"hashline", conditions: @[repeated], evidenceId:"synthetic-regression")
let suggestion = agent.suggestEditSwitch(editor,refused.runId,task,policy,profile)
doAssert suggestion.proposed == esHashline and editor.activeStrategy == esExact
agent.applyEditSwitch(editor,suggestion,task,policy,profile)
doAssert editor.activeStrategy == esHashline
let final = agent.runSync("Update the second occurrence")
doAssert final.status == rsCompleted and p.calls == 7
doAssert readFile(source) == "repeated\nchanged\n"
let exhausted = agent.runSync("Observe again")
doAssert exhausted.status == rsSuspended and p.calls == 7
doAssert agent.session.providerSends.reservedCount == 7
echo "PASS cumulative seven-send budget survived the strategy change"
echo "PASS ambiguous exact refusal three times, idle reselection, active hashline, independent final bytes"
