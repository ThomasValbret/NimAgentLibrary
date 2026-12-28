## Reusable, opt-in working tools on the shared workspace execution boundaries.
## A bound Session owns all artifacts. No agent runtime or demonstration is imported.
import std/[os, strutils, options, json, monotimes, unicode, tempfiles, sequtils]
import ../utils/async_compat
import ../providers/base
import ../messages
import ../core/[workspace, procedure]
import ../memory/session
import ../storage/backend
import ../runtime/[errors, journal]
import ./edit_formats
import ../core/runtime
import ./registry
import ./permissions
import ../workspace/[types, fingerprint, patch_guard, runner, access, native_edit, project_files, project_policy]
import ./builtin/workspace_tools

export project_policy
export EditStrategy, EditPresentation
export WorkspaceMandate, ApprovedCommandSpec, ApprovedCommandRole
import ../utils/platform

const
  WorkReadToolName* = "workRead"
  WorkSearchToolName* = "workSearch"
  WorkEditToolName* = "workEdit"
  SeparateEditNames* = ["workEditExact", "workEditHashline", "workEditPatch"]
  WorkCommandToolName* = "workCommand"

type
  WorkToolLimits* = object
    maxReadBytes*: int = 4096
    maxReadLines*: int = 80
    defaultReadLines*: int ## 0 inherits maxReadLines; explicit requests retain the hard ceiling.
    maxFileBytes*: int = 1048576
    maxSearchFiles*: int = 100
    maxSearchResults*: int = 25
    maxInlineOutputBytes*: int = 1024
    maxCommandOutputBytes*: int = 1048576
    nativeEdit*: bool
    enrichedFeedback*: bool
    pairedAnchors*: bool  ## Opt in to workRead rows of [numbered anchor, source line].
    allowHidden*: bool = false

  EditActions = tuple[read, edit, guardedPatch: ToolAction, prepare: EffectPrepare]

  WorkEditor* = ref object
    presentation: EditPresentation
    pinned: Option[EditStrategy]
    strategy: EditStrategy
    session: Session
    active: EditActions
    actionsFor: proc(strategy: EditStrategy): EditActions {.closure.}

  ProjectPermission* = enum pfEdit, pfCreate, pfMove, pfDelete

  WorkToolState = ref object
    project: bool
    policy: ProjectFilePolicy
    mandate: WorkspaceMandate
    session: Session
    limits: WorkToolLimits
    workspace: WorkspaceConfig
    clock: WorkspaceClockProc
    repositoryIdentity: string
    workspaceLock: string
    sequence: int
    runId: string

proc newWorkEditor*(strategy = esExact, presentation = epStandard): WorkEditor =
  if (presentation == epCompactHashline and strategy != esHashline) or
      (presentation == epSeparateEditors and strategy != esDeclared):
    raise newException(ValueError, "Incompatible work editor strategy and presentation")
  WorkEditor(strategy: strategy, presentation: presentation)

proc activeStrategy*(editor: WorkEditor): EditStrategy = editor.strategy

proc requireIdleEditor*(agent: Agent) =
  if agent == nil or agent.session == nil or agent.session.advancingGoal or agent.session.isSessionRunBusy:
    raise newException(ValueError, "Working tools require an idle agent")
  if agent.journal != nil and agent.journal.indeterminateActions.len > 0:
    raise newException(ValueError, "Reconcile the outstanding session action before selecting an editor")

proc readDescription(paired: bool): string =
  if paired:
    return "Read a repository-relative path. Each anchoredLines row is [anchor, source text]. Copy the exact first string into first or last. Never include anchors in replacement text. Use revision as expectedRevision. An incomplete partialLine has no anchor."
  "Read bounded UTF-8 text, numbered anchors for complete returned lines, and the full SHA-256 file revision. path is relative to the repository, not an absolute path or catalogue ref."

proc changeEditStrategy(editor: WorkEditor, agent: Agent, strategy: EditStrategy, pin: bool) =
  agent.requireIdleEditor()
  if editor == nil or editor.presentation != epStandard or editor.session != agent.session or not agent.tools.hasTool(WorkEditToolName) or
      not agent.tools.hasTool(WorkReadToolName):
    raise newException(ValueError, "Strategy switch requires the idle bound agent")
  if agent.behavior == nil and agent.session.getFact(BehaviorFact).len > 0:
    raise newException(ValueError, "Reattach the saved behavior before switching the editor")
  if agent.behavior != nil and agent.behavior.editorContract.len > 0 and
      (agent.behavior.editorContract != ($strategy)[2..^1].toLowerAscii or
       (pin and not agent.behavior.editorOverride)):
    raise newException(ValueError, "Reconfigure the editing policy with overrideTechnique before switching")
  var edit = agent.tools.getTool(WorkEditToolName)
  var read = agent.tools.getTool(WorkReadToolName)
  if edit.action != editor.active.edit or read.action != editor.active.read:
    raise newException(ValueError, "Registered tools belong to another binding")
  let actions = editor.actionsFor(strategy)
  read.action = actions.read
  # The host's read presentation is independent of the selected editor.
  edit.guardedPatchAction = actions.guardedPatch
  edit.action = actions.edit
  edit.effectPrepare = actions.prepare
  edit.effectContractId = "work-edit-v1:" & $strategy
  edit.schema = editSchema(strategy)
  edit.description = editDescription(strategy)
  if pin or editor.pinned.isSome:
    agent.session.setFact("_nimagent.editor.pin", $strategy)
    editor.pinned = some(strategy)
  agent.tools.register(read)
  agent.tools.register(edit)
  editor.active = actions
  editor.strategy = strategy

proc selectEditStrategy*(editor: WorkEditor, agent: Agent, strategy: EditStrategy) =
  editor.changeEditStrategy(agent, strategy, pin = false)

proc forcedStrategy*(editor: WorkEditor): Option[EditStrategy] = editor.pinned

proc forceEditStrategy*(editor: WorkEditor, agent: Agent, strategy: EditStrategy) =
  editor.changeEditStrategy(agent, strategy, pin = true)

proc releaseEditStrategy*(editor: WorkEditor, agent: Agent) =
  agent.requireIdleEditor()
  if editor.session != agent.session: raise newException(ValueError,"Unbound editor")
  agent.session.setFact("_nimagent.editor.pin","")
  editor.pinned = none(EditStrategy)

proc defaultWorkToolLimits*(): WorkToolLimits = WorkToolLimits()

proc approvedCommand*(
  commandId, executable: string,
  args: seq[string] = @[],
  workingDir: string = ".",
  timeoutMs: int = 30_000,
  envAllowlist: seq[string] = @[]
): ApprovedCommandSpec =
  ## Host-provided argv declaration. The model chooses its id, never edits argv/cwd/timeout.
  ApprovedCommandSpec(commandId: commandId, executable: executable, args: args,
    workingDirRel: workingDir, timeoutMs: timeoutMs, envAllowlist: envAllowlist,
    role: acrReproduceTargeted)

proc timestamp(state: WorkToolState): int64 =
  if state.clock != nil: state.clock() else: nowUnixMs()

proc failure(code, message: string, status: string = "denied"): JsonNode =
  %*{"status": status, "code": code, "message": message, "artifactId": "",
    "stdout": "", "stderr": "", "exitCode": -1}

proc verifyActive(state: WorkToolState) =
  let mandate = state.mandate
  if mandate.expiresAtMs > 0 and state.timestamp() > mandate.expiresAtMs:
    raise newException(WorkspaceMandateExpiredError, "Work mandate expired before tool invocation.")
  let expected = state.repositoryIdentity
  let actual = resolveCanonicalGitCommonDir(mandate.worktreePath)
  if expected.len == 0 or actual != expected:
    raise newException(WorkspaceMandateError, "Worktree repository identity changed.")
  if state.project: return
  let head = runGit(mandate.worktreePath, ["rev-parse", "--verify", "HEAD^{commit}"])
  if head.launchFailed or head.timedOut or head.exitCode != 0 or
     head.output.strip().toLowerAscii() != mandate.baseCommit.toLowerAscii():
    raise newException(WorkspaceMandateError, "Worktree HEAD differs from the bound base commit.")

