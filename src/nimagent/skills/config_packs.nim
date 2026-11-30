## Distinct config packs: skills vs prompt packs vs role profile catalogs.
## Public loaders only — no autonomous orchestration loop.
## Skills remain Markdown recipes; prompts are role instruction files;
## profiles are RoleProfile JSON catalogs. Directories never merge silently.
import std/[json, os, strutils, algorithm, sequtils]
import ../roles/profiles
import ./skill_manager

export skill_manager, profiles

type
  PromptEntry* = object
    name*: string
    content*: string

  PromptPack* = ref object
    root*: string
    entries*: seq[PromptEntry]
    loaded*: bool

  ProfilePack* = ref object
    root*: string
    profiles*: seq[RoleProfile]
    loaded*: bool

  ConfigPackRoots* = object
    skills*: string
    prompts*: string
    profiles*: string

proc newPromptPack*(root: string): PromptPack =
  PromptPack(root: root, entries: @[], loaded: false)

proc loadPromptPack*(pack: PromptPack) =
  ## Loads `*.md` and `*.txt` prompt files from a dedicated prompts root.
  if pack.loaded: return
  pack.entries = @[]
  if not dirExists(pack.root): 
    pack.loaded = true
    return
  for kind, path in walkDir(pack.root):
    if kind != pcFile: continue
    let ext = splitFile(path).ext.toLowerAscii()
    if ext notin [".md", ".txt"]: continue
    pack.entries.add(PromptEntry(
      name: extractFilename(path).changeFileExt(""),
      content: readFile(path)
    ))
  pack.entries.sort(proc(a, b: PromptEntry): int = cmp(a.name, b.name))
  pack.loaded = true

proc reloadPromptPack*(pack: PromptPack) =
  pack.loaded = false
  pack.loadPromptPack()

proc getPrompt*(pack: PromptPack, name: string): string =
  for e in pack.entries:
    if e.name == name: return e.content
  ""

proc promptNames*(pack: PromptPack): seq[string] =
  pack.entries.mapIt(it.name)

proc newProfilePack*(root: string): ProfilePack =
  ProfilePack(root: root, profiles: @[], loaded: false)

proc loadProfilePack*(pack: ProfilePack) =
  ## Loads `*.json` RoleProfile catalogs from a dedicated profiles root.
  ## Expected shape: {"id":"...","instructions":"...","fields":[{"name":"...","value":"..."}]}
  if pack.loaded: return
  pack.profiles = @[]
  if not dirExists(pack.root):
    pack.loaded = true
    return
  for kind, path in walkDir(pack.root):
    if kind != pcFile or not path.endsWith(".json"): continue
    let node = parseJson(readFile(path))
    if node.kind != JObject: continue
    var profile = RoleProfile(
      id: node{"id"}.getStr(extractFilename(path).changeFileExt("")),
      instructions: node{"instructions"}.getStr("")
    )
    if node.hasKey("fields") and node["fields"].kind == JArray:
      for field in node["fields"]:
        profile.fields.add(RoleField(
          name: field{"name"}.getStr(""),
          value: field{"value"}.getStr("")
        ))
    if profile.id.len > 0:
      pack.profiles.add(profile)
  pack.profiles.sort(proc(a, b: RoleProfile): int = cmp(a.id, b.id))
  pack.loaded = true

proc reloadProfilePack*(pack: ProfilePack) =
  pack.loaded = false
  pack.loadProfilePack()

proc profileIds*(pack: ProfilePack): seq[string] =
  pack.profiles.mapIt(it.id)

proc getProfile*(pack: ProfilePack, id: string): RoleProfile =
  for p in pack.profiles:
    if p.id == id: return p

proc loadDistinctConfigPacks*(roots: ConfigPackRoots):
    tuple[skills: SkillManager, prompts: PromptPack, profiles: ProfilePack] =
  ## Loads three separate roots. Skills never absorb prompts or profiles.
  let skills = newSkillManager(if roots.skills.len > 0: roots.skills else: "skills")
  skills.loadSkills()
  let prompts = newPromptPack(if roots.prompts.len > 0: roots.prompts else: "prompts")
  prompts.loadPromptPack()
  let profiles = newProfilePack(if roots.profiles.len > 0: roots.profiles else: "profiles")
  profiles.loadProfilePack()
  (skills, prompts, profiles)
