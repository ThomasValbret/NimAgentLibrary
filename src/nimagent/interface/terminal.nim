## Public local interface module. Explicit import, no -d:withCli required.
## Runtime control policy determines allowed channels; importing never starts a UI.
import ../cli/[agentcli, tui]
export agentcli, tui

import ../composition
import ./tui_port
import ../core/[config, runtime]
import ../utils/async_compat
import std/[os, strutils]
from std/terminal import isatty
import ../agent
import ../cli/[terminal_style, tui_completion]
import ../controls/declarations
import ./panels
export panels

proc tui*(settings = true, level = dlSimple, color = true, stream = true, compact = true,
          theme = visualTheme()): ControlModule =
  ## A terminal-only agent never consumes program arguments.
  localInterface(settings, level, terminal =
    proc(a: Agent, progressive, autoRun: bool): Future[void] =
      if a.localPreference(ThemePreference).len == 0: a.setLocalPreference(ThemePreference, $theme)
      a.chatLoop(stream or progressive, autoRun, tui = TuiOptions(enabled: true, color: color, compact: compact)),
    embedded = proc(a: Agent, port: TuiPort): Future[void] =
      if a.localPreference(ThemePreference).len == 0: a.setLocalPreference(ThemePreference, $theme)
      a.chatLoop(stream, tui = TuiOptions(enabled: true, color: false, compact: compact, port: port)))

proc cli*(settings = true, level = dlSimple): ControlModule =
  ## An empty command line opens the declared TUI or prints CLI help.
  localInterface(settings, level, arguments =
    proc(a: Agent, terminal: LocalTerminal): int =
      var args = commandLineParams()
      if terminal == nil and args.len == 0: args = @["--help"]
      waitFor a.runCliEntry(args, terminal))

proc runTabs(layout: PanelLayout, a: Agent, port: TuiPort, color, progressive,
             autoRun: bool): Future[void] {.async.} =
  if port == nil and not stdin.isatty():
    raise newException(IOError, "Interactive panels require a terminal")
  let s = layout.openPanels(a, cmInteractive)
  let opened = await a.beginSession()
  defer:
    if opened: discard await a.endSession()
  let colors = port == nil and color and supportsPaint()
  var note: string
  var delta = 0
  var navigation: seq[ControlDescriptor]
  var destinations: seq[string]
  for i in 1..layout.tabs.len: destinations.add($i)
  navigation.add(ControlDescriptor(name: "tab", parameter: "n", choices: destinations))
  for name in ["next", "prev", "refresh", "back", "forward", "quit"]:
    navigation.add(ControlDescriptor(name: name))
  navigation.add(ControlDescriptor(name: "theme", parameter: "name", choices: @ThemeNames))
  proc emit(body: string) =
    if port != nil: port.write(body & "\n")
    else: stdout.writeLine(body)
  proc navigate(line: string): bool =
    if line == "/next": s.index = (s.index + 1) mod layout.tabs.len
    elif line == "/prev": s.index = (s.index + layout.tabs.high) mod layout.tabs.len
    elif line == "/tab" or line.startsWith("/tab "):
      let target = line[4..^1].strip()
      for i, item in layout.tabs:
        if target == $(i+1) or cmpIgnoreCase(target, item.title) == 0:
          s.index = i
          return true
      note = "Choisissez un onglet avec /tab et son numéro."
    else: return false
    return true
  while true:
    let item = s.current
    let theme = visualTheme(a.localPreference(ThemePreference))
    var names: seq[string]
    for i, t in layout.tabs:
      let caption = $(i+1) & " " & t.title
      names.add(theme.paint(if i == s.index: inkMark else: inkBlue,
        if i == s.index: "◆ " & caption else: caption, colors))
    if port != nil:
      if port.clear != nil: port.clear()
    elif colors: stdout.write("\e[2J\e[H")
    emit(names.join("   "))
    emit(theme.paint(inkQuiet, "/tab N   /prev   /next   /theme   /quit", colors))
    if note.len > 0:
      emit(panelText(note))
      note = ""
    if item.enter != nil:
      var changed = false
      proc switch(line: string): bool =
        s.tick()
        changed = navigate(line)
        changed
      await item.enter(a, port, switch, progressive, autoRun, color)
      if not changed: break
      continue
    var view: PanelFrame
    try: view = s.frame(delta)
    except CatchableError: emit("Affichage indisponible.")
    delta = 0
    emit(view.body)
    var catalog = navigation
    var actions: seq[string]
    for i, action in view.actions:
      actions.add($(i+1))
      emit(theme.paint(inkGold, "/do " & $(i+1), colors) & "   " & panelText(action.label))
    if actions.len > 0: catalog.add(ControlDescriptor(name: "do", parameter: "n", choices: actions))
    if view.last > 0: emit("/back   /forward")
    let prompt = if item.sendMessage != nil and a.provider != nil: "Message > " else: "Onglet > "
    var input: string
    if port != nil:
      let line = await port.read(prompt, proc(prefix: string): seq[string] = completeOperator(catalog, prefix))
      if not line.ok: break
      input = line.value
    elif supportsTuiCompletion():
      if not readTuiLine(prompt, catalog, input): break
    else:
      stdout.write(prompt)
      stdout.flushFile()
      if not stdin.readLine(input): break
    let line = input.strip()
    if line in ["/quit", "/exit"]: break
    if navigate(line) or line in ["", "/refresh"]: continue
    s.tick()
    if line == "/back": delta = -1
    elif line == "/forward": delta = 1
    elif line == "/theme" or line.startsWith("/theme "):
      let value = line[6..^1].strip().toLowerAscii()
      if value in ThemeNames: a.setLocalPreference(ThemePreference, value)
      else: note = "/theme " & ThemeNames.join(" | ")
    elif line.startsWith("/do "):
      let i = actions.find(line[4..^1].strip())
      if i < 0:
        note = "Action indisponible."
        continue
      let action = view.actions[i]
      var value: string
      if action.editable:
        let hint = action.hint & "  " & action.choices.join(" | ") & "  [ " & action.initial & " ]"
        let label = panelText(hint) & " > "
        if port != nil:
          if not port.ask(label, false, value): continue
        else:
          stdout.write(label)
          stdout.flushFile()
          if not stdin.readLine(value): break
        if value.strip.len == 0: continue
      try: note = await action.invoke(value)
      except CatchableError: note = "Action refusée ou interrompue. Vérifiez le journal."
    elif line.startsWith("/") or item.sendMessage == nil or a.provider == nil:
      note = "Utilisez /tab N, /do N ou /refresh."
    else:
      try: note = await item.sendMessage(a, cmInteractive, line)
      except CatchableError: note = "Envoi interrompu. Consultez le journal avant de réessayer."

proc tui*(tabs: openArray[UiTab], theme = visualTheme(), settings = true,
          level = dlSimple, color = true): ControlModule =
  let layout = panelLayout(tabs, theme)
  localInterface(settings, level, terminal =
    proc(a: Agent, progressive, autoRun: bool): Future[void] =
      runTabs(layout, a, nil, color, progressive, autoRun),
    embedded = proc(a: Agent, port: TuiPort): Future[void] =
      runTabs(layout, a, port, false, false, false),
    attach = layout.attach)