proc readablePath(state: WorkToolState, raw: string, access = paRead): string =
  let check = validateWorkspacePath(state.workspace, raw)
  if not check.isValid:
    raise newException(WorkspaceMandateError, check.error)
  if raw.find({'\n', '\r', '\t', '"'}) >= 0:
    raise newException(WorkspaceMandateError, "Control/quoted characters in paths are unsupported.")
  if state.project:
    if not state.policy.projectAllows(state.mandate.worktreePath, raw, access):
      raise newException(WorkspaceMandateError, "Project file policy denies " & $access & " for this path")
    return raw
  let allowed = isRepoPathReadable(state.mandate, raw)
  if not allowed.allowed:
    raise newException(WorkspaceMandateError, allowed.reason)
  normalizeRepoRelPath(raw)

proc boundedFile(state: WorkToolState, rel: string): string =
  ## Cap IO/heap even if a non-cooperating writer grows a file during this read.
  if state.project: return projectText(state.mandate.worktreePath, rel, state.limits.maxFileBytes, allowHidden=true)
  var f: File
  if not open(f, state.mandate.worktreePath / rel, fmRead):
    raise newException(IOError, "Cannot open authorized file.")
  defer: f.close()
  result = newString(state.limits.maxFileBytes + 1)
  let n = f.readBuffer(addr result[0], result.len)
  if n > state.limits.maxFileBytes:
    raise newException(ValueError, "File exceeds maxFileBytes; no partial revision is advertised.")
  result.setLen(n)
  if '\0' in result or validateUtf8(result) >= 0:
    raise newException(ValueError, "Working tools accept UTF-8 text files without NUL bytes.")

proc utf8Prefix(text: string, maxBytes: int): string =
  if text.len <= maxBytes: return text
  var n = max(0, maxBytes)
  while n > 0 and (ord(text[n]) and 0xC0) == 0x80: dec n
  text[0 ..< n]

proc sourceLines(text: string): seq[string] =
  if text.len == 0: return @[]
  result = text.split('\n')
  if text.endsWith("\n"): result.setLen(result.len - 1)

proc editFeedback(before, after: string, strategy: EditStrategy, limit: int): JsonNode =
  # Each region is a pair of half-open, zero-based line ranges. A change of
  # line count uses the enclosing changed range between equal prefix/suffix.
  # Keep terminators while comparing, including the last missing newline.
  proc lines(s: string): seq[string] =
    var start = 0
    for i, ch in s:
      if ch == '\n':
        result.add(s[start..i])
        start = i+1
    if start < s.len: result.add(s[start..<s.len])
  let old = lines(before)
  let fresh = lines(after)
  var regions = newJArray()
  var truncated = false
  var remaining = limit
  proc excerpt(source: seq[string], lo, hi: int, anchors: bool): JsonNode =
    result = newJArray()
    for i in max(0,lo-1)..<min(source.len,hi+1):
      if result.len >= 5 or remaining <= 0:
        truncated = true
        break
      let line = source[i]
      let preview = utf8Prefix(line, min(256,remaining))
      remaining -= preview.len
      if preview.len < line.len: truncated = true
      var row = %*{"line":i+1,"text":preview}
      if anchors:
        let stop = line.len - ord(line.endsWith("\n"))
        row["anchor"] = %lineAnchor(i+1,line[0..<stop])
      result.add(row)
  proc region(lo, oldEnd, newEnd: int) =
    if regions.len == 4:
      truncated = true
      return
    let oldView = excerpt(old,lo,oldEnd,false)
    let newView = excerpt(fresh,lo,newEnd,strategy in {esHashline,esDeclared})
    regions.add(%*{"beforeRange":[lo,oldEnd],"afterRange":[lo,newEnd],
      "before":oldView,"after":newView})
  var i = 0
  if old.len == fresh.len:
    while i < old.len:
      if old[i] == fresh[i]:
        inc i
      else:
        let first = i
        while i < old.len and old[i] != fresh[i]: inc i
        region(first,i,i)
        if truncated and regions.len == 4: break
  else:
    while i < min(old.len,fresh.len) and old[i] == fresh[i]: inc i
    var tail = 0
    while tail < min(old.len,fresh.len)-i and old[^(tail+1)] == fresh[^(tail+1)]: inc tail
    region(i,old.len-tail,fresh.len-tail)
  %*{"regions":regions,"truncated":truncated,"outcome":"confirmed"}

proc readResult(state: WorkToolState, args: JsonNode): JsonNode =
  state.verifyActive()
  let rel = state.readablePath(args["path"].getStr())
  let text = state.boundedFile(rel)
  let revision = sha256Hex(text)
  let start = max(1, args{"startLine"}.getInt(1))
  let preferredLines = if state.limits.defaultReadLines > 0: state.limits.defaultReadLines
                       else: state.limits.maxReadLines
  let maxLines = clamp(args{"maxLines"}.getInt(preferredLines), 1, state.limits.maxReadLines)
  let maxBytes = clamp(args{"maxBytes"}.getInt(state.limits.maxReadBytes), 1, state.limits.maxReadBytes)
  let lines = sourceLines(text)
  var content = ""
  var returnedLines = 0
  # Clamp before adding the bounded window: even high(int) is a valid
  # positive JSON index and must produce an empty slice, never overflow.
  let first = min(start - 1, lines.len)
  let stop = first + min(maxLines, lines.len - first)
  for idx in first ..< stop:
    let prefix = if returnedLines == 0: "" else: "\n"
    let line = prefix & lines[idx]
    let room = maxBytes - content.len
    if line.len > room:
      content.add(utf8Prefix(line, room))
      break
    content.add(line)
    inc returnedLines
  var eofTerminatorOmitted = false
  if returnedLines > 0 and first + returnedLines == lines.len and text.endsWith("\n"):
    if content.len < maxBytes:
      content.add('\n')
    else:
      eofTerminatorOmitted = true
  result = %*{"status": "ok", "path": rel, "revision": revision,
    "content": content, "returnedBytes": content.len, "startLine": start,
    "returnedLines": returnedLines, "totalLines": lines.len,
    "truncated": first + returnedLines < lines.len or eofTerminatorOmitted, "artifactId": ""}
  # Add a location binding without exposing a new absolute path. LF-only
  # editions use the same line numbering as discovery/pager. returnedLines
  # counts only complete lines, even when a partial preview was appended.
  if '\r' notin text:
    result["catalogueSourceUriSha256"] = %sha256Hex(state.mandate.worktreePath / rel)

  var anchors = newJArray()
  let paired = state.limits.pairedAnchors
  var consumed = 0
  for idx in first ..< first + returnedLines:
    let anchor = lineAnchor(idx+1, lines[idx])
    if paired:
      anchors.add(%*[anchor, lines[idx]])
      consumed += lines[idx].len + ord(idx != first)
    else: anchors.add(%anchor)
  if text.len == 0 and start == 1:
    if paired: anchors.add(%*[lineAnchor(1, ""), ""])
    else: anchors.add(%lineAnchor(1, ""))
  if paired:
    result.delete("content")
    result["anchoredLines"] = anchors
    # Keep the byte-bounded suffix separate, including any leading LF.
    # It can be an incomplete line or just the final terminator.
    if consumed < content.len: result["partialLine"] = %content[consumed..^1]
  else: result["anchors"] = anchors

