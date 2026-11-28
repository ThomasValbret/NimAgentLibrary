import std/[json, options, sequtils, strutils, unittest]
import nimagent
import nimagent/context
import nimagent/roles/profiles
import nimagent/context/[contributors, agent_binding]

type Capture = ref object of LLMProvider
  sent: seq[seq[Message]]

method generate(p: Capture, messages: seq[Message], toolsSchema: JsonNode = nil,
                forceJson: bool = false): Future[Message] {.async.} =
  p.sent.add(messages)
  return assistantMsg("ok")

suite "Host-selected role and context contributions":
  test "one request admits current sources, enforces ceilings, and preserves the previous manifest":
    let p = Capture(options:defaultGenerationOptions())
    let agent = newAgent("example",p,config=AgentConfig(maxContextTokens:8192,enableTracing:false),
      systemPrompt="HOST authority",executionMode=emDirect)
    let primary = newAutonomousContextStore()
    discard primary.putContextSource("primary","Find the primary witness.")
    agent.useContext(primary,4096,256)
    let store = newAutonomousContextStore()
    let first = store.putContextSource("note","FIRST WITNESS",scope="desk")
    var required = false
    var cap = 0
    var pinnedId = first.fragmentId
    var revision = first.revision
    agent.attachContributor(ContextContributor(id:"desk",collect:proc(a:Agent):FragmentContribution =
      FragmentContribution(store:store,allowedScopes: @["desk"], requireComplete:required,
        maxTokens:cap,pins: @[PinnedFragmentRequest(fragmentId:pinnedId,revision:revision)])))
    check agent.runSync("Find primary witness").status == rsCompleted
    let before = agent.lastContextManifest.get
    check before.includedFragments.anyIt(it.contributorId == "desk" and it.revision == first.revision)
    check before.includedFragments.anyIt(it.sourceUri == "primary")
    let wire = p.sent[^1].mapIt(it.content).join("\n")
    check "FIRST WITNESS" in wire and "primary witness" in wire
    var tokens = 0
    for msg in p.sent[^1]: tokens += estimateMessageTokens(p,msg)
    check tokens == before.estimatedPromptTokens and tokens <= before.usableInputBudget
    let second = store.putContextSource("note","SECOND WITNESS",scope="desk")
    check agent.runSync("Find primary again").status == rsCompleted
    check agent.lastContextManifest.get.omittedFragments.anyIt(it.contributorId == "desk" and
      it.omissionReason == "stale_revision_superseded")
    required = true
    let sendsBeforeRefusal = p.sent.len
    for id in [first.fragmentId, "unknown-document"]:
      pinnedId = id
      let denied = agent.runSync("Use the required document")
      check denied.status == rsSuspended and denied.code == "required_contribution_unavailable"
      check agent.lastContextManifest.get.budgetFailureCode == "required_contribution_unavailable"
      check agent.lastContextManifest.get.omittedFragments.anyIt(it.fragmentId == id and
        it.contributorId == "desk" and it.omissionReason == "required_contribution_unavailable")
      check p.sent.len == sendsBeforeRefusal
    pinnedId = first.fragmentId
    revision = second.revision
    cap = 1
    let denied = agent.runSync("Need the complete note")
    check denied.code == "required_contribution_unavailable" and p.sent.len == 2
    check agent.lastContextManifest.get.omittedFragments.anyIt(it.contributorId == "desk" and it.revision == revision)
    check agent.session.tryAcquireSessionRun("busy")
    expect ValueError: agent.removeContributor("desk")
    agent.session.releaseSessionRun("busy")
    agent.removeContributor("desk")
    check agent.runSync("Find primary").status == rsCompleted
    check not agent.lastContextManifest.get.includedFragments.anyIt(it.contributorId == "desk")
    check before.includedFragments.anyIt(it.revision == first.revision)

  test "fixed and editable roles retain host authority, past revisions and run reservations":
    let p = Capture(options:defaultGenerationOptions())
    let config = AgentConfig(maxContextTokens:8192,maxProviderSends:2,enableTracing:false,
      control:some(ControlPolicy(modes:{cmEmbedded}, roles:RoleControls(inspect:true,
        selectable: @["reader","editor"], editableFields: @["style"], maxUserBytes:32,
        allowCustom:true,persist:true))))
    let a = newAgent("portable",p,config=config,systemPrompt="HOST-LOCK",executionMode=emDirect)
    a.attachRoles([RoleProfile(id:"reader",instructions:"READ ONLY"),
      RoleProfile(id:"editor",instructions:"CHECK SOURCES",fields: @[RoleField(name:"style")])],"reader")
    check a.runSync("first turn").status == rsCompleted
    let old = a.lastContextManifest.get
    check old.roleId == "reader"
    check a.controlRole("list") == "reader editor"
    expect ValueError: discard a.controlRole("select","admin")
    expect ValueError: discard a.controlRole("select","editor",channel=cmArguments)
    check a.session.tryAcquireSessionRun("busy")
    expect ValueError: discard a.controlRole("select","editor")
    a.session.releaseSessionRun("busy")
    discard a.controlRole("select","editor")
    let clean = a.controlRole("show")
    expect ValueError: discard a.controlRole("edit","instructions","OVERRIDE")
    expect ValueError: discard a.controlRole("edit","style",repeat("x",33))
    check a.controlRole("show") == clean
    discard a.controlRole("edit","style","PRIVATE-WITNESS")
    check p.sent.len == 1 and a.session.providerSends.reservedCount == 1
    check a.runSync("second turn").status == rsCompleted
    let current = a.lastContextManifest.get
    check current.roleId == "editor" and current.roleRevision != old.roleRevision
    check a.controlRole("show") == "editor " & current.roleRevision
    check "HOST-LOCK" in p.sent[^1][0].content and "CHECK SOURCES" in p.sent[^1][0].content
    check "PRIVATE-WITNESS" notin p.sent[^1][0].content
    check p.sent[^1].anyIt(it.role == Role.User and "PRIVATE-WITNESS" in it.content)
    check a.session.entries.anyIt(it.message.content == "first turn")
    check a.session.providerSends.reservedCount == 2 and not a.tools.hasTool("workShell")
    discard a.controlRole("create","custom")
    discard a.controlRole("edit","style","request an unavailable shell")
    check not a.tools.hasTool("workShell") and a.provider == p and p.sent.len == 2
    check a.lastContextManifest.get.roleRevision == current.roleRevision
    let fixed = newOfflineAgent()
    fixed.attachRoles([RoleProfile(id:"fixed",instructions:"Immutable")],"fixed")
    expect ValueError: discard fixed.controlRole("select","custom")
    expect ValueError: discard fixed.controlRole("edit","style","change")
