## nimagent - Optional Native CLI Interface (`-d:withCli` / `-d:nimagentCli`)
## ===========================================================================
## Excluded from compiled binaries by default to minimize binary size and attack surface.
## When enabled via `-d:withCli` (or imported explicitly via `import nimagent/cli/agentcli`),
## provides flag parsing (`--workspace`, `--model`, `--security`, `--mode`, `--prompt`, `-i`),
## terminal HITL confirmation (`defaultCliConfirmation`), interactive REPL (`chatLoop`),
## and one-line CLI entrypoint (`runCli`).

import ../utils/async_compat
import ../utils/json_compat
import ../utils/platform
import "../interface/tui_port"
import ../providers/base
import ../messages
when NimAgentPlatformPosix or NimAgentPlatformWindows: import ./interrupt
import ../runtime/errors
import std/rdstdin
import ./[terminal_style, tui_picker, tool_preview, inbox, tui_view, tui_completion, secure_terminal]
export TuiOptions
import ../controls/[declarations, core_catalog]
import ../core/config
import ../core/runtime
import ../core/execution
import ../core/run_result
import ../core/goal
import ../memory/session
import ../storage/backend
import ../runtime/session_history
import ../core/features
when NimAgentWithWorkspace:
  from ../core/workspace import resolveSafeRealPath
import ../runtime/trace
import std/[os, sets, strutils, options, terminal, tables]
import ../core/security
import ../tools/registry


type
  CliOptions* = object
    workspace*: string
    provider*: string
    role*: string
    model*: string
    baseUrl*: string
    prompt*: string
    security*: Option[bool]
    autoRun*: bool
    interactive*: bool
    stream*: bool
    executionMode*: Option[ExecutionMode]
    configPath*: string
    showHelp*: bool
    positionalArgs*: seq[string]
    sessionId: string
    resume, history: bool
    executionArgs: seq[string]
    command, commandValue, securityLevel: string
    settings: seq[tuple[id, value: string]]

proc canonicalSecurityLevel(input: string): string =
  for level in SecurityLevel:
    if input.toLowerAscii in [($level).toLowerAscii, ($level)[3..^1].toLowerAscii]:
      return $level
  raise newException(ValueError, "Expected on, off, none, standard, cognitif, always or sudo")

proc allToolLevels(agent: Agent, level = ""): JsonNode =
  result = newJObject()
  for name in agent.tools.tools.keys:
    result[name] = %(if level.len > 0: level else: $agent.getToolSecurity(name))

proc parseCliOptions*(args: seq[string] = commandLineParams(), durable = false,
                      declarations: seq[ControlDeclaration] = @[]): CliOptions =
  ## A flag consumes one value. A literal positional prompt starting with "-" follows "--".
  var i = 0
  var seen = initHashSet[string]()
  while i < args.len:
    let first = i
    let arg = args[i]
    inc i
    if durable and arg == "--goal":
      result.executionArgs.add(args[first..^1])
      break
    if arg == "--":
      if durable: result.executionArgs.add(args[first..^1])
      result.positionalArgs.add(args[i ..< args.len])
      break
    if not arg.startsWith("-") or arg == "-":
      result.positionalArgs.add(arg)
      if durable: result.executionArgs.add(arg)
      continue
    let start = if arg.startsWith("--"): 2 else: 1
    let sep = arg.find({'=', ':'}, start)
    let raw = (if sep < 0: arg[start .. ^1] else: arg[start ..< sep]).toLowerAscii()
    let key = case raw
      of "h": "help"
      of "i": "interactive"
      of "w": "workspace"
      of "m": "model"
      of "p": "prompt"
      of "s": "security"
      of "c": "config"
      of "execution": "mode"
      of "baseurl": "base-url"
      of "nosecurity": "no-security"
      of "load": (if durable: "resume" else: raw)
      else: raw
    var declared: Option[ControlDeclaration]
    for item in declarations:
      if arg.startsWith("--") and item.id == key:
        declared = some(item)
        break
    let sessionFlag = durable and key in ["session", "resume", "history"]
    if declared.isNone and not sessionFlag and key notin ["help", "interactive", "stream", "auto", "no-security", "provider", "model", "role",
                   "workspace", "base-url", "prompt", "security", "mode", "config"]:
      raise newException(ValueError, "Unknown CLI option: " & arg)
    let field = if key == "no-security": "security" else: key
    if field in seen:
      raise newException(ValueError, "Repeated CLI option: " & field)
    seen.incl(field)
    var value = ""
    if (declared.isSome and declared.get.parameter.len == 0) or key in ["help", "interactive", "stream", "auto", "no-security", "history"]:
      if sep >= 0:
        raise newException(ValueError, "--" & key & " takes no value")
    elif declared.isSome and declared.get.defaultArgument.len > 0 and sep < 0:
      if i < args.len and args[i] in declared.get.choices:
        value = args[i]
        inc i
      else: value = declared.get.defaultArgument
    else:
      if sep >= 0:
        value = arg[sep + 1 .. ^1]
      elif i < args.len and not args[i].startsWith("-"):
        value = args[i]
        inc i
      if value.strip().len == 0:
        raise newException(ValueError, "--" & key & " requires a value")
    if durable and not sessionFlag: result.executionArgs.add(args[first..<i])
    if declared.isSome:
      declared.get.validateControl(value)
      if declared.get.startupSetting:
        result.settings.add((key, value))
      else:
        result.command = key
        result.commandValue = value
      continue
    case key
    of "resume", "session":
      if result.sessionId.len > 0: raise newException(ValueError, "Specify one session")
      if value.len > 100 or not value.allCharsInSet(IdentChars + {'-'}):
        raise newException(ValueError,"Invalid session identifier")
      result.sessionId = value
      result.resume = key == "resume"
    of "history": result.history = true
    of "help": result.showHelp = true
    of "auto": result.autoRun = true
    of "interactive": result.interactive = true
    of "stream": result.stream = true
    of "no-security": result.security = some(false)
    of "workspace": result.workspace = value
    of "model": result.model = value
    of "role": result.role = value
    of "provider": result.provider = value
    of "base-url": result.baseUrl = value
    of "prompt": result.prompt = value
    of "config": result.configPath = value
    of "mode": result.executionMode = some(parseExecutionMode(value))
    of "security":
      case value.strip().toLowerAscii()
      of "true", "on", "1", "yes", "y", "o", "oui": result.security = some(true)
      of "false", "off", "0", "no", "n", "non": result.security = some(false)
      else: result.securityLevel = canonicalSecurityLevel(value)
  if result.positionalArgs.len > 0:
    if result.prompt.len > 0:
      raise newException(ValueError, "Specify a positional prompt or --prompt")
    result.prompt = result.positionalArgs.join(" ")
  if result.autoRun and result.executionMode.isSome:
    raise newException(ValueError, "--auto already selects ReAct")
  if result.interactive and result.prompt.len > 0:
    raise newException(ValueError, "--interactive and a one-shot prompt cannot be combined")
  seen.excl("resume")
  seen.excl("session")
  if result.command.len > 0 and (seen.len != 1 + result.settings.len or result.prompt.len > 0 or
      (durable and "--goal" in result.executionArgs)):
    raise newException(ValueError, "Invoke a declared command separately")
  if result.history and (not result.resume or result.executionArgs.len > 0):
    raise newException(ValueError,"--history requires --resume=ID and no run arguments")
  if result.showHelp and (seen.len != 1 or result.positionalArgs.len != 0):
    raise newException(ValueError, "Use --help on its own")

proc cliHelpText*(agentName: string = "NimAgent"): string =
  ## Without an agent instance, only present the common entry point.
  agentName & " - Compiled NimAgent CLI\n  --help   Show controls available for this agent"

