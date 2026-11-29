## A consumer's agent.nim. The name of the resulting executable comes from this file.
import std/[options, os]
import nimagent
import nimagent/cli/[interactive, agentcli]
import nimagent/controls/[shell_controls, session_controls]
import nimagent/discovery
import nimagent/discovery/commands
import nimagent/workspace/[localgit, scopes, session_binding]
import nimagent/tools/shell
import nimagent/context/practices
import nimagent/skills/skill_manager

let root = getCurrentDir()
let provider = newOpenAIProvider(model="fixture", apiKey="fixture",
  baseUrl=getEnv("FIXTURE_URL"), lockProvider=true)
let channels = {cmInteractive}
let git = GitPolicy(operations:reads + {GitOperation.branch}, branches: @["trial"])
var config = defaultConfig()
config.workspaceRoot = root
config.enableTracing = false
config.maxContextTokens = 16384
config.maxProviderPosts = 16
config.control = some(ControlPolicy(modes:channels, allowGoals:true,
  features:{cfgSecurity,cfgExecution}, commands: searchControls(channels) &
  shellControls(channels) & gitControls(git,channels,sessionForks=true) & sessionControls(channels)))
let host = CliSessionHost(directory:getEnv("FIXTURE_SESSIONS"), excludedWorkspace:root, allowResumeInTerminal:true,
  openSession:proc(store:StorageBackend):Session = openProjectSession(root,store),
  build:proc(session:Session):Agent =
    let fresh = not session.storage.hasStoredState()
    result = newAgent("agent", provider, session=session, config=config,
      confirmationHandler=defaultCliConfirmation)
    if fresh: session.rememberProjectWorkspace(root)
    let scopes = newWorkspaceScopes(ScopePolicy(roots: @[FileGrant(root:root,
      operations:{discover,FileOperation.readFile})]))
    scopes.bindSession(session)
    result.attachSearchCommands(newDiscoveryIndex(scopes,root))
    result.tools.registerAll(newLocalGitTools(root,git))
    result.attachShell(root,ShellPolicy(modes:{smScript},timeoutMs:5000,outputBytes:128,
      authorize:proc(req:ShellRequest):bool = req.script in ["./check","./flood"]))
    result.attachPractices(newPracticeCatalog(PracticePolicy(catalog: @[
      Practice(skill:Skill(name:"verification",content:"PRACTICE_VERIFY"), keywords: @["verify"],
        beforeTools: @["workShell"])]))))
quit(waitFor runInteractive("agent",provider,config,host))
