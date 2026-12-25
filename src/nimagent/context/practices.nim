## Optional, deterministic selection of Skill documents under the common assembler.
import std/[json, options, strutils, sequtils, tables]
import ../skills/skill_manager
import ../controls/declarations
import ../core/runtime
import ../messages
import ../tools/registry
import ../context/[prepared_sources, task_assembler, store_contract]

type
  Practice* = object
    skill*: Skill             ## name is its stable catalogue key; category identifies its source.
    keywords*, extensions*, tools*, roles*, profiles*: seq[string]
    beforeTools*: seq[string] ## Requires the complete current source before dispatch.
    editable*, optional*: bool
  PracticePolicy* = object
    catalog*: seq[Practice]
    profiles*: seq[string]
    allowLocal*: bool
    maxTextBytes*: int = 4096
    ## Optionally bind host-owned project/personal preferences. Both callbacks
    ## must be supplied together. Save must reject a stale expected snapshot.
    load*: proc(): string {.closure.}
    save*: proc(expected, updated: string) {.closure.}
  PracticeCatalog* = ref object
    policy: PracticePolicy
    agent: Agent
    cache: PreparedSources
    target, path, turnMessageId, pendingTool: string
    active: seq[PreparedSource]

const fact = "_nimagent.practices.v1"

proc newPracticeCatalog*(policy: PracticePolicy): PracticeCatalog =
  if policy.maxTextBytes <= 0 or (policy.load == nil) != (policy.save == nil):
    raise newException(ValueError, "Invalid practice policy")
  var ids: seq[string]
  for rule in policy.catalog:
    let id = rule.skill.name
    if id.len == 0 or not id.allCharsInSet(IdentChars + {'-'}) or id in ids or id.startsWith("local-") or
        (rule.beforeTools.len > 0 and (rule.optional or rule.editable)):
      raise newException(ValueError, "Invalid practice or mutable effect requirement: " & id)
    ids.add(id)
  PracticeCatalog(policy: policy)

proc raw(c: PracticeCatalog): string =
  if c.policy.load == nil: c.agent.session.getFact(fact) else: c.policy.load()

proc preferences(raw: string): JsonNode =
  if raw.len == 0: return %*{"rules": {}, "profile": ""}
  result = parseJson(raw)
  if result.kind != JObject or not result.hasKey("rules") or result["rules"].kind != JObject:
    raise newException(ValueError, "Invalid practice preferences")

proc ruleFor(c: PracticeCatalog, id: string): Practice =
  for rule in c.policy.catalog:
    if rule.skill.name == id: return rule
  raise newException(ValueError, "Unknown practice: " & id)

proc validate(c: PracticeCatalog, p: JsonNode) =
  if p{"profile"}.getStr != "" and p{"profile"}.getStr notin c.policy.profiles: raise newException(ValueError, "Unavailable profile")
  if p["rules"].len > c.policy.catalog.len + 16: raise newException(ValueError, "Practice limit reached")
  for id, item in p["rules"]:
    if item.kind != JObject: raise newException(ValueError, "Invalid preference")
    let local = id.startsWith("local-") and c.policy.allowLocal
    let rule = if local: Practice(editable: true, optional: true) else: c.ruleFor(id)
    if id.len > 64 or not id.allCharsInSet(IdentChars + {'-'}): raise newException(ValueError, "Invalid practice id")
    for k, v in item:
      case k
      of "enabled":
        if not rule.optional or v.kind != JBool: raise newException(ValueError, "Activation is fixed")
      of "text":
        if not rule.editable or v.kind != JString or v.getStr.len notin 1..c.policy.maxTextBytes:
          raise newException(ValueError, "Text is fixed or outside the declared limit")
      else: raise newException(ValueError, "Unknown practice field")

proc selectSources(c: PracticeCatalog): seq[PreparedSource] =
  let prefs = preferences(c.raw)
  c.validate(prefs)
  var prompt = ""
  for i in countdown(c.agent.session.entries.high, 0):
    let msg = c.agent.session.entries[i].message
    if msg.role == Role.User:
      let messageId = c.agent.session.entries[i].messageId
      if messageId != c.turnMessageId:
        c.target = ""
        c.path = ""
        c.turnMessageId = messageId
      prompt = msg.content.toLowerAscii
      break
  for rule in c.policy.catalog:
    let id = rule.skill.name
    if not prefs{"rules", id, "enabled"}.getBool(true): continue
    let forced = c.target in rule.beforeTools or c.pendingTool in rule.beforeTools
    if not forced:
      if rule.tools.len > 0 and not rule.tools.anyIt(c.agent.tools.hasTool(it)): continue
      if rule.roles.len > 0 and c.agent.activeRoleId() notin rule.roles: continue
      if rule.profiles.len > 0 and prefs{"profile"}.getStr notin rule.profiles: continue
      if (rule.keywords.len > 0 or rule.extensions.len > 0) and
          not rule.keywords.anyIt(it.toLowerAscii in prompt) and not rule.extensions.anyIt(c.path.endsWith(it)): continue
    result.add(PreparedSource(uri: "practice/" & id, text: prefs{"rules", id, "text"}.getStr(rule.skill.content)))
  for id, item in prefs["rules"]:
    if id.startsWith("local-") and item{"enabled"}.getBool(true) and item{"text"}.getStr.len > 0:
      result.add(PreparedSource(uri: "practice/" & id, text: item["text"].getStr))