proc searchResult(state: WorkToolState, args: JsonNode): JsonNode =
  state.verifyActive()
  let query = args["query"].getStr()
  if query.len == 0 or query.len > state.limits.maxReadBytes:
    return failure("invalid_query", "query must be non-empty and fit maxReadBytes.")
  let maxHits = clamp(args{"maxResults"}.getInt(state.limits.maxSearchResults), 1, state.limits.maxSearchResults)
  var candidates: seq[string]
  if state.project:
    let files = runGit(state.mandate.worktreePath, ["-c", "core.fsmonitor=false", "ls-files", "-z",
      "--cached", "--others", "--exclude-standard"], separateOutput = true, maxOutputBytes = 4_194_304)
    if files.exitCode != 0 or files.outputLimitExceeded or files.timedOut:
      return failure("listing_limit", "Cannot enumerate project within limits")
    candidates = files.stdout.split('\0')
    if paSearch in state.policy.grants[pcIgnored]:
      let ignored = runGit(state.mandate.worktreePath, ["-c","core.fsmonitor=false","ls-files","-z",
        "--others","--ignored","--exclude-standard"], separateOutput=true, maxOutputBytes=4_194_304)
      if ignored.exitCode != 0 or ignored.outputLimitExceeded: return failure("listing_limit", "Ignored inventory exceeds limit")
      candidates.add(ignored.stdout.split('\0'))
  else:
    let paths = enumerateAuthorizedTrackedFiles(state.mandate)
    candidates = paths.modifiable & paths.readableOnly
  var hits = newJArray()
  var examinedPaths = newJArray()
  var examined = 0
  var skipped = 0
  var usedBytes = 0
  var truncated = false
  let needle = query.toLowerAscii()
  for rel in candidates:
    if rel.len == 0: continue
    if examined >= state.limits.maxSearchFiles or hits.len >= maxHits:
      truncated = true
      break
    inc examined
    try:
      discard state.readablePath(rel, paSearch)
      let text = state.boundedFile(rel)
      let revision = sha256Hex(text)
      examinedPaths.add(%rel)
      for idx, line in sourceLines(text):
        if needle notin line.toLowerAscii(): continue
        let snippet = utf8Prefix(line, min(180, state.limits.maxReadBytes - usedBytes))
        if snippet.len == 0 and line.len > 0:
          truncated = true
          break
        hits.add(%*{"path": rel, "line": idx + 1, "revision": revision,
          "snippet": snippet,"catalogueSourceUriSha256":sha256Hex(state.mandate.worktreePath / rel)})
        usedBytes += snippet.len
        if hits.len >= maxHits or usedBytes >= state.limits.maxReadBytes:
          truncated = true
          break
    except ValueError:
      inc skipped
    except WorkspaceMandateError, ProjectFileError:
      inc skipped
    if usedBytes >= state.limits.maxReadBytes: break
  # examinedPaths lists authorized tracked files actually opened for this search.
  # After zero hits the model can still choose a concrete workRead path without guessing.
  %*{"status": "ok", "hits": hits, "hitCount": hits.len,
    "filesExamined": examined, "filesSkipped": skipped,
    "examinedPaths": examinedPaths,
    "snippetBytes": usedBytes, "truncated": truncated, "artifactId": ""}

proc wholeFilePatch(path, oldText, newText: string): string =
  let before = sourceLines(oldText)
  let after = sourceLines(newText)
  result = "diff --git a/" & path & " b/" & path & "\n--- a/" & path & "\n+++ b/" & path & "\n@@ -" &
    (if before.len == 0: "0,0" else: "1," & $before.len) & " +" &
    (if after.len == 0: "0,0" else: "1," & $after.len) & " @@\n"
  for line in before: result.add("-" & line & "\n")
  if oldText.len > 0 and not oldText.endsWith("\n"): result.add("\\ No newline at end of file\n")
  for line in after: result.add("+" & line & "\n")
  if newText.len > 0 and not newText.endsWith("\n"): result.add("\\ No newline at end of file\n")

proc storeArtifact(state: WorkToolState, toolName, raw, status: string, exitCode = none(int)): string =
  inc state.sequence
  let meta = state.session.storage.putArtifact(state.session.sessionId, state.runId,
    "work_" & $state.sequence, toolName, raw, status, exitCode)
  state.session.registerArtifact(meta.artifactId)
  meta.artifactId

proc exactHunkPostimage(text, patch: string): Option[string] =
  ## Called only after full format and path validation. Git may relocate a hunk.
  ## For a repaired diff, require one unique preimage at the declared line.
  var oldBytes, newBytes: string
  var headerSeen = false
  var oldStart, newStart: int
  for line in patch.split('\n'):
    if line.startsWith("@@ "):
      if headerSeen: return none(string)
      headerSeen = true
      let ranges = line.split(' ')
      try:
        oldStart = parseInt(ranges[1][1..^1].split(',')[0])
        newStart = parseInt(ranges[2][1..^1].split(',')[0])
      except ValueError: return none(string)
    elif headerSeen and line.len > 0:
      if line[0] notin {' ', '+', '-'}: return none(string)
      let payload = line[1..^1] & "\n"
      if line[0] != '+': oldBytes.add(payload)
      if line[0] != '-': newBytes.add(payload)
  if not headerSeen: return none(string)
  if oldBytes.len == 0:
    if text.len == 0 and oldStart == 0 and newStart == 1: return some(newBytes)
    return none(string)
  let offset = text.find(oldBytes)
  if offset < 0 or (offset > 0 and text[offset-1] != '\n') or text.find(oldBytes,offset+1) >= 0:
    return none(string)
  let lineNumber = text[0..<offset].count('\n') + 1
  if lineNumber != oldStart or newStart != (if newBytes.len == 0: oldStart-1 else: oldStart):
    return none(string)
  some(text[0..<offset] & newBytes & text[offset+oldBytes.len..^1])

