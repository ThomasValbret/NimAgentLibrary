## Workspace Tool - Sandboxed File Operations
## Safe, configurable file list, read, write, and search tools confined to a workspace root.
## Enforces:
## - Relative paths only (absolute paths rejected)
## - `..` traversal and symlink escape prevention
## - Hidden files rejected by default
## - Max read/write byte caps & maxDepth / maxFiles recursion bounds
## - Overwrite disabled by default

import ../../utils/async_compat
import ../../utils/json_compat
import ../registry
import ../permissions
import std/[times, os, strutils]

type
  WorkspaceConfig* = object
    root*: string
    maxReadBytes*: int
    maxWriteBytes*: int
    allowOverwrite*: bool
    allowHidden*: bool
    maxDepth*: int
    maxFiles*: int

proc defaultWorkspaceConfig*(root: string = ""): WorkspaceConfig =
  WorkspaceConfig(
    root: (if root.len > 0: root else: os.getCurrentDir() / "workspace"),
    maxReadBytes: 1024 * 1024,   # 1 MiB
    maxWriteBytes: 1024 * 1024,  # 1 MiB
    allowOverwrite: false,
    allowHidden: false,
    maxDepth: 3,
    maxFiles: 100
  )

proc isWithinRoot(candidateAbs, rootAbs: string): bool =
  let normRoot = rootAbs.strip(trailing = true, chars = {DirSep, AltSep})
  let normCand = candidateAbs.strip(trailing = true, chars = {DirSep, AltSep})
  if normCand == normRoot:
    return true
  return normCand.startsWith(normRoot & $DirSep)

proc resolveSafeRealPath(targetPath: string): string =
  ## Resolves symlinks on the deepest existing ancestor to prevent symlink escapes.
  var existing = targetPath
  var tailParts: seq[string] = @[]
  while existing.len > 0 and not fileExists(existing) and not dirExists(existing) and not symlinkExists(existing):
    let (parent, name) = splitPath(existing)
    if parent == existing or name.len == 0:
      break
    tailParts.add(name)
    existing = parent

  var baseReal = existing
  if fileExists(existing) or dirExists(existing):
    try:
      baseReal = expandFilename(existing)
    except OSError:
      baseReal = absolutePath(existing)
  elif symlinkExists(existing):
    # Dangling symlink: resolve link target relative to parent
    let linkTarget = expandSymlink(existing)
    baseReal = if isAbsolute(linkTarget): normalizedPath(linkTarget)
               else: normalizedPath(parentDir(existing) / linkTarget)
  else:
    baseReal = absolutePath(existing)

  result = baseReal
  for i in countdown(tailParts.high, 0):
    result = result / tailParts[i]
  result = normalizedPath(result)

proc validateWorkspacePath*(config: WorkspaceConfig, path: string): tuple[isValid: bool, error: string] =
  ## Validates a workspace-relative path against traversal, hidden-file, and symlink-escape rules.
  if path.strip().len == 0:
    return (false, "Empty path is not allowed.")

  if isAbsolute(path):
    return (false, "Absolute paths are not allowed. Use relative paths within the workspace.")

  let rawParts = path.split({'/', '\\'})
  for part in rawParts:
    if part == "..":
      return (false, "Path traversal (..) is not allowed.")
    if not config.allowHidden and part.len > 0 and part != "." and part[0] == '.':
      return (false, "Hidden files/directories are not allowed by default.")

  let absRoot =
    if dirExists(config.root):
      try: expandFilename(config.root)
      except OSError: absolutePath(config.root)
    else:
      absolutePath(config.root)

  let fullCandidate = normalizedPath(absRoot / path)
  if not isWithinRoot(fullCandidate, absRoot):
    return (false, "Path escapes workspace root.")

  let realCandidate = resolveSafeRealPath(fullCandidate)
  if not isWithinRoot(realCandidate, absRoot):
    return (false, "Symlink target escapes workspace root.")

  return (true, "")

