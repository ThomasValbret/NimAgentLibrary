## Canonical construction, with no compile flags or live model requests.
import std/[unittest, os, tempfiles, json]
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
