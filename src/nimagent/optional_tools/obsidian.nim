## Obsidian notes — writes only inside a host-authorized vault root.
## Origine hardcoded `obsidian/`; this port requires an explicit vault path.
import std/[os, strutils]
import ../utils/async_compat
import ../utils/json_compat
import ../core/workspace
import ../tools/registry
import ../tools/permissions
import ./external_runner

proc sanitizeNoteTitle*(title: string): string =
  result = title.strip()
  if result.len == 0: result = "untitled"
  for ch in ['/', '\\', '\0', ':']:
    result = result.replace($ch, "_")
  if not result.endsWith(".md"):
    result &= ".md"

proc saveObsidianNote*(vaultRoot: string, title: string, content: string,
    allowOverwrite: bool = false): string =
  if vaultRoot.strip().len == 0:
    return outcomeJson(eokDenied, "vaultRoot is required (authorized workspace)")
  if content.len == 0:
    return outcomeJson(eokFailure, "content is empty")
  var cfg = defaultWorkspaceConfig(vaultRoot)
  cfg.allowOverwrite = allowOverwrite
  cfg.maxWriteBytes = max(cfg.maxWriteBytes, content.len)
  let fileName = sanitizeNoteTitle(title)
  let (ok, err) = validateWorkspacePath(cfg, fileName)
  if not ok:
    return outcomeJson(eokDenied, err)
  if not dirExists(cfg.root):
    createDir(cfg.root)
  let absolute = cfg.root / fileName
  if fileExists(absolute) and not allowOverwrite:
    return outcomeJson(eokDenied, "Note already exists and overwrite is disabled: " & fileName)
  writeFile(absolute, content)
  outcomeJson(eokOk, "saved", absolute)

proc obsidianSaveNoteTool*(vaultRoot: string, allowOverwrite: bool = false): Tool =
  ## Host must pass the authorized vault directory; never invents a relative `obsidian/`.
  if vaultRoot.strip().len == 0:
    raise newException(ValueError, "obsidianSaveNoteTool requires an authorized vaultRoot")
  let root = vaultRoot
  let overwrite = allowOverwrite
  let schema = %*{
    "type": "object",
    "properties": {
      "title": {"type": "string"},
      "content": {"type": "string"},
      "allowOverwrite": {"type": "boolean"}
    },
    "required": ["title", "content"],
    "additionalProperties": false
  }
  proc action(args: JsonNode): Future[string] {.async.} =
    let ow = args{"allowOverwrite"}.getBool(overwrite)
    return saveObsidianNote(root, args{"title"}.getStr(""), args{"content"}.getStr(""), ow)
  Tool(
    name: "obsidianSaveNote",
    description: "Save a Markdown note inside the host-authorized Obsidian vault root.",
    schema: schema,
    securityLevel: secStandard,
    permissions: defaultWritePermissions(),
    action: action
  )
