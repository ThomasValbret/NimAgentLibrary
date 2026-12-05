## A consumer's agent.nim. The name of the resulting executable comes from this file.
import std/[options, os]
import nimagent
import nimagent/cli/[interactive, agentcli, tui]
import nimagent/controls/[declarations, shell_controls, session_controls]
import nimagent/discovery
import nimagent/discovery/commands
import nimagent/workspace/[localgit, scopes, session_binding]
import nimagent/tools/shell
import nimagent/context/practices
import nimagent/skills/skill_manager

let root = getCurrentDir()
let provider = newOpenAIProvider(model="fixture", apiKey="fixture",
  baseUrl=getEnv("FIXTURE_URL"), lockProvider=true)
let channels = operatorChannels
let git = GitPolicy(operations:reads + {GitOperation.branch}, branches: @["trial"])
var config = defaultConfig()
config.workspaceRoot = root
config.enableTracing = false
config.maxContextTokens = 16384
config.maxProviderPosts = 16
config.control = some(ControlPolicy(modes:channels, allowGoals:true, terminalInterrupt:true,
  features:{cfgSecurity,cfgExecution},
  modules: @[
    sessionModule(durable=true),
    searchModule(ScopePolicy(mode:extensibleRoots, roots: @[FileGrant(root:root, operations:{discover,FileOperation.readFile})],
      extensionCeiling:{discover,FileOperation.readFile}, allowProcessAccess:true,
      eligible:proc(g:FileGrant):bool = g.root != "/"), root, searchShortcuts=true),
    gitModule(root, git, sessionForks=true),
    shellModule(root, ShellPolicy(modes:{smScript}, timeoutMs:5000, outputBytes:128,
      authorize:proc(req:ShellRequest):bool = req.script in ["./check","./flood"])),
    practiceModule(PracticePolicy(catalog: @[Practice(skill:Skill(name:"verification",content:"PRACTICE_VERIFY"),
      keywords: @["verify"], beforeTools: @["workShell"])]))]))
let host = CliSessionHost(directory:getEnv("FIXTURE_SESSIONS"), excludedWorkspace:root, allowResumeInTerminal:true,
  openSession:proc(store:StorageBackend):Session = openProjectSession(root,store),
  build:proc(session:Session):Agent =
    let fresh = not session.storage.hasStoredState()
    result = newAgent("agent", provider, session=session, config=config,
      confirmationHandler=defaultCliConfirmation)
    if fresh: session.rememberProjectWorkspace(root))
if getEnv("FIXTURE_TUI")=="1":
  quit(waitFor runTui("agent",provider,config,host,color=false))
else:
  quit(waitFor runCliMain("agent",provider,config,host))
