## Local records host, compiled independently of the optional selection interface.
import std/[json, options, os, sequtils, strutils]
import nimagent
import nimagent/controls/declarations
import nimagent/runtime/inspection
import nimagent/roles/profiles
import nimagent/context/project_guidance
import nimagent/workspace/[scopes, project_policy]

let root = paramStr(1)
let store = newFileStorageBackend(paramStr(2), "records")
let resume = paramStr(3) == "resume"
doAssert store.hasStoredState() == resume
let session = recoverSession(store)
let projection = paramCount() == 4
var operations = {FileOperation.readFile, createFile, moveFile}
if projection:
  operations = {}
  for selected in parseFile(paramStr(4)):
    operations.incl(parseEnum[FileOperation](selected.getStr))
let workspace = newWorkspaceScopes(ScopePolicy(mode: singleRoot,
  roots: @[FileGrant(root: root, operations: operations)], confirmations: {}))
workspace.bindSession(session)
let tools = workspace.scopeTools()
let channels = {cmEmbedded}
let count = hostSetting("count", "Records per page", 2, channels, channels,
  persistent = true, accepts = proc(n: int): bool = n in 1..4)
let config = AgentConfig(enableTracing: false, maxContextTokens: 4096,
  maxProviderPosts: 3, control: some(ControlPolicy(modes: channels, commands: count.declarations())))
let agent = if projection:
  buildAgent("Records", AgentOptions(offline: true, executionMode: emDirect,
    config: config, session: session, tools: tools))
else:
  newAgent("Records", config = config, session = session, storage = store,
    tools = newToolRegistry(tools, requireExplicitPermissions = true), offline = true, executionMode = emDirect)
agent.attachRoles([RoleProfile(id: "curator", instructions: "Track record provenance.")], "curator")
let targets = if projection: agent.tools.guidanceTargets()
              else: @[
                GuidanceTarget(tool: "scopeReadFile", fields: @["path"], absolutePaths: true),
                GuidanceTarget(tool: "scopeCreateFile", fields: @["path"], absolutePaths: true, beforeEffect: true),
                GuidanceTarget(tool: "scopeMoveFile", fields: @["path", "destination"], absolutePaths: true, beforeEffect: true)]
agent.attachProjectGuidance(root, defaultProjectFilePolicy(), ProjectGuidance(
  names: @["CATALOG.md"], targets: targets, admitsSource: proc(root, path: string): bool = true))

proc issue(name: string, args: JsonNode): ToolDispatchResult =
  waitFor agent.dispatchToolCall(ToolCall(id: name, name: name, arguments: $args),
    "local records", agent.journal.newRunId(), decisionSource = "user:cmEmbedded")

doAssert not agent.tools.hasTool("scopeDeleteFile")
if paramStr(3) == "read-only":
  let denied = issue("scopeCreateFile", %*{"path": root/"unapproved", "content": "x"})
  doAssert denied.state == asDenied and denied.diagnosticCode == "wrong_tool"
  doAssert not fileExists(root/"unapproved")
  echo agent.constructionManifest()
  store.close()
  quit(0)
if not resume:
  let issued = issue("scopeCreateFile", %*{"path": root/"record", "content": "N4"})
  doAssert issued.state == asCompleted and readFile(root/"record") == "N4"
  session.setFact("first-action", issued.actionId)
  doAssert (waitFor agent.invokeControl("count", "3")) == "3"
else:
  doAssert agent.journal.events.anyIt(it.kind == jekToolCompleted and
    it.actionId == session.getFact("first-action") and it.sessionId == "records")
  doAssert (waitFor agent.invokeControl("show-count")) == "3"
let data = issue("scopeReadFile", %*{"path": root/"record"})
doAssert data.state == asCompleted
let body = parseJson(data.rawOutput)
doAssert body["content"].getStr == "N4"
let move = issue("scopeMoveFile", %*{"path": root/"record", "destination": root/"section/new",
  "revision": body["revision"]})
doAssert move.state == asDenied and move.diagnosticCode == "tool_forbidden"
doAssert "refreshed project guidance" in move.rawOutput
doAssert readFile(root/"record") == "N4" and not fileExists(root/"section/new")
var req = DecisionContextRequest(purpose: "Read guidance", maxContextTokens: 4096, reservedOutputTokens: 512)
agent.collectContributions(req)
let decision = prepareContext(req, session = session, toolsSchema = agent.getEffectiveToolsSchema())
doAssert decision.ok and decision.manifest.roleId == "curator"
doAssert decision.manifest.includedFragments.anyIt(it.sourceUri == "section/CATALOG.md" and
  it.revision == computeContentSha256("Keep accession numbers.") and it.completeSource)
echo agent.constructionManifest()
store.close()
