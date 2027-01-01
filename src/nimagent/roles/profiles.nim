## Optional host-provided roles. Changes use the existing session and control channels.
import std/[json, strutils, tables, options]
import ../core/[config, runtime]
import ../context/[store_contract, task_assembler]
import ../memory/session
import ../controls/declarations

export RoleControls, controlRole

type
  RoleField* = object
    name*, value*: string
  RoleProfile* = object
    id*, instructions*: string
    fields*: seq[RoleField] ## User preferences. Fixed instructions have no setter.

proc attachRoles*(agent: Agent, profiles: openArray[RoleProfile], initial: string) =
  agent.requireModuleIdle()
  let rules = agent.roleControls
  if rules.maxUserBytes <= 0: raise newException(ValueError, "Expected a positive role text limit")
  var catalog = initOrderedTable[string,RoleProfile]()
  proc validId(id: string): bool =
    id.len in 1..64 and id.allCharsInSet(IdentChars + {'-'})
  for profile in profiles:
    if not validId(profile.id) or profile.id == "custom" or profile.id in catalog:
      raise newException(ValueError, "Invalid or duplicate host role")
    var names: seq[string]
    for field in profile.fields:
      if not validId(field.name) or field.name in names:
        raise newException(ValueError, "Invalid or duplicate role preference")
      names.add(field.name)
    catalog[profile.id] = profile
  var fieldNames: seq[string]
  for field in rules.editableFields:
    if not validId(field) or field in fieldNames:
      raise newException(ValueError, "Invalid editable field declaration")
    fieldNames.add(field)
  if rules.allowCustom and fieldNames.len == 0:
    raise newException(ValueError, "Custom roles require at least one editable field")
  for id in rules.selectable:
    if id notin catalog: raise newException(ValueError, "Unknown selectable role")
  if initial notin catalog: raise newException(ValueError, "Unknown initial role")

  const fact = "_nimagent.roles.v1"
  let contract = computeContentSha256($(%(@profiles)) & $(%rules) & initial)
  var state = %*{"active": initial, "contract": contract, "edits": {}, "custom": false}
  proc profileFor(id:string, snapshot:JsonNode):RoleProfile =
    if id == "custom" and rules.allowCustom and snapshot{"custom"}.getBool:
      result.id = "custom"
      for name in rules.editableFields: result.fields.add(RoleField(name:name))
    elif id in catalog: result = catalog[id]
    else: raise newException(ValueError, "Role unavailable under current host policy")

  proc render(snapshot:JsonNode):RoleInstructions =
    let profile = profileFor(snapshot["active"].getStr, snapshot)
    result.id = profile.id
    result.fixed = profile.instructions
    for field in profile.fields:
      let value = snapshot{"edits",profile.id,field.name}.getStr(field.value)
      if value.len > 0: result.preference.add(field.name & ": " & value & "\n")
    result.revision = computeContentSha256($(%*[result.id, result.fixed, result.preference]))

  if rules.persist and agent.session.getFact(fact).len > 0:
    let saved = parseJson(agent.session.getFact(fact))
    if saved{"contract"}.getStr != contract:
      raise newException(ValueError, "Stored role policy differs from the host declaration")
    let active = saved{"active"}.getStr
    if active != initial and active notin rules.selectable and not (active == "custom" and rules.allowCustom):
      raise newException(ValueError, "Stored selection is forbidden")
    if saved{"edits"} == nil or saved["edits"].kind != JObject:
      raise newException(ValueError, "Invalid stored role preferences")
    for id, edits in saved["edits"]:
      let profile = profileFor(id, saved)
      var size = 0
      for name, value in edits:
        var declared = false
        for field in profile.fields:
          if field.name == name: declared = true
        if name notin rules.editableFields or not declared or value.kind != JString:
          raise newException(ValueError, "Stored field is forbidden")
        size += value.getStr.len
      if size > rules.maxUserBytes: raise newException(ValueError, "Stored role exceeds limit")
    discard render(saved)
    state = saved

  proc command(verb,key,value:string): string =
    case verb
    of "show":
      let role = render(state)
      return role.id & " " & role.revision
    of "list":
      result = rules.selectable.join(" ")
      if state["custom"].getBool: result.add(" custom")
      return
    else: discard
    let next = state.copy()
    case verb
    of "select":
      discard profileFor(key,next)
      next["active"] = %key
    of "create":
      if key != "custom" or next["custom"].getBool or rules.editableFields.len == 0:
        raise newException(ValueError, "Expected one new custom role with editable fields")
      next["custom"] = %true
      next["active"] = %"custom"
    of "edit":
      let id = next["active"].getStr
      let profile = profileFor(id,next)
      var declared = false
      for field in profile.fields:
        if field.name == key: declared = true
      if not declared: raise newException(ValueError, "Role field is fixed or absent")
      if not next["edits"].hasKey(id): next["edits"][id] = newJObject()
      next["edits"][id][key] = %value
      var size = 0
      for _, entry in next["edits"][id]: size += entry.getStr.len
      if size > rules.maxUserBytes: raise newException(ValueError, "Role preference exceeds host limit")
    else: raise newException(ValueError, "Unknown role command")
    let role = render(next)
    if rules.persist: agent.session.setFact(fact,$next)
    state = next
    role.id & " " & role.revision

  agent.attachRoleControl(ContextContributor(id:"role", permanent:true,
    collectRole:proc():RoleInstructions = render(state)), command)