proc editResult(state: WorkToolState, args: JsonNode, mode: EditStrategy, repaired = false, prepareOnly = false): JsonNode =
  var strategy = mode
  if mode == esDeclared:
    try: strategy = declaredEditStrategy(args)
    except InvalidEdit as e:
      return failure("invalid_strategy_fields",e.msg,"invalid_edit")
  if repaired and strategy != esPatch:
    return failure("invalid_strategy_fields","Guarded patch repair requires patch strategy","invalid_edit")
  var formatValid, applicable: JsonNode
  defer:
    if mode == esDeclared and result != nil and result.kind == JObject:
      result["strategy"] = %($strategy)[2..^1].toLowerAscii
    if repaired and result != nil and result.kind == JObject:
      result["formatValid"] = if formatValid == nil: newJNull() else: formatValid
      result["applicable"] = if applicable == nil: newJNull() else: applicable
  withWorktreeExclusiveLock(worktreeLockPath(state.mandate)):
    state.verifyActive()
    let rel = state.readablePath(args["path"].getStr(), paEdit)
    if not state.project and not isRepoPathModifiable(state.mandate, rel):
      return failure("read_only_path", "The path is not explicitly modifiable.")
    let text = state.boundedFile(rel)
    let actual = sha256Hex(text)
    if args["expectedRevision"].getStr() != actual:
      result = failure("stale_revision", "Expected revision differs from the current file; no edit applied.", "stale_revision")
      result["actualRevision"] = %actual
      return
    var next, patch: string
    case strategy
    of esExact:
      let oldText = args["oldText"].getStr()
      let replacement = args["newText"].getStr()
      let at = text.find(oldText)
      if oldText.len == 0 or at < 0 or text.find(oldText, at + 1) >= 0:
        return failure("ambiguous_edit", "oldText must occur exactly once.", "invalid_edit")
      if replacement.len > state.limits.maxFileBytes:
        return failure("edit_limit", "newText exceeds maxFileBytes.", "limit_exceeded")
      next = text[0 ..< at] & replacement & text[at + oldText.len ..< text.len]
    of esHashline:
      try:
        next = hashlineText(text, args["edits"], state.limits.maxFileBytes)
      except InvalidEdit as e:
        result = failure("invalid_anchor",e.msg,"invalid_edit")
        if state.limits.enrichedFeedback: result["anchorReason"] = %e.anchorReason
        if state.limits.enrichedFeedback and e.line > 0:
          let lines = sourceLines(text)
          var candidates = newJArray()
          for n in max(1,e.line-1)..min(lines.len,e.line+1):
            candidates.add(%*{"anchor":lineAnchor(n,lines[n-1]),
              "text":utf8Prefix(lines[n-1],min(128,state.limits.maxReadBytes div 3))})
          result["diagnostic"] = %*{"path":rel,"revision":actual,"candidates":candidates}
        return
    of esPatch:
      patch = args["patch"].getStr
      if patch.len.int64 > state.limits.maxFileBytes.int64 * 6 + 4096:
        return failure("edit_limit", "Patch exceeds proposal budget", "limit_exceeded")
    of esDeclared: raise newException(InvalidEdit,"Expected a concrete edit strategy")
    if strategy != esPatch:
      if next == text: return %*{"status":"ok","applied":false,"revision":actual,"artifactId":""}
      patch = wholeFilePatch(rel, text, next)
    if state.project:
      # The exact replacement above computed the verified postimage. This mode
      # operates on live regular files, including newly created, untracked ones.
      if next.len > state.limits.maxFileBytes or '\0' in next or validateUtf8(next) >= 0:
        return failure("edit_limit", "Invalid postimage")
      if prepareOnly: return %*{"effectWitness": {"root":state.mandate.worktreePath,
        "repository":state.repositoryIdentity, "path":rel, "before":actual, "after":sha256Hex(next)}}
      let intent = state.storeArtifact(WorkEditToolName, $(%*{"path":rel,"expectedRevision":actual,
        "revision":sha256Hex(next),"patch":patch}), "prepared")
      state.verifyActive()
      discard state.readablePath(rel, paEdit)
      let published = applyNativeEdit(state.mandate.worktreePath, rel, text, next, state.limits.maxFileBytes)
      case published.state
      of nesRefused: return failure("edit_refused", published.reason)
      of nesIndeterminate: raise newException(ToolOutcomeUnknownError, "Reconcile " & intent & ": " & published.reason)
      of nesApplied: return %*{"status":"ok","applied":true,"path":rel,"previousRevision":actual,
                               "revision":sha256Hex(next),"intentArtifactId":intent}
    let inspection = inspectUnifiedPatch(patch, state.mandate.worktreePath,
      state.mandate.baseCommit, [rel], allowContentCRLF = true)
    if repaired: formatValid = %(inspection.verdict == pvkValid)
    if inspection.verdict != pvkValid: return failure(inspection.code, inspection.reason, "invalid_edit")
    if strategy == esPatch:
      # Ask Git for the exact postimage in a private disposable checkout before
      # publishing intent. The validated diff can touch only the bound file.
      let scratch = createTempDir("nimagent-edit-", "")
      defer: removeDir(scratch)
      let target = scratch / rel
      createDir(parentDir(target))
      writeFile(target, text)
      let init = runGit(scratch, ["init", "-q"])
      if init.exitCode != 0: return failure("preview_failed", "Cannot initialize preview", "failed")
      let preview = runGit(scratch, ["apply", "--whitespace=nowarn", "-"], stdinData = patch)
      if preview.exitCode != 0 or preview.timedOut or preview.launchFailed:
        if repaired: applicable = %false
        return failure("patch_unapplicable", preview.output, "invalid_edit")
      if getFileSize(target) > state.limits.maxFileBytes:
        return failure("edit_limit", "Edited file exceeds maxFileBytes", "limit_exceeded")
      next = readFile(target)
      if repaired:
        let expected = exactHunkPostimage(text,patch)
        if expected.isNone or expected.get != next:
          applicable = %false
          return failure("unproven_patch_target", "Read the current target and submit an explicit complete diff.", "invalid_edit")
    if next.len > state.limits.maxFileBytes or '\0' in next or validateUtf8(next) >= 0:
      return failure("edit_limit", "Edited UTF-8 file must fit maxFileBytes and contain no NUL.", "limit_exceeded")
    if next == text: return %*{"status": "ok", "applied": false, "revision": actual, "artifactId": ""}
    let snapshot = computeWorktreeSnapshot(state.mandate)
    if snapshot.status notin {wasCleanAtBase, wasAuthorizedModified}:
      return failure("invalid_worktree_state", snapshot.reason)
    let applicability = checkPatchApplicabilityOnWorktree(patch, state.mandate.worktreePath)
    if repaired: applicable = %applicability.applicable
    if not applicability.applicable: return failure("patch_unapplicable", applicability.reason, "invalid_edit")
    let proof = %*{"path": rel, "expectedRevision": actual, "newRevision": sha256Hex(next),
      "patch": patch, "patchSha256": inspection.patchSha256,
      "preSourceFingerprint": snapshot.sourceFingerprint}
    if prepareOnly: return %*{"effectWitness": {"root":state.mandate.worktreePath,
      "repository":state.repositoryIdentity, "path":rel, "before":actual, "after":sha256Hex(next)}}
    # Persist intent before mutation; a crash is left indeterminate by shared dispatch.
    let intentId = state.storeArtifact(WorkEditToolName, $proof, "prepared")
    state.verifyActive()
    if sha256Hex(state.boundedFile(rel)) != actual:
      return failure("stale_revision", "File changed before application; no edit applied.", "stale_revision")
    try:
      var native: NativeEditResult
      if state.limits.nativeEdit:
        native = applyNativeEdit(state.mandate.worktreePath, rel, text, next, state.limits.maxFileBytes)
        case native.state
        of nesRefused: return failure("apply_failed",native.reason,"failed")
        of nesIndeterminate: raise newException(ToolOutcomeUnknownError, "Native publication after intent " & intentId & ": " & native.reason)
        of nesApplied: discard
      else:
        let applied = runGit(state.mandate.worktreePath,
          ["apply", "--whitespace=nowarn", "-"], stdinData = patch)
        if applied.timedOut:
          raise newException(ToolOutcomeUnknownError, "Apply timed out after intent " & intentId)
        if applied.launchFailed: return failure("apply_failed", applied.output, "failed")
        if applied.exitCode != 0:
          let observed = computeWorktreeSnapshot(state.mandate)
          if observed.status == snapshot.status and observed.sourceFingerprint == snapshot.sourceFingerprint:
            return failure("apply_failed", applied.output, "failed")
          raise newException(ToolOutcomeUnknownError, "Worktree changed during failed apply after intent " & intentId)
      let post = computeWorktreeSnapshot(state.mandate)
      var expectedFiles = @(snapshot.trackedFiles)
      for item in expectedFiles.mitems:
        if item.relPath == rel:
          item.blobSha256 = sha256Hex(next)
          item.byteLen = next.len
      if post.status notin {wasCleanAtBase, wasAuthorizedModified} or post.trackedFiles != expectedFiles:
        raise newException(ToolOutcomeUnknownError, "Post-edit drift after intent " & intentId)
      result = %*{"status": "ok", "applied": true, "path": rel, "previousRevision": actual,
        "revision": sha256Hex(next), "artifactId": "", "intentArtifactId": intentId,
        "preSourceFingerprint": snapshot.sourceFingerprint,
        "postSourceFingerprint": post.sourceFingerprint}
      if state.limits.nativeEdit:
        result["nativeIO"] = %*{"bytesRead":native.bytesRead,"bytesWritten":native.bytesWritten,
          "writeCalls":native.writeCalls}
      if state.limits.enrichedFeedback:
        let observed = state.boundedFile(rel)
        if observed != next:
          raise newException(ToolOutcomeUnknownError, "Feedback readback drift after intent " & intentId)
        result["feedback"] = editFeedback(text, observed, (if mode == esDeclared: mode else: strategy), state.limits.maxInlineOutputBytes)
      if mode == esDeclared: result["strategy"] = %($strategy)[2..^1].toLowerAscii
      let completionId = state.storeArtifact(WorkEditToolName, $result, "ok")
      result["artifactId"] = %completionId
    except StorageError, ToolOutcomeUnknownError: raise
    except CatchableError as e:
      raise newException(ToolOutcomeUnknownError, "Unconfirmed edit after intent " & intentId & ": " & e.msg)
    return