proc listDirectoryBounded(
  baseRoot, currentDir: string,
  config: WorkspaceConfig,
  currentDepth: int,
  entries: var seq[JsonNode]
) =
  if entries.len >= config.maxFiles or currentDepth > config.maxDepth:
    return

  for kind, entryPath in walkDir(currentDir):
    if entries.len >= config.maxFiles:
      break
    let entryName = extractFilename(entryPath)
    if not config.allowHidden and entryName.len > 0 and entryName[0] == '.':
      continue
    # Skip symlinks escaping root
    let realEntry = resolveSafeRealPath(entryPath)
    let realRoot = resolveSafeRealPath(baseRoot)
    if not isWithinRoot(realEntry, realRoot):
      continue

    let relPath = relativePath(entryPath, baseRoot).replace('\\', '/')
    let isDir = kind in {pcDir, pcLinkToDir}
    let isFile = kind in {pcFile, pcLinkToFile}
    let entry = %*{
      "name": entryName,
      "path": relPath,
      "type": (if isDir: "directory" else: "file"),
      "size": (if isFile: getFileSize(entryPath) else: 0),
      "modified": (if isFile: times.format(times.local(getLastModificationTime(entryPath)), "yyyy-MM-dd HH:mm:ss") else: "")
    }
    entries.add(entry)

    if isDir and currentDepth < config.maxDepth and entries.len < config.maxFiles:
      listDirectoryBounded(baseRoot, entryPath, config, currentDepth + 1, entries)

# =============================================================================
# Configurable Tool Constructors + Default Direct Procedures
# =============================================================================

proc workspaceListWithConfig*(config: WorkspaceConfig, path: string = ".", includeHidden: bool = false): string =
  try:
    var cfg = config
    if includeHidden and config.allowHidden:
      cfg.allowHidden = true
    elif includeHidden:
      cfg.allowHidden = true

    if not dirExists(cfg.root):
      createDir(cfg.root)

    let cleanRel = if path.strip().len == 0: "." else: path
    if cleanRel != ".":
      let (isValid, errorMsg) = validateWorkspacePath(cfg, cleanRel)
      if not isValid:
        return "Error: " & errorMsg

    let fullPath = normalizedPath(cfg.root / cleanRel)
    if not dirExists(fullPath):
      return "Error: Directory does not exist: " & path

    var entries: seq[JsonNode] = @[]
    listDirectoryBounded(cfg.root, fullPath, cfg, 1, entries)
    return $(%*entries)
  except CatchableError as e:
    return "Error listing workspace: " & e.msg

proc workspaceReadWithConfig*(config: WorkspaceConfig, path: string, maxBytes: int = 1048576): string =
  try:
    var cfg = config
    if maxBytes > 0:
      cfg.maxReadBytes = min(maxBytes, config.maxReadBytes)

    if not dirExists(cfg.root):
      createDir(cfg.root)

    let (isValid, errorMsg) = validateWorkspacePath(cfg, path)
    if not isValid:
      return "Error: " & errorMsg

    let fullPath = normalizedPath(cfg.root / path)
    if not fileExists(fullPath):
      return "Error: File does not exist: " & path

    let fileSize = getFileSize(fullPath)
    if fileSize > cfg.maxReadBytes:
      return "Error: File too large (" & $fileSize & " bytes). Max: " & $cfg.maxReadBytes & " bytes."

    return readFile(fullPath)
  except CatchableError as e:
    return "Error reading file: " & e.msg

proc workspaceWriteWithConfig*(config: WorkspaceConfig, path: string, content: string, allowOverwrite: bool = false): string =
  try:
    var cfg = config
    cfg.allowOverwrite = config.allowOverwrite or allowOverwrite

    if content.len > cfg.maxWriteBytes:
      return "Error: Content too large (" & $content.len & " bytes). Max: " & $cfg.maxWriteBytes & " bytes."

    if not dirExists(cfg.root):
      createDir(cfg.root)

    let (isValid, errorMsg) = validateWorkspacePath(cfg, path)
    if not isValid:
      return "Error: " & errorMsg

    let fullPath = normalizedPath(cfg.root / path)
    let parent = parentDir(fullPath)

    if fileExists(fullPath) and not cfg.allowOverwrite:
      return "Error: File already exists and overwrite is disabled. Use allowOverwrite=true to replace."

    if not dirExists(parent):
      createDir(parent)

    writeFile(fullPath, content)
    return "Successfully wrote " & $content.len & " bytes to " & path
  except CatchableError as e:
    return "Error writing file: " & e.msg

proc workspaceSearchWithConfig*(config: WorkspaceConfig, query: string, maxResults: int = 25): string =
  try:
    if query.strip().len == 0:
      return "Error: Search query must not be empty."
    if not dirExists(config.root):
      createDir(config.root)

    let needle = query.toLowerAscii()
    var matches: seq[JsonNode] = @[]
    var entries: seq[JsonNode] = @[]
    listDirectoryBounded(config.root, config.root, config, 1, entries)

    let cap = max(1, min(maxResults, 100))
    for item in entries:
      if matches.len >= cap:
        break
      if item["type"].getStr() != "file":
        continue
      let relPath = item["path"].getStr()
      let fullPath = config.root / relPath
      if getFileSize(fullPath) > config.maxReadBytes:
        continue
      let text = readFile(fullPath)
      var lineNo = 0
      for line in text.splitLines():
        inc lineNo
        if needle in line.toLowerAscii() or needle in relPath.toLowerAscii():
          matches.add(%*{
            "path": relPath,
            "line": lineNo,
            "snippet": (if line.len > 200: line[0 ..< 200] & "..." else: line)
          })
          if matches.len >= cap:
            break

    return $(%*matches)
  except CatchableError as e:
    return "Error searching workspace: " & e.msg

