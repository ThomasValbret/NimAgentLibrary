import std/[os, strutils]
import nimagent
var throws = false
var effects = 0
llmTool("Awaiting typed calculation", async = true):
  proc add(a, b: int): int =
    await sleepAsync(1)
    inc effects
    if throws: raise newException(ValueError, "failure after await")
    return a + b

for asynchronous in [false, true]:
  for scenario in ["completed", "partial", "blocked", "suspended", "failure", "timeout", "tool-error", "bad-args"]:
    throws = scenario == "tool-error"
    effects = 0
    let p = newOpenAIProvider(apiKey = "fixture", model = scenario, baseUrl = getEnv("NIMAGENT_FIXTURE_URL"))
    p.options.maxRetries = 0
    p.options.timeoutMs = if scenario == "timeout": 25 else: 1000
    let a = newAgent(p, tools = [addTool()], config = AgentConfig(enableTracing: false,
      maxSteps: (if scenario == "suspended": 1 else: 10), maxProviderPosts: 4))
    if scenario == "blocked":
      a.hooks.beforeInference = proc(agent: Agent, messages: seq[Message]): Future[bool] {.async.} = return false
    let reply = if asynchronous: waitFor a.runResult("calculate") else: a.runSync("calculate")
    let expected = case scenario
      of "partial": rsPartial
      of "blocked": rsBlocked
      of "suspended", "tool-error": rsSuspended
      of "failure", "timeout": rsFailed
      else: rsCompleted
    doAssert reply.status == expected, scenario & ": " & $reply.status & " " & reply.message
    if scenario == "timeout":
      doAssert "timed out" in reply.message
      doAssert a.session.providerPosts.reservedCount == 1
    if scenario in ["tool-error", "bad-args"]:
      doAssert a.toolActions(reply).len == 1
      let action = a.toolActions(reply)[0]
      doAssert action.state == (if scenario == "tool-error": asStartedIndeterminate else: asDenied)
      if scenario == "tool-error":
        doAssert a.journal.indeterminateActions.len == 1
        doAssert "reconcile" in reply.message.toLowerAscii
      doAssert effects == (if scenario == "tool-error": 1 else: 0)
    echo "OUTCOME ", asynchronous, " ", scenario, " ", reply.status