proc commandResult(state: WorkToolState, args: JsonNode): JsonNode =
  state.verifyActive()
  let id = args["commandId"].getStr()
  if findApprovedCommand(state.mandate, id).isNone:
    return failure("command_not_approved", "Only host-declared command ids can be executed.")
  let outcome = executeApprovedCommand(state.mandate, id, state.clock,
    separateOutput = true, maxOutputBytes = state.limits.maxCommandOutputBytes)
  let status =
    if outcome.launchFailed: "launch_failed"
    elif not outcome.worktreeExclusiveVerified: "indeterminate"
    elif outcome.outputLimitExceeded: "output_limit"
    elif outcome.timedOut: "timed_out"
    elif outcome.exitCode == 0: "ok"
    else: "failed"
  result = %*{"status": status, "commandId": id, "exitCode": outcome.exitCode,
    "stdout": outcome.stdout, "stderr": outcome.stderr, "durationMs": outcome.durationMs,
    "stdoutBytes": outcome.stdoutBytes, "stderrBytes": outcome.stderrBytes,
    "outputLimitExceeded": outcome.outputLimitExceeded, "timedOut": outcome.timedOut,
    "launchFailed": outcome.launchFailed, "message": outcome.launchError,
    "worktreeExclusiveVerified": outcome.worktreeExclusiveVerified, "artifactId": "",
    "preSourceFingerprint": outcome.preSourceFingerprint, "postSourceFingerprint": outcome.postSourceFingerprint}
  let artifactId = state.storeArtifact(WorkCommandToolName, $result, status, some(outcome.exitCode))
  result["artifactId"] = %artifactId
  if status == "indeterminate":
    raise newException(ToolOutcomeUnknownError, "Command requires reconciliation. Artifact " & artifactId)
  let budget = state.limits.maxInlineOutputBytes
  let outPreview = utf8Prefix(outcome.stdout, min(outcome.stdout.len, budget))
  let errPreview = utf8Prefix(outcome.stderr, max(0, budget - outPreview.len))
  result["stdout"] = %outPreview
  result["stderr"] = %errPreview
  result["inlineTruncated"] = %(outPreview.len < outcome.stdout.len or errPreview.len < outcome.stderr.len)

proc projectMutation(state: WorkToolState, name: string, args: JsonNode, prepareOnly = false): JsonNode =
  withWorktreeExclusiveLock(worktreeLockPath(state.mandate)):
    state.verifyActive()
    let access = if name == "workCreate": paCreate elif name == "workMove": paMove else: paDelete
    let path = state.readablePath(args["path"].getStr, access)
    let create = name == "workCreate"
    let move = name == "workMove"
    let target = if move: state.readablePath(args["destination"].getStr, paMove) else: ""
    let original = if create: "" else: state.boundedFile(path)
    let revision = sha256Hex(original)
    if not create and revision != args["expectedRevision"].getStr:
      return failure("stale_revision", "Current revision differs", "stale_revision")
    let content = args{"content"}.getStr
    if content.len > state.limits.maxFileBytes or '\0' in content or validateUtf8(content) >= 0:
      return failure("invalid_content", "Expected bounded UTF-8")
    let proof = %*{"operation":name,"path":path,"destination":target,
      "expectedRevision":(if create: "absent" else: revision),
      "postRevision":(if create: sha256Hex(content) elif move: revision else: "absent")}
    if prepareOnly:
      let before = observeProjectEffect(state.mandate.worktreePath, path, state.limits.maxFileBytes, true)
      if create and before.exists: return failure("destination_occupied", "Destination exists")
      if not create and (not before.exists or before.isDirectory or before.revision != revision):
        return failure("stale_revision", "Current revision differs", "stale_revision")
      if move and observeProjectEffect(state.mandate.worktreePath, target, state.limits.maxFileBytes, true).exists:
        return failure("destination_occupied", "Destination exists")
      proof["root"] = %state.mandate.worktreePath
      proof["repository"] = %state.repositoryIdentity
      proof["entryIdentity"] = %before.identity
      return %*{"effectWitness":proof}
    let intent = state.storeArtifact(name, $proof, "prepared")
    state.verifyActive()
    discard state.readablePath(path, access)
    if move: discard state.readablePath(target, paMove)
    changeProjectFile(state.mandate.worktreePath, path, target, content, original,
                      create, move, state.limits.maxFileBytes, allowHidden=true)
    proof["intentArtifactId"] = %intent
    proof["status"] = %"ok"
    proof["applied"] = %true
    return proof

proc inspectChanges(state: WorkToolState, args: JsonNode): JsonNode =
  state.verifyActive()
  let root = state.mandate.worktreePath
  let head = runGit(root, ["rev-parse","--verify","HEAD^{commit}"])
  if head.exitCode != 0: return failure("git_failed","Cannot resolve the current commit")
  let commit = head.output.strip
  let path = args{"path"}.getStr
  var gitOptions = @["--no-pager", "--no-optional-locks", "--literal-pathspecs", "-c", "core.fsmonitor=false"]
  # Inspect the bytes on disk. A repository can select an installed clean filter
  # via .gitattributes; asking for a preview must never start that program.
  let filters = runGit(root, ["config", "--null", "--name-only", "--get-regexp",
    r"^filter\..*\.(clean|process)$"], separateOutput=true, maxOutputBytes=65536)
  if filters.exitCode notin [0, 1] or filters.outputLimitExceeded:
    return failure("git_config", "Cannot establish Git filter policy")
  for key in filters.stdout.split('\0'):
    if key.len == 0: continue
    gitOptions.add(@["-c", key & "=", "-c", key[0 .. key.rfind('.')] & "required=false"])
  var argv = gitOptions & @["status", "--short", "--untracked-files=all", "--ignore-submodules=all"]
  var newFile = false
  if path.len == 0:
    argv.add(@["--porcelain=v1", "-z", "--no-renames"])
    if paList in state.policy.grants[pcIgnored]: argv.add("--ignored")
  if path.len > 0:
    discard state.readablePath(path)
    if hasSymlinkAlongRelPath(root, path): return failure("unsafe_path", "Symlink in path")
    if dirExists(root / path): return failure("unsafe_file", "Select a regular file for diff")
    let tracked = runGit(root, ["--literal-pathspecs", "ls-tree", "-z", commit, "--", path])
    if tracked.exitCode != 0: return failure("git_failed", "Cannot inspect HEAD")
    newFile = tracked.output.len == 0
    try:
      discard state.boundedFile(path)
    except ProjectFileError as err:
      if newFile or err.code != "absent": raise
    argv = gitOptions & @["diff", "--no-ext-diff", "--no-textconv", "--no-renames", "--ignore-submodules=all"]
    if newFile: argv.add(@["--no-index", "--", "/dev/null", path])
    else: argv.add(@[commit, "--", path])
  let cmd = runGit(root, argv, separateOutput=true, maxOutputBytes=state.limits.maxReadBytes)
  let ok = cmd.exitCode == 0 or (newFile and cmd.exitCode == 1)
  var output = cmd.stdout
  if path.len == 0:
    output = ""
    # A truncated final record has no terminator and is never disclosed.
    for record in cmd.stdout.split('\0')[0 ..< cmd.stdout.count('\0')]:
      if record.len > 3 and state.policy.projectAllows(root, record[3..^1], paList):
        output.add(record & "\n")
  return %*{"head":head.output.strip, "status":(if cmd.outputLimitExceeded: "partial" elif ok: "ok" else: "failed"),
            "output":utf8Prefix(output,state.limits.maxReadBytes),"stderr":(if path.len > 0: cmd.stderr else: ""),"truncated":cmd.outputLimitExceeded}

