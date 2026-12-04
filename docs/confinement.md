# Optional cross-platform confinement composition

Import `nimagent/tools/confinement` explicitly. The default `nimagent` facade and existing constructors are unchanged. `ConfinementPlan` is a host-owned tagged choice of existing backends, not a new sandbox engine, a serialized model option or a capability discovery service. No automatic fallback or OS-based selection. `cfNone` on the optional buildAgent overload leaves the ordinary agent unchanged; direct attach with cfNone is refused. No shell is installed by this plan when absent; existing separately configured tools remain the host's responsibility.

| Plan | Existing primitive | Workspace semantics |
| --- | --- | --- |
| cfLinuxKernel | ShellPolicy.kernelLock (Landlock ABI >= 3 + seccomp) | in-place, not a mount/PID namespace |
| cfLinuxDisposable | newDisposableShellExecutor | temporary overlay, discarded each command |
| cfLinuxCandidate | attachCandidateShell | private persistent Git candidate; delegated cgroup and owning journal required |
| cfWindowsProfile | attachWindowsShell | host-provisioned AppContainer or LPAC, private root |
| cfWindowsDisposable | attachDisposableWindowsShell | host-created WindowsWorkspace; optional durable journal and witness |

Linux namespace options explicitly choose a nativeLauncher or Bubblewrap, never fall back if unavailable. The native launcher requires delegated cgroup and fixed environment; Bubblewrap supports its existing optional cgroup and optional second-stage kernelLockLauncher. Windows requires explicit absolute allowed executables and argv-only root policy; LPAC is opt-in. Unsupported platforms (including macOS) refuse the selected backend. confinementPlatformSupported is an OS family check only, confinementBackend describes intent, neither is proof of runtime enforcement. Kernel/resource verification, identity, authorization, cancellation, journal, effect contract, candidate publication and crash recovery stay in the underlying implementations. The caller retains ownership of candidate and Windows leases, publication, export, cleanup and recovery. No resources are created implicitly by this module.

Example: explicitly construct an offline agent with a disposable Linux overlay (requires trusted Bubblewrap binary installed; live qualification is separate).

```nim
import nimagent
import nimagent/tools/confinement

let plan = ConfinementPlan(kind: cfLinuxDisposable,
  overlayWorkspace: "/absolute/private/work",
  overlay: DisposableShellOptions(bubblewrap: "/usr/bin/bwrap"))
let agent = buildAgent("overlay", AgentOptions(offline: true), plan,
  ShellPolicy(modes: {smArgv}, authorize: proc(req: ShellRequest): bool =
    req.executable == "echo"))
```

For a pre-existing Windows lease, use the same attachment on an ordinary agent:

```nim
# lease is a WindowsWorkspace created and owned by the host;
# trustedExe and guardianPath are absolute trusted executables.
agent.attachConfinedShell(
  ConfinementPlan(kind: cfWindowsDisposable, windowsLease: lease,
    windowsOptions: WindowsShellOptions(
      allowedExecutables: @[trustedExe],
      containerMode: wcmLessPrivileged,
      guardianExecutable: guardianPath)),
  ShellPolicy(modes: {smArgv}, authorize: proc(req: ShellRequest): bool =
    req.executable == trustedExe and req.args == @["ok"]))
```

The Windows witness requires a durable lease at creation; see [Windows qualification](qa/windows_sandbox.md). Linux candidate requires a durable owning journal; see [candidate contract](contracts/candidate.md). Do not use the example's host authorization as a general policy. Existing workShell artifacts now carry sandboxLimitsApplied and windowsLpacVerified process observations, not proof of command effects or comprehensive confinement. They remain false unless the runner supplies them; custom host executors are trusted, not independently attested.

Tests: portable selection, missing or incompatible backend, no-shell default, no fallback, duplicate attachment, conflicting override and real SDK dispatch denied before execution. Live backend and adversarial qualification remain in the native suites, not simulated by a fake success. No provider traffic or new dependency.