proc attachPractices*(agent: Agent, c: PracticeCatalog) =
  agent.requireModuleIdle()
  if c.agent != nil: raise newException(ValueError, "Practice catalog already attached")
  c.agent = agent
  c.validate(preferences(c.raw))
  agent.attachContributor(ContextContributor(id: "practices", permanent: true,
    collect: proc(a: Agent): FragmentContribution =
    c.active = c.selectSources()
    c.cache.prepareSources("practices", c.active)))
  proc guard(name: string, args: JsonNode): string =
    c.target = name
    c.path = args{"path"}.getStr
    for rule in c.policy.catalog:
      if name in rule.beforeTools:
        let uri = "practice/" & rule.skill.name
        let revision = computeContentSha256(rule.skill.content)
        if agent.lastContextManifest.isNone or not agent.lastContextManifest.get.includedFragments.anyIt(
            it.contributorId == "practices" and it.sourceUri == uri and it.revision == revision and it.completeSource):
          c.pendingTool = name
          return "Review the required practice before retrying: " & rule.skill.name
    if c.pendingTool == name: c.pendingTool = ""
  proc bindGuard(tool: Tool): proc(args: JsonNode): string {.closure.} =
    return proc(args: JsonNode): string =
      if tool.authorizeArgs != nil:
        result = tool.authorizeArgs(args)
        if result.len > 0: return
      result = guard(tool.name, args)
  for name, tool in agent.tools.tools.mpairs:
    if c.policy.catalog.anyIt(name in it.beforeTools):
      tool.authorizeArgs = bindGuard(tool)
  let previous = agent.hooks.beforeToolCall
  agent.hooks.beforeToolCall = proc(a: Agent, name: string, args: JsonNode): Future[bool] {.async.} =
    if previous != nil and not await previous(a, name, args): return false
    return guard(name, args).len == 0

proc practiceControls*(c: PracticeCatalog, channels: set[ControlMode]): seq[ControlDeclaration] =
  proc bound(a: Agent) =
    if c.agent != a: raise newException(ValueError, "Practice catalogue is unattached")
  result.add(declareQuery("skill", "List skills in the host catalogue", channels, proc(a: Agent): string =
    bound(a)
    return $(%c.policy.catalog.mapIt(it.skill.name))))
  result.add(declareQuery("practices", "List selectable and applicable practices", channels, proc(a: Agent): string =
    bound(a)
    return $(%*{"catalog": c.policy.catalog.mapIt(it.skill.name), "applicable": c.selectSources().mapIt(it.uri),
      "profiles": c.policy.profiles, "preferences": preferences(c.raw)})))
  if c.policy.allowLocal or c.policy.profiles.len > 0 or c.policy.catalog.anyIt(it.optional or it.editable):
    result.add(declareControl[JsonNode]("practice", "Change an allowed practice (op, id, value)", channels,
      proc(a: Agent, args: JsonNode, ch: ControlMode): Future[string] {.async.} =
      bound(a)
      let before = c.raw
      let p = preferences(before)
      let id = args{"id"}.getStr
      let op = args{"op"}.getStr
      if op == "profile":
        p["profile"] = %id
      elif op == "reset":
        if not p["rules"].hasKey(id): raise newException(ValueError, "No customization to reset")
        p["rules"].delete(id)
      else:
        if not p["rules"].hasKey(id): p["rules"][id] = newJObject()
        case op
        of "enable", "disable": p["rules"][id]["enabled"] = %(op == "enable")
        of "edit", "add":
          if op == "add" and (not id.startsWith("local-") or not c.policy.allowLocal):
            raise newException(ValueError, "Expected an allowed local practice")
          p["rules"][id]["text"] = %args{"value"}.getStr
        else: raise newException(ValueError, "Unknown practice change")
      c.validate(p)
      if c.policy.save != nil: c.policy.save(before, $p)
      else: a.session.setFact(fact, $p)
      return "updated"))

proc practiceModule*(policy: PracticePolicy, channels = operatorChannels): ControlModule =
  operatorModule(cmkPractice, proc(): ModuleInstance =
    let catalog = newPracticeCatalog(policy)
    result.commands = catalog.practiceControls(channels)
    result.attach = proc(a: Agent) =
      for rule in policy.catalog:
        for tool in rule.beforeTools:
          if not a.tools.hasTool(tool): raise newException(ValueError, "Install tool before practice guard: " & tool)
      a.attachPractices(catalog))