proc hasConfigFields(agent: Agent, channel: ControlMode): bool =
  for feature in ConfigFeature:
    if agent.canConfigure(feature, channel): return true
  agent.canConfigureEndpoint()

proc terminalSurface(agent: Agent, channel: ControlMode): seq[ControlDeclaration] =
  ## Presentation does not silently install session or run-control modules.
  agent.controlSurface(channel)

proc commandsHelp(agent: Agent, channel: ControlMode, prefix: string): string =
  for item in agent.terminalSurface(channel):
    let name = if channel == cmInteractive and item.interactiveName.len > 0: item.interactiveName else: item.id
    result.add("\n  " & prefix & name)
    if item.parameter.len > 0 and item.promptForValue.len == 0:
      let descriptor=item.describeControl(agent)
      let value = if descriptor.choices.len > 0: descriptor.choices.join("|") else: "<" & item.parameter & ">"
      let arg = (if channel == cmArguments: "=" else: " ") & value
      result.add(if item.defaultArgument.len > 0: "[" & arg & "]" else: arg)
    result.add("  " & item.description)

proc cliHelpText*(agent: Agent): string =
  result = cliHelpText(agent.name)
  if agent.allowsControl(cmInteractive):
    result.add("\n  -i, --interactive         Start an interactive terminal session")
  if agent.allowsControl(cmInteractive) or agent.allowsControl(cmArguments):
    result.add("\n      --stream              Display provisional text on stderr as it arrives")
  if agent.allowsControl(cmInteractive):
    result.add(agent.commandsHelp(cmInteractive, "/"))
  if not agent.allowsControl(cmArguments): return
  result.add("\n  --auto                    Use streamed ReAct with foreground interruption")
  result.add(agent.commandsHelp(cmArguments, "--"))
  result.add("\n  -p, --prompt=<text>       Run one prompt (or supply it positionally)")
  if agent.allowsGoalControl():
    result.add("\n      --goal                start | show | list | advance | cancel | inform ID TEXT")
  if agent.canConfigure(cfgWorkspace): result.add("\n  -w, --workspace=<dir>     Set the agent workspace")
  if agent.canConfigure(cfgProvider, cmArguments):
    result.add("\n      --provider=<kind>     Select an authorized adapter")
    let kinds = agent.controlProviderKinds()
    if kinds.len > 0: result.add("\n  Adapter choices: " & kinds.join(", "))
  result.add(agent.roleSelectionHelp())
  if agent.canConfigure(cfgModel, cmArguments): result.add("\n  -m, --model=<name>        Select an authorized model")
  if agent.canConfigureEndpoint(): result.add("\n      --base-url=<url>      Set an authorized provider endpoint")
  if agent.canConfigure(cfgSecurity): result.add("\n  -s, --security=<on|off|LEVEL>   Set tool security within host policy")
  if agent.canConfigure(cfgExecution): result.add("\n      --mode=<mode>         Select an authorized execution mode")
  if agent.hasConfigFields(cmArguments): result.add("\n  -c, --config=<file.json>  Apply permitted settings from a file")
  let models = agent.controlModels()
  if models.len > 0 and (agent.canConfigure(cfgModel, cmArguments) or agent.canConfigure(cfgProvider, cmArguments)):
    result.add("\n  Model choices: " & models.join(", "))

proc defaultCliConfirmation*(
  agent: Agent,
  toolName: string,
  args: JsonNode,
  reason: string
): Future[bool] {.async.} =
  # Never read from a pipe (which may stay open forever), file, or closed stdin.
  if not stdin.isatty():
    return false
  stderr.write("\n[SECURITY] " & reason & "\nTool: " & toolName & " | Args: " & $args & "\nAllow? [y/N]: ")
  stderr.flushFile()
  try:
    let answer = stdin.readLine().strip().toLowerAscii()
    return answer in ["y", "yes", "o", "oui"]
  except IOError:
    return false

proc setCliField(target: JsonNode, key: string, value: JsonNode) =
  if target.hasKey(key) and target[key] != value:
    raise newException(ValueError, "Conflicting CLI and configuration file settings for " & key)
  target[key] = value

proc applyCliOptions*(agent: Agent, opts: CliOptions, respectLocks: bool = true) =
  ## The historical parameter is retained for source compatibility. Host policy always applies.
  discard respectLocks
  agent.requireControl(cmArguments)
  if opts.configPath.len > 0 and not agent.hasConfigFields(cmArguments):
    raise newException(ValueError, "File configuration is disabled by the host")
  let cfg = if opts.configPath.len > 0: loadRuntimeConfig(opts.configPath, useEnv = false) else: newJObject()
  if opts.workspace.len > 0: cfg.setCliField("workspace", %opts.workspace)
  if opts.model.len > 0 and opts.provider.len == 0: cfg.setCliField("model", %opts.model)
  if opts.securityLevel.len > 0:
    cfg.setCliField("toolSecurity", agent.allToolLevels(opts.securityLevel))
    cfg.setCliField("security", %true)
  if opts.security.isSome: cfg.setCliField("security", %opts.security.get())
  if opts.executionMode.isSome: cfg.setCliField("executionMode", %($opts.executionMode.get()))
  if opts.provider.len > 0 or opts.baseUrl.len > 0:
    if not cfg.hasKey("provider"): cfg["provider"] = newJObject()
    if cfg["provider"].kind != JObject:
      raise newException(ValueError, "configuration.provider expects an object")
    if opts.provider.len > 0:
      if not agent.canConfigure(cfgProvider, cmArguments): raise newException(ValueError, "Provider selection is fixed by the host")
      cfg["provider"].setCliField("kind", %opts.provider)
      if opts.model.len > 0: cfg["provider"].setCliField("model", %opts.model)
    if opts.baseUrl.len > 0: cfg["provider"].setCliField("baseUrl", %opts.baseUrl)
  if opts.role.len > 0:
    if cfg.len > 0: raise newException(ValueError, "Apply role and runtime settings separately")
    discard agent.controlRole("select", opts.role, channel=cmArguments)
  elif cfg.len > 0: agent.applyRuntimeConfig(cfg, channel = cmArguments)

proc hasStartupChanges(opts: CliOptions): bool =
  opts.role.len > 0 or opts.provider.len > 0 or opts.model.len > 0 or opts.baseUrl.len > 0 or opts.workspace.len > 0 or
    opts.configPath.len > 0 or opts.executionMode.isSome or opts.security.isSome or opts.securityLevel.len > 0 or opts.settings.len > 0

proc invokeSetting(agent: Agent, id, value: string): Future[string] {.async.} =
  for item in agent.terminalSurface(cmArguments):
    if item.id == id and item.startupSetting: return await agent.invokeDefaultControl(item,value,cmArguments)
  raise newException(ValueError, "Unavailable setting: " & id)

proc standaloneSettings(opts: CliOptions): bool =
  opts.settings.len > 0 and opts.command.len == 0 and opts.prompt.len == 0 and not opts.interactive and not opts.autoRun

proc configureFromCli*(agent: Agent, args: seq[string] = commandLineParams(),
                       respectLocks: bool = true): CliOptions =
  result = parseCliOptions(args, declarations=agent.terminalSurface(cmArguments))
  if result.showHelp:
    if not agent.allowsControl(cmInteractive): agent.requireControl(cmArguments)
    return
  if result.command.len == 0 and not result.standaloneSettings() and (result.interactive or result.prompt.len == 0): agent.requireControl(cmInteractive)
  else: agent.requireControl(cmArguments)
  if result.hasStartupChanges(): agent.applyCliOptions(result, respectLocks)
  for setting in result.settings: discard waitFor agent.invokeSetting(setting.id, setting.value)

