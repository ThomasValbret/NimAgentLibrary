## Workspace Tools - Sandboxed LLM File Operations
## ================================================
## Exposes `workspaceList`, `workspaceRead`, `workspaceWrite`, and `workspaceSearch`
## as `Tool` objects backed by `nimagent/core/workspace`.
## Supports static `WorkspaceConfig`, shared `Workspace` handles, or dynamic default
## workspace resolution (automatically picking up CLI `--workspace` overrides).

import ../../utils/async_compat
import ../../utils/json_compat
import ../../core/workspace
import ../registry
import ../permissions
import ../../workspace/[project_files, native_edit]
import ../../utils/[platform, digest]
import std/[os, strutils, unicode]
when NimAgentPlatformLinux: import std/posix

export workspace

proc workspaceList*(path: string = ".", includeHidden: bool = false): Future[string] {.async.} =
  return workspaceListWithConfig(defaultWorkspaceConfig(), path, includeHidden)

proc workspaceRead*(path: string, maxBytes: int = 1048576): Future[string] {.async.} =
  return workspaceReadWithConfig(defaultWorkspaceConfig(), path, maxBytes)

proc workspaceWrite*(path: string, content: string, allowOverwrite: bool = false): Future[string] {.async.} =
  return workspaceWriteWithConfig(defaultWorkspaceConfig(), path, content, allowOverwrite)

proc workspaceSearch*(query: string, maxResults: int = 25): Future[string] {.async.} =
  return workspaceSearchWithConfig(defaultWorkspaceConfig(), query, maxResults)

# ── Shared schema builders ──

proc listSchema(): JsonNode =
  %*{
    "type": "object",
    "properties": {
      "path": {"type": "string"},
      "includeHidden": {"type": "boolean"}
    },
    "required": []
  }

proc readSchema(): JsonNode =
  %*{
    "type": "object",
    "properties": {
      "path": {"type": "string"},
      "maxBytes": {"type": "integer"}
    },
    "required": ["path"]
  }

proc writeSchema(): JsonNode =
  %*{
    "type": "object",
    "properties": {
      "path": {"type": "string"},
      "content": {"type": "string"},
      "allowOverwrite": {"type": "boolean"}
    },
    "required": ["path", "content"]
  }

proc searchSchema(): JsonNode =
  %*{
    "type": "object",
    "properties": {
      "query": {"type": "string"},
      "maxResults": {"type": "integer"}
    },
    "required": ["query"]
  }

