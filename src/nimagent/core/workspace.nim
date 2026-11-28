## nimagent - Core Workspace Model & Sandbox Validation
## ====================================================
## Manages the agent's default workspace location (`./workspace` by default,
## dynamically overridable via CLI `--workspace=...` or runtime config),
## shared `Workspace` handles, path traversal / symlink-escape prevention,
## and bounded sandboxed file operations.

import ../utils/json_compat
import std/[times, os, strutils]

const
  DefaultWorkspaceDirName* = "workspace"

var customDefaultWorkspaceRoot {.threadvar.}: string

proc getDefaultWorkspaceRoot*(): string =
  ## Returns the active default workspace directory.
  ## Defaults to `<currentDir>/workspace` unless overridden at runtime (e.g., via CLI `--workspace`).
  if customDefaultWorkspaceRoot.len > 0:
    return customDefaultWorkspaceRoot
  return os.getCurrentDir() / DefaultWorkspaceDirName

proc setDefaultWorkspaceRoot*(root: string) =
  ## Updates the process-wide default workspace directory in RAM (pass `""` to reset).
  customDefaultWorkspaceRoot = root.strip()

type
  WorkspaceConfig* = object
    root*: string
    maxReadBytes*: int
    maxWriteBytes*: int
    allowOverwrite*: bool
    listAllowed*: proc(path: string): bool {.closure.} ## Host filter applied before listing or descending.
    rejectSymlinks*: bool ## Refuse symbolic links in both selected paths and directory enumeration.
    allowHidden*: bool
    maxDepth*: int
    maxFiles*: int

  Workspace* = ref object
    ## Shared heap handle allowing runtime/CLI updates to propagate immediately to bound tools.
    config*: WorkspaceConfig

proc defaultWorkspaceConfig*(root: string = ""): WorkspaceConfig =
  WorkspaceConfig(
    root: (if root.strip().len > 0: root.strip() else: getDefaultWorkspaceRoot()),
    maxReadBytes: 1024 * 1024,   # 1 MiB
    maxWriteBytes: 1024 * 1024,  # 1 MiB
    allowOverwrite: false,
    allowHidden: false,
    maxDepth: 3,
    maxFiles: 100
  )

proc newWorkspace*(root: string = ""): Workspace =
  Workspace(config: defaultWorkspaceConfig(root))

proc newWorkspace*(config: WorkspaceConfig): Workspace =
  Workspace(config: config)

proc setRoot*(ws: Workspace, root: string) =
  if ws != nil:
    ws.config.root = if root.strip().len > 0: root.strip() else: getDefaultWorkspaceRoot()

proc isWithinRoot(candidateAbs, rootAbs: string): bool =
  let normRoot = rootAbs.strip(trailing = true, chars = {DirSep, AltSep})
  let normCand = candidateAbs.strip(trailing = true, chars = {DirSep, AltSep})
  if normCand == normRoot:
    return true
  return normCand.startsWith(normRoot & $DirSep)

proc resolveSafeRealPath*(targetPath: string): string =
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

  if config.rejectSymlinks:
    var current = absRoot
    for part in rawParts:
      current = current / part
      if symlinkExists(current): return (false, "Symbolic links are disabled for this workspace.")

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
    if config.rejectSymlinks and kind in {pcLinkToDir, pcLinkToFile}: continue
    let entryName = extractFilename(entryPath)
    if not config.allowHidden and entryName.len > 0 and entryName[0] == '.':
      continue
    let relPath = relativePath(entryPath, baseRoot).replace('\\', '/')
    if config.listAllowed != nil and not config.listAllowed(relPath): continue
    let realEntry = resolveSafeRealPath(entryPath)
    let realRoot = resolveSafeRealPath(baseRoot)
    if not isWithinRoot(realEntry, realRoot):
      continue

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

proc workspaceListWithConfig*(config: WorkspaceConfig, path: string = ".", includeHidden: bool = false): string =
  try:
    var cfg = config
    if includeHidden:
      cfg.allowHidden = true

    if not dirExists(cfg.root):
      createDir(cfg.root)

    let cleanRel = if path.strip().len == 0: "." else: path
    if cleanRel != ".":
      if cfg.listAllowed != nil and not cfg.listAllowed(cleanRel): return "Error: Listing denied"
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
