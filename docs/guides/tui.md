# Interactive terminal (development main)

[Compose local GUI and TUI tabs and widgets](panels.md)

[Remote control and telemetry](../architecture/remote-composition.md) · [Guide en français](remote.fr.md)

[Manuel en français](composition.fr.md) · [Standalone example programs](../../examples/agents/)

## Operate a remote agent

The fleet terminal runs in the operator’s companion. It works even when the agent omits `tui()`. Build and configure the [workshop](remote.fr.md) first. Use one of these commands on the operator’s machine.

```bash
./build/workshop.console --tui examples/remote/fleet.json
./build/workshop.console --tui http://127.0.0.1:49152
```

The first starts the console in terminal mode. The second attaches to an existing local Web console. Substitute its port, then enter its ephemeral console token at the hidden prompt. Release the agent in the Web UI before taking control. Only the companion talks to the remote network routes.

Choose an agent by number. **A** shows its inventory, **L** selects a link, **G** opens the granted controls and **F** returns to the fleet. **R** starts a conversation, **T** runs a confirmed series and **V** shows recent telemetry when available. With a configured relay, use **+** then **A** to create a named profile and **I** to choose inference. **P** then **M** edits terminal defaults. **P** then **S** saves them and **P** then **R** restores them separately from Web preferences. **Q** quits the terminal. An attached session leaves the Web console running.

## Give an agent a terminal

Compile with `-d:withCli` to expose both declarations through `import nimagent`. Explicitly importing `"nimagent/interface/terminal"` also works. The SDK opens the interface only when the host calls `start()`.

```nim
import nimagent

let agent = newAgent(model = ollama(), modules = [
  memory(), lifecycle(), planning(), tui(), cli()
])
quit(agent.start())
```

* `tui()` alone never consumes process arguments. It opens an inline terminal that preserves scrollback, shows a compact status at each prompt and provides Tab completion on compatible POSIX consoles. Use `tui(compact = false)` for the classic presentation. `NO_COLOR` and dumb terminals use plain text.
* `cli()` alone runs argument commands or prints help with no arguments. A combined program opens the terminal with no arguments or `--interactive`, and handles commands such as `--level expert --steps 4 --settings` without an interactive prompt.
* With neither declaration, use the embedded run API. `-d:nimagentProfile=ollama -d:withComposition` selects one adapter and opts the specialized profile into the high-level roles and modules. Keep `-d:withCli` only for programs that need the terminal declarations.

`/menu` opens a numbered editor. **Fournisseur et modèle** lists host-authorized pairs or compiled adapters. For an adapter, enter the exact model ID. `/models` shows the current choice. Use `/provider ollama llama3.2` to select both, or `/model llama3.2` to keep the provider. These controls work without a remote console. Locks and disabled settings apply per interface.

`/settings` displays live values and `/activity` shows recent journal metadata. `/level simple` shows role, strategy and step choices. `detailed` includes memory, document recall and tool switches. `expert` includes repeated reads and session budgets. Levels control presentation only. `/help` still describes all authorized commands. Changes are applied between turns through the same validated declarations as CLI flags. A tool paused with `/tool-reviewer false` is withheld from the model and refused by dispatch. Restoring it cannot override any other restriction.

The underlying `runTui(agent)` and durable `CliSessionHost` paths share the CLI session, module declarations, tool dispatch, provider, journal and storage. Existing explicit adapters remain available.

Control declarations owned by attached modules supply IDs, interactive names, typed arguments, choices, dependencies and handlers to CLI and TUI. Host policy remains authoritative. Durable `/load` and `/resume` require a session host; `/save` requires durable session controls. `/add-dir`, `/git`, `/skill`, `/ask`, `/effort`, `/compact`, `/verbose` depend on the corresponding module and policy. Existing core model/config/security/goal/plan controls remain gated by the host. The palette uses longest declared command name, not a second list of installed tools.

## Keyboard navigation and appearance

Use `/theme dune` (blue-gray, sand and gold), `/theme indigo` (lilac and cyan) or `/theme papier` (dark ink for light terminals). `/theme` shows the current choice. Set `NIMAGENT_THEME` before starting to choose the default. The terminal emulator owns its background. The embedded terminal follows the native window. A host declaration named `theme` or `palette` takes precedence over that shortcut.

When the interface exposes the settings menu, try `/palette` or `/palette level`. On a color terminal at least 60 columns wide and 9 rows tall, type to filter names and IDs, use **↑ ↓** or **Tab** to move, **Ctrl+U** to clear the filter, **Enter** to open and **Esc** to go back. Type a value or its number, then press **Enter** to apply. An empty value cancels the edit. The list is rebuilt from current permissions at the selected level. Secret controls are omitted.

