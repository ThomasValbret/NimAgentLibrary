## nimagent/workspace/runner - Controlled Execution Boundary for Pre-Approved Test Commands
## ======================================================================================
## Enforces a strict process execution boundary distinct from Git worktree isolation:
## - Executes ONLY commands pre-approved in `mandate.approvedCommands` (selected by `commandId`).
## - Uses direct `(executable, args)` vector invocation (never `/bin/sh`).
## - Enforces working directory confinement inside `mandate.worktreePath`, sanitized
##   environment variables (`envAllowlist` + external `TMPDIR`/`XDG_CACHE_HOME` under
##   `mandate.buildRootPath`), and hard wall-clock `timeoutMs`.
## - Holds `withWorktreeExclusiveLock` across `preSnapshot -> startProcess -> postSnapshot`
##   and verifies `preSourceFingerprint == postSourceFingerprint`.

import std/[os, strtabs, strutils, json, options]
import ../utils/platform
when NimAgentPlatformPosix:
  import std/posix
import ../storage/backend
import ../runtime/errors
import ./types
import ./fingerprint

const DefaultSafeEnvAllowlist* = [
  "PATH", "USER", "LOGNAME", "LANG", "LC_ALL"
]

proc findApprovedCommand*(mandate: WorkspaceMandate, commandId: string): Option[ApprovedCommandSpec] =
  for cmd in mandate.approvedCommands:
    if cmd.commandId == commandId:
      return some(cmd)
  return none(ApprovedCommandSpec)

proc choosenimToolchainBinDir(): string =
  ## `~/.choosenim/current` may be a bare version (`2.4.0`) or an absolute
  ## toolchain directory (`…/toolchains/nim-2.4.0`). Return its `bin/` when present.
  let hostCurrent = getHomeDir() / ".choosenim" / "current"
  if not fileExists(hostCurrent):
    return ""
  let raw = readFile(hostCurrent).strip()
  if raw.len == 0:
    return ""
  let toolchainRoot =
    if raw.isAbsolute: raw
    else: getHomeDir() / ".choosenim" / "toolchains" / ("nim-" & raw)
  let binDir = toolchainRoot / "bin"
  if dirExists(binDir): binDir else: ""

proc remapChoosenimProxy*(executable: string): string =
  ## Choosenim installs proxy binaries under `~/.nimble/bin` that read
  ## `$HOME/.choosenim/current`. Under an isolated HOME those proxies fail.
  ## When the approved executable is such a proxy, rewrite to the toolchain path.
  result = executable
  let name = executable.extractFilename
  if name notin ["nim", "nimble", "nimsuggest", "nimgrep", "nimpretty", "testament"]:
    return
  let toolBin = choosenimToolchainBinDir()
  if toolBin.len == 0:
    return
  let realBin = toolBin / name
  if not fileExists(realBin):
    return
  let shimDir = getHomeDir() / ".nimble" / "bin"
  if executable.isAbsolute:
    if executable.parentDir == shimDir:
      return realBin
  else:
    # Bare name: caller will search PATH; toolchain bin is prepended in sanitized env.
    return executable

proc resolveControlledWorkingDir(worktreePath: string, workingDirRel: string): tuple[ok: bool, dir: string, err: string] =
  let cleaned = workingDirRel.strip()
  if cleaned.len == 0 or cleaned == ".":
    if not dirExists(worktreePath) or symlinkExists(worktreePath):
      return (false, "", "Worktree root is missing or symlinked: " & worktreePath)
    return (true, worktreePath, "")

  if hasUnsafeRepoRelSegments(cleaned):
    return (false, "", "Unsafe workingDirRel segment: " & workingDirRel)
  let normRel = normalizeRepoRelPath(cleaned)
  var cur = worktreePath
  for seg in normRel.split('/'):
    if seg.len == 0 or seg == ".":
      continue
    cur = cur / seg
    if symlinkExists(cur):
      return (false, "", "Symlink along controlled working directory: " & cur)
  if not dirExists(cur):
    return (false, "", "Controlled working directory does not exist: " & cur)
  if not isSubpathOf(cur, worktreePath):
    return (false, "", "Working directory escapes worktreePath: " & cur)
  return (true, cur, "")

