## Presentation-only helpers for both terminal surfaces.
import std/[strutils, terminal]
import ../core/[config,runtime]
import ../memory/session
import ../utils/provider_send_registry
import ../runtime/journal
import ../messages
import ../controls/declarations
import ./[tool_preview, terminal_style]
import "../interface/tui_port"

type TuiOptions* = object
  theme*: VisualTheme
  port*: TuiPort
  navigate*: proc(line: string): bool {.closure.}
  enabled*:bool
  color*:bool = true
  compact*: bool

proc tuiColor*(options:TuiOptions):bool =
  options.port == nil and options.enabled and options.color and supportsPaint()

proc tuiLine*(options:TuiOptions,label,body:string) =
  let ink = case label
    of "NIMAGENT": inkMark
    of "!": inkWarn
    of "◆","♛","↳": inkGold
    of "·": inkOk
    of "─","│": inkQuiet
    else: inkBlue
  let color = options.tuiColor()
  let key = options.theme.paint(ink, printableOutput(label), color)
  var value = printableOutput(body)
  if label == "─": value = options.theme.paint(inkQuiet,value,color)
  elif color and label == "│":
    var parts = value.split("   ")
    for i,part in parts:
      let words = part.split("  ",1)
      if words.len == 2: parts[i] = options.theme.paint(inkBlue,words[0],true) & "  " & words[1]
    value = parts.join("   ")
  let line = key & " " & value & "\n"
  if options.port != nil: options.port.write(line)
  else: stdout.write(line)

proc tuiHeader*(options:TuiOptions,agent:Agent) =
  if not options.enabled: return
  if options.tuiColor and terminalWidth() >= 60:
    let tone = options.theme
    stdout.writeLine("")
    stdout.writeLine(tone.paint(inkGold,"    ♛    ",true) &
      tone.paint(inkMark," NIMAGENT ",true) & tone.paint(inkGold,"   " & printableOutput(agent.name),true))
    stdout.writeLine(tone.paint(inkGold,"  /\\_/\\  ",true) &
      tone.paint(inkQuiet," Session   ",true) & printableOutput(agent.session.sessionId))
    stdout.writeLine(tone.paint(inkGold," ( •.• ) ",true) &
      tone.paint(inkQuiet," Thème     ",true) & ThemeLabels[ord(tone)])
    stdout.writeLine("")
  else:
    options.tuiLine("NIMAGENT", "  " & agent.name)
    if options.compact: options.tuiLine("◆", "session " & agent.session.sessionId)
  if not options.compact:
    options.tuiLine("SESSION",agent.session.sessionId & " | model " & agent.config.model)
    options.tuiLine("MODE",$agent.executionMode)

proc tuiStatus*(options: TuiOptions, a: Agent) =
  ## Render from the active agent on every return to idle. No probes or I/O
  ## outside the terminal, no estimates of missing usage.
  if not options.compact:
    options.tuiLine("SESSION", a.session.sessionId & " | model " & a.config.model & " | " & $a.executionMode)
    return
  let mode = case a.executionMode
    of emDirect: "direct"
    of emPlanAndExecute: "plan"
    of emReAct: "react"
    of emStructured: "structured"
    of emStream: "stream"
  var fields: seq[string]
  let role = a.activeRoleId
  if role.len > 0: fields.add(role)
  if a.config.model.len > 0: fields.add(a.config.model)
  fields.add(mode)
  fields.add($a.detailLevel)
  if a.config.maxProviderSends > 0:
    fields.add("inférences " & $a.session.providerSends.reservedCount & "/" & $a.config.maxProviderSends)
  if a.totalUsage.hasCounter(ucTotal):
    fields.add($a.totalUsage.totalTokens & " tokens")
  let pending = a.journal.unresolvedActions.len
  if pending > 0: options.tuiLine("!", $pending & " action(s) à vérifier avant de poursuivre")
  let width = if options.tuiColor: max(20, min(100, terminalWidth())) else: 78
  var line = ""
  for part in fields:
    if line.len > 0 and line.len + part.len + 7 >= width:
      options.tuiLine("─", line)
      line = ""
    if line.len > 0: line.add("  ·  ")
    line.add(part)
  options.tuiLine("─", line)

proc tuiPrompt*(options:TuiOptions):string =
  if options.compact and options.tuiColor(): "> "
  else: "User: "

proc tuiClear*(options:TuiOptions) =
  if options.port != nil:
    options.port.clear()
    return
  if options.tuiColor(): stdout.write("\e[2J\e[H")
  else: stdout.writeLine("[display cleared; session unchanged]")
  stdout.flushFile()

proc operatorName*(item:ControlDeclaration):string =
  if item.interactiveName.len>0: item.interactiveName else: item.id

proc matchOperatorControl*(items:openArray[ControlDeclaration],input:string):int =
  result = -1
  var best = -1
  for i,item in items:
    let name=item.operatorName()
    if name.len>0 and (input==name or input.startsWith(name & " ")) and name.len>best:
      result=i
      best=name.len
    if item.interactiveName.startsWith("git ") and item.id.len>best and
        (input==item.id or input.startsWith(item.id & " ")):
      result=i
      best=item.id.len

proc operatorArgument*(item:ControlDeclaration,input:string):string =
  let name=if item.interactiveName.startsWith("git ") and
      (input==item.id or input.startsWith(item.id & " ")): item.id
    else: item.operatorName()
  if input.len>=name.len: input[name.len..<input.len].strip
  else: ""

proc paletteMatches*(items:openArray[ControlDeclaration],prefix:string):seq[string] =
  for item in items:
    let name=item.operatorName()
    if name.startsWith(prefix):
      var usage="/" & name
      if item.parameter.len>0 and item.promptForValue.len==0:
        usage.add(" " & (if item.choices.len>0: item.choices.join("|") else: "<" & item.parameter & ">"))
      result.add(usage & "  " & item.description)


proc paletteDescriptors*(items:openArray[ControlDescriptor],prefix:string):seq[string] =
  for item in items:
    if item.name.startsWith(prefix):
      var usage="/" & item.name
      if item.parameter.len>0 and not item.prompted:
        usage.add(" " & (if item.choices.len>0: item.choices.join("|") else: "<" & item.parameter & ">"))
      if item.description.len>0: usage.add("  " & item.description)
      result.add(usage)