proc buildWorkTools(mandate: WorkspaceMandate, session: Session,
  limits: WorkToolLimits = defaultWorkToolLimits(), clock: WorkspaceClockProc = nil,
  editor: WorkEditor = nil, project = false, permissions: set[ProjectPermission] = {},
  policy = defaultProjectFilePolicy(), confirmations = {pfCreate,pfMove,pfDelete}): seq[Tool] =
  ## Low-level overload for an already defined Code Zero mandate, without its application.
  if session == nil or session.storage == nil:
    raise newException(ValueError, "Working tools require a Session with StorageBackend.")
  if limits.maxReadBytes <= 0 or limits.maxReadLines <= 0 or limits.maxFileBytes <= 0 or
     limits.maxFileBytes > high(int) - 1 or limits.maxSearchFiles <= 0 or limits.maxSearchResults <= 0 or
     limits.maxInlineOutputBytes <= 0 or limits.maxCommandOutputBytes <= 0:
    raise newException(ValueError, "All working-tool limits must be positive.")
  if limits.defaultReadLines < 0 or limits.defaultReadLines > limits.maxReadLines:
    raise newException(ValueError, "defaultReadLines must be 0..maxReadLines.")
  if mandate.mandateId.len == 0 or mandate.baseCommit.len == 0 or
     mandate.repoPath.len == 0 or mandate.worktreePath.len == 0 or
     mandate.buildRootPath.len == 0 or mandate.runDir.len == 0:
    raise newException(ValueError, "Work mandate requires identity, base and absolute resource paths.")
  if not isAbsolute(mandate.repoPath) or not isAbsolute(mandate.worktreePath) or
     not isAbsolute(mandate.buildRootPath) or not isAbsolute(mandate.runDir):
    raise newException(ValueError, "Work mandate resource paths must be absolute.")
  let canonicalWorktree = resolveSafeRealPath(mandate.worktreePath)
  if isSubpathOf(resolveSafeRealPath(mandate.buildRootPath), canonicalWorktree) or
     isSubpathOf(resolveSafeRealPath(mandate.runDir), canonicalWorktree):
    raise newException(ValueError, "Working-tool state directories must be outside the source worktree.")
  for path in mandate.modifiableFiles & mandate.readableFiles:
    if path.len == 0 or hasUnsafeRepoRelSegments(path):
      raise newException(ValueError, "Unsafe mandate file path.")
  for path in mandate.readablePrefixes:
    if path.len == 0 or (path != "." and hasUnsafeRepoRelSegments(path)):
      raise newException(ValueError, "Unsafe mandate prefix.")
  var ids: seq[string]
  for cmd in mandate.approvedCommands:
    if cmd.commandId.len == 0 or cmd.commandId in ids or cmd.executable.len == 0 or cmd.timeoutMs <= 0:
      raise newException(ValueError, "Approved commands need unique ids, executable and positive timeout.")
    ids.add(cmd.commandId)
  var ws = defaultWorkspaceConfig(mandate.worktreePath)
  ws.allowHidden = (if project: policy.hiddenPaths.len > 0 else: limits.allowHidden)
  if project:
    ws.listAllowed = proc(path:string):bool = policy.projectAllows(mandate.worktreePath,path,paList)
  ws.rejectSymlinks = project
  ws.maxReadBytes = limits.maxFileBytes
  ws.maxWriteBytes = limits.maxFileBytes
  let state = WorkToolState(mandate: mandateFromJson(toJson(mandate)), session: session,
    repositoryIdentity: resolveCanonicalGitCommonDir(mandate.repoPath),
    limits: limits, workspace: ws, clock: clock, project: project, policy:policy,
    runId: "work_" & $getCurrentProcessId() & "_" & $getMonoTime().ticks)
  state.verifyActive()
  let gitDir = runGit(mandate.worktreePath, ["rev-parse", "--absolute-git-dir"])
  if gitDir.exitCode != 0 or not gitDir.output.strip.isAbsolute:
    raise newException(ValueError, "Cannot resolve worktree lock location")
  state.workspaceLock = gitDir.output.strip / "nimagent-worktools.lock"
  # Re-register only references previously published by these tools in this session's history.
  for entry in session.entries:
    if entry.message.role != Role.Tool or entry.message.toolName notin
        [WorkCommandToolName, WorkEditToolName, "workEditExact", "workEditHashline", "workEditPatch", "workCreate", "workDelete", "workMove", "workShell"]: continue
    try:
      let published = parseJson(session.getFullEntryContent(entry))
      for key in ["artifactId", "intentArtifactId"]:
        let id = published{key}.getStr("")
        let meta = session.storage.getArtifactMeta(id)
        if meta.isSome and meta.get().sessionId == session.sessionId and meta.get().toolName == entry.message.toolName:
          session.registerArtifact(id)
    except StorageError: raise
    except CatchableError: discard
  let pathProp = %*{"type": "string"}
  let integerProp = %*{"type": "integer", "minimum": 1}
  # Advertise only host-approved identifiers, never argv, environment or paths.
  var commandIds = newJArray()
  for command in mandate.approvedCommands:
    if commandIds.len >= 32: break
    if command.commandId.len <= 128:
      commandIds.add(%*{"id": command.commandId, "role": $command.role})
  let commandProp = %*{"type": "string", "description":
    "Host-approved command identifiers and roles (bounded list): " & $commandIds}
  proc guarded(action: proc(args: JsonNode): JsonNode {.closure.}, exclusive = false): ToolAction =
    result = proc(args: JsonNode): Future[string] {.async.} =
      try:
        if exclusive:
          withWorktreeExclusiveLock(state.workspaceLock): return $action(args)
        return $action(args)
      except ProjectFileError as e: return $failure(e.code, e.msg)
      except WorkspaceMandateError as e: return $failure("mandate_denied", e.msg)
      except WorktreeLockError as e: return $failure("worktree_locked", e.msg)
      except InvalidEdit as e: return $failure("invalid_anchor", e.msg, "invalid_edit")
      except ValueError as e: return $failure("limit_or_text_profile", e.msg, "limit_exceeded")
      except StorageError: raise
      except OSError as e: return $failure("os_error", e.msg, "failed")
      except IOError as e: return $failure("io_error", e.msg, "failed")
  proc editProbe(ctx: ToolInvocationContext, args: JsonNode): EffectProbeResult =
    try:
      let w = ctx.preparedWitness
      if w == nil or w{"root"}.getStr != state.mandate.worktreePath or
          w{"repository"}.getStr != state.repositoryIdentity: return
      withWorktreeExclusiveLock(worktreeLockPath(state.mandate)):
        state.verifyActive()
        let rel = state.readablePath(args["path"].getStr, paEdit)
        if rel != w{"path"}.getStr or (not state.project and not isRepoPathModifiable(state.mandate, rel)): return
        let actual = sha256Hex(state.boundedFile(rel))
        if actual == w{"after"}.getStr and actual != w{"before"}.getStr:
          return EffectProbeResult(state: epsPresent, evidence: "Expected file postimage: " & actual)
        if actual == w{"before"}.getStr:
          return EffectProbeResult(state: epsAbsent, evidence: "Original file revision observed: " & actual)
    except CatchableError: discard
  let presentation = if editor == nil: epStandard else: editor.presentation
  proc concreteArgs(args: JsonNode): JsonNode =
    if presentation == epCompactHashline: expandHashline(args) else: args
  proc actionsFor(strategy: EditStrategy): EditActions =
    result.prepare = proc(args: JsonNode, guardedPatch: bool): EffectPreparation =
      # The same public worktree lock is required during both preflight and
      # publication. Refusal here is known to precede every native invocation.
      try:
        withWorktreeExclusiveLock(state.workspaceLock):
          let plan = state.editResult(concreteArgs(args), strategy, repaired = guardedPatch, prepareOnly = true)
          if plan.hasKey("effectWitness"): return EffectPreparation(witness: plan["effectWitness"])
          return EffectPreparation(skip: true, output: $plan)
      except WorktreeLockError as err:
        var response = failure("worktree_locked", err.msg)
        if guardedPatch:
          response["formatValid"] = newJNull()
          response["applicable"] = newJNull()
        return EffectPreparation(skip: true, output: $response)
    result.read = guarded(proc(args: JsonNode): JsonNode = state.readResult(args))
    result.edit = guarded(proc(args: JsonNode): JsonNode = state.editResult(concreteArgs(args), strategy), exclusive = true)
    if strategy in {esPatch,esDeclared}:
      result.guardedPatch = guarded(proc(args: JsonNode): JsonNode = state.editResult(args, strategy, true), exclusive = true)

  let strategy = if editor == nil: esExact else: editor.strategy
  let pinned = session.getFact("_nimagent.editor.pin")
  if pinned.len > 0:
    if editor == nil or pinned != $strategy:
      raise newException(ValueError,"Reattach the saved host editor strategy")
    editor.pinned = some(strategy)
  let active = actionsFor(strategy)
  result = @[
    Tool(owner: "worktools", name: WorkReadToolName, pathInputs: ToolPathInputs(fields: @["path"]), description: readDescription(state.limits.pairedAnchors),
      schema: %*{"type": "object", "additionalProperties": false, "properties": {"path": {"type":"string","description":"Exact repository-relative filename (not ref or absolute path)"},
        "startLine": integerProp, "maxLines": integerProp, "maxBytes": integerProp}, "required": ["path"]},
      securityLevel: secStandard, permissions: {tpSafe, tpNoNetwork, tpReadOnly, tpWorkspaceOnly}, action: active.read,
      readArgumentContract: proc(a: JsonNode): string =
        if a{"path"}.getStr.compactCatalogueLocator:
          return "Catalogue ref is not a filename. Use the repository-relative file header with workRead, or read_context_fragment if declared."),
    Tool(owner: "worktools", name: WorkSearchToolName, description: "Search authorized tracked UTF-8 files for a case-insensitive literal substring, not a semantic query. Use a distinctive word or exact text expected to occur on a line. Results include matching hits and examinedPaths (authorized files opened). Result count and content bytes are bounded by host policy.",
      schema: %*{"type": "object", "additionalProperties": false, "properties": {"query": pathProp},
        "required": ["query"]},
      securityLevel: secStandard, permissions: {tpSafe, tpNoNetwork, tpReadOnly, tpWorkspaceOnly}, action: guarded(proc(a: JsonNode): JsonNode = state.searchResult(a))),
    Tool(owner: "worktools", name: WorkEditToolName, pathInputs: ToolPathInputs(fields: @["path"], beforeEffect: true), requiresResolvedActions: true, revisionCheckedWrite: true, description: editDescription(strategy),
      schema: editSchema(strategy),
      securityLevel: secStandard, permissions: {tpSafe, tpNoNetwork, tpWriteOnly, tpWorkspaceOnly}, action: active.edit, guardedPatchAction: active.guardedPatch,
      effectContractId: "work-edit-v1:" & $strategy, effectPrepare: active.prepare, effectProbe: editProbe),
    Tool(owner: "worktools", name: WorkCommandToolName, requiresResolvedActions: true, description: "Execute one host-approved structured argv command with its fixed cwd/timeout, sanitized environment, bounded separate streams and session artifact.",
      schema: %*{"type": "object", "additionalProperties": false, "properties": {"commandId": commandProp}, "required": ["commandId"]},
      securityLevel: secStandard, permissions: {tpSafe, tpWorkspaceOnly}, action: guarded(proc(a: JsonNode): JsonNode = state.commandResult(a), exclusive = true))
  ]

  if limits.defaultReadLines > 0:
    # Do not mutate integerProp: startLine and maxBytes use the same node.
    result[0].schema["properties"]["maxLines"] = %*{"type":"integer", "minimum":1,
      "default":limits.defaultReadLines,
      "description":"Omit for " & $limits.defaultReadLines & " lines; explicit requests may use up to " & $limits.maxReadLines & " lines."}
    result[0].description.add(" Without maxLines, read up to " & $limits.defaultReadLines &
      " lines. Request maxLines explicitly for a wider window (host ceiling " & $limits.maxReadLines & ").")

  if presentation != epStandard:
    # Reuse the same mandate, probe, revision check and publication path.
    let index = result.mapIt(it.name).find(WorkEditToolName)
    let original = result[index]
    if presentation == epCompactHashline:
      result[index].description.add(" Omit op for replace and last for a single anchor.")
      result[index].schema = compactHashlineSchema()
      result[index].effectContractId = "work-edit-v1:compact"
    else:
      result.delete(index)
      for i, concrete in [esExact, esHashline, esPatch]:
        let actions = actionsFor(concrete)
        var tool = original
        tool.name = SeparateEditNames[i]
        tool.description = editDescription(concrete)
        tool.schema = editSchema(concrete)
        tool.action = actions.edit
        tool.guardedPatchAction = actions.guardedPatch
        tool.effectPrepare = actions.prepare
        tool.effectContractId = "work-edit-v1:" & $concrete
        result.add(tool)

  if project:
    result = result.filterIt(it.name != WorkCommandToolName and (it.name != WorkEditToolName or pfEdit in permissions))
    for tool in result.mitems:
      if tool.name == WorkSearchToolName:
        tool.description = "Search tracked and non-ignored new UTF-8 files for a literal substring within host limits."
      if tool.name == WorkEditToolName and pfEdit in confirmations:
        tool.mandatoryConfirmation = true
        tool.permissions.incl(tpRequiresConfirmation)
    var listing = workspaceListTool(ws)
    let listFiles = listing.action
    listing.action = proc(args: JsonNode): Future[string] {.async.} =
      try: state.verifyActive()
      except WorkspaceMandateError as err: return $failure("mandate_denied",err.msg)
      return await listFiles(args)
    listing.schema["properties"].delete("includeHidden")
    listing.schema["additionalProperties"] = %false
    result.add(listing)
    result.add(Tool(name:"workChanges", owner:"worktools", description:"Inspect Git status or a file diff against HEAD",
      permissions:defaultSafePermissions(), securityLevel:secStandard,
      schema: %*{"type":"object","additionalProperties":false,"properties":{"path":pathProp}},
      action:guarded(proc(a:JsonNode):JsonNode = state.inspectChanges(a))))
    proc mutation(permission: ProjectPermission, name, description: string, props, required: JsonNode): Tool =
      var perms = defaultWritePermissions()
      if permission notin confirmations: perms.excl(tpRequiresConfirmation)
      proc prepare(a: JsonNode, guardedPatch: bool): EffectPreparation =
        let plan = state.projectMutation(name, a, prepareOnly=true)
        if plan.hasKey("effectWitness"): return EffectPreparation(witness:plan["effectWitness"])
        EffectPreparation(skip:true, output: $plan)
      proc probe(ctx: ToolInvocationContext, a: JsonNode): EffectProbeResult =
        try:
          let w = ctx.preparedWitness
          if w == nil or w{"root"}.getStr != state.mandate.worktreePath or
              w{"repository"}.getStr != state.repositoryIdentity or w{"operation"}.getStr != name: return
          withWorktreeExclusiveLock(worktreeLockPath(state.mandate)):
            state.verifyActive()
            let access = if name == "workCreate": paCreate elif name == "workMove": paMove else: paDelete
            let path = state.readablePath(a["path"].getStr, access)
            if path != w{"path"}.getStr: return
            let now = observeProjectEffect(state.mandate.worktreePath, path, state.limits.maxFileBytes, true)
            var post = false
            if name == "workCreate":
              post = now.exists and not now.isDirectory and now.revision == w{"postRevision"}.getStr
            elif name == "workDelete": post = not now.exists
            else:
              let dest = state.readablePath(a["destination"].getStr, paMove)
              if dest != w{"destination"}.getStr: return
              let target = observeProjectEffect(state.mandate.worktreePath, dest, state.limits.maxFileBytes, true)
              post = not now.exists and target.exists and not target.isDirectory and
                target.revision == w{"postRevision"}.getStr and target.identity == w{"entryIdentity"}.getStr
            if post: return EffectProbeResult(state:epsPresent, evidence:"Authorized project postcondition: " & name)
        except CatchableError: discard
      Tool(name:name, owner:"worktools", description:description,
        pathInputs: ToolPathInputs(fields: (if permission == pfMove: @["path", "destination"] else: @["path"]), beforeEffect: true),
        mandatoryConfirmation:permission in confirmations, requiresResolvedActions:true,
        securityLevel:secStandard, permissions:perms,
        schema: %*{"type":"object","additionalProperties":false,"properties":props,"required":required},
        action:guarded(proc(a:JsonNode):JsonNode = state.projectMutation(name,a), exclusive=true),
        effectContractId:"project-mutation-v1:" & name, effectPrepare:prepare, effectProbe:probe)
    if pfCreate in permissions:
      result.add(mutation(pfCreate, "workCreate","Create an absent UTF-8 file and necessary parents without overwriting.",
        %*{"path":pathProp,"content":pathProp}, %*["path","content"]))
    if pfMove in permissions:
      result.add(mutation(pfMove, "workMove","Move a revision-checked file to an absent destination in an existing directory.",
        %*{"path":pathProp,"destination":pathProp,"expectedRevision":pathProp}, %*["path","destination","expectedRevision"]))
    if pfDelete in permissions:
      result.add(mutation(pfDelete, "workDelete","Delete a regular file only at the observed revision.",
        %*{"path":pathProp,"expectedRevision":pathProp}, %*["path","expectedRevision"]))

    proc fileAuthorization(access: ProjectAccess): proc(args:JsonNode):string {.closure.} =
      result = proc(args: JsonNode): string =
        try:
          state.verifyActive()
          discard state.readablePath(args{"path"}.getStr, access)
          if access == paMove: discard state.readablePath(args{"destination"}.getStr, access)
        except WorkspaceMandateError, ProjectFileError:
          return getCurrentExceptionMsg()
    for tool in result.mitems:
      case tool.name
      of WorkEditToolName: tool.authorizeArgs = fileAuthorization(paEdit)
      of "workCreate": tool.authorizeArgs = fileAuthorization(paCreate)
      of "workMove": tool.authorizeArgs = fileAuthorization(paMove)
      of "workDelete": tool.authorizeArgs = fileAuthorization(paDelete)
      else: discard

  if editor != nil:
    if editor.session != nil: raise newException(ValueError, "WorkEditor is already bound")
    editor.session = session
    editor.active = active
    editor.actionsFor = actionsFor

