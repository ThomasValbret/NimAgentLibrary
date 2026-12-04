## Shared process receipt; independent of platform and sandbox policy.
type
  SubprocessRunResult* = object
    exitCode*: int
    output*: string
    stdout*: string
    stderr*: string
    stdoutBytes*: int64
    stderrBytes*: int64
    outputLimitExceeded*: bool
    cancelled*, groupUnconfirmed*:bool
    timedOut*: bool
    launchFailed*: bool
    launchError*: string
    durationMs*: int64
    sandboxLimitsApplied*: bool

    windowsLpacVerified*: bool ## LPAC admission attested before resume, not a network-isolation proof.
