## Public opt-in working tools. Core `import nimagent` does not load process/patch tooling.
## Compose with newAgent(session = session, tools = newWorkTools(root, session, ...)).
import std/[os, strutils, json]
import ./storage/backend
import ./workspace/fingerprint
import ./tools/work_tools
export work_tools

import ./core/runtime
import ./memory/session
import ./providers/base
import ./tools/registry

proc bindWorkTools*(agent: Agent, root: string, modifiableFiles: seq[string],
    strategy = esExact, commands: seq[ApprovedCommandSpec] = @[],
    readableFiles: seq[string] = @[], readablePrefixes = @["."],
    limits = defaultWorkToolLimits(), stateDir = ""): WorkEditor {.discardable.} =
  ## Attach a host mandate to an existing agent without replacing its validators,
  ## registry, confirmation policy or other tools.
  agent.requireIdleEditor()
  if agent.provider != nil and not agent.provider.supportsTools():
    raise newException(ValueError, "Provider lacks tool calling")
  for name in [WorkReadToolName, WorkSearchToolName, WorkEditToolName, WorkCommandToolName]:
    if agent.tools.hasTool(name): raise newException(ValueError, "Tool already registered: " & name)
  result = newWorkEditor(strategy)
  agent.tools.registerAll(newWorkTools(root, agent.session, modifiableFiles, readableFiles,
    readablePrefixes, commands, stateDir, limits, result))

proc openProjectSession*(root: string, storage: StorageBackend,
    legacyWorkspaceKey = "", legacyRepositoryKey = ""): Session =
  ## Bind an ordinary project session to its worktree and Git directory, across commits.
  let canonical = expandFilename(root)
  let repository = resolveCanonicalGitCommonDir(canonical)
  if repository.len == 0 or runGit(canonical, ["rev-parse","--show-toplevel"]).output.strip != canonical:
    raise newException(ValueError, "Project root must be the top of a Git working tree")
  let existing = storage.hasStoredState()
  result = recoverSession(storage)
  let oldRoot = if legacyWorkspaceKey.len > 0: result.getFact(legacyWorkspaceKey) else: ""
  let oldRepository = if legacyRepositoryKey.len > 0: result.getFact(legacyRepositoryKey) else: ""
  if existing:
    let binding = result.getFact("_nimagent.workspace.binding")
    let identity = if binding.len > 0: parseJson(binding) else: %*{"root":oldRoot,"repository":oldRepository}
    if identity{"root"}.getStr != canonical or identity{"repository"}.getStr != repository:
      raise newException(ValueError, "Session belongs to a different workspace")

proc rememberProjectWorkspace*(session: Session, root: string) =
  ## Initialize the workspace binding after the constructor installs the budget ledger.
  let canonical = expandFilename(root)
  let repository = resolveCanonicalGitCommonDir(canonical)
  if repository.len == 0: raise newException(ValueError, "Missing Git workspace")
  if session.getFact("_nimagent.workspace.binding").len > 0:
    raise newException(ValueError, "Workspace binding already exists")
  session.setFact("_nimagent.workspace.binding", $(%*{"root":canonical,"repository":repository}))
