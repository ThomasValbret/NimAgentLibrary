## Host-owned directories. The wire carries only aliases, never filesystem paths.
import std/[asyncdispatch, json, os, options, strutils, sysrand]
import ../agent
import ../core/features
import ../controls/declarations
import ../storage/posix_perms
import ./recording
export recording

type
  RemoteFolder* = tuple[name, path: string]
  OperatorLog = ref object of ManagedLog
    directory, file: string
    failed: bool

proc uniqueName(): string =
  var salt: array[16, byte]
  if not urandom(salt): raise newException(IOError, "Cannot allocate a destination")
  for b in salt: result.add(toHex(b, 2))

proc verified(path: string): string =
  if not dirExists(path) or symlinkExists(path) or path != expandFilename(path):
    raise newException(ValueError, "Pre-create and protect directories on the agent host")
  path

proc destinations(paths: seq[RemoteFolder]): seq[RemoteFolder] =
  var names: seq[string]
  for entry in paths:
    if entry.name.len notin 1..48 or not entry.name.allCharsInSet(IdentChars + {'-', '.'}) or
        entry.name in names or entry.name in [".", ".."]:
      raise newException(ValueError, "Choose unique public directory aliases")
    names.add(entry.name)
    result.add((entry.name, verified(absolutePath(entry.path).normalizedPath)))

method writeEvent(sink: OperatorLog, ev: JournalEvent) =
  if sink.file.len == 0 or sink.failed or not sink.level.records(ev.kind): return
  try:
    discard verified(sink.directory)
    if symlinkExists(sink.file): raise newException(IOError, "Refusing symbolic link")
    let f = openDurable(sink.file, true, sspFlush)
    defer: f.close()
    f.writeLine($eventToDiagnosticJson(ev, demMetadata))
  except CatchableError:
    sink.failed = true

proc backup(a: Agent, directory: string): string =
  ## Native metadata records absolute paths. Write at the final location
  ## and mark the copy complete only after closing the single writer.
  let folder = "session-" & uniqueName()
  let target = verified(directory) / folder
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

proc remoteFolders*(workspaces: seq[RemoteFolder] = @[], traces: seq[RemoteFolder] = @[],
    backups: seq[RemoteFolder] = @[]): ControlModule =
  ## Explicit opt-in. Workspaces affect only tools bound to the mutable workspace.
  let binding = RemoteCommands(label: "Emplacements")
  proc addPicker(id, label: string, folders: seq[RemoteFolder]) =
    if folders.len == 0: return
    var names: seq[string]
    for folder in folders: names.add(folder.name)
    let key = "operator." & id
    var item = declareControl[string](id, label, {cmRemote},
      proc(a: Agent, name: string, channel: ControlMode): Future[string] {.async.} =
        let path = verified(folders[names.find(name)].path)
        a.prepareSetting(channel, id, a.localPreference(key), name)
        case id
        of "workspace-folder":
          a.applyRuntimeConfig(%*{"workspace": path}, channel)
        of "trace-folder":
          for sink in a.journal.sinks:
            if sink of OperatorLog:
              let log = OperatorLog(sink)
              log.directory = path
              log.file = path / ("trace-" & uniqueName() & ".jsonl")
              log.failed = false
        else: discard
        a.setLocalPreference(key, name)
        return label & " = " & name,
      accepts = proc(name: string): bool = name in names)
    item.choices = names
    binding.declarations.add(item.asSetting(dlDetailed, proc(a: Agent): string =
      if id == "trace-folder":
        for sink in a.journal.sinks:
          if sink of OperatorLog and OperatorLog(sink).failed: return "Erreur d’écriture"
      a.localPreference(key), handlerRecordsReceipt = true, liveRemote = true))
  let roots = destinations(workspaces)
  when not NimAgentWithWorkspace:
    if roots.len > 0: raise newException(ValueError, "Workspace unavailable in this build")
  for root in roots: binding.workspacePaths.add(root.path)
  addPicker("workspace-folder", "Espace de travail", roots)
  addPicker("trace-folder", "Traces JSONL", destinations(traces))
  let copies = destinations(backups)
  addPicker("backup-folder", "Sauvegardes", copies)
  if traces.len > 0:
    binding.attach = proc(a: Agent) =
      a.journal.addSink(OperatorLog(name: "operator-jsonl", enabled: true,
        mode: jsmBestEffort, level: a.recordingLevel))
  if copies.len > 0:
    binding.declarations.add(declareCommand("backup-now", "Sauvegarder la session", {cmRemote},
      proc(a: Agent, channel: ControlMode): Future[string] {.async.} =
        if a.recordingLevel == rlAnonymous:
          raise newException(ValueError, "Recording disabled")
        let name = a.localPreference("operator.backup-folder")
        for folder in copies:
          if name == folder.name:
            a.prepareSetting(channel, "backup-now", "", name)
            return "Sauvegarde · " & name & "/" & a.backup(folder.path)
        raise newException(ValueError, "Select a backup destination first")))
  if binding.declarations.len == 0: raise newException(ValueError, "Choose at least one folder")
  ControlModule(binding: binding, commands: binding.declarations)
