# Control a compiled agent

> **Language.** This is the English translation. The French text in [`compiled_control.fr.md`](compiled_control.fr.md) is the reference if the two diverge.


The binary calls `runCliMain` on the agent it just built. Its session, tools, and callbacks remain those of the host. Explicitly importing `nimagent/cli/agentcli` or the `-d:nimagentProfile=cli` profile provides the terminal adapter. An embedded host may import only `nimagent`.

```nim
import nimagent
import nimagent/cli/agentcli

let first = newOllamaProvider(model = "small", lockProvider = true)
let second = first.copyWithModel("large")
let policy = ControlPolicy(
  modes: {cmArguments, cmInteractive, cmEmbedded},
  features: {cfgModel},
  selections: @[LLMProvider(first), second])
let agent = newAgent(first, config = AgentConfig(
  workspaceRoot: "/srv/agent/work", control: some(policy)))
when isMainModule:
  quit(waitFor agent.runCliMain())
```

The host must provide a server and models that are actually available to run this example. A fixed-identity binary uses `ControlPolicy(modes: {cmArguments, cmInteractive})`. An exclusively embedded binary chooses `modes: {cmEmbedded}`. An empty declaration closes all control channels. The ordinary `runResult` call remains available to the application.

| Host decision | Behavior |
| --- | --- |
| Import, profile, and Nim definitions | `when` guards select the adapters and modules exposed by the facade. Host code chooses specialized imports. |
| Provider and model | `selections` enumerates the adapters prepared by the host. `cfgModel` allows model selection on the active connection. With `cfgProvider` and `cfgModel`, another provider from the list can be selected. Adapter and session locks also apply. In the ordinary `applicationConfig()` profile without an explicit list, local selection is open to compiled adapters and model IDs; `allowCompiledProviderSelection` defaults to false for low-level policies and never overrides a declared list. Remote control requires explicit host selections. |
| Ordinary settings | `features` authorizes categories between runs. The optional callback `acceptsValue(field, value)` restricts workspace, global or per-tool security, execution, vision, and heartbeat values. Security settings remain subject to the mandate. |
| Keys, endpoint, tools, hooks, effect permissions, instructions, skills, context, and memory | Attachments supplied by the host. Even with a terminal, a host under an explicit policy must supply its own confirmation callback to authorize a tool that requires one. Control receives no command to inject a key, replace the connection, or register a tool. Tools attached to a mandate keep their own roots and permissions. |
| Budgets, storage, and journal | The constructor provides storage, session identity, ceilings, and sinks. A reopen reloads durable reservations. The new host rebuilds the required policy, adapters, strategies, and callbacks. |
| Goals | Goal lifecycle commands also require `allowGoals: true` under an explicit policy. |

The entry point shows the agent’s help with `--help`. A positional prompt or `--prompt` starts a run. `-i` opens the interactive terminal. `--stream` presents provisional fragments on stderr. In one-shot mode, stdout receives the run result, while stderr carries its status, diagnostics, and tool actions. Use `cliExitCode` or `runCliMain` to distinguish codes 0 (completed), 1 (failed), 2 (partial), 3 (blocked), 4 (suspended), and 64 (configuration refused). The typed API and the journal remain queryable by the host.

Embedded control uses `agent.applyRuntimeConfig`, `setModel`, or `setProvider`. At startup and in interactive mode, the CLI submits changes to the same validation. Configuration requires a free and reconciled session. The agent’s workspace can be shared with its tools via `newWorkspaceTools(agent.workspace)`. A CLI change to the workspace is local to that agent.

**Migration.** Without an explicit policy, historical channels remain available to hosts that call them. The historical `allowedRuntimeConfigs` setting allows by default only provider/model selections. Older calls using `respectLocks = false` must now explicitly authorize their settings. The parameter is kept for source compatibility. In the old API, `lockProvider` fixes the adapter family, `lockModel` fixes the model/endpoint identity. Under an explicit policy, credentials and endpoints belong to the host’s connections. Control governs the surface exposed by the binary. Host Nim code keeps access to its own objects.

[Programming agent](workspace_migration.md) · [Composed documentary agent](../examples/example_corpus_inquiry.nim) · [Two qualified control binaries](../tests/consumers/sdk_cli/controlled.nim)

## Common durable entry point

`runCliMain(name, provider, config, host)` receives an explicit control policy and a `CliSessionHost`. Help uses the in-memory constructor declaration. It works outside a project, without opening storage, calling the factory, sending a request, or reserving a POST. The agent factory intervenes only to execute a command, after opening the chosen session. The constructor must attach the same provider and the same control declaration to it. Restored locks may still restrict choices. The historical overload `agent.runCliMain()` remains available to hosts that already manage their lifecycle.

```nim
let cfg = AgentConfig(control: some(ControlPolicy(modes: {cmArguments})))
let host = CliSessionHost(directory: privateStateDir,
  build: proc(s: Session): Agent =
    newAgent("assistant", provider, config=cfg, storage=s.storage, session=s))
quit(waitFor runCliMain("assistant", provider, cfg, host))
```

With this constructor, `assistant --help` offers the prompt, the session, and its history. The interactive channel and model mutation are absent. `--session=ID` creates, `--resume=ID` requires an existing state, and `--resume=ID --history` exports entries and events as JSONL. The host may supply `openSession` to verify a workspace identity before consultation or execution. It must protect its storage directory. This local export contains message contents and tool arguments.

