# Confined commands

Import `nimagent/workspace/confinement` explicitly. The host resolves its approved command and scope first. The backend takes an argv and a host-owned policy. Dispatch and the journal retain responsibility for permission decisions and recording tool results.

```nim
import nimagent/workspace/confinement

var policy = defaultConfinedPolicy(trustedImageDigest)
policy.mounts = @[ConfinedMount(source: frozenSource, target: "/src")]
policy.workdir = "/src"
policy.environment = @["HOME=/tmp"]
policy.receiptDir = existingReceiptDirectory
let run = runConfined(policy, ["nim", "check", "--nimcache:/tmp/cache", "/src/example.nim"])
```

Use a local Docker Engine on Linux with private cgroup v2 namespaces, CPU, memory, swap and pids controllers, its default seccomp filter, and a trusted toolchain image already present by digest. The qualified image is `nimlang/nim@sha256:e35e49da9bb8a5d4562f9c4f8afc1945c9cdeb525b2a9b3e76431d0556ac0c8f`. An image must supply a trusted POSIX shell, GNU timeout and env, grep and id. The SDK invokes the fixed local Docker socket and disables pulls. It uses the existing bounded subprocess primitive for all control-plane commands.

The backend creates a fresh non-root container with private PID and IPC namespaces, an immutable root, dropped capabilities, no-new-privileges and disabled image healthchecks and logging. Home, package caches and build products may be placed on the executable, size-limited tmpfs at /tmp. The image, kernel-provided mounts and Docker's private configuration files are visible. Additional host paths require explicit bind mounts, read-only by default. Nested submounts are excluded. Source directories are inventoried up to 50,000 entries and must contain regular files and directories. The host must control the sources and their ancestors against concurrent replacement for the complete command lifetime. In particular supply a frozen workspace when untrusted workers could change the filesystem concurrently. Treat files returned through writable grants as untrusted. A separate volume quota is needed when the application requires a total persistent-write byte limit.

The candidate receives only the trusted image PATH and the environment entries specified explicitly by the host. Host environment values and file descriptors are not forwarded to the container. Network is disabled by default. Setting `network=true` requests a Docker bridge with its normal egress permissions. The trusted image checks applied memory, zero swap, CPU bandwidth and pids limits, filtered seccomp, zero effective capabilities, no-new-privileges and network interfaces before entering candidate argv. A failed check stops before candidate execution.

The default wall limit is 30 seconds, memory 512 MiB, CPU 1000 millicores, pids 64, total stdout and stderr 65,536 bytes. The controller bounds its Docker operations separately. The host deadline or capture exhaustion terminates the container and descendants. If the controller itself dies, the in-container timeout bounds the remaining activity; it may take up to three additional seconds. The operation ID is written and synced before create when the host supplies a private existing directory for receipts. After interruption, quiesce the previous controller, read the operation ID from its intent file, and call `reconcileConfined(id)`. This removes the matching operation by its unique ownership label. Repeating reconciliation is safe. A confirmed cleanup releases container resources; it cannot undo a write already made through an explicit grant. A missing result after an intent requires reconciliation of those external effects by the host. Only operation status and cleanup metadata are stored in these receipts.

Results expose the sequence of requested, available, applied, failed or unsupported statuses. Available means the pinned local image was found and declared no additional writable volumes. Applied means candidate execution passed the mandatory startup checks. The candidate status is accepted only after the observed attached exit agrees with the container state. Exit 125, 126, or 127 can be legitimate candidate outcomes. Timeout, excessive output, OOM, unavailable transport and unconfirmed cleanup have an unknown exit code. Read the flags alongside the status. Linux and Docker are the only backend qualified here. A trusted daemon, host, kernel, image and approved mount set are assumed.

## CLI and qualification

Build the adapter with `nim c --path:src -o:nimagent-confine src/nimagent/cli/confinecli.nim`, or import `nimagent/cli/confinecli` in an installed consumer and call `mainConfine(commandLineParams())`. The executable accepts `nimagent-confine POLICY.json -- COMMAND ARG ...`, with candidate stdin from the pipe. Policy JSON uses the Nim fields above plus `network`, `cpuMillis`, `pids`, `timeoutMs`, `memoryBytes` and `maxOutputBytes`. A mount includes a boolean `writable`. Unknown policy fields are rejected. A successful protocol exchange returns code 0 and a JSON result. The candidate's exit code appears inside that result, or null when unknown. `outputB64` and `stderrB64` retain arbitrary bytes. `output` and `stderr` are null for invalid UTF-8. The host can clean up its operation with `nimagent-confine --reconcile ID`.

Run `python3 tests/confined_process_acceptance.py /absolute/path/to/nimagent-confine` on the qualified Docker host. Its synthetic fixtures cover permitted and denied files, environment isolation, passing stdin, actual network refusal, reserved candidate exit codes, deadline, capture overflow, descendant cleanup, policy rejection, lost controller and idempotent reconciliation. It uses only disposable test mounts and locally available images.
