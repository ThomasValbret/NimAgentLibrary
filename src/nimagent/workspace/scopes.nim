## File authority for local agents. The control plane (and never a model tool)
## accepts a particular request, identified by its path, identity, rights and lifetime.
import std/[json, os, strutils, options, sequtils]
import ./[project_files, native_edit]
import ../core/runtime
import ../controls/declarations
import ../context/store_contract
import ../storage/backend
import ../runtime/errors
import ../utils/provider_send_registry
import ../tools/registry
import ../utils/platform
when NimAgentPlatformLinux: import std/posix

type
  ScopeMode* = enum singleRoot, multipleRoots, extensibleRoots, processAccess
  FileOperation* = enum discover, readFile, makeDir, createFile, editFile, moveFile, deleteFile
  FileGrant* = object
    root*: string
    operations*: set[FileOperation]
  ScopePolicy* = object
    mode*: ScopeMode
    roots*: seq[FileGrant]
    extensionCeiling*: set[FileOperation] ## Also used by processAccess, rooted at /.
    eligible*: proc(request: FileGrant): bool {.closure.}
    admit*: proc(root, relative: string, operation: FileOperation): bool {.closure.}
    allowProcessAccess*: bool ## Operator may enable a session-local / grant within extensionCeiling.
    persistent*, hidden*: bool
    confirmations*: set[FileOperation] = {createFile, moveFile, deleteFile}
    maxBytes*: int = 65536
  BoundGrant = object
    grant: FileGrant
    identity: string
    persistent, additional: bool
  WorkspaceScopes* = ref object
    policy: ScopePolicy
    session: Session
    grants: seq[BoundGrant]
    processGrant: BoundGrant
    privateCacheDirs: seq[string]
    pending: JsonNode

const grantFact = "_nimagent.workspace.grants.v1"
const requestFact = "_nimagent.workspace.request.v1"

proc containsPath(root, path: string): bool =
  root == "/" or root == path or path.startsWith(root & "/")

proc identity(root: string): string =
  if not root.isAbsolute or normalizedPath(root) != root or not dirExists(root) or
      expandFilename(root) != root or ".git" in root.split('/'):
    raise newException(ValueError, "Expected a canonical ordinary directory outside Git metadata")
  $getFileInfo(root).id

proc operations(node: JsonNode): set[FileOperation] =
  if node == nil or node.kind != JArray: raise newException(ValueError, "Expected operation list")
  for item in node: result.incl(parseEnum[FileOperation](item.getStr))
  if result == {}: raise newException(ValueError, "Empty operation list")

proc newWorkspaceScopes*(policy: ScopePolicy): WorkspaceScopes =
  when not NimAgentPlatformLinux: raise newException(ValueError, "Scoped file tools require Linux")
  if policy.maxBytes <= 0 or (policy.mode == singleRoot and policy.roots.len != 1) or
      (policy.mode == extensibleRoots and policy.eligible == nil) or
      (policy.mode == processAccess and (policy.extensionCeiling == {} or policy.roots.len > 0)):
    raise newException(ValueError, "Invalid workspace scope declaration")
  if policy.allowProcessAccess and (policy.mode != extensibleRoots or policy.extensionCeiling == {}):
    raise newException(ValueError, "Switchable process access needs extensible roots and a ceiling")
  WorkspaceScopes(policy: policy)

proc insert(scope: WorkspaceScopes, bound: BoundGrant) =
  for item in scope.grants:
    if item.grant.root == bound.grant.root: raise newException(ValueError, "Duplicate workspace root")
  scope.grants.add(bound)

proc eligible(s: WorkspaceScopes, g: FileGrant): bool =
  s.policy.mode == extensibleRoots and g.operations != {} and
    g.operations <= s.policy.extensionCeiling and s.policy.eligible(g)