# Governed writes use the same descriptor-relative primitives as scope tools.
# The raw host helper remains separate and cannot be selected by the dispatcher.
proc bindWorkspaceWrite(resolve: proc(): WorkspaceConfig {.closure.}): Tool =
  proc checkedConfig(args: JsonNode): tuple[cfg: WorkspaceConfig, path, root, identity: string] =
    let cfg = resolve()
    let path = args["path"].getStr
    let content = args["content"].getStr
    let validation = validateWorkspacePath(cfg, path)
    if not validation.isValid: raise newException(ValueError, validation.error)
    checkProjectPath(path, cfg.allowHidden)
    if cfg.maxWriteBytes <= 0 or cfg.maxReadBytes <= 0 or content.len > min(cfg.maxWriteBytes, cfg.maxReadBytes) or
        '\0' in content or validateUtf8(content) >= 0:
      raise newException(ValueError, "Invalid bounded UTF-8 content")
    if not dirExists(cfg.root): raise newException(ValueError, "Host must create workspace root")
    let root = expandFilename(cfg.root)
    if normalizedPath(absolutePath(cfg.root)) != root:
      raise newException(ValueError, "Expected canonical workspace root")
    (cfg, path, root, $getFileInfo(root).id)
  proc prepare(args: JsonNode, guardedPatch: bool): EffectPreparation =
    let bound = checkedConfig(args)
    let before = observeProjectEffect(bound.root, bound.path,
      min(bound.cfg.maxReadBytes, bound.cfg.maxWriteBytes), bound.cfg.allowHidden)
    if before.exists and before.isDirectory:
      raise newException(ValueError, "Destination is a directory")
    if before.exists and not (bound.cfg.allowOverwrite or args{"allowOverwrite"}.getBool):
      return EffectPreparation(skip: true, output: "Error: File already exists and overwrite is disabled.")
    let after = sha256Hex(args["content"].getStr)
    if before.exists and before.revision == after:
      return EffectPreparation(skip: true, output: "Successfully wrote 0 changed bytes to " & bound.path)
    EffectPreparation(witness: %*{"root":bound.root, "rootIdentity":bound.identity,
      "path":bound.path, "existed":before.exists, "identity":before.identity,
      "before":before.revision, "after":after})
  proc probe(ctx: ToolInvocationContext, args: JsonNode): EffectProbeResult =
    try:
      let bound = checkedConfig(args)
      let w = ctx.preparedWitness
      if w == nil or w{"root"}.getStr != bound.root or w{"rootIdentity"}.getStr != bound.identity or
          w{"path"}.getStr != bound.path: return
      let now = observeProjectEffect(bound.root, bound.path,
        min(bound.cfg.maxReadBytes, bound.cfg.maxWriteBytes), bound.cfg.allowHidden)
      if now.exists and not now.isDirectory and now.revision == w{"after"}.getStr:
        return EffectProbeResult(state:epsPresent, evidence:"Workspace postimage SHA-256: " & now.revision)
    except CatchableError: discard
  proc mutate(args: JsonNode, ctx: ToolInvocationContext): Future[string] {.async.} =
    when NimAgentPlatformLinux:
      let bound = checkedConfig(args)
      let w = ctx.preparedWitness
      if w == nil or w{"root"}.getStr != bound.root or w{"rootIdentity"}.getStr != bound.identity or
          w{"path"}.getStr != bound.path or sha256Hex(args["content"].getStr) != w{"after"}.getStr:
        raise newException(ValueError, "Prepared workspace identity changed")
      let fd = posix.open(bound.root.cstring, O_RDONLY or O_CLOEXEC)
      if fd < 0: raise newException(IOError, "Workspace inaccessible")
      defer: discard posix.close(fd)
      if $getFileInfo(FileHandle(fd)).id != bound.identity:
        raise newException(ValueError, "Workspace root changed")
      let anchor = "/proc/self/fd/" & $fd & "/."
      let limit = min(bound.cfg.maxReadBytes, bound.cfg.maxWriteBytes)
      let before = observeProjectEffect(anchor, bound.path, limit, bound.cfg.allowHidden)
      if before.exists != w{"existed"}.getBool or before.identity != w{"identity"}.getStr or
          before.revision != w{"before"}.getStr or before.isDirectory:
        raise newException(ValueError, "Prepared workspace preimage changed")
      let content = args["content"].getStr
      if before.exists:
        let original = projectText(anchor, bound.path, limit, bound.cfg.allowHidden)
        if sha256Hex(original) != w{"before"}.getStr:
          raise newException(ValueError, "Prepared workspace revision changed")
        let applied = applyNativeEdit(anchor, bound.path, original, content, limit)
        if applied.state != nesApplied: raise newException(IOError, applied.reason)
      else:
        changeProjectFile(anchor, bound.path, "", content, "", true, false, limit,
          allowHidden = bound.cfg.allowHidden)
      return "Successfully wrote " & $content.len & " bytes to " & bound.path
    else:
      raise newException(ValueError, "Governed workspace writes require Linux native file primitives")
  result = Tool(name:"workspaceWrite", description:"Write bounded UTF-8 text to an authorized workspace file.",
    schema:writeSchema(), securityLevel:secStandard, permissions:defaultWritePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      # Explicit trusted host API; not a governed action or recovery claim.
      return workspaceWriteWithConfig(resolve(), args["path"].getStr, args["content"].getStr,
        args{"allowOverwrite"}.getBool))
  when NimAgentPlatformLinux:
    result.effectContractId = "workspace-write-v1"
    result.effectPrepare = prepare
    result.preparedAction = mutate
    result.effectProbe = probe

# ── 1. Explicit `WorkspaceConfig` value overloads ──

proc workspaceListTool*(config: WorkspaceConfig): Tool =
  let cfg = config
  Tool(
    name: "workspaceList",
    description: "List files in the workspace directory recursively up to maxDepth and maxFiles limits.",
    schema: listSchema(),
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let p = if args.hasKey("path"): args["path"].getStr() else: "."
      let h = if args.hasKey("includeHidden"): args["includeHidden"].getBool() else: false
      return workspaceListWithConfig(cfg, p, h)
  )

proc workspaceReadTool*(config: WorkspaceConfig): Tool =
  let cfg = config
  Tool(
    name: "workspaceRead",
    description: "Read a file from the workspace safely within maxReadBytes.",
    schema: readSchema(),
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let p = args["path"].getStr()
      let mb = if args.hasKey("maxBytes"): args["maxBytes"].getInt() else: cfg.maxReadBytes
      return workspaceReadWithConfig(cfg, p, mb)
  )

proc workspaceWriteTool*(config: WorkspaceConfig): Tool =
  let cfg = config
  bindWorkspaceWrite(proc(): WorkspaceConfig = cfg)

