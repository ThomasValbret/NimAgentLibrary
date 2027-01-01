## Shared local session backup. The caller owns the location and the idle session.
import std/[json, options, os, strutils, sysrand]
import ../agent
import ./posix_perms

proc uniqueCopyName*(): string =
  var salt: array[16, byte]
  if not urandom(salt): raise newException(IOError, "Cannot allocate a destination")
  for b in salt: result.add(toHex(b, 2))

proc verifiedDirectory*(path: string): string =
  if not dirExists(path) or symlinkExists(path) or path != expandFilename(path):
    raise newException(ValueError, "Pre-create and protect directories on the agent host")
  path

proc saveSessionCopy*(a: Agent, directory: string): string =
  ## Native metadata records absolute paths. Write at the final location
  ## and mark the copy complete only after closing the single writer.
  a.requireModuleIdle()
  let folder = "session-" & uniqueCopyName()
  let target = verifiedDirectory(directory) / folder
  if symlinkExists(target) or dirExists(target) or fileExists(target):
    raise newException(ValueError, "Destination already exists")
  let records = a.storage.listRecords()
  if records.len > 50000: raise newException(ValueError, "Use a host-managed archive")
  var artifacts = a.session.artifactIds
  for record in records:
    let id = record.payload{"artifactId"}.getStr()
    if id.len > 0 and id notin artifacts: artifacts.add(id)
  var size = 0'i64
  for id in artifacts:
    let info = a.storage.getArtifactMeta(id)
    if info.isNone: raise newException(ValueError, "Missing session artifact")
    size += info.get.byteSize
    if size > 64 * 1024 * 1024: raise newException(ValueError, "Use a host-managed archive")
  createDurableDir(target)
  let copy = newFileStorageBackend(target, a.session.sessionId, sspFlush)
  try:
    for id in artifacts:
      let meta = a.storage.getArtifactMeta(id).get
      discard copy.putArtifact(meta.sessionId, meta.runId, meta.actionId, meta.toolName,
        a.storage.getArtifactRaw(id), meta.status, meta.exitCode, id)
    for record in records:
      discard copy.appendRecord(record.kind, record.recordId, record.payload, record.timestampMs)
  finally:
    copy.close()
  let marker = openDurable(target / "COMPLETE", false, sspFlush)
  defer: marker.close()
  marker.writeLine(a.session.sessionId)
  folder

proc savedSessionId*(directory: string): string =
  ## Validate the selected directory before a constructor can create a new store.
  let folder = verifiedDirectory(directory)
  let marker = folder / "COMPLETE"
  if symlinkExists(marker) or not fileExists(marker) or getFileSize(marker) > 102:
    raise newException(ValueError, "Not a complete session copy")
  result = readFile(marker).strip()
  if result.len notin 1..100 or not result.allCharsInSet(IdentChars + {'-'}):
    raise newException(ValueError, "Invalid session id")
  let session = verifiedDirectory(folder / result)
  discard verifiedDirectory(session / "artifacts")
  let records = session / "records.jsonl"
  if symlinkExists(records) or not fileExists(records) or getFileSize(records) == 0:
    raise newException(ValueError, "No persisted records")

proc sessionCopyLocation*(directory: string): tuple[folder, id: string] =
  ## GTK can select the sole child of the folder the operator opened.
  ## Require that exact child to be the session named by its parent's marker.
  let selected = verifiedDirectory(directory)
  if fileExists(selected / "COMPLETE"): return (selected, savedSessionId(selected))
  let parent = selected.parentDir
  let id = savedSessionId(parent)
  if parent / id != selected: raise newException(ValueError, "Choose the marked copy")
  (parent, id)
