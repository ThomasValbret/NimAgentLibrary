## Integration fixture. The graph process never links the agent or its callbacks.
import std/[json, os]
import nimagent

type CatalogFixture = ref object of LLMProvider
method generate(p: CatalogFixture, messages: seq[Message], toolsSchema: JsonNode,
                forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  if messages[^1].role == Role.Tool: return assistantMsg(messages[^1].content)
  return assistantMsg("", @[ToolCall(id:"catalog", name:"lookup", arguments:"{}")])

llmTool "Return catalog version", secAlways, {tpReadOnly, tpNoNetwork, tpRequiresConfirmation}:
  proc lookup(): string = "edition-7"

proc send(frame: JsonNode) =
  stdout.writeLine($frame)
  stdout.flushFile()

let input = parseJson(stdin.readLine())
let store = newFileStorageBackend(paramStr(1), "authorized-catalog")
let resume = input["resume"].getBool
if store.hasStoredState() != resume: quit("Session selection mismatch", 1)
let a = buildAgent("catalog", AgentOptions(provider:CatalogFixture(options:defaultGenerationOptions()),
  storage:store, tools: @[lookupTool()], config:AgentConfig(maxProviderSends:2,enableTracing:false)))
a.approvalHandler = proc(r: ApprovalRequest): Future[ApprovalDecision] {.async.} =
  send(%*{"frame":"approval", "session":r.sessionId, "run":r.runId, "action":r.actionId, "tool":r.toolName})
  let answer = parseJson(stdin.readLine())
  return ApprovalDecision(sessionId:answer["session"].getStr, runId:answer["run"].getStr,
    actionId:answer["action"].getStr, decisionId:answer["decisionId"].getStr, approved:answer["approved"].getBool)
let sub = a.observe(proc(e:JournalEvent) =
  send(%*{"frame":"info","kind": $e.kind,"action":e.actionId,"run":e.runId,"session":e.sessionId}))
let reply = waitFor a.runResult(input["objective"].getStr)
sub.close()
var unresolved = newJArray()
for action in a.journal.indeterminateActions(): unresolved.add(%action.actionId)
send(%*{"frame":"result","session":a.session.sessionId,"run":reply.runId,"status": $reply.status,
  "text":reply.text,"code":reply.code,"unresolved":unresolved})
store.close()
