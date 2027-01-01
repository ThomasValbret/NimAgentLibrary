# API reference map

[Compose local GUI and TUI tabs and widgets](../guides/panels.md)

[Composition](../../src/nimagent/composition.nim) · [Roles](../../src/nimagent/composition/roles.nim) · [Project grants](../../src/nimagent/composition/projects.nim) · [Optional terminal](../../src/nimagent/interface/terminal.nim) · [Operator manual in French](../guides/composition.fr.md)

This map links to owning source modules and contracts, not to an invented parallel API. The actual exported Nim signatures in your pinned checkout are authoritative. [Full source inventory](module-index.md) · [Profiles/platforms](platforms.md).

[SDK manual](../guides/sdk.md) · [Manuel en français](../guides/sdk.fr.md)

## Remote modules

[Agent constructors](../../src/nimagent/remote.nim) · [Transport and client](../../src/nimagent/remote/transport.nim) · [Pinned keys](../../src/nimagent/remote/crypto.nim) · [Fleet controller](../../src/nimagent/remote/controller.nim) · [Operator guide](../guides/remote.fr.md)

Use `httpControl` or `socketControl` for host-granted input, `httpTelemetry` or `socketTelemetry` for read-only telemetry. `startRemote` returns the lifecycle handle. `serveRemote` runs in the foreground. All require a network profile.

## Choose a configuration or module

| Recommended name | Compatible name | Responsibility |
|---|---|---|
| `applicationConfig` | `buildConfig` | Application defaults, controls and composed modules |
| `baseConfig` | `defaultConfig` | Base settings with tracing and no automatic tools |
| `projectSearchModule` | `workspaceModule` | Discovery and reading under a declared root |
| `projectEditModule` | `workModule` | Git work mandate with explicit editable files |

The standard façade exposes both spellings. [recipes](../../src/nimagent/recipes.nim) re-exports [workspace/modules](../../src/nimagent/workspace/modules.nim). Tool names and stored session fields are unchanged. [Build profiles](platforms.md) determine availability.

## By domain

| Domain | Entry points / types | Source |
|---|---|---|
| Construction | `Agent`, `AgentOptions`, `newAgent`, `buildAgent` | [agent](../../src/nimagent/agent.nim), [runtime](../../src/nimagent/core/runtime.nim) |
| Local testing | `newScriptedProvider`, `calls`, `toolReplies` | [nimagent/testing](../../src/nimagent/testing.nim), [scripted provider](../../src/nimagent/testing/scripted_provider.nim) |
| Construction inspection | `constructionManifest` | [nimagent/runtime/inspection](../../src/nimagent/runtime/inspection.nim) |
| Run results | `RunResult`, `RunStatus`, `runSync`, `runResult` | [run_result](../../src/nimagent/core/run_result.nim), [execution](../../src/nimagent/core/execution.nim) |
| Model adapters | `LLMProvider`, generation options, tool calls | [providers](../../src/nimagent/providers/) |
| Configuration | `AgentConfig`, profile constants, runtime controls | [config](../../src/nimagent/core/config.nim), [features](../../src/nimagent/core/features.nim), [controls](../../src/nimagent/controls/) |
| Tools | `Tool`, `ToolRegistry`, `llmTool`, `dispatchToolCall` | [registry](../../src/nimagent/tools/registry.nim), [permissions](../../src/nimagent/tools/permissions.nim), [execution](../../src/nimagent/core/execution.nim) |
| Context | Context builders, `prepareContext`, evidence and manifests | [context](../../src/nimagent/context/) |
| Retrieval | `installDiscovery`, `installRetrieval` | [discovery](../../src/nimagent/discovery.nim), [retrieval](../../src/nimagent/retrieval.nim) |
| Session/store | `Session`, `StorageBackend`, `newFileStorageBackend`, `recoverJournal` | [session](../../src/nimagent/memory/session.nim), [backend](../../src/nimagent/storage/backend.nim), [journal](../../src/nimagent/runtime/journal.nim) |
| Memory | `EditableMemory`, `openMemory`, `createMemory`, `updateMemory`, `searchMemory` | [editable](../../src/nimagent/memory/editable.nim), [memory](../../src/nimagent/memory/) |
| Goals/procedures | `GoalRecord`, `startGoal`, `advanceGoal`, `runTask` | [goal](../../src/nimagent/core/goal.nim), [procedure](../../src/nimagent/core/procedure.nim), [task_runtime](../../src/nimagent/core/task_runtime.nim) |
| Schedule | `defineSchedule`, `resumeSchedule`, `runScheduled` | [scheduler/api](../../src/nimagent/scheduler/api.nim) |
| Delegation | `newDelegator`, `startDelegation`, `awaitDelegation`, `awaitStopped` | [bounded](../../src/nimagent/delegation/bounded.nim) |
| External tools | MCP client, worker protocol | [mcp](../../src/nimagent/mcp/client.nim), [docworkers](../../src/nimagent/docworkers/) |
| Workspace | `newWorkTools`, `ShellPolicy`, `attachShell`, Git scopes | [work_tools](../../src/nimagent/tools/work_tools.nim), [shell](../../src/nimagent/tools/shell.nim), [workspace](../../src/nimagent/workspace/) |
| Confinement (main) | `ConfinementPlan`, `attachConfinedShell`, `WindowsShellOptions`, `DisposableShellOptions` | [confinement](../../src/nimagent/tools/confinement.nim), [Windows](../../src/nimagent/tools/windows_shell.nim), [Linux](../../src/nimagent/tools/disposable_shell.nim) |
| Candidate | `prepareCandidate`, `verifyCandidate`, `publishCandidate`, `recoverPublication` | [candidate](../../src/nimagent/workspace/candidate.nim) |
| Inspection | Journal, runtime hooks, artifacts, trace and replay | [runtime](../../src/nimagent/runtime/), [mission_trace](../../src/nimagent/mission_trace/) |

## Import boundaries

`import nimagent` is the standard façade. Optional modules should be imported explicitly, especially workspace mutation, discovery/retrieval, editable memory, MCP, scheduler, delegation, document workers and OS confinement. Some dependencies are transitively available; rely on the documented entry point, not accidental re-exports. The frozen `optional_tools` package is a legacy opt-in; future integrations use MCP or separate packages. [Module composition catalog (FR)](../agent_modules.fr.md).

For compatibility expectations, storage schemas and failure handling see [contracts](../contracts/README.md). Nim's documentation generator may be used for a chosen module, for example `nim doc --path:src src/nimagent/core/run_result.nim`; profile-specific/native modules can require the appropriate host and flags.