proc newWorkTools*(mandate: WorkspaceMandate, session: Session,
  limits: WorkToolLimits = defaultWorkToolLimits(), clock: WorkspaceClockProc = nil,
  editor: WorkEditor = nil): seq[Tool] =
  buildWorkTools(mandate, session, limits, clock, editor)

proc bindRoot(root: string, session: Session,
  modifiableFiles: seq[string] = @[], readableFiles: seq[string] = @[],
  readablePrefixes: seq[string] = @["."], commands: seq[ApprovedCommandSpec] = @[],
  stateDir: string = "", limits: WorkToolLimits = defaultWorkToolLimits(),
  editor: WorkEditor = nil, project = false, permissions: set[ProjectPermission] = {},
  policy = defaultProjectFilePolicy(), confirmations = {pfCreate,pfMove,pfDelete}): seq[Tool] =
  ## Binds the current Git HEAD; execution/edits still require a valid shared worktree snapshot.
  let worktree = absolutePath(root)
  let head = runGit(worktree, ["rev-parse", "--verify", "HEAD^{commit}"])
  if head.launchFailed or head.timedOut or head.exitCode != 0:
    raise newException(ValueError, "Working tools require an existing Git checkout.")
  let stateRoot = if stateDir.len > 0: absolutePath(stateDir)
    else: getTempDir() / ("nimagent_work_" & $getCurrentProcessId() & "_" & $getMonoTime().ticks)
  let mandate = WorkspaceMandate(mandateId: "work_tools", repoPath: worktree,
    worktreePath: worktree, baseCommit: head.output.strip(), buildRootPath: stateRoot / "build",
    runDir: stateRoot / "run", modifiableFiles: modifiableFiles,
    readableFiles: readableFiles, readablePrefixes: readablePrefixes, approvedCommands: commands)
  buildWorkTools(mandate, session, limits, editor = editor, project = project, permissions = permissions, policy=policy, confirmations=confirmations)