proc bindSession*(s: WorkspaceScopes, session: Session) =
  if s.session != nil or session == nil: raise newException(ValueError, "Bind workspace once per session")
  var grants = s.policy.roots
  if s.policy.mode == processAccess: grants.add(FileGrant(root: "/", operations: s.policy.extensionCeiling))
  for g in grants: s.insert(BoundGrant(grant: g, identity: identity(g.root)))
  let canRestore = s.policy.mode == extensibleRoots and s.policy.persistent
  if canRestore:
    var retained = newJArray()
    let saved = parseJson(session.getFact(grantFact, "[]"))
    if saved.kind != JArray: raise newException(ValueError, "Invalid stored grants")
    for item in saved:
      let g = FileGrant(root: item["path"].getStr, operations: operations(item["operations"]))
      if s.eligible(g) and dirExists(g.root) and expandFilename(g.root) == g.root and
          identity(g.root) == item["identity"].getStr:
        s.insert(BoundGrant(grant: g, identity: identity(g.root), persistent: true, additional: true))
        retained.add(item)
    if retained.len != saved.len: session.setFact(grantFact, $retained)
    let request = session.getFact(requestFact)
    if request.len > 0:
      let item = parseJson(request)
      let g = FileGrant(root: item["path"].getStr, operations: operations(item["operations"]))
      if s.eligible(g) and not s.grants.anyIt(it.grant.root == g.root):
        s.pending = item
      else: session.setFact(requestFact, "")
  else:
    if session.getFact(grantFact) notin ["", "[]"]: session.setFact(grantFact, "[]")
    if session.getFact(requestFact).len > 0: session.setFact(requestFact, "")
  s.session = session

proc grantJson(b: BoundGrant): JsonNode =
  %*{"path": b.grant.root, "operations": toSeq(b.grant.operations), "identity": b.identity, "persistent": b.persistent}

proc permitted(s: WorkspaceScopes, root, rel: string, op: FileOperation): bool =
  let path = if rel.len == 0: root else: root / rel
  for dir in s.privateCacheDirs:
    if containsPath(dir, path): return false
  if s.session.storage of FileStorageBackend and
      containsPath(expandFilename(FileStorageBackend(s.session.storage).baseDir), path): return false
  s.policy.admit == nil or s.policy.admit(root, rel, op)

proc choose(s: WorkspaceScopes, path: string, op: FileOperation): BoundGrant =
  if s.session == nil or not path.isAbsolute or normalizedPath(path) != path:
    raise newException(ValueError, "Expected normalized absolute path")
  result = s.processGrant
  for item in s.grants:
    if item.grant.root.containsPath(path) and item.grant.root.len > result.grant.root.len: result = item
  if result.grant.root.len == 0 or op notin result.grant.operations:
    raise newException(ValueError, "Operation outside approved scope")
  let rel = relativePath(path, result.grant.root)
  if path != result.grant.root: checkProjectPath(rel, s.policy.hidden)
  elif op != discover: raise newException(ValueError, "Root entry is fixed")
  if not s.permitted(result.grant.root, if path == result.grant.root: "" else: rel, op):
    raise newException(ValueError, "Host path policy refused operation")

proc belongsTo*(s: WorkspaceScopes, session: Session): bool =
  session != nil and s.session == session

proc protectPrivateCache*(s: WorkspaceScopes, cache: StorageBackend) =
  if s.session == nil or s.session.storage == cache:
    raise newException(ValueError, "Discovery requires a private cache distinct from agent artifacts")
  if cache of FileStorageBackend:
    let dir = expandFilename(FileStorageBackend(cache).sessionDir)
    if s.session.storage of FileStorageBackend and dir == expandFilename(FileStorageBackend(s.session.storage).sessionDir):
      raise newException(ValueError, "Discovery cache and session artifact namespaces overlap")
    if dir notin s.privateCacheDirs: s.privateCacheDirs.add(dir)

iterator additionalDiscoveryRoots*(s: WorkspaceScopes): string =
  ## Accepted session extensions, including revalidated persistent grants.
  for item in s.grants:
    if item.additional and discover in item.grant.operations: yield item.grant.root

proc hasDynamicVisibility*(s: WorkspaceScopes): bool =
  s.policy.admit != nil or s.policy.mode == extensibleRoots or s.privateCacheDirs.len > 0

proc discoveryGrant(s: WorkspaceScopes, root, rel: string, op: FileOperation): BoundGrant =
  if rel.len > 0: checkProjectPath(rel, s.policy.hidden)
  var path = root
  result = s.choose(root, discover)
  for component in rel.split('/'):
    if component.len == 0: continue
    path = path / component
    result = s.choose(path, discover)
  if op != discover: result = s.choose(path, op)
  # Never reuse a cached path through a replaced grant or a symlink ancestor.
  if identity(result.grant.root) != result.identity:
    raise newException(ValueError, "Workspace identity changed")

