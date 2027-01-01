# Versions, build profiles and platform support

Reviewed development baseline: [`c8d8b77f`](https://github.com/ThomasValbret/NimAgentLibrary/commit/c8d8b77fdd780eebfc0602bf0c2736f2fc9257ba) after #144. Package version remains **0.5.1**, tagged release [`6d840e98`](https://github.com/ThomasValbret/NimAgentLibrary/commit/6d840e9838d1bd319f025e2a3ec00f06f9390648). Do not confuse package version with source revision.

## Compile profiles

| Profile | Built-in provider selection |
|---|---|
| standard | Six built-in adapters, optional façade features according to flags |
| offline | No built-in network providers |
| openai, anthropic, gemini, ollama, lmstudio, llamacpp | Named adapter |
| cli | Standard adapter set plus CLI |

Use `-d:nimagentProfile=<name>`; `-d:ssl` for HTTPS. Flags such as `nimagentMinimal`, `noRag`, `noSkills`, `noWorkspace`, `withCli` affect compile-time composition; see [features.nim](../../src/nimagent/core/features.nim). Offline means adapter/profile selection, not OS-level network isolation. The unsupported Chronos combination is rejected explicitly. Native C toolchain and system dependencies vary by module.

In the current development SDK, `newAgent` and `AgentOptions` expose `skills` and `vectorMemory` independently. `noRag` keeps skills and `noSkills` keeps vector memory in standard builds. `nimagentMinimal` excludes both. With neither an explicit list nor a registry, application defaults enable workspace tools only when both `NimAgentWithWorkspace` and `NimAgentWithBuiltinTools` are true. [Migration guide](../guides/sdk.md).

## Platform matrix (development main)

| Surface | Linux | Windows | macOS |
|---|---|---|---|
| Offline façade/portable subset | CI compile + selected tests | CI compile + selected tests | CI compile + selected tests |
| Provider protocols and installed consumers | Linux acceptance suites; real models separately | Adapter/profile dependent, not full parity | Adapter/profile dependent |
| Project file/edit and Git tools | Native Linux qualification paths | Selected portable contracts; not full workspace-tool parity | Not full workspace-tool parity |
| Generic native process runner | POSIX runner | Win32 runner, real pipe/argv/limits/descendant tests | POSIX paths where supported, not full shell backend |
| Candidate verification/publication | Native Git tests | Real native Git, snapshots, lock and recovery tests | POSIX compatibility subject to applicable tests |
| Landlock, Bubblewrap, native namespace, cgroup | Opt-in, Linux-only; live namespace tests require host provisioning | Unsupported | Unsupported |
| AppContainer/LPAC/Windows lease | Unsupported | Opt-in; real confined profile tests require provisioning | Unsupported |
| Network qualification | Native Linux canaries in provisioned profiles | Real ordinary network controls; AppContainer/LPAC and remote qualification require provisioning | No common confinement backend |
| Strict adversarial campaign | Provisioned host required | Provisioned host required | Not supported |

Source: [platform capabilities](../../src/nimagent/utils/platform.nim), [CI workflow](../../.github/workflows/ci.yml), [qualification](../qa/README.md). This is a coverage map, not a claim that every OS-specific scenario ran on the latest commit. Native suites, provisioned hosts and real-provider campaigns are distinct.

## Stability

Pre-1.0 SDK. Pin a commit and toolchain, test installed consumers and review the changelog/contract migration before upgrades. No blanket ABI or schema compatibility guarantee. No universal sandbox, complete broker isolation or full cross-platform parity is asserted.