Outside the terminal, `nimagent/runtime/session_history` exposes the same `sessionHistory(session, journal)` iterator. The projected response keeps the artifact reference. New response entries carry the durable run and action identifiers. For older entries, the export uses artifact metadata or a unique match in the session between call and tool. An ambiguous association is marked `unresolved`. The entries themselves remain queryable. [Full documentary executable](../tests/consumers/sdk_cli/researcher.nim)

## Executable roles

The constructor imports `nimagent/roles/profiles` to attach one or more `RoleProfile`. A profile may be a compiled constant or a value chosen at launch. In both cases, fixed instructions are defined by the host. The channel policy and the role rights must both authorize the change.

```nim
let cfg = AgentConfig(control: some(ControlPolicy(
  modes: {cmEmbedded, cmInteractive, cmArguments},
  roles: RoleControls(inspect: true, selectable: @["read", "review"],
    editableFields: @["style"], maxUserBytes: 256, persist: true))))
let agent = newAgent("assistant", provider, config=cfg, systemPrompt="Respectez la confidentialité.")
agent.attachRoles([
  RoleProfile(id: "read", instructions: "Localisez les passages pertinents."),
  RoleProfile(id: "review", instructions: "Vérifiez les citations.",
              fields: @[RoleField(name: "style")])], "read")
discard agent.controlRole("select", "review")
discard agent.controlRole("edit", "style", "Réponse courte")
```

`--role=review` chooses a role for the run. Role selection and other configuration mutations are submitted separately. In interactive mode, `/role show` displays the identifier and revision, `/role list` the granted choices, and `/role select ID` selects. `/role edit style` reads the value at the next prompt. The value may be visible on the terminal. Help exposes the declared controls. For a fixed role, omit role rights. A host authorizing `allowCustom` and at least one editable field may also offer `/role create custom`. That role has only the preferences supplied by the user.

Changes happen between runs on a reconciled session. They keep the same agent identity, the same provider, the same tools, and the same reservation registry. Persistent mode uses the private session storage. On reopen, the application reattaches its profiles and callbacks. The SDK validates the constructor declaration and the restored fields before use. An incompatible declaration refuses restoration. With `persist: false`, each construction starts again from its initial choice. Manifests keep the identifier and fingerprint of the instructions used. [Fixed-role example](../examples/example_compiled_role.nim) · [Program with selectable roles](../tests/consumers/sdk_cli/researcher.nim)

## Declaring a control

The constructor places its declarations in `ControlPolicy.commands`. The effective channels are the intersection of those of the declaration and of the policy. `nimagent/controls/declarations` works with an embedded application. Importing `nimagent/cli/agentcli` adds the terminal projection. No tool is registered by a declaration.

```nim
import std/options
import nimagent
import nimagent/controls/declarations

type Detail = enum bref, complet
let modes = {cmEmbedded, cmArguments}
let detail = hostSetting("detail", "Détail du rapport", bref, modes, modes, persistent=true)
let identite = declareQuery("identity", "Nom de l'agent", modes, proc(a: Agent): string = a.name)
let cfg = AgentConfig(control:some(ControlPolicy(modes:modes,
  commands:detail.declarations() & @[identite])))
let agent = newAgent("inventaire", offline=true, config=cfg)
doAssert (waitFor agent.invokeControl("detail","complet")) == "complet"
doAssert detail.value(agent) == complet
# Dans un binaire terminal, importer nimagent/cli/agentcli et appeler runCliMain(agent).
```

The same `Detail` declaration produces the `bref|complet` choices, their conversion, refusal of an out-of-domain value, and routing of `--detail=complet`. The generated getter is `--show-detail`. Adding `cmInteractive` to the policy and the declaration also produces `/detail complet`. Generic specialization on the Nim type avoids a string list and two distinct parsers. Ordinary procedures remain available to attach modules.

| Constructor choice | Result |
| --- | --- |
| Exclude an import with `when` | The corresponding adapter may be absent from the compilation. The `example_compiled_role` example compiles with or without a terminal. |
| Declare a read only | The identity or initial value is queryable. The modification command is absent. |
| `hostSetting[T]` with write channels | Value local to the agent, `accepts` bound, and optional persistence in its session. A persisted value that has become inadmissible is refused on read. |
| `declareControl[T]`, `declareCommand`, `declareQuery` | The constructor provides the operation. The SDK controls the channel and the type. A mutation requires a free and reconciled session. Declared reads may serve diagnostics. |
| `toolControl` | The constructor designates a registered tool. Arguments are validated by dispatch. Confirmations, refusals, and indeterminate actions remain effective. |

The contract accepts `string`, `int`, `bool`, enumerations, and `JsonNode`. A declaration may request a `permitted` condition, required control identifiers, or a composed interactive name. Reserved identifiers, duplicates, ambiguous command paths, and missing dependencies are refused at construction. Validation predicates must be pure. Ordinary controls are invoked alone, optionally with a durable session selection. Historical model, role, and provider startup options keep their syntax and locks.

To add an effect, use the tool dispatch or the SDK primitive that holds its lock. A callback supplied by the host retains responsibility for its own asynchronous effects. Declaring a control creates neither a distributed transaction nor system authority.

Local commands, the extensible perimeter, and context measures are detailed in the [local modules contract](local_agent_modules.md).


## Interactive terminal

Explicit import `nimagent/cli/tui` provides `runTui`, with the same declarations, host policy and durable session host. See [TUI guide](guides/tui.md). The inline terminal supports a module-driven palette and prioritized cooperative interruption; this is not a separate runtime.