template withDiscoveryPath(s: WorkspaceScopes, base, subpath: string, op: FileOperation, body: untyped) =
  when NimAgentPlatformLinux:
    let bound = discoveryGrant(s, base, subpath, op)
    let fd = posix.open(bound.grant.root.cstring, O_RDONLY or O_CLOEXEC)
    if fd < 0: raise newException(ValueError, "Workspace inaccessible")
    defer: discard close(fd)
    if $getFileInfo(FileHandle(fd)).id != bound.identity:
      raise newException(ValueError, "Workspace identity changed")
    let anchor {.inject.} = "/proc/self/fd/" & $fd & "/."
    let full = if subpath.len == 0: base else: base / subpath
    let relative {.inject.} = if full == bound.grant.root: "" else: relativePath(full, bound.grant.root)
    let grantRoot {.inject, used.} = bound.grant.root
    body
  else: raise newException(ValueError, "Scoped discovery requires Linux")

proc inspectScopedEntry*(s: WorkspaceScopes, root, rel: string, content = false):
    tuple[info: ProjectEntryInfo, scope: string] =
  withDiscoveryPath(s, root, rel, (if content: FileOperation.readFile else: discover)):
    return (projectEntryInfo(anchor, relative, s.policy.hidden), grantRoot)

proc scopedEntryNames*(s: WorkspaceScopes, root, rel: string): seq[string] =
  withDiscoveryPath(s, root, rel, discover):
    for name in listProjectDirectory(anchor, relative, 4096, s.policy.hidden, maxVisited = 16384):
      try:
        discard s.choose(root / rel / name, discover)
        result.add(name)
      except ValueError, ProjectFileError: discard

proc readScopedText*(s: WorkspaceScopes, root, rel: string, expectedSize: int): string =
  if expectedSize < 0: raise newException(ValueError, "Expected bounded file size")
  withDiscoveryPath(s, root, rel, FileOperation.readFile):
    return projectText(anchor, relative, s.policy.maxBytes, s.policy.hidden, expectedSize = expectedSize)

proc scopeControls*(s: WorkspaceScopes, channels: set[ControlMode]): seq[ControlDeclaration] =
  proc bound(a: Agent) =
    if s.session == nil or s.session != a.session: raise newException(ValueError, "Workspace is unattached")
  result.add(declareQuery("workspace-roots", "Show grants and pending request", channels, proc(a: Agent): string =
    bound(a)
    var roots = s.grants.mapIt(grantJson(it))
    if s.processGrant.identity.len > 0: roots.add(grantJson(s.processGrant))
    return $(%*{"roots": roots, "request": (if s.pending == nil: newJNull() else: s.pending)})))
  if s.policy.mode != extensibleRoots: return
  result.add(declareControl[string]("add-dir", "Grant an eligible directory for this session", channels,
    proc(a: Agent, path: string, ch: ControlMode): Future[string] {.async.} =
      bound(a)
      let grant = FileGrant(root: normalizedPath(absolutePath(path)), operations: s.policy.extensionCeiling)
      if not s.eligible(grant): raise newException(ValueError, "Directory refused by host")
      s.insert(BoundGrant(grant: grant, identity: identity(grant.root), additional: true))
      return grant.root, startupSetting = true))
  if s.policy.allowProcessAccess:
    result.add(declareControl[string]("sandbox", "Toggle directory limits on scoped workspace tools", channels,
      proc(a: Agent, value: string, ch: ControlMode): Future[string] {.async.} =
        bound(a)
        case value
        of "on": s.processGrant = BoundGrant()
        of "off": s.processGrant = BoundGrant(grant: FileGrant(root: "/", operations: s.policy.extensionCeiling), identity: identity("/"))
        of "status": discard
        else: raise newException(ValueError, "Expected on or off")
        return if s.processGrant.identity.len == 0: "Sandbox on" else: "Sandbox off",
      defaultArgument = "status", startupSetting = true))
    result[^1].choices = @["on", "off", "status"]
  proc decision(accept: bool): proc(a: Agent, id: string, ch: ControlMode): Future[string] {.closure.} =
    return proc(a: Agent, id: string, ch: ControlMode): Future[string] {.async.} =
      bound(a)
      if s.pending == nil or s.pending["id"].getStr != id: raise newException(ValueError, "Unknown scope request")
      if not accept:
        if s.pending["persistent"].getBool: a.session.setFact(requestFact, "")
        s.pending = nil
        return "denied"
      let p = s.pending
      let g = FileGrant(root: p["path"].getStr, operations: operations(p["operations"]))
      if not s.eligible(g) or identity(g.root) != p["identity"].getStr: raise newException(ValueError, "Scope no longer eligible")
      let grant = BoundGrant(grant: g, identity: identity(g.root), persistent: p["persistent"].getBool, additional: true)
      for item in s.grants:
        if item.grant.root == g.root: raise newException(ValueError, "Already granted")
      if grant.persistent:
        var saved = newJArray()
        for item in s.grants:
          if item.persistent: saved.add(grantJson(item))
        saved.add(grantJson(grant))
        a.session.setFact(grantFact, $saved)
      s.insert(grant)
      if grant.persistent: a.session.setFact(requestFact, "")
      s.pending = nil
      return "approved"
  result.add(declareControl[string]("workspace-approve", "Approve the displayed request ID", channels, decision(true)))
  result.add(declareControl[string]("workspace-deny", "Reject the displayed request ID", channels, decision(false)))

