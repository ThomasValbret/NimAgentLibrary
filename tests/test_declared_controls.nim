import std/[options, strutils, unittest]
import nimagent
import nimagent/controls/declarations
import nimagent/cli/agentcli
import nimagent/cli/tui_view

type Detail = enum brief, full

suite "declared controls":
  test "channel, argument and idle checks precede the host setter":
    var level = brief
    let choice = declareControl[Detail]("detail", "Output detail", {cmArguments, cmEmbedded},
      proc(a: Agent, value: Detail, ch: ControlMode): Future[string] {.async.} =
      level = value
      return $value)
    let name = declareQuery("identity", "Fixed identity", {cmInteractive, cmEmbedded}, proc(a: Agent): string = a.name)
    let cfg = AgentConfig(control: some(ControlPolicy(modes: {cmArguments, cmEmbedded}, commands: @[choice, name])))
    let a = newAgent("maintenance", config = cfg, offline = true)
    check "--detail=brief|full" in a.cliHelpText
    check "/identity" notin a.cliHelpText
    check (waitFor a.invokeControl("detail", "full")) == "full"
    check (waitFor a.invokeControl("identity")) == "maintenance"
    check (waitFor a.runCliMain(@["--detail=brief"])) == 0
    check level == brief
    check (waitFor a.runCliMain(@["--detail=bad"])) == 64
    check (waitFor a.runCliMain(@["--identity"])) == 64
    check (waitFor a.runCliMain(@["--detail=full", "unexpected"])) == 64
    check a.session.tryAcquireSessionRun("busy")
    expect ValueError: discard waitFor a.invokeControl("detail", "full")
    a.session.releaseSessionRun("busy")
    check level == brief
    check a.session.entries.len == 0
    expect ValueError:
      discard newAgent("invalid", offline = true, config = AgentConfig(control: some(
        ControlPolicy(modes: {cmEmbedded}, commands: @[choice, choice]))))

suite "module-owned controls":
  test "one typed parameter works on both channels and belongs to each agent instance":
    var installs = 0
    let module = operatorModule(proc(): ModuleInstance =
      var current = brief
      result.commands = @[declareControl[Detail]("detail", "Detail level", operatorChannels,
        proc(a: Agent, value: Detail, channel: ControlMode): Future[string] {.async.} =
          current = value
          return $value, startupSetting = true),
        declareQuery("current-detail", "Effective detail", operatorChannels, proc(a: Agent): string = $current)]
      result.attach = proc(a: Agent) = inc installs)
    let cfg = AgentConfig(control: some(ControlPolicy(modes: operatorChannels, modules: @[module])))
    check installs == 0
    let first = newAgent("first", offline=true, config=cfg)
    let second = newAgent("second", offline=true, config=cfg)
    check installs == 2
    check "/detail brief|full" in first.cliHelpText
    check "--detail=brief|full" in first.cliHelpText
    check (waitFor first.runCliMain(@["--detail=full", "--current-detail"])) == 0
    check (waitFor first.invokeControl("current-detail", channel=cmInteractive)) == "full"
    check (waitFor second.invokeControl("current-detail", channel=cmInteractive)) == "brief"
    expect ValueError: discard waitFor first.invokeControl("detail", "full", channel=cmEmbedded)
    expect ValueError: discard newAgent("duplicate", offline=true, config=AgentConfig(control:
      some(ControlPolicy(modes: operatorChannels, modules: @[module,module]))))

import std/[json, sequtils]
import nimagent/context/practices
import nimagent/skills/skill_manager

type SnapshotProvider = ref object of LLMProvider
  requests: seq[seq[Message]]