proc newWorkTools*(root: string, session: Session,
  modifiableFiles: seq[string] = @[], readableFiles: seq[string] = @[],
  readablePrefixes: seq[string] = @["."], commands: seq[ApprovedCommandSpec] = @[],
  stateDir: string = "", limits: WorkToolLimits = defaultWorkToolLimits(),
  editor: WorkEditor = nil): seq[Tool] =
  bindRoot(root, session, modifiableFiles, readableFiles, readablePrefixes, commands, stateDir, limits, editor)

proc newProjectTools*(root: string, session: Session, permissions: set[ProjectPermission] = {},
                      stateDir = "", limits = defaultWorkToolLimits(),
                      policy = defaultProjectFilePolicy(), confirmations = {pfCreate,pfMove,pfDelete}): seq[Tool] =
  ## Open working tree, exact revision edits, independent host grants. Linux.
  when not NimAgentPlatformLinux: raise newException(ValueError, "Project tools require Linux")
  let canonical = requireWorktreeRoot(root)
  bindRoot(canonical, session, limits=limits, stateDir=stateDir, project=true, permissions=permissions, policy=policy, confirmations=confirmations)

proc bindWorkTools*(agent: Agent, root: string, modifiableFiles: seq[string],
    strategy = esExact, commands: seq[ApprovedCommandSpec] = @[],
    readableFiles: seq[string] = @[], readablePrefixes = @["."],
    limits = defaultWorkToolLimits(), stateDir = "", presentation = epStandard): WorkEditor {.discardable.} =
  ## Attach a host mandate to an existing agent without replacing its validators,
  ## registry, confirmation policy or other tools.
  agent.requireIdleEditor()
  if agent.provider != nil and not agent.provider.supportsTools():
    raise newException(ValueError, "Provider lacks tool calling")
  for name in [WorkReadToolName, WorkSearchToolName, WorkEditToolName, WorkCommandToolName]:
    if agent.tools.hasTool(name): raise newException(ValueError, "Tool already registered: " & name)
  if presentation == epSeparateEditors:
    for name in SeparateEditNames:
      if agent.tools.hasTool(name): raise newException(ValueError, "Tool already registered: " & name)
  result = newWorkEditor(strategy, presentation)
  agent.tools.registerAll(newWorkTools(root, agent.session, modifiableFiles, readableFiles,
    readablePrefixes, commands, stateDir, limits, result))