The embedded, narrow and plain-text variants use the numbered editor. Type a word and press **Enter** to filter, `*` to reset or `0` to exit. `/menu` always uses this editor. `/` and `/commands prefix` list commands. Open the fleet terminal’s **Thème** row or press **D** at the agent’s home screen to style only the operator terminal.

## Intervention during a run

On POSIX, explicit `ControlPolicy(terminalInterrupt:true,...)` enables `/interrupt TEXT` during an interruptible ordinary turn. Legacy automatic mode can also enable it. One prioritized user intervention requests cancellation on the current terminal-owned token, waits for the actual future to return, then enters the same agent/session before queued ordinary turns. The new user message asks the agent to address the intervention and continue only if consistent with it and current authority. Unresolved actions or host cancellation hold the intervention; do not reconcile or replay implicitly. A storage error aborts rather than auto-continuing. A request to stop is not proof of process teardown. Existing approval input handoff and FIFO ordinary messages remain. Ctrl-C remains cooperative; blocking native callbacks cannot be preempted by this event-loop adapter.

## Scope and sensitive input

The compact interface is an inline editor. It keeps the terminal history on screen and does not provide a full-screen dashboard. Secret entry, web research and external operator links require separate declared modules. Never type secrets into ordinary conversation, queued messages or argv. The UI displays tool receipts and provisional streamed output. Provider private reasoning stays private.

A pending intervention is local to this live terminal (not a durable goal checkpoint). If it is held because an action is indeterminate, the terminal refuses ordinary inference, permits host-authorized controls, and does not change session until it is resolved or explicitly discarded via `/discard-intervention`. Discarding an update does not reconcile an action. Closing the terminal discards any unsubmitted input. The approval handoff does not accept a last-moment intervention as an approval response.

## Module independence and native completion

A capability module supplies `ControlDeclaration` independently of any interface. `moduleCatalog(module)` exposes inert metadata without installing the module; `controlCatalog(agent, channel)` projects the actual installed, channel-authorized declarations. An assembled module can have no enabled interface channels. CLI/TUI no longer implicitly import or install session controls: explicitly assemble `sessionModule()` for /ask, /effort, /verbose, /compact and related controls. Core runtime config/goal operations remain policy-gated. On POSIX capable terminals, the existing Nim linenoise editor now completes installed command names and declared argument choices with Tab, uses multiline display, and does not add input to history. Runtime effort choices come from the selected provider, not a hardcoded list. Dumb terminals and Windows keep their previous line input behavior. This is an idle-input editor, not full-screen UI or concurrent draft editing; secret/approval entry remains separate. The line editor owns the process-global linenoise callback only for the synchronous read and resets it on exit.

## Conversational goal intervention and Windows console input

For an interruptible TUI `/goal advance ID`, the existing goal runner opts into `GoalAdvanceOptions(pauseOnCancellation:true)`. A safely drained cancelled conversational goal becomes suspended with operator_intervention_required, not permanently cancelled. Only trusted host `supplyGoalIntervention` can add the update and release that state; it preserves the objective, permissions and journal. The TUI persists the update and advances the same goal once, before ordinary queued turns. The result includes the answer when present. If an effect needs review, a journal action is indeterminate, the host token is cancelled, or the goal cannot safely pause, the intervention remains held and no automatic restart occurs. A plain Ctrl-C pause can be supplied information using `/goal inform ID TEXT`, then explicitly advanced. Procedure-bound goals still require their existing host checkpoint/reconciliation policy; no automatic procedure restart or amendment. Default goal cancellation semantics are unchanged.

Windows real console input is polled with bounded PeekConsoleInputW/ReadConsoleInputW, UTF-16 to UTF-8 conversion, complete-line admission, and partial input discard at approval handoff. Ctrl-C/Break uses a scoped native console control handler. No concurrent reader, no change to console mode, no background reader thread, no redirected-input promise. Active-run editing is minimal and does not echo draft characters; idle editing remains the existing Windows terminal path. Console qualification runs on a dedicated console if available, otherwise reports NOT QUALIFIED; POSIX PTY tests cover the goal intervention end-to-end. Blocking callbacks still cannot be preempted by event-loop polling. Dedicated secret input uses its own terminal handoff.

The host-authorized `goal inform ID TEXT` operation also uses the existing goal command dispatcher and appears in its core metadata; it never installs a terminal on a headless agent. The TUI rechecks goal and channel authority before accepting a queued intervention.
