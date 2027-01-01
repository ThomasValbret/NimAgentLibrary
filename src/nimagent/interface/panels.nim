## Declarative local panels. Components are functions, never entries in a
## global registry. A layout owns no Agent or mutable display/session state.
import std/[json, strutils, times]
import ../agent
import ../composition
import ../controls/declarations
import ../diagnostics/pricing
import ../cli/[agentcli, terminal_style, tool_preview]
import ../utils/async_compat
import ./[gui_views, tui_port]
from ./window_port import TerminalPump, pumpTerminal
export VisualTheme

const
  dune* = vtDune
  indigo* = vtIndigo
  papier* = vtPaper

type
  TabIcon* = enum
    iconChat, iconChart, iconContext, iconTrace, iconTools, iconFolder, iconTerminal
  PanelAction* = object
    label*, hint*, initial*: string
    choices*: seq[string]
    editable*: bool
    invoke*: proc(value: string): Future[string] {.closure.}
  PanelFrame* = object
    body*: string
    actions*: seq[PanelAction]
    page*, last*: int
  Widget* = object
    render: proc(a: Agent, channel: ControlMode, frame: var PanelFrame) {.closure.}
  Navigate* = proc(line: string): bool {.closure.}
  UiTab* = object
    title*: string
    icon*: TabIcon
    widgets: seq[Widget]
    sendMessage*: proc(a: Agent, channel: ControlMode, line: string): Future[string] {.closure.}
    pump*: TerminalPump
    enter*: proc(a: Agent, port: TuiPort, navigate: Navigate, progressive, autoRun, color: bool): Future[void] {.closure.}
    update: proc(a: Agent, book: var PriceBook) {.closure.}
    estimate: proc(a: Agent, book: PriceBook): string {.closure.}
  PanelLayout* = object
    tabs*: seq[UiTab]
    theme*: VisualTheme
    attach*: proc(a: Agent) {.closure.}
    tick*: proc(a: Agent, book: var PriceBook) {.closure.}
  PanelState* = ref object
    layout*: PanelLayout
    agent*: Agent
    channel*: ControlMode
    index*: int
    pages: seq[int]
    prices: PriceBook
    nextRefresh: float

proc label(value: string): string =
  result = value.strip()
  if result.len == 0 or printableOutput(result) != result or '\n' in result or '\t' in result:
    raise newException(ValueError, "Expected a printable, single-line label")

proc panelText*(value: string): string =
  ## Escape control sequences and malformed bytes before either renderer.
  const limit = 128 * 1024
  if value.len <= limit: return printableOutput(value)
  printableOutput(value[0..<limit]) & "… [affichage abrégé]"

proc addBlock(frame: var PanelFrame, body: string) =
  if body.len == 0: return
  if frame.body.len > 0: frame.body.add("\n\n")
  frame.body.add(body)

proc widget*(title: string, read: proc(a: Agent): string {.closure.}): Widget =
  ## Trusted host projection. Return public, displayable text only.
  let caption = label(title)
  if read == nil: raise newException(ValueError, "Missing widget reader")
  result.render = proc(a: Agent, ch: ControlMode, frame: var PanelFrame) =
    frame.addBlock(caption & "\n" & read(a))

proc widget*(title: string, children: openArray[Widget]): Widget =
  ## A reusable group with the same permissions as its containing tab.
  let caption = label(title)
  let items = @children
  if items.len == 0: raise newException(ValueError, "Empty widget group")
  for item in items:
    if item.render == nil: raise newException(ValueError, "Missing widget")
  result.render = proc(a: Agent, ch: ControlMode, frame: var PanelFrame) =
    frame.addBlock(caption)
    for child in items: child.render(a, ch, frame)

proc text*(content: string): Widget =
  result.render = proc(a: Agent, ch: ControlMode, frame: var PanelFrame) =
    frame.addBlock(content)

proc meter*(title: string, read: proc(a: Agent): int {.closure.}, maximum: int): Widget =
  if maximum <= 0 or read == nil: raise newException(ValueError, "Invalid meter")
  widget(title, proc(a: Agent): string =
    let n = read(a)
    let filled = int(20.0 * float(clamp(n, 0, maximum)) / float(maximum))
    repeat("━", filled) & repeat("·", 20-filled) & "  " & $n & " / " & $maximum)

proc available(a: Agent, ch: ControlMode, id: string): bool =
  for item in a.controlCatalog(ch):
    if item.id != id: continue
    if item.secureInput or item.prompted or item.id == "menu": return false
    if not item.publicSetting: return not item.startupSetting
    for row in a.settingList(ch, a.detailLevel):
      if row.id == id: return true

