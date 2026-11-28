## Installed consumer. Invoke write then reopen in separate processes on one Git fixture.
import std/[asyncdispatch, json, options, os, strutils]
import nimagent
import nimagent/adaptation/editing
import nimagent/context/presentation
import nimagent/normalization/normalizer

const
  instruction = "Use the revision returned by workRead."
  before = "repeated\nrepeated\n"
  after = "repeated\nchanged\n"
  patch = "diff --git a/sample.txt b/sample.txt\n--- a/sample.txt\n+++ b/sample.txt\n@@ -1,2 +1,2 @@\n repeated\n-repeated\n+changed"
  prefix = "<host-arguments>"
  suffix = "</host-arguments>"

type Fixture = ref object of LLMProvider
  turns: int
  strategy: EditStrategy

proc proposal(strategy: EditStrategy, read: JsonNode): JsonNode =
  result = %*{"path":"sample.txt","expectedRevision":read["revision"]}
  if strategy == esPatch:
    result["patch"] = %patch
  else:
    let line = read["anchors"][1]
    result["edits"] = %*[{"op":"replace","first":line,"last":line,"text":"changed\n"}]

method generate(p: Fixture, messages: seq[Message], schema: JsonNode = nil,
                forceJson = false): Future[Message] {.async.} =
  inc p.turns
  doAssert instruction in messages[0].content
  doAssert schema.len == 2
  var editCount = 0
  for spec in schema:
    if spec{"function","name"}.getStr == "workEdit":
      inc editCount
      let properties = spec["function"]["parameters"]["properties"]
      doAssert properties.hasKey(if p.strategy == esPatch: "patch" else: "edits")
    else: doAssert spec{"function","name"}.getStr == "workRead"
  doAssert editCount == 1
  case p.turns
  of 1:
    return assistantMsg("", @[ToolCall(id:"read",name:"workRead",arguments:"""{"path":"sample.txt"}""")])
  of 2:
    doAssert messages[^1].role == Role.Tool and messages[^1].toolCallId == "read"
    let args = proposal(p.strategy, parseJson(messages[^1].content))
    return assistantMsg("", @[ToolCall(id:"edit",name:"workEdit",arguments:prefix & $args & suffix)])
  of 3:
    doAssert messages[^1].role == Role.Tool and messages[^1].toolCallId == "edit"
    doAssert parseJson(messages[^1].content)["applied"].getBool
    let call = messages[^2].toolCalls[0]
    doAssert call.id == "edit" and prefix notin call.arguments
    return assistantMsg("reported")
  else: raise newException(ValueError, "Unexpected inference")

proc verify(agent: Agent, p: Fixture, mode: string) =
  var original, executed, messageId, inference, action: string
  var observed: JsonNode
  for entry in agent.session.entries:
    if entry.message.toolName == "workRead": observed = parseJson(entry.message.content)
    if entry.originalToolArguments.len > 0:
      doAssert entry.originalToolArguments.len == 1 and entry.originalToolArguments[0].callIndex == 0
      doAssert messageId.len == 0 and entry.message.toolCalls[0].id == "edit"
      original = entry.originalToolArguments[0].arguments
      executed = entry.message.toolCalls[0].arguments
      messageId = entry.messageId
  let args = proposal(p.strategy, observed)
  doAssert original == prefix & $args & suffix
  if p.strategy == esPatch: args["patch"] = %(patch & "\n")
  doAssert executed == $args
  var rules, selections, requests, completed = 0
  for event in agent.journal.events:
    let a = event.attributes
    if a{"technique"} != nil:
      inc selections
      doAssert a["technique"].getStr == mode and a["rule"].getStr == "host_override"
      doAssert a["decisionDigest"].getStr == agent.session.getFact(BehaviorFact)
      doAssert a["schemaDigest"].getStr == sha256Hex($agent.getEffectiveToolsSchema())
    if a{"sessionMessageId"}.getStr != messageId: continue
    doAssert a["callIndex"].getInt == 0
    doAssert original notin $a and executed notin $a
    case event.kind
    of jekPolicyDecision:
      doAssert a["callId"].getStr == "edit" and a["version"].getStr == "1"
      doAssert a["rule"].getStr in ["host.args","git.terminal-lf"] and a["validator"].getStr.len > 0
      if rules == 0:
        inference = event.parentActionId
        doAssert a["inputSha256"].getStr == sha256Hex(original)
      inc rules
    of jekToolRequested:
      inc requests
      action = event.actionId
      doAssert event.parentActionId == inference and a["argumentsSha256"].getStr == sha256Hex(executed)
    of jekToolCompleted:
      inc completed
      doAssert event.actionId == action and event.parentActionId == inference
      if p.strategy == esPatch: doAssert a["normalizedPatch"]["applied"].getBool
    else: discard
  doAssert rules == (if p.strategy == esPatch: 2 else: 1)
  doAssert inference.len > 0 and action.len > 0 and requests == 1 and completed == 1 and selections == 3
  doAssert agent.session.providerSends.reservedCount == 3 and agent.session.providerPosts.reservedCount == 0

proc main() =
  if paramCount() != 4 or paramStr(1) notin ["write","reopen"] or paramStr(2) notin ["hashline","patch"]:
    quit("write|reopen hashline|patch WORKTREE STORE", 64)
  let mode = paramStr(2)
  let writing = paramStr(1) == "write"
  let root = paramStr(3)
  let strategy = if mode == "patch": esPatch else: esHashline
  let store = newFileStorageBackend(paramStr(4), "composed-editor")
  defer: store.close()
  var cfg = defaultConfig()
  cfg.maxProviderSends = 3
  cfg.enableTracing = false
  let p = Fixture(strategy: strategy)
  let agent = newAgent(p, storage=store, config=cfg)
  let editor = agent.bindWorkTools(root,@["sample.txt"],if writing: esExact else: strategy)
  let task = TaskProfile(domain:"editing",requiredAction:"workEdit",relevantTools: @["workRead","workEdit"])
  var view = agent.presentationOptions()
  view.tools = some(@["workRead","workEdit"])
  view.setPrompt("worktools","module.instruction",PromptChange(replacement:some(instruction)))
  agent.configurePresentation(view)
  var rules = defaultNormalization()
  rules.putRule(envelopeRule("host.args","1",prefix,suffix,"workEdit"))
  agent.enableNormalization(rules)
  if writing:
    agent.configureEditing(editor,AdaptivePolicy(mode:pmFixed),task)
    var refused = false
    try: editor.forceEditStrategy(agent,strategy)
    except ValueError: refused = true
    doAssert refused and editor.activeStrategy == esExact and editor.forcedStrategy.isNone
  agent.configureEditing(editor,AdaptivePolicy(mode:pmFixed, overrideTechnique:mode),task)
  editor.forceEditStrategy(agent,strategy)
  doAssert agent.session.getFact("_nimagent.editor.pin") == $strategy
  if writing:
    doAssert readFile(root / "sample.txt") == before
    doAssert agent.runSync("Update the second line").status == rsCompleted and p.turns == 3
  doAssert readFile(root / "sample.txt") == after
  verify(agent,p,mode)
  if not writing:
    doAssert agent.runSync("Observe again").code == RunCodeProviderSendExhausted and p.turns == 0
  echo "PASS ", paramStr(1), " ", mode, " original, projection, journal, budget and final bytes"

main()