proc workspaceSearchTool*(config: WorkspaceConfig): Tool =
  let cfg = config
  Tool(
    name: "workspaceSearch",
    description: "Search file names and text contents inside the workspace for a query substring.",
    schema: searchSchema(),
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let q = args["query"].getStr()
      let mr = if args.hasKey("maxResults"): args["maxResults"].getInt() else: 25
      return workspaceSearchWithConfig(cfg, q, mr)
  )

# ── 2. Shared `Workspace` ref overloads (follow live `agent.workspace` changes) ──

proc workspaceListTool*(ws: Workspace): Tool =
  let handle = if ws != nil: ws else: newWorkspace()
  Tool(
    name: "workspaceList",
    description: "List files in the workspace directory recursively up to maxDepth and maxFiles limits.",
    schema: listSchema(),
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let p = if args.hasKey("path"): args["path"].getStr() else: "."
      let h = if args.hasKey("includeHidden"): args["includeHidden"].getBool() else: false
      return workspaceListWithConfig(handle.config, p, h)
  )

proc workspaceReadTool*(ws: Workspace): Tool =
  let handle = if ws != nil: ws else: newWorkspace()
  Tool(
    name: "workspaceRead",
    description: "Read a file from the workspace safely within maxReadBytes.",
    schema: readSchema(),
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let p = args["path"].getStr()
      let mb = if args.hasKey("maxBytes"): args["maxBytes"].getInt() else: handle.config.maxReadBytes
      return workspaceReadWithConfig(handle.config, p, mb)
  )

proc workspaceWriteTool*(ws: Workspace): Tool =
  let handle = if ws != nil: ws else: newWorkspace()
  bindWorkspaceWrite(proc(): WorkspaceConfig = handle.config)

proc workspaceSearchTool*(ws: Workspace): Tool =
  let handle = if ws != nil: ws else: newWorkspace()
  Tool(
    name: "workspaceSearch",
    description: "Search file names and text contents inside the workspace for a query substring.",
    schema: searchSchema(),
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let q = args["query"].getStr()
      let mr = if args.hasKey("maxResults"): args["maxResults"].getInt() else: 25
      return workspaceSearchWithConfig(handle.config, q, mr)
  )

# ── 3. Zero-argument overloads (dynamically resolve `defaultWorkspaceConfig()` at call time) ──

proc workspaceListTool*(): Tool =
  Tool(
    name: "workspaceList",
    description: "List files in the workspace directory recursively up to maxDepth and maxFiles limits.",
    schema: listSchema(),
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let cfg = defaultWorkspaceConfig()
      let p = if args.hasKey("path"): args["path"].getStr() else: "."
      let h = if args.hasKey("includeHidden"): args["includeHidden"].getBool() else: false
      return workspaceListWithConfig(cfg, p, h)
  )

proc workspaceReadTool*(): Tool =
  Tool(
    name: "workspaceRead",
    description: "Read a file from the workspace safely within maxReadBytes.",
    schema: readSchema(),
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let cfg = defaultWorkspaceConfig()
      let p = args["path"].getStr()
      let mb = if args.hasKey("maxBytes"): args["maxBytes"].getInt() else: cfg.maxReadBytes
      return workspaceReadWithConfig(cfg, p, mb)
  )

proc workspaceWriteTool*(): Tool =
  bindWorkspaceWrite(proc(): WorkspaceConfig = defaultWorkspaceConfig())

proc workspaceSearchTool*(): Tool =
  Tool(
    name: "workspaceSearch",
    description: "Search file names and text contents inside the workspace for a query substring.",
    schema: searchSchema(),
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let cfg = defaultWorkspaceConfig()
      let q = args["query"].getStr()
      let mr = if args.hasKey("maxResults"): args["maxResults"].getInt() else: 25
      return workspaceSearchWithConfig(cfg, q, mr)
  )

proc newWorkspaceTools*(config: WorkspaceConfig): seq[Tool] =
  @[
    workspaceListTool(config),
    workspaceReadTool(config),
    workspaceWriteTool(config),
    workspaceSearchTool(config)
  ]

proc newWorkspaceTools*(ws: Workspace): seq[Tool] =
  @[
    workspaceListTool(ws),
    workspaceReadTool(ws),
    workspaceWriteTool(ws),
    workspaceSearchTool(ws)
  ]

proc newWorkspaceTools*(): seq[Tool] =
  ## Convenience helper returning all 4 sandboxed workspace tools following `defaultWorkspaceConfig()`.
  @[
    workspaceListTool(),
    workspaceReadTool(),
    workspaceWriteTool(),
    workspaceSearchTool()
  ]
