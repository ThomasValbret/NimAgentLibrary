## Presentation-only helpers for both terminal surfaces.
import std/[strutils, terminal, os]
import ../core/[config,runtime]
import ../memory/session
import ../controls/declarations
import ./tool_preview

type TuiOptions* = object
  enabled*:bool
  color*:bool = true

proc tuiColor*(options:TuiOptions):bool =
  options.enabled and options.color and stdout.isatty() and
    getEnv("TERM") notin ["","dumb"] and not existsEnv("NO_COLOR")

proc tuiLine*(options:TuiOptions,label,body:string) =
  if options.tuiColor(): stdout.write("\e[1;36m" & label & "\e[0m ")
  else: stdout.write(label & " ")
  writeCommandOutput(stdout,body)
  stdout.writeLine("")

proc tuiHeader*(options:TuiOptions,agent:Agent) =
  if not options.enabled: return
  options.tuiLine("NIMAGENT",agent.name)
  options.tuiLine("SESSION",agent.session.sessionId & " | model " & agent.config.model)
  options.tuiLine("MODE",$agent.executionMode)

proc tuiPrompt*(options:TuiOptions):string =
  if options.tuiColor(): "\e[1;36mUser: \e[0m"
  else: "User: "

proc tuiClear*(options:TuiOptions) =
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