proc interactiveHelp(agent: Agent, canResume = false): string =
  result = "Active: " & (if agent.provider == nil: "offline" else: agent.provider.providerKind()) &
    ":" & agent.config.model & "\n/help, /quit"
  when NimAgentPlatformPosix: result.add("\n/queue  Lines entered during a run start new turns in FIFO order")
  if canResume: result.add("\n/load ID, /resume ID  Open another saved project session")
  if agent.canConfigure(cfgModel, cmInteractive):
    result.add("\n/model MODEL_ID  (use /model -- MODEL_ID for a literal provider prefix)")
  if agent.canConfigure(cfgProvider, cmInteractive):
    result.add("\n/provider KIND [MODEL]")
    let kinds = agent.controlProviderKinds()
    if kinds.len > 0: result.add("\nAdapter choices: " & kinds.join(", "))
  if agent.canConfigure(cfgSecurity): result.add("\n/security [on | off | LEVEL | TOOL LEVEL]  Inspect or change security")
  if agent.allowsGoalControl(): result.add("\n/goal [list | start TEXT | show ID | advance ID | cancel ID | inform ID TEXT]")
  if agent.canConfigure(cfgExecution): result.add("\n/plan  Plan then execute subsequent requests\n/auto  Stream ReAct for subsequent requests")
  if agent.hasConfigFields(cmInteractive): result.add("\n/config JSON")
  result.add(agent.commandsHelp(cmInteractive, "/"))
  let choices = agent.controlModels()
  if choices.len > 0 and (agent.canConfigure(cfgModel, cmInteractive) or agent.canConfigure(cfgProvider, cmInteractive)):
    result.add("\nModel choices: " & choices.join(", "))

proc configureInteractive(agent: Agent, command, argument: string) =
  var cfg = newJObject()
  case command
  of "/config":
    if not agent.hasConfigFields(cmInteractive): raise newException(ValueError, "Configuration is fixed by the host")
    try: cfg = parseJson(argument)
    except CatchableError: raise newException(ValueError, "/config expects a JSON object")
  of "/provider":
    if not agent.canConfigure(cfgProvider, cmInteractive): raise newException(ValueError, "Provider selection is fixed by the host")
    let parts = argument.splitWhitespace(maxsplit = 1)
    if parts.len == 0: raise newException(ValueError, "/provider requires an adapter")
    cfg["provider"] = %*{"kind": parts[0]}
    if parts.len == 2: cfg["provider"]["model"] = %parts[1]
  of "/model":
    let colon = argument.find(':')
    if argument.startsWith("-- "):
      cfg["model"] = %argument[3 .. ^1].strip()
    elif colon >= 0 and argument[0 ..< colon].toLowerAscii() in
        ["openai", "ollama", "anthropic", "gemini", "lmstudio", "llamacpp", "allmodels"]:
      if colon + 1 == argument.len: raise newException(ValueError, "/model requires a model id")
      cfg["provider"] = %*{"kind": argument[0 ..< colon], "model": argument[colon + 1 .. ^1]}
    elif argument == "--" or argument.len == 0:
      raise newException(ValueError, "/model requires a model id")
    else: cfg["model"] = %argument
  else: raise newException(ValueError, "Unknown configuration command")
  agent.applyRuntimeConfig(cfg, channel = cmInteractive)

proc terminalOutput(port: TuiPort, dest: File, text: string) =
  if port == nil: writeCommandOutput(dest,text)
  else: port.write(printableOutput(text))

template guardTerminalInterrupt(agent:Agent, autoRun = false, useTty = true) =
  when NimAgentPlatformPosix or NimAgentPlatformWindows:
    let handleInterrupt = useTty and (agent.allowsTerminalInterrupt() or autoRun) and stdin.isatty() and terminalInboxAvailable()
    let prior = agent.runCancellation
    if handleInterrupt:
      if not beginInterrupt(): raise newException(IOError,"Foreground interrupt handler unavailable")
      agent.runCancellation = newRunCancellation(proc():bool = interrupted() or prior.cancellationRequested())
    defer:
      if handleInterrupt:
        agent.runCancellation = prior
        endInterrupt()

template showCommandProgress(agent: Agent, live = true, target: TuiPort = nil) =
  let previousObserver = agent.hooks.onCommandOutput
  if previousObserver == nil and live:
    agent.hooks.onCommandOutput = proc(stream: ProcessStream, chunk: string) =
      terminalOutput(target, stderr, chunk)
  defer: agent.hooks.onCommandOutput = previousObserver

proc observeTerminal(agent: Agent, reportTools: bool, port: TuiPort = nil): ObservationSubscription =
  proc note(text: string) =
    if port == nil: stderr.writeLine(text)
    else: port.write(printableOutput(text & "\n"))
  let verbose = agent.localPreference("terminal-verbose") == "on"
  agent.observe(proc(ev: JournalEvent) =
    if verbose and ev.kind in {jekInferenceStarted, jekInferenceCompleted, jekInferenceFailed}:
      let usage = if ev.usage.hasCounter(ucTotal): " tokens=" & $ev.usage.totalTokens else: ""
      note($ev.kind & " [run=" & ev.runId & " durationMs=" & $ev.durationMs & usage & "]")
    if (reportTools or verbose) and ev.kind == jekToolStarted:
      note("Tool " & ev.attributes{"toolName"}.getStr & " " & $ev.kind &
        " [run=" & ev.runId & " action=" & ev.actionId & "]")
    if port == nil: stderr.flushFile())

proc terminalCommand(agent:Agent,id,value:string,ch:ControlMode, autoRun = false, port: TuiPort = nil):Future[string] {.async.} =
  guardTerminalInterrupt(agent, autoRun, port == nil)
  showCommandProgress(agent,true,port)
  let subscription = agent.observeTerminal(reportTools = false, port=port)
  defer: subscription.close()
  for item in agent.terminalSurface(ch):
    if item.id == id: return await agent.invokeDefaultControl(item,value,ch)
  raise newException(ValueError, "Control unavailable: " & id)

proc cliRun(agent: Agent, prompt: string, stream, autoRun: bool, port: TuiPort = nil,
            panel = false): Future[RunResult] {.async.} =
  guardTerminalInterrupt(agent, autoRun, port == nil)
  let verbose = agent.localPreference("terminal-verbose") == "on"
  let folded = agent.runtimeMode == rtInteractive or stdin.isatty()
  showCommandProgress(agent, verbose or not folded,port)
  let subscription = agent.observeTerminal(reportTools = true, port=port)
  defer: subscription.close()
  # Both renderers must honour a buffered terminal panel. Preserve the
  # ordinary CLI's explicit --auto and --stream behaviour.
  if (port != nil or panel) and not stream and agent.executionMode == emReAct:
    return await agent.runResult(prompt)
  var chunks: StreamCallback
  var received = false
  if stream or autoRun:
    chunks = proc(chunk: string): Future[void] {.async.} =
      if chunk.len > 0 and not agent.runCancellation.cancellationRequested():
        if not received: terminalOutput(port, stderr, "[provisional] ")
        received = true
        terminalOutput(port, stderr, chunk)
  defer:
    if received: terminalOutput(port, stderr, "\n")
  if autoRun: return await agent.runAuto(prompt, chunks)
  return await agent.runResult(prompt, onChunk = chunks)

