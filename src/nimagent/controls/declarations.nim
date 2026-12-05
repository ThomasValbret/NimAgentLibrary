## Typed host declarations. This module does not import the terminal adapter.
import std/[json, strutils]
import ../core/[config, runtime]
import ../utils/async_compat
export ControlDeclaration, ControlMode, ControlModule

const operatorChannels* = {cmInteractive, cmArguments}

type
  ModuleInstance* = object
    commands*: seq[ControlDeclaration]
    attach*: proc(agent: Agent) {.closure.}
  ModuleFactory = proc(): ModuleInstance {.closure.}
  ModuleInstaller = ref object of ControlBinding
    create: ModuleFactory

method install(binding: ModuleInstaller, agent: Agent): seq[ControlDeclaration] =
  let instance = binding.create()
  if instance.attach != nil: instance.attach(agent)
  instance.commands

proc operatorModule*(create: ModuleFactory): ControlModule =
  ## Construction only describes the module. Put session, disk and tool setup in attach.
  ## Each agent, including a reopened session, receives a fresh instance.
  if create == nil: raise newException(ValueError, "Missing module factory")
  ControlModule(commands: create().commands, binding: ModuleInstaller(create: create))

type
  CommandBinding = ref object of ControlBinding
    inspection: bool
    parse: proc(input: string) {.closure.}
    apply: proc(agent: Agent, input: string, channel: ControlMode): Future[string] {.closure.}
    permitted: proc(agent: Agent): bool {.closure.}
    suggestions: proc(agent: Agent): seq[string] {.closure.}

proc decode[T](raw: string): T =
  when T is enum:
    for value in T:
      if $value == raw: return value
    raise newException(ValueError, "Unknown choice")
  elif T is bool:
    case raw
    of "true": return true
    of "false": return false
    else: raise newException(ValueError, "Expected true or false")
  elif T is int: return parseInt(raw)
  elif T is JsonNode: return parseJson(raw)
  elif T is string: return raw
  else: {.error: "Supported control arguments are string, bool, int, enum and JsonNode".}

proc declareControl*[T](id, description: string, channels: set[ControlMode],
    handler: proc(agent: Agent, value: T, channel: ControlMode): Future[string] {.closure.},
    accepts: proc(value: T): bool {.closure.} = nil,
    permitted: proc(agent: Agent): bool {.closure.} = nil,
    dependencies: seq[string] = @[], defaultArgument = "", startupSetting = false,
    suggestions: proc(agent: Agent): seq[string] {.closure.} = nil): ControlDeclaration =
  if handler == nil: raise newException(ValueError, "Missing control handler")
  proc checked(raw: string): T =
    if raw.len == 0: raise newException(ValueError, "Missing value for " & id)
    try: result = decode[T](raw)
    except JsonParsingError: raise newException(ValueError, "Expected JSON for " & id)
    if accepts != nil and not accepts(result):
      raise newException(ValueError, "Value refused for " & id)
  result = ControlDeclaration(id: id, description: description, channels: channels,
    dependencies: dependencies, parameter: $T, defaultArgument: defaultArgument, startupSetting: startupSetting)
  when T is enum:
    for value in T:
      if accepts == nil or accepts(value): result.choices.add($value)
  elif T is bool:
    for value in [true,false]:
      if accepts == nil or accepts(value): result.choices.add($value)
  if defaultArgument.len > 0: discard checked(defaultArgument)
  result.binding = CommandBinding(permitted: permitted, suggestions: suggestions,
    parse: proc(raw: string) = discard checked(raw),
    apply: proc(agent: Agent, raw: string, channel: ControlMode): Future[string] =
    handler(agent, checked(raw), channel))

proc declareCommand*(id, description: string, channels: set[ControlMode],
    handler: proc(agent: Agent, channel: ControlMode): Future[string] {.closure.}): ControlDeclaration =
  if handler == nil: raise newException(ValueError, "Missing command handler")
  ControlDeclaration(id: id, description: description, channels: channels,
    binding: CommandBinding(parse: proc(raw: string) =
    if raw.len != 0: raise newException(ValueError, "Unexpected command argument"),
    apply: proc(agent: Agent, raw: string, channel: ControlMode): Future[string] = handler(agent, channel)))

proc declareQuery*(id, description: string, channels: set[ControlMode],
    read: proc(agent: Agent): string {.closure.}): ControlDeclaration =
  if read == nil: raise newException(ValueError, "Missing query handler")
  result = declareCommand(id, description, channels, proc(agent: Agent, channel: ControlMode): Future[
      string] {.async.} =
    return read(agent))
  CommandBinding(result.binding).inspection = true

proc isQuery*(item: ControlDeclaration): bool =
  ## Host-declared inspection, allowed while a run owns the session.
  item.binding of CommandBinding and CommandBinding(item.binding).inspection

proc validateControl*(item: ControlDeclaration, raw: string) =
  if not (item.binding of CommandBinding): raise newException(ValueError, "Unbound control")
  CommandBinding(item.binding).parse(if raw.len == 0: item.defaultArgument else: raw)

