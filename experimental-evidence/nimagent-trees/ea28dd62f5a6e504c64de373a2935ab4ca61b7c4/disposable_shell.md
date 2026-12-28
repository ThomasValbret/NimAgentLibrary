# Disposable shell namespace profile (candidate)

The native kernel lock and disposable execution are different capabilities. This opt-in adapter uses a trusted recent unprivileged bubblewrap with --tmp-overlay rather than implementing a second PID-namespace init process in the SDK. It requires a working Linux user/mount/PID/network namespace configuration and overlay support. There is no fallback to an unrestricted process. The default SDK and shell do not depend on bubblewrap.

```nim
import nimagent
import nimagent/tools/[shell, disposable_shell]
let agent = newAgent(offline = true)
let root = "/absolute/authorized/project"
agent.attachShell(root, ShellPolicy(modes: {smArgv, smScript},
  authorize: proc(req: ShellRequest): bool = req.mode == smArgv,
  executor: newDisposableShellExecutor(root)))
```

A fresh mount tree exposes only the selected workspace as a temporary overlay at /work, system toolchain roots read-only, minimal /dev, namespace-local /proc and a bounded /tmp. A fresh PID, user, network, IPC, UTS and cgroup namespace is required. Capabilities are dropped, nested user namespaces disabled, inherited descriptors closed. The launcher environment is fixed; optional selected environment names are forwarded inside the sandbox. Model input is passed only as command argv after --. The workspace itself must be trusted as an authorized lower layer, including hidden files and any repository metadata. This is not a stable snapshot if the host modifies it concurrently.

The overlay is destroyed when the namespace dies: no writes are published to the original workspace. Commands may produce bounded stdout/stderr receipts. A new invocation starts from the original workspace, not a prior overlay. This is useful for independent tests, not yet for an interactive persistent development session. Explicit export and revision-checked publication are future work. The shell's independent effect contracts are not magically satisfied by this adapter. Forced interruption conservatively marks termination unconfirmed. The optional stop callback must be wired by the host; native agent cancellation is not automatically forwarded to custom executors. No live output observer in the custom executor. A cgroup namespace alone does not impose resource quotas; use the optional delegated cgroup profile below for actual limits. The /tmp size limit alone is not a bound for all overlay allocations. The native Landlock/seccomp profile cannot currently be composed with this custom executor without a trusted in-namespace launcher.

Qualification: tests/test_disposable_shell.nim checks fixed arguments, no option injection, path constraints and missing launcher refusal. On a provisioned Linux host, NIMAGENT_DISPOSABLE_BWRAP=/absolute/path/to/bwrap nim c -r --path:src tests/test_disposable_shell.nim requires real overlay and network canaries. Without this explicit variable the live case reports NOT QUALIFIED; a green ordinary CI is not evidence that namespaces actually ran. Reference: https://manpages.debian.org/trixie/bubblewrap/bwrap.1.en.html

## Optional delegated cgroup v2 resource profile

The host may configure `DisposableShellOptions(cgroup: CgroupLimits(parent: "/sys/fs/cgroup/delegated", memoryBytes: 512*1024*1024, maxTasks: 32, cpuQuotaMicros: 50_000, cpuPeriodMicros: 100_000))`. The parent must already be a canonical, trusted delegated cgroup v2 directory with memory, pids and CPU controllers available to child cgroups; memory.swap.max and cgroup.kill are required. The adapter creates one exclusive leaf per invocation, writes and reads back the limits before launching, joins in the child before exec, and closes the admission descriptor. The cgroup filesystem is not exposed inside the disposable sandbox. Teardown kills only the leaf, observes populated=0 and removes it. Unconfirmed cleanup is reported as an unknown termination. CPU quota controls bandwidth, not total CPU time; the existing wall-clock deadline is independent. A cgroup namespace alone was never a quota. The optional native fixture requires NIMAGENT_TEST_CGROUP_PARENT; without a provisioned host, actual quota and cleanup are not qualified. The parent must not be concurrently renamed or modified by an untrusted host process. No automatic fallback or delegation creation.

The live cgroup fixture also starts a trusted sleeping child in a new process session and confirms the leaf remains populated after the original group exits. Only successful cgroup.kill, populated=0 and removal are accepted as cleanup. If even setup leaves an unconfirmed leaf, the shell raises an unknown outcome instead of silently reporting a launch refusal.