proc goalCommand*(agent: Agent, args: seq[string],
    advance = GoalAdvanceOptions(), channel = cmEmbedded): Future[JsonNode] {.async.} =
  ## Host-selected agent/session, same semantics for embedded and process clients.
  agent.requireControl(channel)
  if not agent.allowsGoalControl(): raise newException(ValueError, "Goal control is disabled by the host")
  if args == @["list"]:
    result = newJArray()
    for g in agent.listGoals(): result.add(goalToJson(g))
    return
  if args.len==3 and args[0]=="inform":
    if agent.session.isSessionRunBusy: raise newException(ValueError,"Session is busy")
    let openedHere=channel==cmArguments and (await agent.beginSession())
    defer:
      if openedHere: discard await agent.endSession()
    return goalToJson(agent.supplyGoalIntervention(args[1],args[2]))
  if args.len != 2: raise newException(ValueError, "Expected a goal command and one text or id")
  if agent.session.isSessionRunBusy: raise newException(ValueError, "Session is busy")
  let openedHere = channel == cmArguments and args[0] in ["start","advance","cancel"] and (await agent.beginSession())
  defer:
    if openedHere: discard await agent.endSession()
  case args[0]
  of "start": return goalToJson(agent.startGoal(args[1]))
  of "show":
    let g = agent.getGoal(args[1])
    if g.isNone: raise newException(ValueError, "Unknown goal id")
    return goalToJson(g.get)
  of "advance", "cancel":
    let progress = if args[0] == "cancel": agent.cancelGoal(args[1])
                   else: await agent.advanceGoal(args[1], advance)
    result = %*{"goal":goalToJson(progress.goal), "attainment": $progress.attainment,
      "message":progress.message}
    if advance.pauseOnCancellation and progress.hasRun and progress.run.text.len>0:
      result["answer"] = %progress.run.text
    return
  else: raise newException(ValueError, "Unknown goal command")

proc terminalGoal(agent:Agent,args:seq[string],automatic,pause:bool,port:TuiPort=nil):Future[JsonNode] {.async.} =
  guardTerminalInterrupt(agent,automatic,port == nil)
  showCommandProgress(agent,true,port)
  let subscription=agent.observeTerminal(reportTools=true,port=port)
  defer: subscription.close()
  return await agent.goalCommand(args,GoalAdvanceOptions(pauseOnCancellation:pause),cmInteractive)

type SessionSelector = proc(id: string) {.closure.}

type MenuReader = proc(prompt: string, value: var string): bool {.closure.}

proc chooseModel(a: Agent, readInput: MenuReader, port: TuiPort) =
  ## A named selection is a complete pair. Never combine unrelated host entries.
  let models = a.controlModels()
  let providers = a.controlProviderKinds()
  let choices = if models.len > 0: models else: providers
  var input, kind, model: string
  if choices.len > 0:
    var page = if models.len > 0: "Modèles autorisés" else: "Fournisseurs disponibles"
    for i, choice in choices: page.add("\n  " & $(i+1) & "  " & choice)
    terminalOutput(port,stdout, page & "\n")
    if not readInput("Numéro (Entrée pour annuler) > ", input) or input.strip.len == 0: return
    let index = parseInt(input.strip)
    if index notin 1..choices.len: raise newException(ValueError, "Choix indisponible")
    if models.len > 0:
      let pair = models[index-1].split(':', maxsplit = 1)
      if a.canConfigure(cfgProvider, cmInteractive): kind = pair[0]
      model = pair[1]
    else: kind = providers[index-1]
  if model.len == 0:
    if not readInput("Identifiant du modèle (Entrée pour annuler) > ", input): return
    model = input.strip()
    if model.len == 0: return
  let cfg = if kind.len > 0: %*{"provider": {"kind": kind, "model": model}}
            else: %*{"model": model}
  a.applyRuntimeConfig(cfg, cmInteractive)
  terminalOutput(port,stdout, "Modèle actif · " & a.provider.providerKind() & " · " & a.provider.resolvedModel() & "\n")

proc editSettings(a: Agent, readInput: MenuReader, tui: TuiOptions,
    themeAvailable: bool, palette = false, initialFilter = "") {.async.} =
  ## Own stdin only at an idle TUI prompt, never during a run or an approval.
  ## Resolve every page from the current level and live permissions, including
  ## after a change. Never offer a secret reader as a setting.
  let port = tui.port
  var filter = initialFilter
  var view = tui
  while true:
    a.requireModuleIdle()
    if a.localPreference(ThemePreference).len > 0:
      view.theme = visualTheme(a.localPreference(ThemePreference))
    var items = a.settingList(cmInteractive, a.detailLevel)
    var modelIndex = -1
    if a.provider != nil and (a.canConfigure(cfgModel, cmInteractive) or a.canConfigure(cfgProvider, cmInteractive)):
      modelIndex = items.len
      items.add SettingInfo(id:"model", label:"Fournisseur et modèle",
        value:a.provider.providerKind() & " · " & a.provider.resolvedModel())
    let themeIndex = items.len
    if themeAvailable:
      items.add SettingInfo(id:"theme",label:"Thème",value: $view.theme,choices: @ThemeNames)
    var input = ""
    var selected = if palette and view.tuiColor: liveSetting(view.theme,items,filter) else: UseMenu
    if selected == -1: return
    if selected == UseMenu:
      var visible: seq[int]
      view.tuiLine("◆", "Réglages · " & $a.detailLevel &
        (if filter.len > 0: "   /   " & filter else: ""))
      for i, item in items:
        if not item.matchesSetting(filter): continue
        visible.add(i)
        view.tuiLine("  " & $visible.len, " " & item.label & "  [" & item.value & "]" &
          (if palette: "   /" & item.id else: ""))
      if visible.len == 0: view.tuiLine("!", "Aucun réglage à ce niveau.")
      view.tuiLine("─", "Mot pour filtrer   * Tout afficher   0 Retour")
      if not readInput("Choix > ", input): return
      input = input.strip()
      if input in ["", "0", "/quit"]: return
      if not input.allCharsInSet(Digits):
        filter = if input == "*": "" else: input
        continue
      var index: int
      try: index = parseInt(input)
      except ValueError: index = 0
      if index notin 1..visible.len:
        view.tuiLine("!", "Choisissez un numéro de la liste.")
        continue
      selected = visible[index-1]
    if selected == modelIndex:
      try: a.chooseModel(readInput,port)
      except ValueError, RequestOptionsUnsupportedError:
        view.tuiLine("!", "Réglage refusé · " & getCurrentExceptionMsg().splitLines()[0])
      continue
    let item = items[selected]
    var help = item.label & "  /" & item.id & "  " & item.hint & "\n"
    for i, choice in item.choices:
      let meaning = case choice
        of "direct": "Réponse sans boucle d’outils"
        of "react": "Agir avec les outils autorisés"
        of "plan": "Planifier puis exécuter"
        of "simple": "Choix essentiels"
        of "detailed": "Mémoire et outils"
        of "expert": "Limites et session"
        of "true": "Oui"
        of "false": "Non"
        of "coder": "Code"
        of "documentalist": "Documents"
        of "researcher": "Recherche"
        else: ""
      help.add("  " & $(i+1) & "  " & choice & "  " & meaning & "\n")
    terminalOutput(port,stdout, help)
    if not readInput("Valeur (Entrée pour annuler) > ", input): return
    input = input.strip()
    if input.len == 0: continue
    if item.choices.len > 0 and input notin item.choices:
      var choice: int
      try: choice = parseInt(input)
      except ValueError: choice = 0
      if choice < 1 or choice > item.choices.len:
        terminalOutput(port,stdout,"Choix indisponible.\n")
        continue
      input = item.choices[choice-1]
    try:
      if selected == themeIndex:
        a.setLocalPreference(ThemePreference,input)
        view.tuiLine("◆","Thème · " & input)
        continue
      let receipt = await a.invokeControl(item.id, input, cmInteractive)
      terminalOutput(port,stdout, receipt & "\n")
    except ValueError as err:
      terminalOutput(port,stdout, "Réglage refusé · " & err.msg.splitLines()[0] & "\n")