proc applyAuthorized(item: ControlDeclaration, agent: Agent, raw: string, channel: ControlMode): Future[
    string] {.async.} =
  agent.requireControl(channel)
  if channel notin item.channels: raise newException(ValueError, "Control channel is disabled")
  item.validateControl(raw)
  let binding = CommandBinding(item.binding)
  if not binding.inspection: agent.requireModuleIdle()
  if binding.permitted != nil and not binding.permitted(agent):
    raise newException(ValueError, "Host refused " & item.id)
  return await binding.apply(agent, (if raw.len == 0: item.defaultArgument else: raw), channel)

include ../roles/interactive_bindings

proc controlSurface*(agent: Agent, channel: ControlMode): seq[ControlDeclaration] =
  result = agent.declaredControls(channel)
  if channel == cmInteractive and agent.allowsControl(channel):
    result.add(agent.interactiveRoleControls())


type ControlDescriptor* = object
  ## Inert public-to-host metadata; no handler, credentials or runtime binding.
  id*, name*, description*, parameter*, defaultArgument*: string
  choices*, dependencies*: seq[string]
  channels*: set[ControlMode]
  prompted*, inspection*, startupSetting*: bool

proc describeControl*(item:ControlDeclaration, agent:Agent=nil):ControlDescriptor =
  result=ControlDescriptor(id:item.id,
    name:(if item.interactiveName.len>0: item.interactiveName else: item.id),
    description:item.description,parameter:item.parameter,
    defaultArgument:item.defaultArgument,choices: @(item.choices),
    dependencies: @(item.dependencies),channels:item.channels,
    prompted:item.promptForValue.len>0,inspection:item.isQuery(),
    startupSetting:item.startupSetting)
  if agent!=nil and item.binding of CommandBinding:
    let binding=CommandBinding(item.binding)
    if binding.suggestions!=nil:
      result.choices=binding.suggestions(agent)

proc moduleCatalog*(module:ControlModule):seq[ControlDescriptor] =
  ## A module can declare its interface even with no interface present or
  ## no enabled control channels on the assembled agent. Never installs it.
  for item in module.commands: result.add(item.describeControl())

proc controlCatalog*(agent:Agent,channel:ControlMode):seq[ControlDescriptor] =
  ## Only controls exposed on the selected host-authorized channel.
  ## Handler-level checks still apply at dispatch. No implicit module install.
  for item in agent.controlSurface(channel): result.add(item.describeControl(agent))

proc invokeControl*(agent: Agent, id: string, raw = "", channel = cmEmbedded): Future[string] {.async.} =
  agent.requireControl(channel)
  for item in agent.controlSurface(channel):
    if item.id == id: return await item.applyAuthorized(agent, raw, channel)
  raise newException(ValueError, "Control unavailable: " & id)

proc invokeDefaultControl*(agent: Agent, item: ControlDeclaration, raw: string, channel: ControlMode): Future[string] =
  ## Adapters may supply defaults only for an agent without an explicit control policy.
  if agent.hasControlPolicy(): return agent.invokeControl(item.id, raw, channel)
  item.applyAuthorized(agent, raw, channel)

type HostSetting*[T] = object
  id, description: string
  initial: T
  accepts: proc(value: T): bool {.closure.}
  readModes, writeModes: set[ControlMode]
  persistent, startupSetting: bool

proc hostSetting*[T](id, description: string, initial: T, readModes: set[ControlMode],
    writeModes: set[ControlMode] = {}, persistent = false,
    accepts: proc(value: T): bool {.closure.} = nil, startupSetting = false): HostSetting[T] =
  ## Define a user preference, separate from SDK-owned provider and role settings.
  if accepts != nil and not accepts(initial): raise newException(ValueError, "Invalid setting default")
  result = HostSetting[T](id: id, description: description, initial: initial, readModes: readModes,
    writeModes: writeModes, accepts: accepts, persistent: persistent, startupSetting: startupSetting)
proc value*[T](setting: HostSetting[T], agent: Agent): T =
  if setting.writeModes == {}: return setting.initial
  let raw = if setting.persistent: agent.session.getFact("_nimagent.control." & setting.id)
            else: agent.localPreference(setting.id)
  if raw.len == 0: return setting.initial
  result = decode[T](raw)
  if setting.accepts != nil and not setting.accepts(result):
    raise newException(ValueError, "Stored setting outside current host policy")

proc declarations*[T](s: HostSetting[T]): seq[ControlDeclaration] =
  if s.readModes != {}:
    result.add(declareQuery("show-" & s.id, s.description & " (default " & $s.initial & ")", s.readModes,
      proc(a: Agent): string = $s.value(a)))
  if s.writeModes != {}:
    result.add(declareControl[T](s.id, s.description, s.writeModes,
      proc(a: Agent, v: T, ch: ControlMode): Future[string] {.async.} =
      if s.persistent: a.session.setFact("_nimagent.control." & s.id, $v)
      else: a.setLocalPreference(s.id, $v)
      return $v,
      accepts = s.accepts, startupSetting = s.startupSetting))
