## Optional console/embedded access to a shell already registered by the host.
import std/[json, os, strutils]
import ../workspace/fingerprint
import ./[declarations, tool_controls]
import ../core/[runtime, execution]
import ../tools/[registry, shell]
import ../context/[prepared_sources, task_assembler]

const outputFact = "_nimagent.shell.selectedOutput"
proc attachShellOutput*(agent: Agent) =
  var cache: PreparedSources
  agent.attachContributor(ContextContributor(id: "user-shell", permanent: true, collect: proc(
      a: Agent): FragmentContribution =
    let text = a.session.getFact(outputFact)
    let sources = if text.len == 0: newSeq[PreparedSource]() else: @[PreparedSource(uri: "user-shell/last", text: text)]
    cache.prepareSources("user-shell", sources)))

proc shellControls*(channels: set[ControlMode], allowContext = false): seq[ControlDeclaration] =
  proc args(script: string): JsonNode = %*{"mode": "shell", "script": script}
  result.add(toolControl[string]("shell", "Execute a local shell command", "workShell", channels, args))
  if allowContext:
    result.add(toolControl[string]("shell-context", "Execute and select bounded output for context", "workShell",
      channels, args,
      proc(a: Agent, res: ToolDispatchResult) =
      a.session.setFact(outputFact, if res.projectedOutput.len > 0: res.projectedOutput else: res.rawOutput)))

proc shellModule*(root: string, policy: ShellPolicy, channels = operatorChannels,
                  allowContext = false): ControlModule =
  operatorModule(cmkShell, proc(): ModuleInstance =
    if smScript in policy.modes: result.commands = shellControls(channels, allowContext)
    result.attach = proc(a: Agent) =
      a.attachShell(root, policy)
      if allowContext: a.attachShellOutput())

proc inspectionShellModule*(root: string, previewBytes = 8192): ControlModule =
  ## Opt-in native Git inspection of a trusted, explicitly granted whole
  ## tracked worktree. Not a general shell or sandbox; no scripts, arbitrary
  ## flags, pathspecs, revisions, writes, network or model-selected executables.
  ## Use a confined shell with explicit policy for untrusted repositories.
  let canonical = requireWorktreeRoot(root)
  let description = "Read-only native Git inspection of tracked workspace files. " &
    "Use mode=argv and argv=[\"git\",\"--no-pager\",\"grep\",\"--no-recurse-submodules\",\"--no-textconv\",\"--threads=1\",\"-n\",\"-F\",\"-e\",LITERAL,\"--\"] " &
    "to locate a literal across tracked files; exit 1 means no match. " &
    "Use argv=[\"git\",\"--no-pager\",\"ls-files\",\"--\"] for tracked paths. " &
    "Do not add flags or paths. Use workRead for revision and edit anchors."
  let policy = ShellPolicy(modes:{smArgv}, description:description,
    requireConfirmation:false, timeoutMs:5000, outputBytes:32768,
    previewBytes:previewBytes,
    # Fixed single-thread Git argv only. A native per-UID process cap cannot
    # be enforced for root (and would reject otherwise legitimate runs).
    maxProcesses:0,
    authorize: proc(request: ShellRequest): bool =
      if request.mode != smArgv or request.executable != "git" or request.cwd != canonical: return false
      if request.args == @["--no-pager","ls-files","--"]: return true
      if request.args.len != 10 or request.args[0..7] !=
          @["--no-pager","grep","--no-recurse-submodules","--no-textconv","--threads=1","-n","-F","-e"] or
          request.args[9] != "--": return false
      let query = request.args[8]
      query.len in 1..256 and '\n' notin query and '\r' notin query and '\0' notin query)
  shellModule(canonical, policy, channels={cmEmbedded})
