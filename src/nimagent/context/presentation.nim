## Optional host presentation settings, resolved inside the normal decision context.
import std/[json, jsonutils, options, strutils]
import ../core/runtime
from ../core/execution import getEffectiveToolsSchema, presentationOwner
from ../core/features import NimAgentWithSkills
import ../memory/session
import ../utils/digest

type
  PromptChange* = object
    replacement*: Option[string]
    before*, after*: string
    omit*: bool
  PromptEntry = object
    owner, id: string
    change: PromptChange
  PresentationOptions* = object
    tools*, skills*: Option[seq[string]] ## some(@[]) exposes none.
    excludedModules*: seq[string]
    entries: seq[PromptEntry]
  HostPresentation = ref object of PresentationBinding
    settings: PresentationOptions

proc presentationOptions*(agent: Agent): PresentationOptions =
  if agent.presentation of HostPresentation: HostPresentation(agent.presentation).settings
  else: PresentationOptions()

proc setPrompt*(options: var PresentationOptions, owner, id: string, change: PromptChange) =
  ## module.instruction, tool.<name>, skill.<name>, or adaptation.instruction.
  if id notin ["module.instruction","adaptation.instruction"] and
      not id.startsWith("tool.") and not id.startsWith("skill."):
    raise newException(ValueError,"Unsupported prompt slot")
  for item in options.entries.mitems:
    if item.owner == owner and item.id == id:
      item.change = change
      return
  options.entries.add(PromptEntry(owner: owner,id: id,change: change))

proc render(change: PromptChange, original: string): string =
  if change.omit: return ""
  for part in [change.before,change.replacement.get(original),change.after]:
    if part.len > 0:
      if result.len > 0: result.add("\n")
      result.add(part)

proc configurePresentation*(agent: Agent, options: PresentationOptions) =
  agent.requireModuleIdle()
  let digest = sha256Hex($toJson(options))
  let previous = agent.session.getFact("_nimagent.presentation")
  if agent.presentation == nil and previous.len > 0 and digest != previous:
    raise newException(ValueError,"Reattach the saved presentation or reset it explicitly")
  let binding = HostPresentation(settings: options)
  var callbacks: PresentationCallbacks
  callbacks.allows = proc(owner,name:string):bool =
    owner notin options.excludedModules and (options.tools.isNone or name in options.tools.get)
  callbacks.skillSelected = proc(name:string):bool =
    "skills" notin options.excludedModules and (options.skills.isSome and name in options.skills.get)
  callbacks.fragment = proc(owner,id,content:string):string =
    if owner in options.excludedModules: return ""
    for e in options.entries:
      if e.owner == owner and e.id == id: return e.change.render(content)
    content
  # Keep module registration separate from a host override of its prompt.
  proc active(owner: string, names, skillNames: seq[string]): bool =
    if owner in options.excludedModules: return false
    if owner == "host": return true
    if owner == "adaptation": return agent.behavior != nil
    if owner == "skills" and skillNames.len > 0: return true
    for name in names:
      if agent.presentationOwner(name) == owner: return true

  proc selectedInstructions(names, skillNames: seq[string]): string =
    for e in options.entries:
      if e.id == "module.instruction" and active(e.owner, names, skillNames):
        let part = e.change.render("")
        if part.len > 0:
          if result.len > 0: result.add("\n")
          result.add(part)
  callbacks.selectedInstructions = selectedInstructions
  callbacks.instructions = proc(): string =
    var names, skillNames: seq[string]
    let schema = agent.getEffectiveToolsSchema()
    if schema != nil:
      for spec in schema: names.add(spec{"function","name"}.getStr)
    when NimAgentWithSkills:
      if agent.skills != nil:
        for sk in agent.skills.skills:
          if agent.presentation.skillSelected(sk.name) and
              agent.presentation.fragment("skills","skill." & sk.name,sk.content).len > 0:
            skillNames.add(sk.name)
    selectedInstructions(names, skillNames)
  callbacks.manifest = proc(names,skillNames:seq[string]):JsonNode =
    result = newJArray()
    for e in options.entries:
      let visible = if e.id.startsWith("tool."):
                      let tool = e.id[5..^1]
                      tool in names and agent.presentationOwner(tool) == e.owner
                    elif e.id.startsWith("skill."): e.owner == "skills" and e.id[6..^1] in skillNames
                    else: active(e.owner, names, skillNames)
      let status = if not visible or e.change.omit: "omitted"
                   elif e.change.replacement.isSome: "replaced"
                   else: "supplemented"
      let bytes = if status == "omitted": 0 else: e.change.render("").len
      result.add(%*{"owner":e.owner,"fragment":e.id,"status":status,"source":"host",
        "hostBytes":bytes,"estimatedHostTokens":(bytes+3) div 4})
  agent.attachPresentation(binding,callbacks,digest)

proc resetPresentation*(agent:Agent) =
  agent.attachPresentation(nil)

proc customizePrompt*(agent:Agent, owner,id:string, change:PromptChange) =
  var options = agent.presentationOptions()
  options.setPrompt(owner,id,change)
  agent.configurePresentation(options)

proc exposeTools*(agent:Agent, names:seq[string]) =
  var options = agent.presentationOptions()
  options.tools = some(names)
  agent.configurePresentation(options)

proc exposeSkills*(agent:Agent, names:seq[string]) =
  var options = agent.presentationOptions()
  options.skills = some(names)
  agent.configurePresentation(options)
