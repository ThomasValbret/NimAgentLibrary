## Exercise both public import paths and the same runtime with and without AgentOptions.
import std/[json, unittest, tempfiles, os]
import nimagent
import nimagent/core/config as configs
import nimagent/recipes
import nimagent/workspace/modules as project
import nimagent/runtime/inspection
import nimagent/testing

llmTool("Add two integers", defaultSafePermissions()):
  proc add(a, b: int): int = a + b

llmTool "Inferred permissions for the legacy path":
  proc legacyAdd(a, b: int): int = a + b

type Assembly = enum byList, byRegistry, explicitOptions

proc calculator(provider: LLMProvider, assembly = byList): Agent =
  var cfg = applicationConfig(interfaceEnabled = false, workspaceTools = false)
  cfg.maxSteps = 3
  if assembly == byRegistry:
    return newAgent(provider, tools = newToolRegistry([addTool()]), config = cfg)
  if assembly == explicitOptions:
    return buildAgent("calculator", AgentOptions(provider: provider, config: cfg,
      tools: @[addTool()], storage: newMemoryStorageBackend()))
  newAgent(provider, tools = [addTool()], config = cfg)

suite "SDK configuration and module compatibility":
  test "old and new configuration spellings select the same policy":
    let model = newScriptedProvider([])
    let prior = configs.buildConfig(false, false, false, [], [("main", LLMProvider(model))],
      "main", false, false, false, false, nlValidate, 1, 2)
    let current = configs.applicationConfig(interfaceEnabled = false, workspaceTools = false,
      providers = [("main", LLMProvider(model))], providerName = "main",
      argumentsEnabled = false, allowProviderChange = false, allowModelChange = false,
      normalize = false, normalizationLevel = nlValidate, structuredResponseRetries = 1,
      truncatedResponseRetries = 2)
    for cfg in [prior, current]:
      let agent = newAgent(config = cfg)
      check agent.provider == model
      check not agent.allowsControl(cmArguments)
      check not cfg.enableTracing and not cfg.workspaceTools and not cfg.normalize
      check cfg.structuredResponseRetries == 1 and cfg.truncatedResponseRetries == 2
    for cfg in [configs.defaultConfig(), configs.baseConfig()]:
      check cfg.enableTracing and not cfg.workspaceTools and cfg.control.isNone
    check model.calls == 0

  test "read access stays separate from edits across both import paths":
    let root = createTempDir("sdk-search-", "")
    defer: removeDir(root)
    writeFile(root / "test.txt", "fixture")
    for grant in [recipes.workspaceModule(root), project.projectSearchModule(root)]:
      let agent = newAgent(offline = true, config = applicationConfig(
        workspaceTools = false, modules = [grant]))
      check agent.tools.hasTool("searchDiscovery")
      check not agent.tools.hasTool("workspaceWrite")
      check not agent.tools.hasTool("workEdit")
    check recipes.workModule(root, @["test.txt"]).kind ==
      project.projectEditModule(root, modifiableFiles = @["test.txt"]).kind
    expect ValueError: discard recipes.workModule(root, @[])
    expect ValueError: discard project.projectEditModule(root, @[])

  test "strict assembly catches ambiguous legacy inputs before generation":
    let model = newScriptedProvider([])
    var other = addTool()
    other.description = "second"
    let legacy = newAgent(model, offline = true, tools = [addTool(), other, legacyAddTool()])
    check legacy.provider == nil
    check legacy.tools.getTool("add").description == "second"
    check legacy.tools.getTool("legacyAdd").permissionsInferred
    expect ValueError: discard buildAgent("duplicate", AgentOptions(provider: model,
      tools: @[addTool(), other]))
    expect ValueError: discard buildAgent("permissions", AgentOptions(provider: model,
      tools: @[legacyAddTool()]))
    expect ValueError: discard buildAgent("offline", AgentOptions(provider: model, offline: true))
    check model.calls == 0

suite "Scripted provider with the real runtime":
  test "simple and strict assembly deliver the actual tool output":
    for assembly in Assembly:
      let model = newScriptedProvider([
        assistantMsg("", @[ToolCall(id: "sum", name: "add", arguments: """{"a":20,"b":22}""")]),
        assistantMsg("Done")])
      let agent = calculator(model, assembly)
      let manifest = agent.constructionManifest()
      check manifest["tools"].len == 1
      check manifest["tools"][0]["name"].getStr == "add"
      check not manifest["tools"][0]["inferredPermissions"].getBool
      check not agent.allowsControl(cmArguments)
      check not agent.allowsControl(cmRemote)
      let reply = agent.runSync("Add 20 and 22.")
      check reply.status == rsCompleted
      check reply.text == "Done" and reply.runId.len > 0
      check model.calls == 2 and model.toolReplies == @["42"]
      expect IOError:
        discard waitFor model.generate(@[userMsg("new request")])
      check model.calls == 3 and model.toolReplies.len == 0

  test "a final answer alone is insufficient evidence of execution":
    let model = newScriptedProvider([assistantMsg("42")])
    check calculator(model).runSync("Add 20 and 22.").status == rsCompleted
    check model.toolReplies.len == 0

  test "exhaustion reports a provider error without replay":
    let model = newScriptedProvider([])
    let reply = calculator(model).runSync("Hello")
    check reply.status == rsFailed and reply.code == RunCodeProviderError
    check model.calls == 1

  test "a completed run can carry a refused object":
    let model = newScriptedProvider([assistantMsg("""{"total":"42"}""")])
    var cfg = applicationConfig(workspaceTools = false, interfaceEnabled = false)
    cfg.responseSchema = %*{"type":"object","required":["total"],
      "properties":{"total":{"type":"integer"}}}
    let reply = newAgent(model, config = cfg).runSync("Return the total.")
    check reply.status == rsCompleted and reply.finalObject.status == fosRefused
    check reply.finalObject.text.len == 0 and model.calls == 1

  test "unsupported schema stops before generation":
    let model = newScriptedProvider([assistantMsg("unused")])
    var cfg = applicationConfig(workspaceTools = false, interfaceEnabled = false)
    cfg.responseSchema = %*{"type":"string","pattern":"abc"}
    let reply = newAgent(model, config = cfg).runSync("Return a string.")
    check reply.status == rsBlocked and reply.code == "unsupported_final_schema"
    check model.calls == 0
