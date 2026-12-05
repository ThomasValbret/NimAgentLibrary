# Interactive terminal (development main)

Import `nimagent/cli/tui` explicitly. `runTui(agent)` and the durable overload using `CliSessionHost` use the existing CLI session, module declarations, tool dispatch, provider, journal and storage. No second agent runtime. The first increment is inline and scrollback-preserving (not a full-screen editor): status header, color on capable terminals, command palette via `/` or `/commands PREFIX`, display-only `/clear`, provisional streams, tool receipts and paginated output. `NO_COLOR` and dumb terminals use plain text. Ordinary CLI remains compatible.

```nim
import nimagent
import nimagent/cli/tui
let agent = newAgent()
waitFor agent.runTui()
```

Control declarations owned by attached modules supply IDs, interactive names, typed arguments, choices, dependencies and handlers to CLI and TUI. Host policy remains authoritative. Durable `/load` and `/resume` require a session host; `/save` requires durable session controls. `/add-dir`, `/git`, `/skill`, `/ask`, `/effort`, `/compact`, `/verbose` depend on the corresponding module and policy. Existing core model/config/security/goal/plan controls remain gated by the host. The palette uses longest declared command name, not a second list of installed tools.

## Intervention during a run

On POSIX, explicit `ControlPolicy(terminalInterrupt:true,...)` enables `/interrupt TEXT` during an interruptible ordinary turn. Legacy automatic mode can also enable it. One prioritized user intervention requests cancellation on the current terminal-owned token, waits for the actual future to return, then enters the same agent/session before queued ordinary turns. The new user message asks the agent to address the intervention and continue only if consistent with it and current authority. Unresolved actions or host cancellation hold the intervention; do not reconcile or replay implicitly. A storage error aborts rather than auto-continuing. A request to stop is not proof of process teardown. Existing approval input handoff and FIFO ordinary messages remain. Ctrl-C remains cooperative; blocking native callbacks cannot be preempted by this event-loop adapter. Windows active input polling is not implemented in this increment.

## Not yet implemented

Full-screen editable composer and live suggestions, secret entry/vault and safe brokered secret references, research control and bounded multi-round evidence investigation, optional bubble-profile switching, browser-based bidirectional control/trace transport. These require explicit modules, security contracts and actual tests, not decorative commands. Never type secrets into ordinary conversation, queued messages or argv. No provider private reasoning is exposed.

A pending intervention is local to this live terminal (not a durable goal checkpoint). If it is held because an action is indeterminate, the terminal refuses ordinary inference, permits host-authorized controls, and does not change session until it is resolved or explicitly discarded via `/discard-intervention`. Discarding an update does not reconcile an action. Closing the terminal discards any unsubmitted input. The approval handoff does not accept a last-moment intervention as an approval response.

## Module independence and native completion

A capability module supplies `ControlDeclaration` independently of any interface. `moduleCatalog(module)` exposes inert metadata without installing the module; `controlCatalog(agent, channel)` projects the actual installed, channel-authorized declarations. An assembled module can have no enabled interface channels. CLI/TUI no longer implicitly import or install session controls: explicitly assemble `sessionModule()` for /ask, /effort, /verbose, /compact and related controls. Core runtime config/goal operations remain policy-gated. On POSIX capable terminals, the existing Nim linenoise editor now completes installed command names and declared argument choices with Tab, uses multiline display, and does not add input to history. Runtime effort choices come from the selected provider, not a hardcoded list. Dumb terminals and Windows keep their previous line input behavior. This is an idle-input editor, not full-screen UI or concurrent draft editing; secret/approval entry remains separate. The line editor owns the process-global linenoise callback only for the synchronous read and resets it on exit.
