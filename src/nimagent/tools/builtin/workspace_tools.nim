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
  Tool(
    name: "workspaceWrite",
    description: "Write content to a file inside the workspace. Overwrite disabled by default.",
    schema: writeSchema(),
    securityLevel: secStandard,
    permissions: defaultWritePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let p = args["path"].getStr()
      let c = args["content"].getStr()
      let ov = if args.hasKey("allowOverwrite"): args["allowOverwrite"].getBool() else: false
      return workspaceWriteWithConfig(cfg, p, c, ov)
  )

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
  Tool(
    name: "workspaceWrite",
    description: "Write content to a file inside the workspace. Overwrite disabled by default.",
    schema: writeSchema(),
    securityLevel: secStandard,
    permissions: defaultWritePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let p = args["path"].getStr()
      let c = args["content"].getStr()
      let ov = if args.hasKey("allowOverwrite"): args["allowOverwrite"].getBool() else: false
      return workspaceWriteWithConfig(handle.config, p, c, ov)
  )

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
  Tool(
    name: "workspaceWrite",
    description: "Write content to a file inside the workspace. Overwrite disabled by default.",
    schema: writeSchema(),
    securityLevel: secStandard,
    permissions: defaultWritePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let cfg = defaultWorkspaceConfig()
      let p = args["path"].getStr()
      let c = args["content"].getStr()
      let ov = if args.hasKey("allowOverwrite"): args["allowOverwrite"].getBool() else: false
      return workspaceWriteWithConfig(cfg, p, c, ov)
  )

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
