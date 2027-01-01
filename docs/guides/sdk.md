# NimAgent SDK user manual

[Compose local GUI and TUI tabs and widgets](panels.md)

[Local window, terminal, usage and prices (FR)](gui.fr.md)

[Remote control and telemetry](../architecture/remote-composition.md) · [Guide en français](remote.fr.md)

[Choose modules and change settings between requests](tui.md) · [French operator manual](composition.fr.md) · [Standalone examples](../../examples/agents/)

[Français](sdk.fr.md) · [Parameter reference](agent_construction.md) · [API map](../reference/api.md)

Use the **development revision containing this page**. The `v0.5.1` tag predates these examples. Each path uses the same `Agent` and typed results.

| Goal | Start with | What you choose |
|---|---|---|
| Compose directly | `newAgent(model = …, modules = […])` | Capabilities, limits and optional interfaces |
| Get a reply | `newAgent(provider, tools = [])` | Provider and initial tools |
| Compose capabilities | `applicationConfig(modules = …)` | Controls, access and budgets |
| Assemble explicitly | `buildAgent(name, AgentOptions(...))` | Permissions, session, storage, hooks and extensions |

## 1. Run without a model

Install Nim 2.4.0 or later, Nimble, Git and a native C compiler. From the repository root, run these standalone examples. They print `Hello`, `42` and `42` in order.

```bash
git rev-parse HEAD
nim c -r --path:src -d:nimagentProfile=offline examples/start/first_run.nim
nim c -r --path:src -d:nimagentProfile=offline examples/start/first_tool.nim
nim c -r --path:src -d:nimagentProfile=offline examples/start/checked_tool.nim
```

For an external project, run `nimble -y install` at this revision, copy a program into your project and omit `--path:src`. [Isolated installation and commit pinning](../getting_started.md).

[first_run.nim](../../examples/start/first_run.nim) exercises the runtime with a predefined reply. No model or credentials are required.

<!-- sdk-start-first_run -->
```nim
## Compile and run without a model, API key or network request.
import nimagent
import nimagent/testing

let model = newScriptedProvider([assistantMsg("Hello")])
let agent = newAgent(model, tools = [])
let reply = agent.runSync("Say hello.")
doAssert reply.status == rsCompleted
doAssert reply.text == "Hello" and model.calls == 1
echo reply.text
```

Import `nimagent/testing` explicitly. Use one scripted provider per sequential scenario with synthetic data. `calls` counts generation attempts. Exhaustion produces `rsFailed` with `RunCodeProviderError` via `runSync`. `toolReplies` returns the tool contents in the latest request, including any tool history. **Registered tools really execute**, even when provider replies are simulated.

To switch to local inference, start Ollama, run `ollama pull llama3.2` and compile [the chat example](../../examples/example_basic_chat.nim) with `nim c -r --path:src examples/example_basic_chat.nim` in the standard profile. For HTTPS, choose a provider, configure credentials in the host and compile with `-d:ssl`. [Provider setup](../provider_setup.md).

## 2. Test an individual tool

[first_tool.nim](../../examples/start/first_tool.nim) defines a pure function. `llmTool` generates `addTool()`. The dispatcher checks policy and returns an action receipt.

<!-- sdk-start-first_tool -->
```nim
import nimagent

llmTool("Add two integers", defaultSafePermissions()):
  proc add(a, b: int): int = a + b

let agent = newAgent(offline = true, tools = [addTool()])
let call = ToolCall(id: "sum", name: "add", arguments: """{"a":20,"b":22}""")
let receipt = waitFor agent.dispatchToolCall(call, "Add", agent.journal.newRunId())
doAssert receipt.state == asCompleted and receipt.rawOutput == "42"
echo receipt.rawOutput
```

`offline = true` omits the primary provider. `-d:nimagentProfile=offline` excludes built-in network providers. Neither isolates host functions from the operating system. Only use `defaultSafePermissions()` for genuinely safe, pure tools. [Permission and confirmation guide](../tools.md).

## 3. Choose authority and limits

- `newAgent()` uses Ollama by default in standard builds. `applicationConfig()` supplies its application defaults, with local argument controls enabled, interactive mode and tracing disabled, and the execution journal retained.
- `baseConfig()` starts with tracing enabled, no automatic tools and no explicit control policy. To disable local arguments use `applicationConfig(interfaceEnabled = false)`.
- With `tools` omitted or `nil`, the application profile registers `workspaceList`, `workspaceRead`, `workspaceSearch` and `workspaceWrite` when both workspace and built-in tools are compiled. Requesting `workspaceTools = true` on that path raises `ValueError` if unavailable. An explicit list or registry replaces automatic tools. Modules can still add tools.
- Set `maxSteps` per run, `maxProviderSends` per session for inferences and `maxProviderPosts` per session for HTTP POSTs. One inference can involve multiple POSTs.