proc buildSanitizedTestEnv*(mandate: WorkspaceMandate, cmd: ApprovedCommandSpec): StringTableRef =
  result = newStringTable(modeCaseSensitive)
  let allow = if cmd.envAllowlist.len > 0: cmd.envAllowlist else: @DefaultSafeEnvAllowlist
  for key in allow:
    let k = key.strip()
    if k.len == 0:
      continue
    let upper = k.toUpperAscii()
    # Defense-in-depth: never forward host HOME or secret/credential environment variables even if listed
    if upper == "HOME" or "KEY" in upper or "TOKEN" in upper or "SECRET" in upper or "PASSWORD" in upper:
      continue
    let val = getEnv(k)
    if val.len > 0:
      result[k] = val

  let extTmp = mandate.buildRootPath / "tmp"
  let extCache = mandate.buildRootPath / "cache"
  let isolatedHome = mandate.buildRootPath / "isolated_home"
  let isolatedConfig = isolatedHome / ".config"
  let isolatedData = isolatedHome / ".local" / "share"
  let isolatedNimble = isolatedHome / ".nimble"
  let isolatedGitCfg = isolatedHome / ".gitconfig"
  createDir(extTmp)
  createDir(extCache)
  createDir(isolatedHome)
  createDir(isolatedConfig)
  createDir(isolatedData)
  createDir(isolatedNimble)
  if not fileExists(isolatedGitCfg):
    writeFile(isolatedGitCfg, "")
  when NimAgentPlatformPosix:
    discard posix.chmod(isolatedHome.cstring, Mode(0o700))
    discard posix.chmod(extTmp.cstring, Mode(0o700))

  result["HOME"] = isolatedHome
  result["XDG_CONFIG_HOME"] = isolatedConfig
  result["XDG_DATA_HOME"] = isolatedData
  result["XDG_CACHE_HOME"] = extCache
  result["NIMBLE_DIR"] = isolatedNimble
  result["GIT_CONFIG_NOSYSTEM"] = "1"
  result["GIT_CONFIG_GLOBAL"] = isolatedGitCfg
  result["GIT_TERMINAL_PROMPT"] = "0"
  result["TMPDIR"] = extTmp
  result["TEMP"] = extTmp
  result["TMP"] = extTmp
  result["NIMAGENT_CODEZERO_ISOLATED"] = "1"
  # Choosenim's `~/.nimble/bin/nim` proxy reads `$HOME/.choosenim/current`. Under an
  # isolated HOME that file is absent, so approved `nim` commands fail before any
  # fixture runs. Prefer the host's resolved toolchain `bin/` on PATH when present.
  let toolchainBin = choosenimToolchainBinDir()
  if toolchainBin.len > 0:
    let prior = if result.hasKey("PATH"): result["PATH"] else: getEnv("PATH")
    result["PATH"] = toolchainBin & (if prior.len > 0: ":" & prior else: "")

proc appendCommandInvocationLog(
  mandate: WorkspaceMandate,
  outcome: CommandExecutionOutcome,
  clock: WorkspaceClockProc = nil
) =
  let logPath = mandate.buildRootPath / "audit" / "command_invocations.jsonl"
  createDir(parentDir(logPath))
  let ts = if clock != nil: clock() else: nowUnixMs()
  let entry = %*{
    "timestampMs": ts,
    "pid": getCurrentProcessId(),
    "commandId": outcome.commandId,
    "commandDigest": outcome.commandDigest,
    "executable": outcome.executable,
    "args": outcome.args,
    "workingDir": outcome.workingDir,
    "exitCode": outcome.exitCode,
    "timedOut": outcome.timedOut,
    "launchFailed": outcome.launchFailed,
    "stdoutBytes": outcome.stdoutBytes,
    "stderrBytes": outcome.stderrBytes,
    "outputLimitExceeded": outcome.outputLimitExceeded,
    "launchError": outcome.launchError,
    "durationMs": outcome.durationMs,
    "preSourceFingerprint": outcome.preSourceFingerprint,
    "postSourceFingerprint": outcome.postSourceFingerprint,
    "worktreeExclusiveVerified": outcome.worktreeExclusiveVerified,
    "isolatedHome": outcome.isolatedHome,
    "sandboxLimitsApplied": outcome.sandboxLimitsApplied
  }
  let f = open(logPath, fmAppend)
  try:
    f.writeLine($entry)
    f.flushFile()
  finally:
    f.close()