proc chatLoop*(agent: Agent, stream = false, autoRun = false, selectSession: SessionSelector = nil,
    tui=TuiOptions()) {.async.} =
  agent.requireControl(cmInteractive)
  if tui.port == nil and not stdin.isatty():
    raise newException(IOError, "Interactive CLI requires a terminal; use --prompt for one-shot execution")
  let port = tui.port
  var view = tui
  var guided = false
  var themeAvailable = tui.enabled
  var paletteAvailable = tui.enabled
  if tui.enabled:
    if agent.localPreference(ThemePreference).len > 0 or existsEnv("NIMAGENT_THEME"):
      view.theme = visualTheme(agent.localPreference(ThemePreference))
    for item in agent.controlSurface(cmInteractive):
      if item.isSettingsMenu: guided = true
      if item.operatorName().split(' ')[0] == "theme": themeAvailable = false
      if item.operatorName().split(' ')[0] == "palette": paletteAvailable = false
    paletteAvailable = guided and paletteAvailable
  proc sayLine(parts: varargs[string, `$`]) =
    if port == nil: echo parts.join("")
    else: port.write(printableOutput(parts.join("") & "\n"))
  proc secureReader(value: var string): SecureInputStatus =
    if port == nil: return readSecureTerminal(value)
    if port.ask("Saisie secrète",true,value): return sisAccepted
    sisCancelled
  let tracing = agent.config.enableTracing
  var consoleStates: seq[tuple[sink: ConsoleJournalSink, enabled: bool]]
  for sink in agent.journal.sinks:
    if sink of ConsoleJournalSink:
      consoleStates.add((ConsoleJournalSink(sink), sink.enabled))
      sink.enabled = false
  agent.config.enableTracing = false
  defer:
    agent.config.enableTracing = tracing
    for state in consoleStates: state.sink.enabled = state.enabled
  let previousRuntime = agent.runtimeMode
  let interactiveFeatures = {cfgSecurity, cfgExecution} - agent.allowedRuntimeConfigs
  if not agent.hasControlPolicy():
    agent.allowedRuntimeConfigs = agent.allowedRuntimeConfigs + interactiveFeatures
    agent.runtimeMode = rtInteractive
  defer:
    if not agent.hasControlPolicy(): agent.allowedRuntimeConfigs = agent.allowedRuntimeConfigs - interactiveFeatures
  defer:
    if not agent.hasControlPolicy(): agent.runtimeMode = previousRuntime
  let attachConfirmation = agent.confirmationHandler == nil and
    (not agent.hasControlPolicy() or agent.allowsLocalConfirmation())
  if attachConfirmation:
    if port == nil: agent.confirmationHandler = defaultCliConfirmation
    else:
      agent.confirmationHandler = proc(a: Agent, tool: string, args: JsonNode, reason: string): Future[bool] {.async.} =
        var answer: string
        if not port.ask("[Autorisation] " & reason & "\n" & tool & "  " & $args & "\nAutoriser ? [o/N]",false,answer):
          return false
        return answer.strip().toLowerAscii() in ["o","oui","y","yes"]
  defer:
    if attachConfirmation: agent.confirmationHandler = nil
  let openedHere = await agent.beginSession()
  defer:
    if openedHere: discard await agent.endSession()
  var automatic = autoRun or agent.executionMode in {emReAct, emStream}
  let inbox = TerminalInbox(port:port)
  var pendingGoal=""
  var remainder = ""
  proc display(text:string) =
    const page = 4096
    let length = min(text.len,page)
    terminalOutput(tui.port,stdout, text[0..<length])
    remainder = text[length..<text.len]
    sayLine ""
    if remainder.len > 0: sayLine "[", remainder.len, " more bytes; /more]"
  proc completionCatalog():seq[ControlDescriptor] =
    result=agent.controlCatalog(cmInteractive) & agent.coreControlCatalog()
    if themeAvailable:
      result.add ControlDescriptor(id:"theme", name:"theme", parameter:"name", choices: @ThemeNames, channels:{cmInteractive})
    if paletteAvailable:
      result.add ControlDescriptor(id:"palette", name:"palette", parameter:"filter", channels:{cmInteractive})
    for name in ["help","quit","clear","commands","more","queue","discard-intervention"]:
      result.add(ControlDescriptor(id:name,name:name,channels:{cmInteractive}))
    if selectSession!=nil:
      for name in ["load","resume"]:
        result.add(ControlDescriptor(id:name,name:name,parameter:"session",channels:{cmInteractive}))
  proc canInterrupt():bool =
    (port != nil or terminalInboxAvailable()) and (agent.allowsTerminalInterrupt() or
      (not agent.hasControlPolicy() and automatic))
  if tui.enabled:
    view.tuiHeader(agent)
    view.tuiLine("│", "/  Commandes   /clear  Effacer" &
      (if port == nil and supportsTuiCompletion(): "   Tab  Compléter" else: ""))
    if paletteAvailable or themeAvailable:
      view.tuiLine("│", (if paletteAvailable: "/palette  Rechercher un réglage   " else: "") &
        (if themeAvailable: "/theme  Apparence" else: ""))
    if canInterrupt(): view.tuiLine("│", "/interrupt texte  Interrompre et donner une consigne")
  if guided:
    view.tuiLine("│", "/menu  Réglages   /settings  État   /activity  Journal   /quit  Quitter")
  else:
    sayLine agent.interactiveHelp(selectSession != nil)
  proc advanceTerminalGoal(args:seq[string]):Future[void] {.async.} =
    let pause=tui.enabled and canInterrupt() and args.len==2 and args[0]=="advance"
    try:
      let receipt=await inbox.withInbox(agent,proc():Future[JsonNode] =
        terminalGoal(agent,args,automatic,pause,port),allowIntervention=pause)
      display($receipt)
    finally:
      if pause and inbox.hasIntervention(): pendingGoal=args[1]
  while true:
    if pendingGoal.len>0 and inbox.hasIntervention() and agent.allowsControl(cmInteractive) and
        agent.allowsGoalControl() and agent.goalInterventionReady(pendingGoal):
      let id=pendingGoal
      discard agent.supplyGoalIntervention(id,inbox.pendingIntervention())
      discard inbox.takeIntervention()
      pendingGoal=""
      sayLine "[starting goal intervention]"
      await advanceTerminalGoal(@["advance",id])
      continue
    proc readInput(prompt:string, input:var string):bool =
      if port != nil: return port.ask(prompt,false,input)
      if tui.enabled and supportsTuiCompletion():
        # The line editor counts printable prompt bytes, so use plain prompt.
        return readTuiLine(prompt,completionCatalog(),input)
      if stdout.isatty() and getEnv("TERM") notin ["","dumb"]:
        return readLineFromStdin(prompt,input)
      stdout.write(prompt)
      stdout.flushFile()
      stdin.readLine(input)
    var input: string
    let interventionReady=pendingGoal.len==0 and inbox.hasIntervention() and agent.journal.indeterminateActions().len==0 and
      not agent.runCancellation.cancellationRequested()
    let queued = interventionReady or (inbox.hasMessage() and not inbox.hasIntervention())
    if interventionReady:
      input="Operator intervention (the previous run has returned):\n" & inbox.takeIntervention() &
        "\nAddress this update, then continue the preceding task only as consistent with it and current authority. Never replay an unconfirmed action."
      sayLine "[starting operator intervention]"
    elif queued:
      input = inbox.takeMessage()
      sayLine "[starting queued turn]"
    else:
      if inbox.hasIntervention():
        sayLine "[operator intervention held: reconcile indeterminate actions, goal state or host cancellation before continuation]"
      if tui.enabled:
        if agent.localPreference(ThemePreference).len > 0:
          view.theme = visualTheme(agent.localPreference(ThemePreference))
        view.tuiStatus(agent)
      if port != nil:
        let answer = await port.read(tui.tuiPrompt(),proc(prefix: string): seq[string] =
          completeOperator(completionCatalog(),prefix))
        if not answer.ok: break
        input = answer.value
      else:
        # A newline in the linenoise prompt gets drawn again on every keystroke.
        stdout.write("\n")
        if not readInput(tui.tuiPrompt(),input): break
    while not queued and input.endsWith("\\"):
      var continuation:string
      if not readInput("... ",continuation): return
      input = input[0..<input.high] & "\n" & continuation
    let line = input.strip()
    if not queued and not inbox.hasIntervention() and tui.navigate != nil and tui.navigate(line): break
    if line.toLowerAscii() in ["quit", "exit", "/quit", "/exit"]:
      sayLine "Disconnected."
      break
    if line == "/queue":
      sayLine "[queued: ", (if inbox.hasMessage(): "yes" else: "0"),
        "; intervention: ", inbox.hasIntervention(), "]"
      continue
    if not queued and themeAvailable and (line == "/theme" or line.startsWith("/theme ")):
      let name = line[6..^1].strip.toLowerAscii()
      if name in ThemeNames:
        try:
          agent.setLocalPreference(ThemePreference,name)
          view.theme = visualTheme(name)
        except ValueError:
          view.tuiLine("!", "Thème inchangé. Vérifiez les actions en attente.")
          continue
      elif name.len > 0: view.tuiLine("!", "Thème inconnu")
      view.tuiLine("◆", "Thème · " & $view.theme & "    /theme dune | indigo | papier")
      continue
    if tui.enabled and line=="/clear":
      tui.tuiClear()
      continue
    if tui.enabled and (line=="/" or line=="/commands" or line.startsWith("/commands ")):
      let prefix=if line.startsWith("/commands "): line[10..^1].strip else: ""
      if prefix.len==0:
        var help = ""
        if themeAvailable: help.add("/theme dune | indigo | papier  ·  Apparence\n")
        if paletteAvailable: help.add("/palette [filtre]  ·  Rechercher un réglage\n")
        display(help & agent.interactiveHelp(selectSession!=nil))
      else:
        let matches=paletteDescriptors(completionCatalog(),prefix)
        display(if matches.len>0: matches.join("\n") else: "No installed control matches")
      continue
    if tui.enabled and line=="/discard-intervention":
      if inbox.hasIntervention():
        discard inbox.takeIntervention()
        pendingGoal=""
        sayLine "[pending operator intervention discarded; no effect reconciled]"
      else: sayLine "[no pending intervention]"
      continue
    if tui.enabled and (line==InterruptCommand or line.startsWith(InterruptCommand & " ")):
      sayLine "No active interruptible run."
      continue
    if line in ["/help", "/model", "/models"]:
      if line != "/help" and not agent.canConfigure(cfgModel, cmInteractive) and not agent.canConfigure(cfgProvider, cmInteractive):
        sayLine "Configuration refused: model selection is fixed"
      else: sayLine agent.interactiveHelp(selectSession != nil)
      continue
    if line == "/more" and remainder.len > 0:
      display(remainder)
      continue
    if selectSession != nil and (line in ["/load", "/resume"] or line.startsWith("/load ") or line.startsWith("/resume ")):
      try:
        let id = line.substr(line.find(' ') + 1).strip
        if line.find(' ') < 0 or id.len notin 1..100 or not id.allCharsInSet(IdentChars + {'-'}):
          raise newException(ValueError, "Supply a session identifier")
        if id != agent.session.sessionId:
          if inbox.hasIntervention(): raise newException(ValueError,"Discard or resolve the pending intervention before changing sessions")
          selectSession(id)
          return
        display("Current session " & id)
      except CatchableError as err: sayLine "Session: " & err.msg
      continue
    if line == "/security" or line.startsWith("/security "):
      try:
        if not agent.canConfigure(cfgSecurity): raise newException(ValueError, "Security is fixed by the host")
        let fields = line.splitWhitespace()
        if fields.len == 1:
          display($(%*{"enabled":agent.security,"tools":agent.allToolLevels()}))
        elif fields.len == 2 and fields[1] in ["on","off"]:
          agent.applyRuntimeConfig(%*{"security":fields[1] == "on"}, channel=cmInteractive)
          display("Security " & fields[1])
        elif fields.len == 2:
          let level = canonicalSecurityLevel(fields[1])
          agent.applyRuntimeConfig(%*{"security": true, "toolSecurity": agent.allToolLevels(level)}, channel=cmInteractive)
          display("Registered tools: " & level)
        elif fields.len == 3:
          var levels = newJObject()
          levels[fields[1]] = %canonicalSecurityLevel(fields[2])
          agent.applyRuntimeConfig(%*{"toolSecurity":levels}, channel=cmInteractive)
          display(fields[1] & " " & fields[2])
        else: raise newException(ValueError, "Use /security on|off or /security TOOL LEVEL")
      except CatchableError as err: sayLine "Configuration refused: " & err.msg
      continue
    if line == "/goal" or line.startsWith("/goal "):
      try:
        let value = line[5..<line.len].strip
        var args = if value.len == 0: @["list"] else: value.splitWhitespace(maxsplit=1)
        if args[0]=="inform":
          if args.len!=2 or inbox.hasIntervention():
            raise newException(ValueError,"Goal information unavailable; resolve or discard pending intervention first")
          let fields=args[1].splitWhitespace(maxsplit=1)
          if fields.len!=2: raise newException(ValueError,"Use /goal inform ID TEXT")
          await advanceTerminalGoal(@["inform",fields[0],fields[1]])
        else:
          if args[0] notin ["list","start","show","advance","cancel"]: args = @["start", value]
          if inbox.hasIntervention() and args[0] in ["start","advance"]:
            raise newException(ValueError,"Resolve or discard pending intervention first")
          await advanceTerminalGoal(args)
      except StorageError: raise
      except CatchableError as err: sayLine "Goal: " & err.msg
      continue
    if line in ["/plan", "/auto"]:
      try:
        agent.applyRuntimeConfig(%*{"executionMode": (if line == "/plan": "plan" else: "react")}, channel=cmInteractive)
        automatic = line == "/auto"
        display(if automatic: "Streamed ReAct" else: "Plan and execute")
      except CatchableError as err: sayLine "Configuration refused: " & err.msg
      continue
    if line.startsWith("/"):
      let parts = line.splitWhitespace(maxsplit = 1)
      if parts[0] in ["/model", "/config", "/provider"]:
        try:
          if parts.len < 2: raise newException(ValueError, "Missing command argument")
          agent.configureInteractive(parts[0], parts[1])
          if parts[0] == "/config" and parseJson(parts[1]).hasKey("executionMode"):
            automatic = agent.executionMode in {emReAct, emStream}
          sayLine agent.interactiveHelp(selectSession != nil)
        except ValueError, RequestOptionsUnsupportedError:
          sayLine "Configuration refused: " & getCurrentExceptionMsg()
      else:
        try:
          let input = line[1..^1]
          let controls=agent.terminalSurface(cmInteractive)
          let index=matchOperatorControl(controls,input)
          let palette = paletteAvailable and (line == "/palette" or line.startsWith("/palette "))
          if palette or (tui.enabled and index >= 0 and controls[index].isSettingsMenu):
            if queued or inbox.hasIntervention() or
                (not palette and operatorArgument(controls[index],input).len > 0):
              raise newException(ValueError, "Ouvrez les réglages directement entre deux tours.")
            let previous = agent.executionMode
            await agent.editSettings(readInput,view,themeAvailable,palette,
              if palette: line[8..^1].strip else: "")
            if agent.executionMode != previous:
              automatic = agent.executionMode in {emReAct, emStream}
            continue
          if index>=0:
            let item=controls[index]
            var value=operatorArgument(item,input)
            if item.secureInput:
              if inbox.hasIntervention(): raise newException(ValueError, "Resolve pending intervention first")
              display(agent.invokeSecureControl(item.id, value, secureReader))
              continue
            if item.promptForValue.len > 0:
              if value.len > 0: raise newException(ValueError,"Enter the value at the prompt")
              if port != nil:
                if not port.ask(item.promptForValue,false,value): raise newException(ValueError,"No value supplied")
              else:
                writeCommandOutput(stdout,item.promptForValue)
                if not stdin.readLine(value): raise newException(ValueError,"No value supplied")
            let id=item.id
            let previous = agent.executionMode
            display(await inbox.withInbox(agent, proc(): Future[string] =
              agent.terminalCommand(id,value,cmInteractive,automatic,port)))
            if agent.executionMode != previous:
              automatic = agent.executionMode in {emReAct, emStream}
          else:
            let group=paletteMatches(controls,input & " ")
            if group.len == 0: raise newException(ValueError,"Unknown command. Use /help.")
            display(group.join("\n"))
        except SecureInputUnsafeError, StorageError: raise
        except CatchableError as err: sayLine "Configuration refused: " & err.msg
      continue
    if line.len == 0: continue
    if inbox.hasIntervention():
      sayLine "[operator intervention held; ordinary inference refused until reconciliation]"
      continue
    try:
      let reply = await inbox.withInbox(agent, proc(): Future[RunResult] = agent.cliRun(
        input, stream, automatic, port, panel = tui.navigate != nil and not autoRun),
        allowIntervention=tui.enabled and canInterrupt())
      if tui.compact:
        view.tuiLine("◆", agent.name)
        display(reply.presentedText)
      else:
        display("\n" & agent.name & ": " & reply.presentedText)
      if reply.finalObjectRefused:
        sayLine "Final object refused: " & reply.finalObject.code & " (raw reply above, not validated)"
      elif reply.finalObject.status != fosNotRequested:
        sayLine "Final object: " & $reply.finalObject.status
      if tui.compact:
        view.tuiLine(if reply.status == rsCompleted and not reply.finalObjectRefused: "·" else: "!",
          $reply.status & "  " & reply.code & "  [" & reply.runId & "]")
      else:
        sayLine "Status: " & $reply.status & " " & reply.code
      if reply.message.len > 0 and reply.message != reply.text:
        terminalOutput(tui.port,stdout,reply.message)
        sayLine ""
      for action in agent.toolActions(reply):
        let receipt = action.toolName & " · " & $action.state & " [" & action.actionId & "]"
        if tui.compact: view.tuiLine("↳", receipt)
        else: sayLine "Tool " & action.toolName & ": " & $action.state & " [" & action.actionId & "]"
    except RunCancelledError:
      sayLine "[run cancelled; cancellation request has returned]"

