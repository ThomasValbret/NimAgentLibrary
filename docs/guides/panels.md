# Compose a local GUI and TUI

[Français](panels.fr.md) · [Runnable example](../../examples/agents/panels.nim) · [Standard window](gui.fr.md) · [Standard terminal](tui.md)

## Try both renderers offline

Use Nim 2.4 or newer and a C compiler from the repository root. The window needs GTK 3 and a display on Linux. Windows uses Win32. This example includes both renderers because you choose between them at launch.

```sh
nim c --path:src -d:nimagentProfile=offline -d:release --opt:size -o:panels examples/agents/panels.nim
./panels
./panels --tui
```

On Windows run `.\panels.exe` or `.\panels.exe --tui`. Each launch creates an independent in-memory session. The example uses 40 scripted replies with simulated counters. It needs no API key or network connection.

![The Mission tab with a meter, two buttons and an editable setting on Linux](../assets/panels.png)

1. In **Mission**, click **Mode expert** or enter `/do 1` in the TUI. Check that the level becomes `expert`.
2. Select **Conversation** by clicking its title or typing `/tab 2`. Send “Hello”. Expect “Réponse locale 1”.
3. Open **Terminal** with `/tab 3`. Type `/settings`. The two messages and level belong to the same agent.
4. Click **Télémétrie** or type `/tab 4` in the standalone TUI. The first call used 42 input and 14 output tokens, 56 in total. The simulated model has no known price.
5. Click **Autres →** to reach **Réglages** in the window or use `/tab 8` in the TUI. Change a limit and inspect the new value. The host ceiling still applies.

## Choose a starting point

**Use the standard interface.** Keep `gui()` or `tui()`. Choose a theme with `gui(theme = indigo)` or `tui(theme = papier)`. The standard window retains its [session, key and skills folder options](gui.fr.md).

**Choose the tabs yourself.** A standalone window needs two imports. The first tab opens at startup. This offline declaration has no model, so the message entry field stays hidden.

```nim
import nimagent
import "nimagent/interface/gui"

let surface = gui(
  theme = dune,
  tabs = [
    conversation(),
    terminal(),
    telemetry(),
    context(),
    traces(),
    providers(),
    settings()
  ]
)
let a = newAgent(offline = true, modules = [memory(), lifecycle(10), surface])
a.start()
```

To send messages, replace `offline = true` with `model = yourProvider`. For a terminal-only build, replace the GUI import with `import "nimagent/interface/terminal"` and `gui(` with `tui(`. Both renderers take the same tab constructors. The themes are `dune`, `indigo` and `papier`. An existing session preference takes precedence over the initial theme.

| Tab | What it provides |
|---|---|
| `conversation()` | Recent visible messages and a prompt when a model is present. Messages go through `runResult`. |
| `terminal()` | The full TUI with commands, secure input, queue and interruptions. It waits for complete responses by default. Use `terminal(stream = true)` for a streaming model. |
| `telemetry()` | Counters, cost estimates and model changes. `pricePath = ""` uses only bundled prices. This local tab starts no server. |
| `context()` | The context breakdown with inclusion and omission reasons. |
| `traces()` | Metadata, five events per page. `traces(full = true)` displays details only when allowed by the recording level. Anonymous mode hides traces. |
| `providers()` | Current provider and permitted selections. Provider and model locks and the declared catalogue still govern changes. |
| `settings()` | Public settings available at the current detail level. Set `level = dlDetailed` on `gui` or `tui` to change the initial level. |

Each tab accepts `title = "…"`. Use short, unique titles. A layout can have one terminal and one price source. The terminal owns its entire input area. If the agent declares a separate `tui(...)` module, the window’s `terminal()` tab uses that module. Keep `tui()` or include `terminal()` in the TUI layout for full command access.

## Compose a custom view

Replace the `surface` declaration above with the following code. Widgets appear in declaration order. The window groups interactive controls in its action area.

```nim
let budget = widget("Suivi", [
  meter("Messages", proc(a: Agent): int = a.session.entries.len, maximum = 20),
  widget("Niveau", proc(a: Agent): string = $a.detailLevel)
])
let mission = tab("Mission", widgets = [
  text("Vérifiez les limites avant un nouveau tour."),
  budget,
  button("Mode expert", "level", "expert"),
  settingEditor("steps")
], icon = iconFolder)
let surface = gui(theme = indigo, tabs = [
  mission, conversation().withWidgets([budget]), traces()
])
```

- `text` displays a constant instruction. `widget(title, read)` computes public text when the view is drawn. `widget(title, children)` groups several widgets for reuse.
- `meter` draws a gauge. Its maximum only affects display. Put operational limits in a module such as `lifecycle(10)`.
- `button(title, id, value)` invokes a declared control with a fixed argument. `settingEditor("steps")` shows a selector or input tied to the live setting. `settingEditor()` follows all visible public settings.
- `withWidgets` returns an extended copy. You can reuse definitions across agents. Choose an icon from `iconChat`, `iconChart`, `iconContext`, `iconTrace`, `iconTools`, `iconFolder` and `iconTerminal`.

Readers are trusted Nim code. Keep them free of side effects and return only public information. Output escaping handles terminal controls. It cannot recognize secrets deliberately returned by your callback. Ordinary buttons exclude secure inputs and controls requiring dedicated prompts. No widget grants tools, network access or permissions.

## Operate the layout

| Window | Composed TUI |
|---|---|
| Click a tab. With more than seven tabs, **Autres →** cycles through groups of six. | `/tab 2` or `/tab Mission`, `/next`, `/prev` |
| Click a button or select a setting and click **Appliquer**. | `/do N` selects the numbered action. For an editor, enter a value or press Enter to cancel. |
| **Actualiser**, **Précédent**, **Suivant** | `/refresh`, `/back`, `/forward` |
| Pick a theme in the header. | `/theme dune`, `/theme indigo` or `/theme papier` |
| In the embedded terminal, click another tab or type `/quit` to leave the terminal. | `/tab N` works inside the Terminal tab. `/quit` closes the standalone TUI. |

The TUI reserves its navigation commands for the interface. Use **Terminal** for other commands. Views inspect session data without replaying tools. Controls are checked again at dispatch. Failed actions are never automatically retried.

## Verify the linked components

An explicit list references the selected implementations. For a small binary, leave unwanted constructors out of the compiled program. A runtime `if` can require both branches. A Nim `when` chooses at compile time.

```nim
when defined(desk):
  import "nimagent/interface/gui"
  let surface = gui(tabs = [context(), traces()], settings = false)
else:
  import "nimagent/interface/terminal"
  let surface = tui(tabs = [context(), traces()], settings = false)
```

Add `import nimagent` and the same `newAgent` call as above. Compile with `-d:desk` for the window. Omitting `settings()` removes its view. Using `settings = false` also fixes provider selection and disables the settings supplied by that channel. Detail levels control visibility. Host permissions remain authoritative.

On Linux with `nm`, run `python3 tests/panel_isolation.py`. It checks which entry points are present and absent across seven unstripped release binaries, then runs a turn in a pseudo-terminal. The shared runtime and selected renderer’s common primitives remain linked. For session tests, run `nim c -r --path:src -d:ssl tests/test_progressive_composition.nim`.
