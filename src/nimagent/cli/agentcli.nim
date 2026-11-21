## nimagent - Optional Native CLI Interface (`-d:withCli` / `-d:nimagentCli`)
## ===========================================================================
## Excluded from compiled binaries by default to minimize binary size and attack surface.
## When enabled via `-d:withCli` (or imported explicitly via `import nimagent/cli/agentcli`),
## provides flag parsing (`--workspace`, `--model`, `--security`, `--mode`, `--prompt`, `-i`),
## terminal HITL confirmation (`defaultCliConfirmation`), interactive REPL (`chatLoop`),
## and one-line CLI entrypoint (`runCli`).

import ../utils/async_compat
import ../utils/json_compat
import ../providers/base
import ../core/config
import ../core/runtime
import ../core/execution
import ../core/run_result
import ../core/goal
import ../memory/session
import std/[parseopt, os, strutils, options, terminal]

when NimAgentWithWorkspace:
  import ../core/workspace

type
  CliOptions* = object
    workspace*: string
    model*: string
    baseUrl*: string
    prompt*: string
    security*: Option[bool]
    interactive*: bool
    executionMode*: Option[ExecutionMode]
    configPath*: string
    showHelp*: bool
    positionalArgs*: seq[string]

proc parseBoolFlag(val: string): Option[bool] =
  let norm = val.strip().toLowerAscii()
  if norm in ["true", "on", "1", "yes", "y", "o", "oui", ""]:
    return some(true)
  if norm in ["false", "off", "0", "no", "n", "non"]:
    return some(false)
  return none(bool)

proc parseCliOptions*(args: seq[string] = commandLineParams()): CliOptions =
  ## Parses CLI arguments supporting `--key=val`, `--key:val`, and space-separated `--key val`.
  var p = initOptParser(args)
  var pendingKey = ""

  proc assignValue(opts: var CliOptions, key, val: string) =
    case key.toLowerAscii()
    of "w", "workspace":
      opts.workspace = val
    of "m", "model":
      opts.model = val
    of "base-url", "baseurl":
      opts.baseUrl = val
    of "p", "prompt":
      opts.prompt = val
    of "s", "security":
      opts.security = parseBoolFlag(val)
    of "mode", "execution":
      opts.executionMode = some(parseExecutionMode(val))
    of "c", "config":
      opts.configPath = val
    else:
      discard

  while true:
    p.next()
    case p.kind
    of cmdEnd:
      if pendingKey == "security" or pendingKey == "s":
        result.security = some(true)
      break

    of cmdShortOption, cmdLongOption:
      if pendingKey == "security" or pendingKey == "s":
        result.security = some(true)
      pendingKey = ""

      let key = p.key.toLowerAscii()
      case key
      of "h", "help":
        result.showHelp = true
      of "i", "interactive":
        result.interactive = true
      of "no-security", "nosecurity":
        result.security = some(false)
      of "w", "workspace", "m", "model", "base-url", "baseurl", "p", "prompt", "s", "security", "mode", "execution", "c", "config":
        if p.val.len > 0:
          assignValue(result, key, p.val)
        else:
          pendingKey = key
      else:
        discard

    of cmdArgument:
      if pendingKey.len > 0:
        assignValue(result, pendingKey, p.key)
        pendingKey = ""
      else:
        result.positionalArgs.add(p.key)

  if result.prompt.len == 0 and result.positionalArgs.len > 0:
    result.prompt = result.positionalArgs.join(" ")

proc cliHelpText*(agentName: string = "NimAgent"): string =
  result =
    agentName & " - Compiled NimAgent CLI\n" &
    "Usage:\n" &
    "  " & agentName & " [options] [prompt]\n\n" &
    "  " & agentName & " --goal start|show|advance|cancel <text-or-id>\n" &
    "  " & agentName & " --goal list\n\n" &
    "Options:\n" &
    "  -w, --workspace=<dir>     Override sandbox workspace root in RAM\n" &
    "  -m, --model=<name>        Override LLM model name\n" &
    "      --base-url=<url>      Override provider endpoint base URL\n" &
    "  -s, --security=<on|off>   Enable or disable active tool security\n" &
    "      --no-security         Disable active tool security\n" &
    "      --mode=<mode>         Execution mode: react | direct | plan | stream | structured\n" &
    "  -c, --config=<file.json>  Load runtime JSON configuration\n" &
    "  -p, --prompt=<text>       Prompt to run in one-shot mode\n" &
    "  -i, --interactive         Start interactive REPL chat loop\n" &
    "  -h, --help                Display this help message\n\n" &
    "Interactive: /model [provider:model | MODEL_ID], /help, /quit.\n" &
    "A built-in adapter prefix selects a provider; other colons belong to MODEL_ID.\n" &
    "/model -- MODEL_ID forces a literal model id (including reserved prefixes).\n" &
    "Compiled adapters: " & availableProviders().join(", ")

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