proc setCliConsoleTracing(agent: Agent, enabled: bool) =
  ## Only the built-in console competes with machine-readable stdout. Syncing all
  ## runtime sinks here would also perform unnecessary durable configuration writes.
  agent.config.enableTracing = enabled
  if agent.journal != nil:
    for sink in agent.journal.sinks:
      if sink of ConsoleJournalSink: ConsoleJournalSink(sink).enabled = enabled

type InteractiveEntry* = proc(a: Agent, stream, autoRun: bool): Future[void] {.closure.}

proc interactiveEntryFor(tui: TuiOptions, selectSession: SessionSelector = nil): InteractiveEntry =
  result = proc(a: Agent, stream, autoRun: bool): Future[void] =
    a.chatLoop(stream, autoRun, selectSession, tui)

proc executeCli(agent: Agent, args: seq[string], respectLocks: bool,
                typedOutput: bool, enter: InteractiveEntry): Future[RunResult] {.async.} =
  let opts = parseCliOptions(args, declarations=agent.terminalSurface(cmArguments))
  if opts.showHelp:
    echo cliHelpText(agent)
    return completedRun("", runId = "")
  if opts.command.len > 0 or opts.standaloneSettings():
    agent.requireControl(cmArguments)
    if opts.hasStartupChanges(): agent.applyCliOptions(opts, respectLocks)
    var values: seq[string]
    for setting in opts.settings:
      values.add(await agent.invokeSetting(setting.id, setting.value))
    if opts.command.len == 0:
      let receipt = values.join("\n")
      echo receipt
      return completedRun(receipt, runId="")
    let previous = agent.sessionOpening
    defer:
      if previous.len == 0 and agent.sessionOpening.len > 0: discard await agent.endSession()
    let output = await agent.terminalCommand(opts.command,opts.commandValue,cmArguments)
    echo output
    return completedRun(output, runId = "")
  let interactive = opts.interactive or opts.prompt.len == 0
  agent.requireControl(if interactive: cmInteractive else: cmArguments)
  if opts.hasStartupChanges(): agent.requireControl(cmArguments)
  if interactive and enter == nil: raise newException(ValueError, "No interactive interface")
  if interactive and not stdin.isatty():
    raise newException(IOError, "Interactive CLI requires a terminal; use --prompt for one-shot execution")
  let tracing = agent.config.enableTracing
  if typedOutput and not interactive: agent.setCliConsoleTracing(false)
  defer:
    if typedOutput and not interactive:
      agent.setCliConsoleTracing(tracing)
  if opts.hasStartupChanges(): agent.applyCliOptions(opts, respectLocks)
  for setting in opts.settings:
    discard await agent.invokeSetting(setting.id, setting.value)
  if opts.autoRun and agent.hasControlPolicy and agent.executionMode.workOrganization != emReAct and not agent.canConfigure(cfgExecution):
    raise newException(ValueError, "Execution mode is fixed by the host")
  if interactive:
    await enter(agent, opts.stream, opts.autoRun)
    return completedRun("", runId = "")

  let attachConfirmation = agent.confirmationHandler == nil and
    (not agent.hasControlPolicy() or agent.allowsLocalConfirmation())
  if attachConfirmation: agent.confirmationHandler = defaultCliConfirmation
  defer:
    if attachConfirmation: agent.confirmationHandler = nil
  let previousRuntime = agent.runtimeMode
  if not agent.hasControlPolicy(): agent.runtimeMode = rtOneShot
  defer:
    if not agent.hasControlPolicy(): agent.runtimeMode = previousRuntime
  let openedHere = await agent.beginSession()
  defer:
    if openedHere: discard await agent.endSession()
  let reply = await agent.cliRun(opts.prompt, opts.stream, opts.autoRun)
  if typedOutput:
    if reply.finalObjectRefused:
      stderr.writeLine("Final object refused: " & reply.finalObject.code)
    elif reply.presentedText.len > 0:
      stdout.writeLine(reply.presentedText)
    if reply.finalObject.status != fosNotRequested:
      stderr.writeLine("Final object: " & $reply.finalObject.status)
    stderr.writeLine($reply.status & " " & reply.code & " [run=" & reply.runId & "]")
    if reply.message.len > 0 and reply.message != reply.text: stderr.writeLine(reply.message)
    for action in agent.toolActions(reply):
      stderr.writeLine("Tool " & action.toolName & ": " & $action.state)
  else: echo runResultToLegacyString(reply)
  return reply

