## Canonical construction, with no compile flags or live model requests.
import std/[unittest, os, tempfiles, json, options, strutils]
import nimagent
import "nimagent/interface/terminal"
import nimagent/roles/profiles

static:
  doAssert not declared(newAssistant)
  doAssert not declared(newOfflineAssistant)
  doAssert not declared(newFrontierAssistant)
  doAssert not declared(newOfflineAgent)

suite "Canonical agent construction":
  test "default application profile and headless option":
    let a=newAgent()
    check a.security
    check a.config.workspaceTools
    check a.config.systemPrompt==GeneralistAgentPrompt
    check not a.config.enableTracing
    check a.session!=nil and a.memory!=nil and a.journal!=nil
    check a.provider of OllamaProvider
    check a.allowsControl(cmArguments)
    check a.canConfigure(cfgModel) and a.canConfigure(cfgProvider)
    check "ollama" in a.controlProviderKinds()
    check "--model" in a.cliHelpText() and "--provider" in a.cliHelpText()
    check not a.allowsControl(cmRemote)
    check not a.allowsControl(cmInteractive)
    for name in ["workspaceList","workspaceRead","workspaceWrite","workspaceSearch"]:
      check a.tools.hasTool(name)
    let headless=newAgent(offline=true,config=buildConfig(interfaceEnabled=false,workspaceTools=false))
    check headless.provider==nil
    check headless.tools.getToolsSchema()==nil
    check not headless.allowsControl(cmArguments)
    check not headless.allowsControl(cmInteractive)
    check not headless.allowsControl(cmRemote)
    check not headless.allowsLocalConfirmation()
    check headless.allowsControl(cmEmbedded)
    let interactive=newAgent(offline=true,config=buildConfig(interactive=true))
    check interactive.allowsControl(cmInteractive)
    check interactive.allowsTerminalInterrupt()
    check interactive.allowsLocalConfirmation()

  test "default local arguments select model and provider without requests":
    let p = newOllamaProvider(baseUrl="http://127.0.0.1:1", model="initial")
    p.options.timeoutMs = 321
    let a = newAgent(provider=p)
    discard a.configureFromCli(@["--model=other", "--prompt=fixture"])
    check a.provider != p and a.provider.resolvedModel() == "other"
    check OllamaProvider(a.provider).baseUrl == p.baseUrl
    check a.provider.options.timeoutMs == 321
    discard a.configureFromCli(@["--provider=openai", "--model=gpt-4o-mini", "--prompt=fixture"])
    check a.provider of OpenAIProvider
    check a.config.model == "gpt-4o-mini"
    check a.provider.options.timeoutMs == 321
    check a.session.providerPosts.reservedCount == 0
    let before = a.provider
    for changes in [%*{"provider":{"kind":"unknown","model":"test"}},
                    %*{"provider":{"baseUrl":"http://localhost:2"}},
                    %*{"provider":{"apiKey":"fixture"}},
                    %*{"security":false}]:
      expect ValueError: a.applyRuntimeConfig(changes, cmArguments)
      check a.provider == before
    expect ValueError: a.applyRuntimeConfig(%*{"model":"other"}, cmRemote)

  test "TUI-only selection, explicit closed paths and opt-outs":
    let p = newOllamaProvider(model="initial")
    let a = newAgent(provider=p, config=buildConfig(interactive=true, argumentsEnabled=false))
    check a.canConfigure(cfgModel) and a.canConfigure(cfgProvider)
    expect ValueError: a.applyRuntimeConfig(%*{"model":"other"}, cmArguments)
    a.applyRuntimeConfig(%*{"model":"other"}, cmInteractive)
    check a.config.model == "other"
    a.applyRuntimeConfig(%*{"provider":{"kind":"openai","model":"gpt-4o-mini"}}, cmInteractive)
    check a.provider of OpenAIProvider
    for cfg in [buildConfig(interfaceEnabled=false), buildConfig(argumentsEnabled=false),
                buildConfig(allowModelChange=false)]:
      let closed = newAgent(provider=p, config=cfg)
      check not closed.canConfigure(cfgProvider) and not closed.canConfigure(cfgModel)
      expect ValueError: closed.setModel("other")
      expect ValueError: closed.setProvider("openai", "gpt-4o-mini")
    let modelsOnly = newAgent(provider=p, config=buildConfig(allowProviderChange=false))
    check modelsOnly.canConfigure(cfgModel) and not modelsOnly.canConfigure(cfgProvider)
    modelsOnly.setModel("other")
    expect ValueError: modelsOnly.setProvider("openai", "gpt-4o-mini")
    let offline = newAgent(offline=true, config=buildConfig(interactive=true))
    check not offline.canConfigure(cfgModel) and not offline.canConfigure(cfgProvider)
    expect ValueError: offline.setProvider("ollama", "other")
    check offline.provider == nil
    var manual = buildConfig()
    manual.control.get.modes.incl(cmRemote)
    let remote = newAgent(provider=p, config=manual)
    expect ValueError: remote.applyRuntimeConfig(%*{"model":"other"}, cmRemote)
    expect ValueError: remote.applyRuntimeConfig(%*{"provider":{"kind":"openai","model":"gpt-4o-mini"}}, cmRemote)

  test "adapter locks and explicit named allowlists remain authoritative":
    let p = newOllamaProvider(model="initial", lockProvider=true)
    let lockedProvider = newAgent(provider=p)
    check lockedProvider.canConfigure(cfgModel) and not lockedProvider.canConfigure(cfgProvider)
    lockedProvider.setModel("other")
    expect ValueError: lockedProvider.setProvider("openai", "gpt-4o-mini")
    let lockedModel = newAgent(provider=newOllamaProvider(model="initial", lockModel=true))
    check not lockedModel.canConfigure(cfgModel) and not lockedModel.canConfigure(cfgProvider)
    let one = newOllamaProvider(model="one")
    let two = newOpenAIProvider(apiKey="fixture", model="gpt-4o-mini")
    let named = newAgent(config=buildConfig(providers=[("first", LLMProvider(one)),
      ("second", LLMProvider(two))], providerName="first"))
    expect ValueError: named.setModel("unlisted")
    expect ValueError: named.setProvider("gemini", "unlisted")
    named.setProvider("openai", "gpt-4o-mini")
    check named.provider == two
    check named.session.providerPosts.reservedCount == 0

  test "role is configuration, exact tool store is explicit":
    let cfg=roleConfig(RoleProfile(id:"documentalist"),config=buildConfig(interfaceEnabled=false,workspaceTools=false))
    let registry=newToolRegistry()
    let a=newAgent(offline=true,config=cfg,tools=registry)
    check a.tools==registry
    check a.tools.getToolsSchema()==nil
    check not a.allowsControl(cmRemote)
    let b=buildAgent("explicit",AgentOptions(offline: true, config: defaultConfig()))
    check b.provider==nil
    check b.tools.getToolsSchema()==nil
    check b.allowsControl(cmEmbedded)
    check not b.allowsControl(cmArguments)

  test "workspace tools bind to the configured root without ambient writes":
    let dir=createTempDir("nimagent-construction-","")
    defer: removeDir(dir)
    let root=dir/"workspace"
    var cfg=buildConfig(interfaceEnabled=false)
    cfg.workspaceRoot=root
    let a=newAgent(offline=true,config=cfg)
    check not dirExists(root)
    createDir(root)
    writeFile(root/"source.txt","configuration witness")
    let read=waitFor a.dispatchToolCall(ToolCall(id:"read",name:"workspaceRead",
      arguments: $(%*{"path":"source.txt"})),"Inspect workspace",a.journal.newRunId())
    check read.state==asCompleted
    check read.rawOutput=="configuration witness"
    let explicit=newAgent(offline=true,config=cfg,tools=newToolRegistry())
    check explicit.tools.getToolsSchema()==nil

  test "interface import works without -d:withCli and honors disabled runtime channel":
    let a=newAgent(offline=true,config=buildConfig(interfaceEnabled=false,workspaceTools=false))
    check (waitFor a.runCliMain(@["--prompt=hello"]))==64