This standard-profile example requires an existing project directory you authorize for reading.

```nim
import nimagent

let cfg = applicationConfig(interfaceEnabled = false, workspaceTools = false,
  modules = [projectSearchModule("./mon-projet")])
let reader = newAgent(offline = true, config = cfg)
doAssert reader.tools.hasTool("searchDiscovery")
doAssert not reader.tools.hasTool("workspaceWrite")
```

Narrow discovery and reading with `admit`. Grant Git edits separately with `projectEditModule("./mon-projet", modifiableFiles = @["src/main.nim"])`. The edit list must be nonempty. Set `readablePrefixes` and `readableFiles` deliberately as the edit grant defaults to reading under `"."`. Declare commands separately. Combining modules combines their independent grants. A role such as `roleConfig(role = coder)` selects instructions and settings. The host grants authority. [Git tools](../work_tools.md) · [Named providers](agent_construction.md).

## 4. Assemble an explicit agent

[checked_tool.nim](../../examples/start/checked_tool.nim) scripts two model replies and verifies the actual result delivered to the second request.

<!-- sdk-start-checked_tool -->
```nim
import nimagent
import nimagent/testing
import nimagent/runtime/inspection

llmTool("Add two integers", defaultSafePermissions()):
  proc add(a, b: int): int = a + b

let model = newScriptedProvider([
  assistantMsg("", @[ToolCall(id: "sum", name: "add", arguments: """{"a":20,"b":22}""")]),
  assistantMsg("Done")])
var cfg = applicationConfig(interfaceEnabled = false, workspaceTools = false)
cfg.maxSteps = 3
let agent = buildAgent("calculator", AgentOptions(provider: model, config: cfg,
  tools: @[addTool()], storage: newMemoryStorageBackend()))
doAssert agent.constructionManifest()["tools"].len == 1
let reply = agent.runSync("Add 20 and 22.")
doAssert reply.status == rsCompleted
doAssert model.calls == 2 and model.toolReplies == @["42"]
echo model.toolReplies[0]
```

You can replace the construction with `newAgent(model, config = cfg, tools = [addTool()])` or pass `tools = newToolRegistry([addTool()])`. `constructionManifest()` shows the selected tools and controls. Runtime admission still applies on every call.

Before moving to `buildAgent`, check three things.

1. Choose a direct provider, a configured selection or `offline = true`. `newAgent` ignores a direct provider in offline mode. `buildAgent` rejects that combination.
2. Keep names unique. The convenience list keeps the last duplicate. Strict assembly rejects duplicates.
3. Declare permissions explicitly. `buildAgent` requires them by default, creates its registry from `AgentOptions.tools` and checks session, memory and storage consistency. To resume after restart, use durable storage and preserve the original session ID. Memory storage lasts for the process.

## 5. Interpret the result

Use `runSync` outside an event loop or `await agent.runResult(...)` in asynchronous code. Both return `RunResult`. The legacy `run`, `chat`, `execute` and `runStream` calls return text.

Check `status`, `code`, `message` and `runId`. `rsPartial` signals truncation. Investigate `rsBlocked`, `rsSuspended` or `rsFailed` before retrying. With a response schema, consume `finalObject.text` only when `status == rsCompleted` and `finalObject.status in {fosValidated, fosNormalized}`. A completed run can carry `fosRefused`. Check the action receipt and independently verify external effects before replaying an uncertain operation.

[Runtime contract](../contracts/runtime.md) · [Executable cases](../../tests/test_sdk_paths.nim)

## 6. Migrate incrementally

| Supported spelling | Recommended spelling | Direct import |
|---|---|---|
| `buildConfig` | `applicationConfig` | `nimagent/core/config` |
| `defaultConfig` | `baseConfig` | `nimagent/core/config` |
| `workspaceModule` | `projectSearchModule` | `nimagent/workspace/modules` |
| `workModule` | `projectEditModule` | `nimagent/workspace/modules` |

All four are available through `import nimagent` in standard builds. `nimagent/recipes` remains a supported import. Keep serialized tool names, CLI options and session data unchanged. Legacy role-specific constructors still require `nimagent/compat/constructors`.

`-d:noRag` keeps `newAgent(skills = ...)`. `-d:noSkills` keeps `newAgent(vectorMemory = ...)`. `-d:nimagentMinimal` excludes both. Prefer named arguments. If a stripped build must fail without automatic tools, set `workspaceTools = true` explicitly and omit `tools`.

Reproduce the checks with `nimble sdk_capabilities_acceptance` and `nim c -r -d:ssl --path:src tests/test_sdk_paths.nim`. [Profiles](../reference/platforms.md) · [Source examples](../../examples/start/).