proc applyCliOptions*(agent: Agent, opts: CliOptions, respectLocks: bool = false) =
  ## Applies parsed CLI options to `agent` in RAM.
  ## When `respectLocks` is true, checks `agent.allowedRuntimeConfigs` before mutating fields.
  if opts.configPath.len > 0:
    let fileCfg = loadRuntimeConfig(opts.configPath, useEnv = true)
    agent.applyRuntimeConfig(fileCfg)

  when NimAgentWithWorkspace:
    if opts.workspace.len > 0 and (not respectLocks or cfgWorkspace in agent.allowedRuntimeConfigs):
      setDefaultWorkspaceRoot(opts.workspace)
      agent.setWorkspace(opts.workspace)

  # Selection locks apply at startup too; respectLocks retains its historical
  # meaning for unrelated security/workspace/execution startup overrides.
  if opts.model.len > 0:
    agent.setModel(opts.model)
  if opts.baseUrl.len > 0:
    agent.applyRuntimeConfig(%*{"provider": {"baseUrl": opts.baseUrl}})

  if opts.security.isSome:
    let wantedSec = opts.security.get()
    if agent.mandateRequired and not wantedSec:
      if agent.journal != nil:
        discard agent.journal.emitEvent(
          kind = jekConfigUpdated,
          message = "Refused CLI attempt to disable security in mandateRequired profile",
          attributes = %*{"refused": true, "code": "mandate_security_locked", "source": "cli", "requested": false}
        )
    elif not respectLocks or cfgSecurity in agent.allowedRuntimeConfigs:
      agent.security = wantedSec

  if opts.executionMode.isSome and (not respectLocks or cfgExecution in agent.allowedRuntimeConfigs):
    agent.executionMode = opts.executionMode.get()

proc configureFromCli*(
  agent: Agent,
  args: seq[string] = commandLineParams(),
  respectLocks: bool = false
): CliOptions =
  ## Parses `args` and applies them immediately to `agent`.
  result = parseCliOptions(args)
  agent.applyCliOptions(result, respectLocks)

proc modelSelectionText(agent: Agent): string =
  result = "Active: " & (if agent.provider == nil: "offline" else: agent.provider.providerKind()) &
    ":" & agent.config.model & "\nCompiled adapters: " & availableProviders().join(", ") &
    "\n/model provider:model selects a built-in adapter; /model MODEL_ID keeps the connection.\n" &
    "Other colons belong to MODEL_ID; /model -- MODEL_ID forces a literal id."

proc chatLoop*(agent: Agent) {.async.} =
  ## Starts an interactive CLI loop (`rtInteractive`) with default terminal HITL confirmation.
  if not stdin.isatty():
    raise newException(IOError, "Interactive CLI requires a terminal; use --prompt for one-shot execution")
  agent.runtimeMode = rtInteractive
  if agent.confirmationHandler == nil:
    agent.confirmationHandler = defaultCliConfirmation

  echo "--- " & agent.name & " online. /help, /model, /quit ---"
  echo agent.modelSelectionText()
  while true:
    stdout.write("\nUser: ")
    stdout.flushFile()
    var userInput = ""
    try:
      userInput = stdin.readLine()
    except EOFError:
      break
    if userInput.strip().toLowerAscii() in ["quit", "exit", "/quit", "/exit"]:
      echo "Disconnected."
      break

    let line = userInput.strip()
    if line in ["/help", "/model", "/models"]:
      echo agent.modelSelectionText()
      continue
    if line.startsWith("/model "):
      let choice = line[7 .. ^1].strip()
      try:
        let colon = choice.find(':')
        if choice.startsWith("-- "):
          agent.setModel(choice[3 .. ^1].strip())
        elif colon >= 0 and choice[0 ..< colon].toLowerAscii() in
            ["openai", "ollama", "anthropic", "gemini", "lmstudio", "llamacpp"]:
          # Recognize built-ins even when absent from this compilation so the
          # existing setProvider diagnostic names the missing adapter.
          agent.setProvider(choice[0 ..< colon], choice[colon + 1 .. ^1])
        else:
          agent.setModel(choice)
        echo agent.modelSelectionText()
      except ValueError as e:
        echo "Configuration refused: " & e.msg
      continue
    if line.startsWith("/"):
      echo "Unknown command. Use /help, /model [provider:model | model], /quit."
      continue
    let reply = await agent.runResult(userInput)
    echo "\n" & agent.name & ": " & reply.text
    echo "Status: " & $reply.status & " " & reply.code
    if reply.message.len > 0: echo reply.message
    for action in agent.toolActions(reply):
      echo "Tool " & action.toolName & ": " & $action.state


