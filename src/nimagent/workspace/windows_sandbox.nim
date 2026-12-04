## Optional AppContainer adapter over the shared Win32 process boundary.
import ../utils/platform
import ./windows_process
export windows_process

proc runWindowsSandbox*(profile,exe:string,args:seq[string],cwd:string,
    limits:WindowsSandboxLimits,timeoutMs,outputBytes:int,
    stop:proc():bool {.closure.}=nil,witness=WindowsJobWitness(),
    mode=wcmAppContainer):SubprocessRunResult =
  ## Explicit AppContainer; no generic runner fallback.
  when not NimAgentPlatformWindows:
    SubprocessRunResult(exitCode: -1,launchFailed:true,launchError:"AppContainer requires Windows")
  else:
    runWindowsConfinedProcess(profile,exe,args,cwd,limits,timeoutMs,outputBytes,stop,witness,mode)
