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


## Adversarial qualification campaign

Run `python3 scripts/qa/confinement_campaign.py --out build/confinement-evidence-1` from the repository root on Linux or Windows. This runs the actual native suites for the selected OS (not just construction tests), recording compile and run logs, SHA-256 log digests, revision, tracked worktree cleanliness, Nim version and individual test observations in report.json. It checks expected native case names; missing/duplicate cases, compile or run errors, and explicit failures cannot pass. A SKIPPED or NOT QUALIFIED marker means the suite is not qualified even if Nim returns zero. `--strict` exits nonzero unless every expected case is observed and every suite passes without skipped/unqualified cases on a clean tracked tree; Windows strict additionally requires both network profiles and controlled remote endpoints. Use a fresh output directory. Provisioning is host-owned: Linux trusted namespace helpers, recent Bubblewrap, delegated cgroup and Landlock; Windows dedicated profiles, trusted binaries and controlled endpoints as in [Windows QA](qa/windows_sandbox.md). The campaign does not alter host policy or install dependencies. See [Linux tests](../tests/test_disposable_shell.nim), [candidate tests](../tests/test_candidate.nim), [Windows tests](../tests/test_windows_sandbox.nim). No claim of total isolation: this qualifies a finite set of native observations on the recorded host, not arbitrary future workloads or brokered effects. Ordinary CI runs composition adversarial tests and the evidence reducer tests, but does not imply full strict campaign qualification. The Bubblewrap launcher now has the same independent regular executable admission checks as the native launcher, with identity/link/type checks before use; as before the host must keep its trusted executable bytes and parent directories immutable during use. The common composition tests verify host-owned launcher replacement refusal and root identity pinning, as well as a positive/negative kernel filesystem canary on supported Linux.