proc roleConfig*(profile: RoleProfile, config = baseConfig(),
    modules: openArray[ControlModule] = []): AgentConfig =
  ## Compose a host-owned initial role with ordinary configuration. The role
  ## identifier conveys no authority: capabilities are separate explicit modules.
  ## Use attachRoles directly for a selectable instruction-only catalog.
  result = config
  var policy = config.control.get(ControlPolicy(modes: {cmEmbedded}))
  if policy.roles.selectable.len > 0 or policy.roles.allowCustom:
    raise newException(ValueError, "Fixed role composition cannot select a different role")
  policy.roles.inspect = true
  policy.modules = policy.modules & @modules
  let fixed = profile
  policy.modules.add(operatorModule(cmkRole, proc(): ModuleInstance =
    result.attach = proc(agent: Agent) =
      agent.attachRoles([fixed], fixed.id)))
  result.control = some(policy)

type BuiltinRole* = enum assistant, coder, researcher, documentalist

proc parseRole(source: string): tuple[profile: RoleProfile, config: AgentConfig] =
  ## Deliberately small YAML profile schema: flat mapping, quoted JSON strings
  ## and unsigned decimal integers, comments on their own lines. No aliases,
  ## tags, nesting, duplicate keys or implicit permissions. This is not a
  ## general YAML parser. Caller supplies trusted profile text and capabilities.
  if source.len > 16384:
    raise newException(ValueError, "Role profile exceeds size limit")
  var fields = initTable[string, string]()
  for raw in source.splitLines:
    let line = raw.strip()
    if line.len == 0 or line.startsWith("#"): continue
    let sep = line.find(':')
    if sep <= 0 or raw != raw.strip(leading = true, trailing = false):
      raise newException(ValueError, "Expected a flat YAML role mapping")
    let key = line[0..<sep].strip()
    if key notin ["id", "instructions", "maxSteps", "maxProviderSends", "maxProviderPosts", "ragTopK"] or key in fields:
      raise newException(ValueError, "Unknown or duplicate role property: " & key)
    fields[key] = line[sep+1..^1].strip()
  proc stringField(key: string): string =
    if key notin fields: raise newException(ValueError, "Missing role property: " & key)
    let node = parseJson(fields[key])
    if node.kind != JString or node.getStr.strip().len == 0:
      raise newException(ValueError, "Expected nonempty quoted text: " & key)
    node.getStr
  proc intField(key: string): int =
    if key notin fields or fields[key].len == 0 or not fields[key].allCharsInSet({'0'..'9'}):
      raise newException(ValueError, "Expected decimal integer: " & key)
    result = parseInt(fields[key])
    if result <= 0: raise newException(ValueError, "Role limits must be positive")
  var cfg = baseConfig()
  cfg.maxSteps = intField("maxSteps")
  cfg.maxProviderSends = intField("maxProviderSends")
  cfg.maxProviderPosts = intField("maxProviderPosts")
  cfg.ragTopK = intField("ragTopK")
  (RoleProfile(id: stringField("id"), instructions: stringField("instructions")), cfg)

proc roleConfigFromYaml*(source: string, modules: openArray[ControlModule] = []): AgentConfig =
  let preset = parseRole(source)
  roleConfig(preset.profile, preset.config, modules)

proc rolePreset*(role: BuiltinRole): tuple[profile: RoleProfile, config: AgentConfig] =
  ## Preset data is embedded at compile time. No ambient file access or
  ## capability grants on selection; pass explicit modules if desired.
  const presetSources = [staticRead("presets/assistant.yaml"),
    staticRead("presets/coder.yaml"), staticRead("presets/researcher.yaml"),
    staticRead("presets/documentalist.yaml")]
  parseRole(presetSources[ord(role)])

proc roleConfig*(role: BuiltinRole, modules: openArray[ControlModule] = []): AgentConfig =
  let preset = rolePreset(role)
  roleConfig(preset.profile, preset.config, modules)