proc cliExitCode*(status: RunStatus): int =
  ## Run status only: rsCompleted can still contain a denied/failed tool action.
  case status
  of rsCompleted: 0
  of rsFailed: 1
  of rsPartial: 2
  of rsBlocked: 3
  of rsSuspended: 4

proc cliExitCode*(reply: RunResult): int =
  ## 65: protocol completed, but host-declared output contract refused.
  if reply.finalObjectRefused: 65 else: cliExitCode(reply.status)

proc runCliEntry*(agent: Agent, args: seq[string], enter: InteractiveEntry,
    respectLocks = true): Future[int] {.async.} =
  ## The argument-only path passes nil. It never references the terminal loop.
  ## Recommended process entry: quit(waitFor agent.runCliMain()). No quit in
  ## the SDK engine. Answer/partial text on stdout; status/actions/diagnostics
  ## on stderr. Configuration errors return 64, I/O and other exceptions 1.
  try:
    if args.len > 0 and args[0] == "--goal":
      agent.requireControl(cmArguments)
      if not agent.allowsGoalControl(): raise newException(ValueError, "Goal control is disabled by the host")
      let tracing = agent.config.enableTracing
      agent.setCliConsoleTracing(false)
      try:
        let response = await agent.goalCommand(args[1..^1], channel = cmArguments)
        stdout.writeLine($response)
        if response.kind == JObject:
          case response{"attainment"}.getStr
          of $gaFailed: return 1
          of $gaCancelled, $gaSuspended: return 4
          else: discard
        return 0
      finally:
        agent.setCliConsoleTracing(tracing)
    let reply = await executeCli(agent, args, respectLocks, typedOutput = true, enter = enter)
    return cliExitCode(reply)
  except ValueError as error:
    stderr.writeLine("CLI configuration: " & error.msg)
    return 64
  except IOError as error:
    stderr.writeLine("CLI I/O: " & error.msg)
    return 1
  except CatchableError as error:
    stderr.writeLine("CLI failed: " & error.msg)
    return 1

