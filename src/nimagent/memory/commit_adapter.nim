## Commit gated memory candidates into real durable backends.
## Replaces origine branches that fabricated memoryId without writing.
## Primary durable target: EditableMemory (wave-2 contract). Personal JSON
## store and MemoryHistory remain optional fallbacks with real writes.
import std/[options, strutils]
import ../messages
import ./candidate
import ./write_gate
import ./personal_store
import ./editable
import ./basic_memory

export candidate, write_gate, personal_store

type
  MemoryCommitStatus* = enum
    mcsCommitted
    mcsPendingApproval
    mcsDenied
    mcsEphemeralOnly
    mcsFailed

  MemoryCommitTarget* = enum
    mctEditable
    mctBasicHistory
    mctPersonalStore
    mctEphemeral
    mctNone

  MemoryCommitResult* = object
    status*: MemoryCommitStatus
    target*: MemoryCommitTarget
    candidate*: MemoryCandidate
    memoryId*: string
    revision*: string
    warnings*: seq[string]
    reason*: string

  MemoryCommitBackends* = object
    ## Host supplies only backends that can actually persist.
    editable*: Option[EditableMemory]
    editableScope*: Option[MemoryScope]
    personal*: Option[PersonalMemoryStore]
    basic*: Option[MemoryHistory]

proc cardIdFor(candidate: MemoryCandidate): string =
  let base = $candidate.kind & ":" & candidate.content
  var h = 0
  for c in base:
    h = ((h shl 5) - h + ord(c)) and 0x7fffffff
  "cand-" & toHex(h.uint32, 8).toLowerAscii()

proc writeEditable(backends: MemoryCommitBackends, candidate: MemoryCandidate,
                   warnings: var seq[string]): tuple[ok: bool, id, rev: string] =
  if backends.editable.isNone or backends.editableScope.isNone:
    return (false, "", "")
  let mem = backends.editable.get()
  let scope = backends.editableScope.get()
  let cid = cardIdFor(candidate)
  let sourceUri = "candidate/" & cid
  try:
    let proof = mem.observeMemorySource(scope, sourceUri, candidate.content)
    let existing = mem.readMemory(scope, cid)
    let wr =
      if existing.isNone:
        mem.createMemory(scope, cid, candidate.content, @[memoryDependency(proof)])
      else:
        mem.updateMemory(scope, cid, existing.get().revision, candidate.content,
          @[memoryDependency(proof)])
    if wr.status == mwsApplied and wr.card.isSome:
      return (true, cid, wr.card.get().revision)
    warnings.add("Editable memory write status=" & $wr.status)
  except CatchableError as e:
    warnings.add("Editable memory write failed: " & e.msg)
  (false, "", "")

proc writePersonal(backends: MemoryCommitBackends, candidate: MemoryCandidate,
                   warnings: var seq[string]): tuple[ok: bool, id: string] =
  if backends.personal.isNone:
    return (false, "")
  try:
    let rec = PersonalMemoryRecord(
      kind: candidate.kind,
      scope: candidate.scope,
      content: candidate.content,
      sourcePrompt: candidate.sourcePrompt,
      confidence: candidate.confidence,
      tags: candidate.tags,
      sensitive: candidate.sensitivity > 5
    )
    let id = backends.personal.get().addPersonalMemory(rec)
    return (true, id)
  except CatchableError as e:
    warnings.add("Personal store write failed: " & e.msg)
  (false, "")

proc writeBasic(backends: MemoryCommitBackends, candidate: MemoryCandidate,
                warnings: var seq[string]): tuple[ok: bool, id: string] =
  if backends.basic.isNone:
    return (false, "")
  let hist = backends.basic.get()
  let before = hist.messages.len
  hist.addMessage(Message(role: Role.System, content: "MEMORIZED FACT: " & candidate.content))
  if hist.messages.len <= before:
    warnings.add("Basic history addMessage did not append")
    return (false, "")
  let id = "hist-" & cardIdFor(candidate)
  (true, id)

proc commitMemoryCandidate*(gateResult: MemoryWriteGateResult,
    backends: MemoryCommitBackends): MemoryCommitResult =
  ## Apply a gate decision. mcsCommitted requires a real write that succeeded.
  var status = mcsFailed
  var target = mctNone
  var reason = gateResult.reason
  var warnings = gateResult.warnings
  var memoryId = ""
  var revision = ""
  let candidate = gateResult.candidate

  case gateResult.decision
  of mwdAllow:
    case candidate.kind
    of mckSecret, mckSensitive:
      status = mcsDenied
      reason = "Secret/Sensitive cannot be committed automatically even if gate allowed it (Safety Net)"
    of mckPreference, mckHabit, mckUserInstruction, mckUnknown:
      # Prefer durable editable, then personal JSON, then conversation history.
      let ed = writeEditable(backends, candidate, warnings)
      if ed.ok:
        target = mctEditable
        memoryId = ed.id
        revision = ed.rev
        status = mcsCommitted
      else:
        let pers = writePersonal(backends, candidate, warnings)
        if pers.ok:
          target = mctPersonalStore
          memoryId = pers.id
          status = mcsCommitted
        else:
          let basic = writeBasic(backends, candidate, warnings)
          if basic.ok:
            target = mctBasicHistory
            memoryId = basic.id
            status = mcsCommitted
          else:
            target = mctPersonalStore
            warnings.add("No suitable backend (editable/personal/basic) for preference/habit.")
    of mckProjectFact, mckTechnicalDecision:
      let ed = writeEditable(backends, candidate, warnings)
      if ed.ok:
        target = mctEditable
        memoryId = ed.id
        revision = ed.rev
        status = mcsCommitted
      else:
        target = mctEditable
        warnings.add("No editable backend available for project/technical fact.")
    of mckEpisodic:
      # Episodic under Allow still goes durable if host granted editable.
      let ed = writeEditable(backends, candidate, warnings)
      if ed.ok:
        target = mctEditable
        memoryId = ed.id
        revision = ed.rev
        status = mcsCommitted
      else:
        warnings.add("No durable backend for episodic under Allow.")
  of mwdAskUser, mwdNeedsMoreContext:
    status = mcsPendingApproval
    target = mctNone
  of mwdDeny:
    status = mcsDenied
    target = mctNone
  of mwdEphemeralOnly:
    status = mcsEphemeralOnly
    target = mctEphemeral
    # Ephemeral: no durable write; id is a correlation handle only.
    memoryId = "eph-" & cardIdFor(candidate)
    reason = if reason.len == 0: "Ephemeral only; not persisted" else: reason

  MemoryCommitResult(
    status: status,
    target: target,
    candidate: candidate,
    memoryId: memoryId,
    revision: revision,
    warnings: warnings,
    reason: reason
  )
