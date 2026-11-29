## Test host for the installed workspace, session, practice and terminal contracts.
import std/[json, options, os, strutils]
import nimagent/workspace/session_binding
import nimagent
import nimagent/roles/profiles
import nimagent/tools/[shell, work_tools]
import nimagent/controls/[declarations, session_controls, tool_controls, shell_controls]
import nimagent/workspace/localgit
import nimagent/workspace/scopes
import nimagent/context/practices
import nimagent/skills/skill_manager
import nimagent/cli/[agentcli, tool_preview]
import nimagent/context/project_guidance

when not NimAgentWithSecurity:
  {.error: "workspace fixture requires SDK security checks".}

proc workspaceAgent(provider: LLMProvider, session: Session, root: string,
                  config: AgentConfig, permissions: set[ProjectPermission],
                  shellPolicy: Option[ShellPolicy],
                  confirm: ConfirmationCallback = nil, directoryFiles=false,
                  scopes:WorkspaceScopes=nil): Agent =
  if not provider.supportsTools(): raise newException(ValueError, "Provider must support tools")
  let canonical = expandFilename(root)
  let storage = session.storage
  let fresh = not storage.hasStoredState()
  var files = defaultProjectFilePolicy()
  files.hiddenPaths = @[".gitignore", ".editorconfig", ".github/workflows"]
  var cfg = config
  cfg.workspaceRoot = canonical
  if cfg.maxContextTokens <= 512: raise newException(ValueError, "Set a context budget above 512 tokens")
  let registry = newToolRegistry()
  if not directoryFiles: registry.registerAll(newProjectTools(canonical, session, permissions, policy=files))
  if scopes != nil:
    scopes.bindSession(session)
    registry.registerAll(scopes.scopeTools())
  result = newAgent("workspace", provider=provider, config=cfg, tools=registry,
    storage=storage, session=session, executionMode=emReAct, confirmationHandler=confirm,
    systemPrompt="Exercise the selected workspace controls.")
  if shellPolicy.isSome: result.attachShell(canonical,shellPolicy.get)
  result.attachRoles([RoleProfile(id:"workspace", instructions:"Inspect authorized workspace files.",
    fields: (if cfg.control.isSome and "style" in cfg.control.get.roles.editableFields: @[RoleField(name:"style")] else: @[]))], "workspace")
  if fresh:
    if directoryFiles: session.rememberDirectoryWorkspace(canonical)
    else: session.rememberProjectWorkspace(canonical)
  result.attachProjectGuidance(canonical, files, ProjectGuidance(names: @["AGENTS.md"],
    admitsSource:(if directoryFiles: (proc(root,path:string):bool = true) else: nil),
    targets: registry.guidanceTargets()))

