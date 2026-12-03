## Single compile-time platform decision point for the SDK.
## Import this module and test derived capabilities; do not scatter
## `defined(linux|posix|windows|osx|js)` elsewhere under `src/`.
##
## Platform constants are fixed at compile time. Capability constants document
## which host features the SDK exposes on that platform; absence means the
## existing runtime error path (transport_unavailable, unsupported_platform,
## …), never a silently stripped compile of the module.

import ../core/features

const
  ## Host claims a POSIX API surface (Linux, macOS, *BSD, …).
  NimAgentPlatformPosix* = defined(posix)
  ## Host is Linux (including WSL when the compiler targets linux).
  NimAgentPlatformLinux* = defined(linux)
  ## Host is Microsoft Windows.
  NimAgentPlatformWindows* = defined(windows)
  ## Host is Apple macOS (`macosx` or legacy `osx` define).
  NimAgentPlatformMacOS* = defined(macosx) or defined(osx)
  ## Compilation target is JavaScript.
  NimAgentPlatformJs* = defined(js)
  ## CPU architecture is AArch64 / ARM64.
  NimAgentPlatformArm64* = defined(arm64)

  ## Bounded HTTP/HTTPS fetch transport (libcurl path) is wired on Linux when network is enabled.
  NimAgentCapWebTransport* = NimAgentPlatformLinux and not NimAgentNoNetwork
  ## Interactive local sudo authentication gate for terminal hosts.
  NimAgentCapSudoAuth* = NimAgentPlatformLinux
  ## Docker-backed confined argv runner for host-approved commands.
  NimAgentCapConfinedRunner* = NimAgentPlatformLinux
  ## MCP stdio child-process transport.
  NimAgentCapMcpStdio* = NimAgentPlatformPosix
  ## Documentary worker host (spawn, cancel, confirmed stop).
  NimAgentCapDocworkers* = NimAgentPlatformPosix
  ## Process-group liveness helpers used by sandbox and workers.
  NimAgentCapProcessGroups* = NimAgentPlatformPosix
  ## Durable file/directory permission tightening (0600/0700) for SDK-owned stores.
  NimAgentCapFilePerms* = NimAgentPlatformPosix
  ## Durable scheduler leases (POSIX O_EXCL bail files). Absent on non-POSIX
  ## (e.g. Windows): the scheduler module still compiles, but acquire/release/
  ## define/run refuse via `requireSchedulerLeases` — no silent emulation.
  NimAgentCapSchedulerLeases* = NimAgentPlatformPosix