proc action(a: Agent, ch: ControlMode, id, caption, fixed: string, editable = false): PanelAction =
  result.label = caption
  result.editable = editable
  result.invoke = proc(raw: string): Future[string] =
    a.requireModuleIdle()
    if not a.available(ch, id): raise newException(ValueError, "Unavailable control")
    a.invokeControl(id, if editable: raw else: fixed, ch)

proc button*(title, control: string, value = ""): Widget =
  ## A fixed invocation of an existing local control, never a command string.
  let caption = label(title)
  let id = label(control)
  result.render = proc(a: Agent, ch: ControlMode, frame: var PanelFrame) =
    if a.available(ch, id): frame.actions.add(action(a, ch, id, caption, value))

proc settingEditor*(id = ""): Widget =
  ## Empty id follows all currently permitted settings, including the detail level.
  result.render = proc(a: Agent, ch: ControlMode, frame: var PanelFrame) =
    var lines: seq[string]
    for row in a.settingList(ch, a.detailLevel):
      if id.len > 0 and row.id != id: continue
      var edit = action(a, ch, row.id, row.label, "", editable = true)
      edit.initial = row.value
      edit.choices = row.choices
      edit.hint = row.hint
      frame.actions.add(edit)
      lines.add(row.label & "    ·    " & row.value)
    frame.addBlock(lines.join("\n"))

proc tab*(title: string, widgets: openArray[Widget], icon = iconFolder): UiTab =
  if widgets.len == 0: raise newException(ValueError, "Empty tab")
  for item in widgets:
    if item.render == nil: raise newException(ValueError, "Missing widget")
  UiTab(title: label(title), widgets: @widgets, icon: icon)

proc withWidgets*(page: UiTab, widgets: openArray[Widget]): UiTab =
  ## Return a copy. The terminal owns its entire screen and input stream.
  if page.enter != nil: raise newException(ValueError, "Terminal requires a dedicated tab")
  result = page
  for item in widgets:
    if item.render == nil: raise newException(ValueError, "Missing widget")
    result.widgets.add(item)

proc conversation*(title = "Conversation"): UiTab =
  result = tab(title, [Widget(render: proc(a: Agent, ch: ControlMode, frame: var PanelFrame) =
    let messages = a.session.entries
    for i in max(0, messages.len - 40)..<messages.len:
      let msg = messages[i].message
      if msg.role in {Role.User, Role.Assistant} and msg.content.len > 0:
        frame.addBlock((if msg.role == Role.User: "Vous" else: a.name) & "\n" & msg.content)
    if frame.body.len == 0:
      frame.addBlock(if a.provider == nil: "Agent hors ligne" else: "Décrivez votre objectif."))], iconChat)
  result.sendMessage = proc(a: Agent, ch: ControlMode, line: string): Future[string] {.async.} =
    a.requireControl(ch)
    a.requireModuleIdle()
    if a.provider == nil or line.strip.len == 0: raise newException(ValueError, "Missing model or message")
    let reply = await a.runResult(line)
    if reply.status != rsCompleted: return $reply.status & " · " & reply.code
    return ""

proc terminal*(title = "Terminal", stream = false, compact = true): UiTab =
  ## The complete local TUI, including secure prompts, queue and interruptions.
  result = UiTab(title: label(title), icon: iconTerminal)
  when not defined(nimagentNoGuiTerminal): result.pump = pumpTerminal
  result.enter = proc(a: Agent, port: TuiPort, navigate: Navigate, progressive, autoRun, color: bool): Future[void] =
    a.chatLoop(stream or progressive, autoRun, tui = TuiOptions(enabled: true,
      color: color and port == nil, compact: compact, port: port, navigate: navigate))

proc context*(title = "Contexte"): UiTab =
  tab(title, [Widget(render: proc(a: Agent, ch: ControlMode, frame: var PanelFrame) =
    frame.addBlock(a.contextText()))], iconContext)

proc traces*(full = false, title = "Traces"): UiTab =
  result = tab(title, [Widget(render: proc(a: Agent, ch: ControlMode, frame: var PanelFrame) =
    let data = a.tracePage(frame.page, full)
    frame.last = data.last
    frame.addBlock(data.text))], iconTrace)

proc telemetry*(title = "Télémétrie", pricePath = defaultPricePath()): UiTab =
  result = UiTab(title: label(title), icon: iconChart)
  result.estimate = proc(a: Agent, book: PriceBook): string = a.telemetryText(book)
  result.update = proc(a: Agent, book: var PriceBook) =
    let initial = book.date.len == 0
    if initial: book = bundledPrices()
    if (pricePath.len > 0 and book.refreshPrices(pricePath)) or initial:
      a.trackPrices(book)

