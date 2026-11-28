## Two independent hosts in one process, deliberately sharing a transport allowance.
import std/[options, sequtils, strutils]
import nimagent
import nimagent/controls/declarations
import nimagent/roles/profiles
import nimagent/utils/provider_send_registry

type DeskProvider = ref object of LLMProvider
  gate: Future[void]
  label: string
  calls: int

method generate(p: DeskProvider, messages: seq[Message], toolsSchema: JsonNode,
    forceJson: bool, requestOptions: GenerationOptions): Future[Message] {.async.} =
  discard reserveSsePost(requestOptions.sendRegistry, p.label & $p.calls)
  inc p.calls
  await p.gate
  return assistantMsg(p.label)

llmTool "Return current unit", secStandard, {tpReadOnly, tpNoNetwork}:
  proc unit(): string = "day"

proc main() {.async.} =
  let shared = newProviderSendRegistry(3)
  let inbox = DeskProvider(label: "Inbox", gate: newFuture[void](), sendRegistry: shared)
  let diary = DeskProvider(label: "Diary", gate: newFuture[void](), sendRegistry: shared)
  let a = buildAgent("Mail", AgentOptions(provider: inbox, executionMode: emDirect,
    config: AgentConfig(enableTracing: false, maxProviderSends: 1, maxProviderPosts: 1)))
  let modes = {cmEmbedded}
  let format = hostSetting("brief", "Short output", true, modes, modes)
  let b = newAgent("Calendar", provider = diary, tools = [unitTool()], executionMode = emReAct,
    config = AgentConfig(enableTracing: false, maxSteps: 0, maxProviderPosts: 2,
      control: some(ControlPolicy(modes: modes, commands: format.declarations()))))
  b.attachRoles([RoleProfile(id: "scheduler", instructions: "Describe times.")], "scheduler")
  doAssert a.name != b.name and a.session.sessionId != b.session.sessionId
  doAssert a.storage != b.storage and a.journal != b.journal and a.tools != b.tools
  doAssert not a.tools.hasTool("unit") and b.tools.hasTool("unit")
  doAssert a.activeRoleId.len == 0 and b.activeRoleId == "scheduler"
  doAssert a.controlSurface(cmEmbedded).len == 0
  doAssert (await b.invokeControl("brief", "false")) == "false"
  let first = a.runResult("Sort mail")
  let second = b.runResult("Check dates")
  doAssert not first.finished and not second.finished and shared.reservedCount() == 2
  diary.gate.complete()
  let written = await second
  doAssert not first.finished and written.status == rsCompleted and written.text == "Diary"
  inbox.gate.complete()
  let read = await first
  doAssert read.status == rsCompleted and read.text == "Inbox"
  let refusal = await a.runResult("Another message")
  doAssert refusal.status == rsSuspended and refusal.code == RunCodeProviderSendExhausted
  let extra = await b.runResult("Next appointment")
  doAssert extra.status == rsCompleted and extra.text == "Diary"
  doAssert shared.reservedCount() == 3 and inbox.calls == 1 and diary.calls == 2
  doAssert a.session.providerPosts != b.session.providerPosts
  doAssert a.session.providerPosts.reservedCount() == 1 and b.session.providerPosts.reservedCount() == 2
  doAssert a.session.entries.anyIt(it.message.content == "Sort mail")
  doAssert not b.session.entries.anyIt(it.message.content == "Sort mail")
  doAssert b.session.entries.anyIt(it.message.content == "Next appointment")
  doAssert not a.session.entries.anyIt(it.message.content == "Next appointment")
  for (agent, outcome) in [(a, read), (b, written), (b, extra)]:
    doAssert agent.journal.events.anyIt(it.kind == jekRunCompleted and
      it.runId == outcome.runId and it.sessionId == agent.session.sessionId)
  doAssert (await b.invokeControl("show-brief")) == "false" and a.activeRoleId.len == 0

waitFor main()
echo "Independent sessions, effects and controls; shared transport reservations 1 + 2."