proc executeApprovedCommand*(
  mandate: WorkspaceMandate,
  commandId: string,
  clock: WorkspaceClockProc = nil,
  beforeLaunchCheck: proc() {.closure.} = nil,
  separateOutput: bool = false,
  maxOutputBytes: int = 0
): CommandExecutionOutcome =
  ## Executes the pre-approved `commandId` under an exclusive worktree lock,
  ## re-verifying mandate validity immediately before spawning the OS process,
  ## verifying source-state immutability across the run, and logging an OS-level
  ## invocation audit entry under `mandate.buildRootPath`.
  let cmdOpt = findApprovedCommand(mandate, commandId)
  if cmdOpt.isNone:
    return CommandExecutionOutcome(
      commandId: commandId,
      exitCode: -1,
      launchFailed: true,
      launchError: "Command '" & commandId & "' is not in mandate.approvedCommands."
    )

  var cmd = cmdOpt.get()
  cmd.executable = remapChoosenimProxy(cmd.executable)
  let digest = commandSpecDigest(cmd)

  let wdRes = resolveControlledWorkingDir(mandate.worktreePath, cmd.workingDirRel)
  if not wdRes.ok:
    let failedOut = CommandExecutionOutcome(
      commandId: cmd.commandId,
      commandDigest: digest,
      executable: cmd.executable,
      args: cmd.args,
      workingDir: cmd.workingDirRel,
      exitCode: -1,
      launchFailed: true,
      launchError: wdRes.err
    )
    appendCommandInvocationLog(mandate, failedOut, clock)
    return failedOut

  let sanitizedEnv = buildSanitizedTestEnv(mandate, cmd)

  withWorktreeExclusiveLock(worktreeLockPath(mandate)):
    let preSnap = computeWorktreeSnapshot(mandate)
    if preSnap.status notin {wasCleanAtBase, wasAuthorizedModified}:
      let blockedOut = CommandExecutionOutcome(
        commandId: cmd.commandId,
        commandDigest: digest,
        executable: cmd.executable,
        args: cmd.args,
        workingDir: wdRes.dir,
        exitCode: -1,
        launchFailed: true,
        launchError: "Refusing to run test on invalid worktree state (" & $preSnap.status & "): " & preSnap.reason,
        preSourceFingerprint: preSnap.sourceFingerprint,
        postSourceFingerprint: preSnap.sourceFingerprint,
        worktreeExclusiveVerified: false
      )
      appendCommandInvocationLog(mandate, blockedOut, clock)
      return blockedOut

    # Re-verify mandate expiration immediately before spawning the test process
    if beforeLaunchCheck != nil:
      beforeLaunchCheck()
    else:
      let launchNowMs = if clock != nil: clock() else: nowUnixMs()
      if mandate.expiresAtMs > 0 and launchNowMs > mandate.expiresAtMs:
        raise newException(
          WorkspaceMandateExpiredError,
          "[Mandate denied: mandate_expired] Operator mandate '" & mandate.mandateId &
          "' expired at " & $mandate.expiresAtMs & " (now=" & $launchNowMs &
          ") before launching command '" & cmd.commandId & "'."
        )

    try:
      let subRes = runSubprocessArgv(
        executable = cmd.executable,
        args = cmd.args,
        workingDir = wdRes.dir,
        stdinData = "",
        env = sanitizedEnv,
        usePath = true,
        timeoutMs = cmd.timeoutMs,
        sandbox = SubprocessSandboxOptions(
          enforceSandboxLimits: true,
          umaskOctal: 0o077,
          disableCoreDump: true,
          maxOpenFiles: 256,
          noNewPrivs: true
        ),
        separateOutput = separateOutput,
        maxOutputBytes = maxOutputBytes
      )

      let postSnap = computeWorktreeSnapshot(mandate)
      let immutable =
        postSnap.status == preSnap.status and
        postSnap.sourceFingerprint == preSnap.sourceFingerprint

      result = CommandExecutionOutcome(
        commandId: cmd.commandId,
        commandDigest: digest,
        executable: cmd.executable,
        args: cmd.args,
        workingDir: wdRes.dir,
        exitCode: subRes.exitCode,
        timedOut: subRes.timedOut,
        launchFailed: subRes.launchFailed,
        launchError: subRes.launchError,
        durationMs: subRes.durationMs,
        combinedOutput: subRes.output,
        stdout: subRes.stdout,
        stderr: subRes.stderr,
        stdoutBytes: subRes.stdoutBytes,
        stderrBytes: subRes.stderrBytes,
        outputLimitExceeded: subRes.outputLimitExceeded,
        preSourceFingerprint: preSnap.sourceFingerprint,
        postSourceFingerprint: postSnap.sourceFingerprint,
        worktreeExclusiveVerified: immutable,
        isolatedHome: sanitizedEnv["HOME"],
        sandboxLimitsApplied: subRes.sandboxLimitsApplied
      )
      appendCommandInvocationLog(mandate, result, clock)
    except CatchableError as error:
      raise newException(ToolOutcomeUnknownError,
        "Cannot establish completed command " & cmd.commandId & ": " & error.msg)