proc scopeTools*(s: WorkspaceScopes): seq[Tool] =
  if s.session == nil: raise newException(ValueError, "Bind workspace before registering tools")
  if s.policy.mode == extensibleRoots:
    proc request(a: JsonNode): Future[string] {.async.} =
      let g = FileGrant(root: a["path"].getStr, operations: operations(a["operations"]))
      if not s.eligible(g) or (a["persistent"].getBool and not s.policy.persistent):
        return """{"status":"denied","reason":"host policy"}"""
      let ident = identity(g.root)
      let p = grantJson(BoundGrant(grant: g, identity: ident, persistent: a["persistent"].getBool))
      p["reason"] = a["reason"]
      p["id"] = %newProviderSendId("scope")
      if s.pending != nil: return $(%*{"status": "request_pending", "request": s.pending})
      if p["persistent"].getBool: s.session.setFact(requestFact, $p)
      s.pending = p
      return $(%*{"status": "awaiting_host", "request": p})
    result.add(Tool(name: "requestWorkspace", owner: "workspace", securityLevel: secStandard,
      description: "Request an exact additional root. Only the host can approve its ID.",
      schema: %*{"type": "object", "properties": {"path": {"type": "string"}, "operations": {"type": "array", "items": {
          "type": "string"}},
        "reason": {"type": "string", "minLength": 1}, "persistent": {"type": "boolean"}}, "required": ["path",
            "operations", "reason", "persistent"], "additionalProperties": false}, action: request))
  var enabled: set[FileOperation]
  for item in s.grants: enabled = enabled + item.grant.operations
  if s.policy.mode == extensibleRoots: enabled = enabled + s.policy.extensionCeiling
  proc build(op: FileOperation): Tool =
    var props = %*{"path": {"type": "string", "description": "Normalized authorized absolute filesystem path, not a relative path or catalogue reference."}}
    var required = @["path"]
    for key in ["content", "revision", "destination"]:
      if (key == "content" and op in {createFile, editFile}) or (key == "revision" and op in {editFile, moveFile,
          deleteFile}) or(key == "destination" and op == moveFile):
        props[key] = %*{"type": "string"}
        required.add(key)
    proc action(a: JsonNode): Future[string] {.async.} =
      try:
        let path = a["path"].getStr
        let b = s.choose(path, op)
        let root = b.grant.root
        let rel = if path == root: "" else: relativePath(path, root)
        when NimAgentPlatformLinux:
          let fd = posix.open(root.cstring, O_RDONLY or O_CLOEXEC)
          if fd < 0: raise newException(ValueError, "Workspace inaccessible")
          defer: discard close(fd)
          if $getFileInfo(FileHandle(fd)).id != b.identity: raise newException(ValueError, "Workspace identity changed")
          let anchor = "/proc/self/fd/" & $fd & "/."
          let hidden = s.policy.hidden
          let limit = s.policy.maxBytes
          if op == discover:
            var visible: seq[string]
            for name in listProjectDirectory(anchor, rel, 512, hidden):
              try:
                discard s.choose(path / name, discover)
                visible.add(name)
              except ValueError: discard
            return $(%*{"status": "ok", "entries": visible})
          if op == makeDir: makeProjectDirectory(anchor, rel, hidden)
          else:
            var before = ""
            if op != createFile: before = projectText(anchor, rel, limit, hidden)
            let rev = computeContentSha256(before)
            if op == readFile: return $(%*{"status": "ok", "content": before, "revision": rev})
            if op != createFile and rev != a["revision"].getStr: return """{"status":"stale_revision"}"""
            let content = a{"content"}.getStr
            if content.len > limit or '\0' in content: raise newException(ValueError, "Invalid text size or NUL")
            if op == editFile:
              let r = applyNativeEdit(anchor, rel, before, content, limit)
              case r.state
              of nesIndeterminate: raise newException(ToolOutcomeUnknownError, r.reason)
              of nesRefused: raise newException(ValueError, r.reason)
              of nesApplied: discard
            else:
              var dest = ""
              if op == moveFile:
                let target = a["destination"].getStr
                if s.choose(target, op).grant.root != root: raise newException(ValueError, "Cross-root move refused")
                dest = relativePath(target, root)
              if op == createFile and not dirExists(anchor / rel.parentDir): return """{"status":"absent_parent"}"""
              changeProjectFile(anchor, rel, dest, content, before, op == createFile, op == moveFile, limit, hidden,
                  createParents = false)
          return """{"status":"applied"}"""
        else: raise newException(ValueError, "Unsupported host")
      except ProjectFileError as err: return $(%*{"status": err.code})
      except ValueError as err: return $(%*{"status": "denied", "reason": err.msg})
    proc authorize(a: JsonNode): string =
      try:
        let b = s.choose(a{"path"}.getStr, op)
        if identity(b.grant.root) != b.identity: return "Workspace identity changed"
        if op == moveFile and s.choose(a{"destination"}.getStr, op).grant.root != b.grant.root:
          return "Cross-root move refused"
      except CatchableError as err: return err.msg
    proc observe(path: string): tuple[root, rootIdentity: string, entry: ProjectEffectObservation] =
      let bound = s.choose(path, op)
      let root = bound.grant.root
      when NimAgentPlatformLinux:
        let fd = posix.open(root.cstring, O_RDONLY or O_CLOEXEC)
        if fd < 0: raise newException(ValueError, "Workspace inaccessible")
        defer: discard close(fd)
        if $getFileInfo(FileHandle(fd)).id != bound.identity:
          raise newException(ValueError, "Workspace identity changed")
        let anchor = "/proc/self/fd/" & $fd & "/."
        let rel = if path == root: "" else: relativePath(path, root)
        result = (root, bound.identity, observeProjectEffect(anchor, rel, s.policy.maxBytes, s.policy.hidden))
      else: raise newException(ValueError, "Unsupported host")
    proc prepare(a: JsonNode, guardedPatch: bool): EffectPreparation =
      # A typed path refusal during read-only preparation is a known
      # non-invocation, not an authority denial or an indeterminate effect.
      # Keep the same status as the native filesystem action; untyped
      # storage/authority/observation failures still fail closed.
      var before: tuple[root, rootIdentity: string, entry: ProjectEffectObservation]
      try:
        before = observe(a["path"].getStr)
      except ProjectFileError as err:
        return EffectPreparation(skip:true, output: $(%*{"status":err.code}))
      if op in {makeDir,createFile} and before.entry.exists:
        return EffectPreparation(skip:true, output: """{"status":"destination_occupied"}""")
      if op in {editFile,moveFile,deleteFile}:
        if not before.entry.exists or before.entry.isDirectory:
          return EffectPreparation(skip:true, output: """{"status":"absent_or_unsafe"}""")
        if before.entry.revision != a["revision"].getStr:
          return EffectPreparation(skip:true, output: """{"status":"stale_revision"}""")
      let content = a{"content"}.getStr
      if content.len > s.policy.maxBytes or '\0' in content:
        return EffectPreparation(skip:true, output: """{"status":"denied","reason":"Invalid text size or NUL"}""")
      if op == editFile and computeContentSha256(content) == before.entry.revision:
        return EffectPreparation(skip:true, output: """{"status":"applied"}""")
      if op == moveFile:
        var dest: tuple[root, rootIdentity: string, entry: ProjectEffectObservation]
        try:
          dest = observe(a["destination"].getStr)
        except ProjectFileError as err:
          return EffectPreparation(skip:true, output: $(%*{"status":err.code}))
        if dest.root != before.root or dest.rootIdentity != before.rootIdentity:
          raise newException(ValueError, "Cross-root move refused")
        if dest.entry.exists:
          return EffectPreparation(skip:true, output: """{"status":"destination_occupied"}""")
      EffectPreparation(witness: %*{"root": before.root, "identity": before.rootIdentity,
        "before":before.entry.revision, "entryIdentity":before.entry.identity,
        "after":(if op in {createFile,editFile}: computeContentSha256(content) else: before.entry.revision)})
    proc probe(ctx: ToolInvocationContext, a: JsonNode): EffectProbeResult =
      try:
        let w = ctx.preparedWitness
        if w == nil: return
        let now = observe(a["path"].getStr)
        if now.root != w{"root"}.getStr or now.rootIdentity != w{"identity"}.getStr: return
        let post = case op
          of makeDir: now.entry.exists and now.entry.isDirectory
          of createFile,editFile: now.entry.exists and not now.entry.isDirectory and now.entry.revision == w{"after"}.getStr
          of deleteFile: not now.entry.exists
          of moveFile:
            let dest = observe(a["destination"].getStr)
            not now.entry.exists and dest.root == now.root and dest.rootIdentity == now.rootIdentity and
              dest.entry.exists and not dest.entry.isDirectory and dest.entry.revision == w{"after"}.getStr and
              dest.entry.identity == w{"entryIdentity"}.getStr
          else: false
        if post: return EffectProbeResult(state:epsPresent, evidence:"Authorized filesystem postcondition: " & $op)
      except CatchableError: discard
    result = Tool(name: "scope" & ($op).capitalizeAscii, owner: "workspace", securityLevel: secStandard,
        description: "Authorized normalized absolute path (not a relative filename or catalogue ref): " & $op,
      pathInputs: ToolPathInputs(absolutePaths: true, beforeEffect: op notin {discover, readFile},
        fields: (case op
                 of discover: @[]
                 of moveFile: @["path", "destination"]
                 else: @["path"])),
      schema: %*{"type": "object", "properties": props, "required": required, "additionalProperties": false},
      permissions: (if op in {discover, readFile}: {tpReadOnly} else: {tpWriteOnly}), requiresResolvedActions: op notin
          {discover, readFile},
      mandatoryConfirmation: op in s.policy.confirmations, authorizeArgs: authorize, action: action)
    if op in {discover, readFile}:
      result.readArgumentContract = proc(a: JsonNode): string =
        let path = a{"path"}.getStr
        if path.compactCatalogueLocator:
          return "This is a catalogue locator, not a filesystem path. Use read_context_fragment if declared."
        # Only a single-root, already admitted relative locator is a
        # representation mismatch. Do not repair traversal, hidden paths,
        # out-of-scope targets or ambiguous roots.
        if s.policy.mode != singleRoot or s.grants.len != 1 or path.isAbsolute or
            path.len == 0 or ':' in path or '%' in path or path.containsPathTraversal:
          return ""
        try:
          if path != ".": checkProjectPath(path, s.policy.hidden)
          elif op != discover: return ""
          let candidate = if path == ".": s.grants[0].grant.root else: s.grants[0].grant.root / path
          let b = s.choose(candidate, op)
          if identity(b.grant.root) != b.identity: return ""
          return "Expected an authorized absolute filesystem path. Do not guess its root; use declared index or workspace tools for relative paths."
        except CatchableError: return ""
    if op notin {discover,readFile}:
      result.effectContractId = "scoped-file-v1:" & $op
      result.effectPrepare = prepare
      result.effectProbe = probe
  for op in enabled: result.add(build(op))

proc openDirectorySession*(root: string, store: StorageBackend): Session =
  let path = expandFilename(root)
  let expected = $(%*{"root": path, "identity": identity(path)})
  let existing = store.hasStoredState()
  result = recoverSession(store)
  if existing:
    if result.getFact("_nimagent.workspace.directory") != expected:
      raise newException(ValueError, "Session belongs to another directory identity")


proc rememberDirectoryWorkspace*(session: Session, root: string) =
  let path = expandFilename(root)
  if session.getFact("_nimagent.workspace.directory").len > 0:
    raise newException(ValueError, "Directory binding already exists")
  session.setFact("_nimagent.workspace.directory", $(%*{"root": path, "identity": identity(path)}))
