# Compose a NimAgent executable

> **Language.** This is the English translation. The French text in [`agent_composition.fr.md`](agent_composition.fr.md) is the reference if the two diverge.

**Compiling the program** determines its imports, its Nim profile, and the available adapters. **Instantiating an agent** chooses among those capabilities and creates or injects its resources. **Configuring a running instance** requires a control exposed by its constructor. Compiling two providers makes their code available. Switching from one to the other also requires an authorized selection and respect for the provider’s locks.

| Developer need | Public API |
|---|---|
| Provide an existing registry, journal, hooks, or session | `newAgent` accepts these objects. Use `offline = true, executionMode = emDirect` for a provider-free direct path. |
| Build with typed options | `buildAgent(name, AgentOptions(...))` requires a provider or offline mode and by default checks the tools’ declared permissions. It uses the same internal assembly. |
| Add an optional capability | Import its module and apply its contract to the instance, for example `attachRoles`, `attachContributor`, or `attachProjectGuidance`. |
| Expose a setting | Declare its channels and bounds with `hostSetting` or `declareControl`. An embedded host can call `invokeControl`. The optional import of `cli/agentcli` gives access to `runCliMain`. |
| Host several agents | Instantiate each agent with its tools, storage, and policy. Explicitly inject a shared resource to share it. |

## From a tool’s contract to project context

A tool can publish in `Tool.pathInputs` the names of its path arguments, whether they are absolute or relative, and the requirement to review guidance before the effect. Workspace tools declare these fields at the point where their schema is built. A host that has chosen its tools can wire their declarations as follows:

```nim
import nimagent/context/project_guidance
import nimagent/workspace/project_policy

agent.attachProjectGuidance(root, defaultProjectFilePolicy(),
  ProjectGuidance(names: @["CATALOG.md"], targets: agent.tools.guidanceTargets()))
```

`guidanceTargets()` produces a sorted snapshot of the tools actually registered. It checks that the declared fields are strings in the schema and that fields conditioning an effect are required. A read can move the point of attention. A file move declares its source and destination. The existing context module checks revision and the full presence of applicable guidance before the effect. The host chooses the directory, document names, and admission rules. It can filter the list or supply manual `GuidanceTarget` values, including for its own tools. Install the tools before this wiring and keep their definitions for the lifetime of the attachment. Native tools and their annotations fall under the trust contract with the host.

Slate chooses only offline mode. Metronome exposes a duration tool and a bounded preference through the shared CLI. Atlas composes role, presentation preference, and revisioned documentary input. The researcher program keeps its selection by line count and its corpus read control. Records uses the workspace for a catalog file. Office hosts two agents in a single process.

To display tool replies in a terminal, the `afterToolCall` callback can call `writeToolPreview(stderr, name, reply)` from [`nimagent/cli/tool_preview`](../src/nimagent/cli/tool_preview.nim). It bounds the preview to 4,096 bytes before escaping control characters. The full reply remains available in the tool result.

### Budgets and resource ownership

`maxSteps = 0` removes the ReAct step ceiling. `maxProviderPosts = 0` and `maxProviderSends = 0` add no ceiling. A durable limit already engaged or a parent registry supplied explicitly continues to apply. `maxContextTokens = 0` requests automatic technical sizing. None of these constructions asks for currency or a tariff. Office overlaps two runs on an event loop with two adapters and a shared parent registry. That scenario does not qualify sharing a session, a journal, or a mutable adapter across threads.

### Feasibility of a construction assistant

The recipe selector enumerates the public type `FileOperation` directly and emits the chosen values as JSON. The Records program reads those parameters at construction time and applies `ScopePolicy` then ordinary validations. Construction configuration comes from the host. The selector can be removed, its values can be supplied by hand, and the binary imports none of its code. It generates neither a tool nor Nim source. This proof covers the choice of file operations.

Tool types and schemas describe parameters. Control declarations describe their channels, choices, and dependencies. The manifest inspects an already-built instance. An assistant that also covered construction before compilation would need each module’s imports and profile prerequisites, the order of certain attachments, and the callbacks the host must supply. For example, the eligibility policy for an extensible root is a Nim procedure provided by the application. An interface can select an existing attachment when the constructor offers it. Any extension of these metadata should be declared in the owning module. No additional general catalog is needed for this recipe.

To reproduce the consumers from an isolated Nimble install with Nim 2.4.0, run `bash scripts/qa/explicit_consumers.sh`. To verify terminal controls and session resume from the installed package, run `bash scripts/qa/local_controls.sh`.