proc workspaceList*(path: string = ".", includeHidden: bool = false): Future[string] {.async.} =
  return workspaceListWithConfig(defaultWorkspaceConfig(), path, includeHidden)

proc workspaceRead*(path: string, maxBytes: int = 1048576): Future[string] {.async.} =
  return workspaceReadWithConfig(defaultWorkspaceConfig(), path, maxBytes)

proc workspaceWrite*(path: string, content: string, allowOverwrite: bool = false): Future[string] {.async.} =
  return workspaceWriteWithConfig(defaultWorkspaceConfig(), path, content, allowOverwrite)

proc workspaceSearch*(query: string, maxResults: int = 25): Future[string] {.async.} =
  return workspaceSearchWithConfig(defaultWorkspaceConfig(), query, maxResults)

proc workspaceListTool*(config: WorkspaceConfig = defaultWorkspaceConfig()): Tool =
  let cfg = config
  let schema = %*{
    "type": "object",
    "properties": {
      "path": {"type": "string"},
      "includeHidden": {"type": "boolean"}
    },
    "required": []
  }
  Tool(
    name: "workspaceList",
    description: "List files in the workspace directory recursively up to maxDepth and maxFiles limits.",
    schema: schema,
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let p = if args.hasKey("path"): args["path"].getStr() else: "."
      let h = if args.hasKey("includeHidden"): args["includeHidden"].getBool() else: false
      return workspaceListWithConfig(cfg, p, h)
  )

proc workspaceReadTool*(config: WorkspaceConfig = defaultWorkspaceConfig()): Tool =
  let cfg = config
  let schema = %*{
    "type": "object",
    "properties": {
      "path": {"type": "string"},
      "maxBytes": {"type": "integer"}
    },
    "required": ["path"]
  }
  Tool(
    name: "workspaceRead",
    description: "Read a file from the workspace safely within maxReadBytes.",
    schema: schema,
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let p = args["path"].getStr()
      let mb = if args.hasKey("maxBytes"): args["maxBytes"].getInt() else: cfg.maxReadBytes
      return workspaceReadWithConfig(cfg, p, mb)
  )

proc workspaceWriteTool*(config: WorkspaceConfig = defaultWorkspaceConfig()): Tool =
  let cfg = config
  let schema = %*{
    "type": "object",
    "properties": {
      "path": {"type": "string"},
      "content": {"type": "string"},
      "allowOverwrite": {"type": "boolean"}
    },
    "required": ["path", "content"]
  }
  Tool(
    name: "workspaceWrite",
    description: "Write content to a file inside the workspace. Overwrite disabled by default.",
    schema: schema,
    securityLevel: secStandard,
    permissions: defaultWritePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let p = args["path"].getStr()
      let c = args["content"].getStr()
      let ov = if args.hasKey("allowOverwrite"): args["allowOverwrite"].getBool() else: false
      return workspaceWriteWithConfig(cfg, p, c, ov)
  )

proc workspaceSearchTool*(config: WorkspaceConfig = defaultWorkspaceConfig()): Tool =
  let cfg = config
  let schema = %*{
    "type": "object",
    "properties": {
      "query": {"type": "string"},
      "maxResults": {"type": "integer"}
    },
    "required": ["query"]
  }
  Tool(
    name: "workspaceSearch",
    description: "Search file names and text contents inside the workspace for a query substring.",
    schema: schema,
    securityLevel: secStandard,
    permissions: defaultSafePermissions(),
    action: proc(args: JsonNode): Future[string] {.async.} =
      let q = args["query"].getStr()
      let mr = if args.hasKey("maxResults"): args["maxResults"].getInt() else: 25
      return workspaceSearchWithConfig(cfg, q, mr)
  )

proc newWorkspaceTools*(config: WorkspaceConfig = defaultWorkspaceConfig()): seq[Tool] =
  ## Convenience helper returning all 4 sandboxed workspace tools configured with `config`.
  @[
    workspaceListTool(config),
    workspaceReadTool(config),
    workspaceWriteTool(config),
    workspaceSearchTool(config)
  ]