proc executeCli(
  agent: Agent,
  args: seq[string],
  respectLocks: bool,
  typedOutput: bool
): Future[RunResult] {.async.} =
  let tracing = agent.config.enableTracing
  if typedOutput: agent.config.enableTracing = false
  defer:
    if typedOutput:
      agent.config.enableTracing = tracing
      agent.syncTracerConfig()
  let opts = agent.configureFromCli(args, respectLocks)
  if opts.showHelp:
    echo cliHelpText(agent.name)
    return completedRun("", runId = "")

  if agent.confirmationHandler == nil:
    agent.confirmationHandler = defaultCliConfirmation

  if opts.interactive or opts.prompt.strip().len == 0:
    if typedOutput:
      agent.config.enableTracing = tracing
      agent.syncTracerConfig()
    await agent.chatLoop()
    return completedRun("", runId = "")

  agent.runtimeMode = rtOneShot
  let reply = await agent.runResult(opts.prompt)
  if typedOutput:
    # Built-in console tracing is scoped off for machine-readable one-shot
    # output. The operational journal, JSONL and custom sinks remain available.
    if reply.text.len > 0: stdout.writeLine(reply.text)
    stderr.writeLine($reply.status & " " & reply.code & " [run=" & reply.runId & "]")
    if reply.message.len > 0: stderr.writeLine(reply.message)
    for action in agent.toolActions(reply):
      stderr.writeLine("Tool " & action.toolName & ": " & $action.state)
  else:
    echo runResultToLegacyString(reply)
  return reply

proc cliExitCode*(status: RunStatus): int =
  ## Run status only: rsCompleted can still contain a denied/failed tool action.
  case status
  of rsCompleted: 0
  of rsFailed: 1
  of rsPartial: 2
  of rsBlocked: 3
  of rsSuspended: 4

proc goalCommand*(agent: Agent, args: seq[string],
    advance = GoalAdvanceOptions()): Future[JsonNode] {.async.} =
  ## Host-selected agent/session, same semantics for embedded and process clients.
  if args == @["list"]:
    result = newJArray()
    for g in agent.listGoals(): result.add(goalToJson(g))
    return
  if args.len != 2: raise newException(ValueError, "Expected a goal command and one text or id")
  if agent.session.isSessionRunBusy: raise newException(ValueError, "Session is busy")
  case args[0]
  of "start": return goalToJson(agent.startGoal(args[1]))
  of "show":
    let g = agent.getGoal(args[1])
    if g.isNone: raise newException(ValueError, "Unknown goal id")
    return goalToJson(g.get)
  of "advance", "cancel":
    let progress = if args[0] == "cancel": agent.cancelGoal(args[1])
                   else: await agent.advanceGoal(args[1], advance)
    return %*{"goal":goalToJson(progress.goal), "attainment": $progress.attainment,
      "message":progress.message}
  else: raise newException(ValueError, "Unknown goal command")

proc runCliMain*(
  agent: Agent,
  args: seq[string] = commandLineParams(),
  respectLocks: bool = false
): Future[int] {.async.} =
  ## Recommended process entry: quit(waitFor agent.runCliMain()). No quit in
  ## the SDK engine. Answer/partial text on stdout; status/actions/diagnostics
  ## on stderr. Configuration errors return 64, I/O and other exceptions 1.
  try:
    if args.len > 0 and args[0] == "--goal":
      let tracing = agent.config.enableTracing
      agent.config.enableTracing = false
      agent.syncTracerConfig()
      try:
        let response = await agent.goalCommand(args[1..^1])
        stdout.writeLine($response)
        if response.kind == JObject:
          case response{"attainment"}.getStr
          of $gaFailed: return 1
          of $gaCancelled, $gaSuspended: return 4
          else: discard
        return 0
      finally:
        agent.config.enableTracing = tracing
        agent.syncTracerConfig()
    let reply = await executeCli(agent, args, respectLocks, typedOutput = true)
    return cliExitCode(reply.status)
  except ValueError as error:
    stderr.writeLine("CLI configuration: " & error.msg)
    return 64
  except IOError as error:
    stderr.writeLine("CLI I/O: " & error.msg)
    return 1
  except CatchableError as error:
    stderr.writeLine("CLI failed: " & error.msg)
    return 1

proc runCli*(
  agent: Agent,
  args: seq[string] = commandLineParams(),
  respectLocks: bool = false
): Future[string] {.async.} =
  ## Compatibility text entry. It does not set the process exit status. Migrate
  ## discard waitFor agent.runCli() to quit(waitFor agent.runCliMain()).
  let reply = await executeCli(agent, args, respectLocks, typedOutput = false)
  return runResultToLegacyString(reply)