method generate(p: SnapshotProvider, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  p.requests.add(messages)
  return assistantMsg("observed")

suite "Practice admission and preparation":
  test "a pending sensitive effect waits for the full current practice and leaves the previous decision intact":
    var effects = 0
    let tool = Tool(name: "publishItem", description: "Record one fixture effect", schema: %*{"type": "object",
        "properties": {}},
      action: proc(args: JsonNode): Future[string] {.async.} =
      inc effects
      return "done")
    let p = SnapshotProvider(options: defaultGenerationOptions())
    let catalog = newPracticeCatalog(PracticePolicy(catalog: @[
      Practice(skill: Skill(name: "publication", content: "REVIEW_REQUIRED"), keywords: @["publication"],
          beforeTools: @["publishItem"]),
      Practice(skill: Skill(name: "style", content: "OPTIONAL_STYLE"), optional: true, editable: true)]))
    let cfg = AgentConfig(control: some(ControlPolicy(modes: {cmEmbedded}, commands: catalog.practiceControls({
        cmEmbedded}))),
      enableTracing: false, maxContextTokens: 8192)
    let a = newAgent("archive", p, config = cfg, tools = newToolRegistry([tool]), executionMode = emDirect)
    a.attachPractices(catalog)
    check a.runSync("read index").status == rsCompleted
    let first = a.lastContextManifest.get
    check not p.requests[0].anyIt("REVIEW_REQUIRED" in it.content)
    let call = ToolCall(id: "one", name: "publishItem", arguments: "{}")
    let denied = waitFor a.dispatchToolCall(call, "publish", a.journal.newRunId())
    check denied.state == asDenied and "Review the required practice" in denied.denial.reason and effects == 0
    check a.runSync("continue").status == rsCompleted
    let admitted = a.lastContextManifest.get
    check admitted.includedFragments.anyIt(it.sourceUri == "practice/publication" and it.completeSource)
    check p.requests[^1].anyIt("REVIEW_REQUIRED" in it.content)
    check (waitFor a.dispatchToolCall(call, "publish", a.journal.newRunId())).state == asCompleted
    check effects == 1
    expect ValueError: discard waitFor a.invokeControl("practice", """{"op":"disable","id":"publication"}""")
    check (waitFor a.invokeControl("practice", """{"op":"disable","id":"style"}""")) == "updated"
    check a.runSync("continue").status == rsCompleted
    check a.lastContextManifest.get.preparations{"practices", "status"}.getStr == "prepared"
    check a.runSync("continue").status == rsCompleted
    check a.lastContextManifest.get.preparations{"practices", "status"}.getStr == "reused"
    check not first.includedFragments.anyIt(it.sourceUri == "practice/publication")
    check first.stablePrefixSha256 == admitted.stablePrefixSha256


suite "terminal presentation uses the declared control surface":
  test "longest exact module name wins, prefixes do not dispatch":
    let parent=ControlDeclaration(id:"git",description:"group")
    let status=ControlDeclaration(id:"git-status",interactiveName:"git status",description:"inspect")
    let detail=ControlDeclaration(id:"detail",parameter:"int",description:"detail",choices: @["1","2"])
    let items= @[parent,status,detail]
    check matchOperatorControl(items,"git status")==1
    check matchOperatorControl(items,"git-status")==1
    check matchOperatorControl(items,"git status extra")==1
    check matchOperatorControl(items,"git-stat")== -1
    check matchOperatorControl(items,"detailish")== -1
    check operatorArgument(status,"git status extra")=="extra"
    check paletteMatches(items,"git ").len==1
    check paletteMatches(items,"detail")== @["/detail 1|2  detail"]
    check paletteMatches(items,"secret").len==0
  test "palette reflects only selected control channel and installed modules":
    let item=declareQuery("identity","identity",{cmInteractive},proc(a:Agent):string=a.name)
    let cfg=AgentConfig(control:some(ControlPolicy(modes:{cmInteractive},commands: @[item])))
    let a=newAgent("ui",offline=true,config=cfg)
    check paletteMatches(a.controlSurface(cmInteractive),"")== @["/identity  identity"]
    check a.controlSurface(cmArguments).len==0