proc settings*(title = "Réglages"): UiTab =
  tab(title, [settingEditor()], iconTools)

proc modelAction(a: Agent, ch: ControlMode, provider, model: string): PanelAction =
  result.label = if model.len > 0: provider & " · " & model else: provider
  result.editable = model.len == 0
  result.hint = "Modèle"
  if result.editable and a.provider != nil: result.initial = a.provider.resolvedModel()
  result.invoke = proc(value: string): Future[string] {.async.} =
    a.requireControl(ch)
    a.requireModuleIdle()
    let name = if model.len > 0: model else: value.strip
    if name.len == 0: raise newException(ValueError, "Expected a model")
    if model.len > 0 and provider & ":" & model notin a.controlModels():
      raise newException(ValueError, "Stale provider selection")
    if a.canConfigure(cfgProvider, ch):
      a.applyRuntimeConfig(%*{"provider":{"kind":provider, "model":name}}, ch)
    else:
      a.applyRuntimeConfig(%*{"model":name}, ch)
    return "Modèle · " & a.provider.resolvedModel()

proc providers*(title = "Fournisseurs"): UiTab =
  tab(title, [Widget(render: proc(a: Agent, ch: ControlMode, frame: var PanelFrame) =
    if a.provider == nil:
      frame.addBlock("Agent hors ligne")
      return
    frame.addBlock(a.provider.providerKind() & "\n" & a.provider.resolvedModel())
    if not (a.canConfigure(cfgProvider, ch) or a.canConfigure(cfgModel, ch)): return
    let models = a.controlModels()
    for pair in models:
      let parts = pair.split(':', maxsplit = 1)
      if parts.len == 2: frame.actions.add(modelAction(a, ch, parts[0], parts[1]))
    if models.len == 0:
      var kinds: seq[string]
      if a.canConfigure(cfgProvider, ch): kinds = a.controlProviderKinds()
      if kinds.len == 0 and a.canConfigure(cfgModel, ch): kinds.add(a.provider.providerKind())
      for kind in kinds: frame.actions.add(modelAction(a, ch, kind, "")))], iconTools)

proc panelLayout*(tabs: openArray[UiTab], theme: VisualTheme): PanelLayout =
  if tabs.len == 0: raise newException(ValueError, "Declare at least one tab")
  result.theme = theme
  var titles: seq[string]
  var terminalSeen = false
  for item in tabs:
    let name = label(item.title).toLowerAscii()
    if name in titles: raise newException(ValueError, "Duplicate tab: " & item.title)
    titles.add(name)
    if item.enter != nil:
      if terminalSeen: raise newException(ValueError, "Duplicate terminal")
      terminalSeen = true
    elif item.update != nil:
      if result.tick != nil: raise newException(ValueError, "Duplicate price source")
      result.tick = item.update
      let update = result.tick
      result.attach = proc(a: Agent) =
        var prices: PriceBook
        update(a, prices)
    elif item.widgets.len == 0:
      raise newException(ValueError, "Empty tab")
    result.tabs.add(item)

proc tick*(s: PanelState) =
  if s.layout.tick == nil or epochTime() < s.nextRefresh or
      s.agent.session.isSessionRunBusy or s.agent.journal.indeterminateActions.len > 0: return
  s.nextRefresh = epochTime() + 60
  s.layout.tick(s.agent, s.prices)

proc openPanels*(layout: PanelLayout, a: Agent, ch: ControlMode): PanelState =
  if layout.tabs.len == 0: raise newException(ValueError, "Missing layout")
  if ch notin {cmGraphical, cmInteractive}: raise newException(ValueError, "Expected a local surface")
  a.requireControl(ch)
  if a.localPreference(ThemePreference).len == 0: a.setLocalPreference(ThemePreference, $layout.theme)
  result = PanelState(layout: layout, agent: a, channel: ch)
  for item in layout.tabs: result.pages.add(-1)
  result.tick()

proc current*(s: PanelState): UiTab =
  if s.index notin 0..<s.layout.tabs.len: raise newException(ValueError, "Unknown tab")
  s.layout.tabs[s.index]

proc frame*(s: PanelState, delta = 0): PanelFrame =
  s.agent.requireControl(s.channel)
  s.tick()
  let item = s.current
  result.page = s.pages[s.index]
  if delta != 0 and result.page >= 0: result.page = max(0, result.page + delta)
  if item.estimate != nil: result.addBlock(item.estimate(s.agent, s.prices))
  for w in item.widgets: w.render(s.agent, s.channel, result)
  result.body = panelText(result.body)
  s.pages[s.index] = result.page