proc runCliMain*(agent: Agent, args: seq[string] = commandLineParams(),
    respectLocks = true, tui = TuiOptions()): Future[int] =
  agent.runCliEntry(args, interactiveEntryFor(tui), respectLocks)

proc runCli*(
  agent: Agent,
  args: seq[string] = commandLineParams(),
  respectLocks: bool = true
): Future[string] {.async.} =
  ## Compatibility text entry. It does not set the process exit status. Migrate
  ## discard waitFor agent.runCli() to quit(waitFor agent.runCliMain()).
  let reply = await executeCli(agent, args, respectLocks, typedOutput = false, enter = interactiveEntryFor(TuiOptions()))
  return runResultToLegacyString(reply)

type CliSessionHost* = object
  ## The factory runs only after opening the selected single-writer store.
  directory*: string
  excludedWorkspace*: string
  allowResumeInTerminal*: bool ## build must create independent bindings for each open session.
  openSession*: proc(storage: StorageBackend): Session {.closure.}
  build*: proc(session: Session): Agent {.closure.}

proc runCliMain*(name: string, provider: LLMProvider, config: AgentConfig,
                 host: CliSessionHost, args = commandLineParams(),
                 interactiveDefaults: seq[string] = @[],tui=TuiOptions()): Future[int] {.async.} =
  ## Durable entry point. Help uses only the constructor's control declaration.
  try:
    if config.control.isNone: raise newException(ValueError,"Declare control modes for the durable CLI")
    let controls = Agent(name:name, provider:provider, config:config, allowedRuntimeConfigs:{cfgProvider,cfgModel})
    controls.initAgentControl()
    let opts = parseCliOptions(args, durable=true, declarations=controls.declaredControls(cmArguments))
    var id = opts.sessionId
    let resume = opts.resume
    let history = opts.history
    var rest = opts.executionArgs
    if opts.showHelp:
      echo controls.cliHelpText()
      if controls.allowsControl(cmInteractive) or controls.allowsControl(cmArguments):
        echo "--session=ID creates a session; --load=ID or --resume=ID reopens it."
      if controls.allowsControl(cmArguments): echo "--history prints its journal."
      return 0
    if history: controls.requireControl(cmArguments)
    else:
      if rest.len == 0: rest = interactiveDefaults
      if rest.len > 0 and rest[0] == "--goal": controls.requireControl(cmArguments)
      else:
        let opts = parseCliOptions(rest, declarations=controls.declaredControls(cmArguments))
        controls.requireControl(if opts.command.len == 0 and not opts.standaloneSettings() and (opts.interactive or opts.prompt.len == 0): cmInteractive else: cmArguments)
        if opts.hasStartupChanges(): controls.requireControl(cmArguments)
    if host.directory.len == 0 or host.build == nil: raise newException(ValueError, "Missing session host")
    if id.len == 0: id = newSession().sessionId
    let home = absolutePath(host.directory)
    if host.excludedWorkspace.len > 0:
      when NimAgentWithWorkspace:
        let workspace = expandFilename(host.excludedWorkspace)
        let destination = resolveSafeRealPath(home / id)
        let rel = relativePath(destination, workspace)
        if rel != ".." and not rel.startsWith(".." & DirSep):
          raise newException(ValueError, "Place session storage outside workspace")
      else:
        raise newException(ValueError,"Workspace exclusions require workspace support in this build")
    if resume and not dirExists(home / id): raise newException(IOError, "Unknown session: " & id)
    if not dirExists(home):
      createDir(home)
      setFilePermissions(home,{fpUserRead,fpUserWrite,fpUserExec})
    let storage = newFileStorageBackend(home,id)
    var initialOpen = true
    defer:
      if initialOpen: storage.close()
    if storage.hasStoredState() != resume:
      raise newException(IOError, if resume: "Session has no saved state" else: "Session exists; use --resume=" & id)
    let session = if host.openSession == nil: recoverSession(storage) else: host.openSession(storage)
    if session == nil or session.sessionId != id or session.storage != storage:
      raise newException(ValueError, "Expected the selected durable session")
    stderr.writeLine("Session " & id)
    if history:
      let journal = recoverJournal(id,storage)
      for row in sessionHistory(session,journal): stdout.writeLine($row)
      return 0
    proc build(s: Session): Agent =
      result = host.build(s)
      if result.session != s or result.storage != s.storage:
        raise newException(ValueError, "Factory must attach the selected durable session")
      if result.provider != provider or not result.hasConstructionControl(config.control.get):
        raise newException(ValueError,"Session factory changed the declared provider or control policy")
    var current = build(session)
    if rest.len > 0 and rest[0] == "--goal": return await current.runCliMain(rest)
    var selected: Agent
    defer:
      if current.storage != storage: current.storage.close()
      if selected != nil: selected.storage.close()
    proc selectSession(nextId: string) =
      let path = home / nextId
      if not dirExists(path) or symlinkExists(path):
        raise newException(ValueError, "Unknown session: " & nextId)
      let next = newFileStorageBackend(home,nextId)
      try:
        if not next.hasStoredState(): raise newException(ValueError, "Session has no saved state")
        let s = if host.openSession == nil: recoverSession(next) else: host.openSession(next)
        if s == nil or s.sessionId != nextId or s.storage != next:
          raise newException(ValueError, "Expected the selected durable session")
        selected = build(s)
      except:
        next.close()
        raise
    while true:
      let reply = await executeCli(current, rest, true, typedOutput=true,
        enter = interactiveEntryFor(tui, if host.allowResumeInTerminal: selectSession else: nil))
      if selected == nil: return cliExitCode(reply)
      if current.storage == storage: initialOpen = false
      current.storage.close()
      current = selected
      selected = nil
      rest = @["--interactive"]
      stderr.writeLine("Session " & current.session.sessionId)
  except ValueError as err:
    stderr.writeLine("CLI configuration: " & err.msg)
    return 64
  except CatchableError as err:
    stderr.writeLine("CLI: " & err.msg)
    return 1
