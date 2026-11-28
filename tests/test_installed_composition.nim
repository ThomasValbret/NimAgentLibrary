## Consumer programs and fixture compile together outside the source checkout.
import std/[os, json, strutils]
import nimagent
import nimagent/tools/work_tools
import nimagent/lab/comparison
import nimagent/cli/agentcli
import coding, duration

type Fixture = ref object of LLMProvider
  calls: int
  editing: bool

method generate(p: Fixture, messages: seq[Message], toolsSchema: JsonNode = nil,
    forceJson: bool = false): Future[Message] {.async.} =
  inc p.calls
  if p.editing:
    if messages[^1].role != Role.Tool:
      return assistantMsg("", @[ToolCall(id:"read",name:WorkReadToolName,arguments:"{\"path\":\"sample.nim\"}")])
    if messages[^1].toolName == WorkEditToolName:
      return assistantMsg("", @[ToolCall(id:"verify", name:WorkCommandToolName, arguments:"{\"commandId\":\"test\"}")])
    if messages[^1].toolName == WorkCommandToolName:
      let checked = parseJson(messages[^1].content)
      doAssert checked["status"].getStr == "ok" and checked["exitCode"].getInt == 0
      return assistantMsg("finished")
    let read = parseJson(messages[^1].content)
    let anchor = read["anchors"][0]
    let proposal = %*{"path":"sample.nim","expectedRevision":read["revision"],
      "edits":[{"op":"replace","first":anchor,"last":anchor,"text":"func answer*(): int = 42\n"}]}
    return assistantMsg("", @[ToolCall(id:"edit", name:WorkEditToolName, arguments: $proposal)])
  if messages[^1].role == Role.Tool: return assistantMsg(messages[^1].content)
  return assistantMsg("", @[ToolCall(id:"convert", name:"minutes", arguments:"{\"hours\":2}")])

when isMainModule:
  if paramStr(1) == "--cli":
    let store = newFileStorageBackend(paramStr(2), "duration")
    let agent = durationAgent(Fixture(options: defaultGenerationOptions()), store)
    let status = waitFor agent.runCliMain(commandLineParams()[2..^1])
    store.close()
    quit(status)
  let repo = paramStr(1)
  let editor = Fixture(options: defaultGenerationOptions(), editing: true)
  let testCommand = approvedCommand("test", "nim", @["c","-r","--hints:off",
    "-o:" & (paramStr(2) / "checked-answer"), "test_answer.nim"])
  let codeAgent = codingAgent(editor, repo, @["sample.nim"], esHashline, @[testCommand])
  let changed = codeAgent.runTowardGoalSync("Correct answer() and run the approved test")
  doAssert changed.attainment == gaFinalAnswerReceived and editor.calls == 4
  doAssert readFile(repo / "sample.nim") == "func answer*(): int = 42\n"
  let fixture = Fixture(options: defaultGenerationOptions())
  let assistant = durationAgent(fixture)
  let response = assistant.runTowardGoalSync("Convert two hours to minutes")
  doAssert response.run.text == "120" and response.attainment == gaFinalAnswerReceived
  doAssert fixture.calls == 2 and not assistant.tools.hasTool(WorkEditToolName)
  let experiment = newComparison(repo, "inspect", @["sample.nim"])
  let rows = experiment.compare([esExact, esHashline], paramStr(2),
    proc(root: string): bool = readFile(root / "sample.nim") == "func answer*(): int = 40\n",
    proc(t: ComparisonTrial): JsonNode = %*{"toolCount": t.agent.tools.getToolsSchema().len})
  doAssert rows[0]["session"] != rows[1]["session"] and rows[0]["base"] == rows[1]["base"]
  for row in rows:
    doAssert row["verified"].getBool and row["providerSends"].getInt == 0
  echo "PASS installed composition"