proc main(): int =
  let port = parseInt(getEnv("WORKSPACE_TEST_PORT"))
  if port notin 1..65535: raise newException(ValueError, "Invalid fixture port")
  let endpoint = "http://127.0.0.1:" & $port & "/v1"
  let choices = getEnv("WORKSPACE_TEST_MODELS", "fixture").split(',')
  let provider = newOpenAIProvider(model="fixture", apiKey="fixture", baseUrl=endpoint,
    lockProvider=true, lockModel=choices.len == 1)
  provider.options.maxRetries = 0
  var policy = ControlPolicy(modes:{cmInteractive, cmArguments})
  if choices.len > 1:
    policy.features.incl(cfgModel)
    for choice in choices: policy.selections.add(provider.copyWithModel(choice))
  let root = getEnv("WORKSPACE_TEST_ROOT", getCurrentDir())
  let channels = {cmArguments,cmInteractive}
  case getEnv("WORKSPACE_TEST_ROLE_CONTROL","fixed")
  of "editable":
    policy.roles = RoleControls(inspect:true,selectable: @["workspace"],editableFields: @["style"],allowCustom:true,persist:true)
  of "fixed": discard
  else: raise newException(ValueError,"WORKSPACE_TEST_ROLE_CONTROL expects fixed or editable")
  policy.terminalInterrupt = true
  policy.commands = sessionControls(channels)
  policy.commands.add(compactControl(channels))
  let gitPolicy = GitPolicy(operations:reads)
  policy.commands.add(gitControls(gitPolicy,channels))
  let fileMode = getEnv("WORKSPACE_TEST_FILES","project")
  if fileMode notin ["directory","project"]: raise newException(ValueError,"WORKSPACE_TEST_FILES expects project or directory")
  let directoryFiles = fileMode == "directory"
  var initialOps = if directoryFiles: {discover,FileOperation.readFile,makeDir,createFile,editFile,moveFile}
                   else: {makeDir}
  if directoryFiles and getEnv("WORKSPACE_TEST_DELETE") == "confirm": initialOps.incl(deleteFile)
  let extra = getEnv("WORKSPACE_TEST_EXTRA_ROOT")
  let scope = newWorkspaceScopes(ScopePolicy(
    mode:(if extra.len == 0: singleRoot else: extensibleRoots),
    roots: @[FileGrant(root:absolutePath(root),operations:initialOps)],
    extensionCeiling:{discover,FileOperation.readFile,makeDir},persistent:true,
    eligible:proc(g:FileGrant):bool = extra.len > 0 and g.root == extra and
      g.root != absolutePath(root) and not absolutePath(root).startsWith(g.root & "/") and
      not g.root.startsWith(absolutePath(root) & "/"),
    admit:proc(base,rel:string,op:FileOperation):bool =
      directoryFiles or base != absolutePath(root) or defaultProjectFilePolicy().projectAllows(base,rel,paCreate)))
  policy.commands.add(scope.scopeControls(channels))
  policy.commands.add(toolControl("mkdir","Create an authorized directory (absolute path)","scopeMakeDir",channels))
  if extra.len > 0:
    policy.commands.add(toolControl("workspace-request","Request an additional root","requestWorkspace",channels))
    policy.commands.add(toolControl("read-scoped","Read a file under an approved root","scopeReadFile",channels))
  let catalog = newPracticeCatalog(PracticePolicy(allowLocal:true,profiles: @["development","review"],catalog: @[
    Practice(skill:Skill(name:"verify",category:"host",content:"Record the check actually run, its status and diagnostic."),
      keywords: @["test","build","compile","vérifi"],optional:true,editable:true),
    Practice(skill:Skill(name:"git-review",category:"host",content:"Inspect the diff and distinguish existing changes before staging."),
      keywords: @["git","commit"],tools: @["gitStatus"],optional:true)]))
  policy.commands.add(catalog.practiceControls(channels))
  var cfg = defaultConfig()
  cfg.enableTracing = false
  cfg.control = some(policy)
  cfg.maxContextTokens = 32768
  cfg.maxProviderPosts = parseInt(getEnv("WORKSPACE_TEST_POSTS", "64"))
  if cfg.maxProviderPosts <= 0: raise newException(ValueError, "Set a positive POST limit")
  cfg.maxSteps = 16
  var permissions = {pfCreate, pfEdit, pfMove}
  case getEnv("WORKSPACE_TEST_DELETE", "off")
  of "confirm": permissions.incl(pfDelete)
  of "off": discard
  else: raise newException(ValueError, "WORKSPACE_TEST_DELETE expects off or confirm")
  var shellPolicy: Option[ShellPolicy]
  case getEnv("WORKSPACE_TEST_SHELL", "off")
  of "confirm":
    shellPolicy = some(ShellPolicy(modes:{smArgv, smScript}, allowSubdirectories:true,
      requireConfirmation:true, authorize:proc(req: ShellRequest): bool = true))
  of "off": discard
  else: raise newException(ValueError, "WORKSPACE_TEST_SHELL expects off or confirm")
  if shellPolicy.isSome:
    policy.commands.add(shellControls(channels,allowContext=true))
  cfg.control = some(policy)
  let host = CliSessionHost(
    directory:getEnv("WORKSPACE_TEST_HOME"),
    excludedWorkspace:root,
    openSession:proc(storage:StorageBackend):Session =
      if directoryFiles: openDirectorySession(root,storage)
      else: openProjectSession(root,storage),
    build:proc(session:Session):Agent =
      result = workspaceAgent(provider,session,root,cfg,permissions,shellPolicy,confirm=defaultCliConfirmation,directoryFiles=directoryFiles,scopes=scope)
      result.tools.registerAll(newLocalGitTools(root,gitPolicy))
      result.attachPractices(catalog)
      if shellPolicy.isSome: result.attachShellOutput()
      result.hooks.afterToolCall = proc(a:Agent, name, reply:string):Future[void] {.async.} =
        writeToolPreview(stderr, name, reply))
  return waitFor runCliMain("workspace",provider,cfg,host,interactiveDefaults= @["-i","--stream"])

when isMainModule:
  try: quit(main())
  except CatchableError as err:
    stderr.writeLine("workspace fixture: " & err.msg)
    quit(1)
