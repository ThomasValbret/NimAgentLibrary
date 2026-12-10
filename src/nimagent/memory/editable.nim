## Durable editable knowledge. Uses the existing file backend, fragment catalogue,
## lexical search and evidence ledger. Handles hold authority, never a long-lived lock.
import std/[algorithm, json, options, os, sequtils, strutils, tables]
import ../context/[evidence, store_contract, selection, task_assembler]
import ../storage/backend
import ../runtime/errors

export EvidenceDependency, EvidenceFragmentMeta, EvidenceConclusion, ConclusionStatus,
  EvidenceLedger, FragmentReadResult, FragmentReadStatus, StorageError,
  ContextFragmentStore, DecisionContextRequest

const
  MemorySessionId* = "editable_memory"
  MemoryLedgerArtifactId* = "editable_memory_evidence_v1"
  MemoryAvailabilityArtifactId = "editable_memory_availability_v1"
  MaxMemoryTextBytes* = 32768

type
  MemoryScopeKind* = enum
    mskSession = "session"
    mskMission = "mission"
    mskProject = "project"
  MemoryScope* = object
    kind*: MemoryScopeKind
    id*: string
  MemoryCardState* = enum
    mcsCurrent = "current"
    mcsWithdrawn = "withdrawn"
    mcsInvalidated = "invalidated"
    mcsNeedsReverification = "needs_reverification"
  MemoryCard* = object
    id*: string
    scope*: MemoryScope
    text*: string
    provenance*: seq[EvidenceDependency]
    state*: MemoryCardState
    reason*: string
    revision*: string
    sourceUri*: string
    fragmentId*: string
    contentSha256*: string
    createdAtMs*: int64
    isCurrentRevision*: bool
  MemoryWriteStatus* = enum
    mwsApplied = "applied"
    mwsStaleRevision = "stale_revision"
    mwsAlreadyExists = "already_exists"
    mwsNotFound = "not_found"
    mwsForbiddenScope = "forbidden_scope"
  MemoryWriteResult* = object
    status*: MemoryWriteStatus
    card*: Option[MemoryCard]
    currentRevision*: string
  EditableMemory* = ref object
    dir: string
    scopes: seq[MemoryScope]
  MemoryContextStore = ref object of ContextFragmentStore
    memory: EditableMemory
  MemoryView = object
    backend: FileStorageBackend
    store: AutonomousContextStore
    ledger: EvidenceLedger
    unavailable: OrderedTable[string, string]
    cards: OrderedTable[string, MemoryCard]

proc validId(value, label: string): string =
  result = value.strip()
  if result.len == 0 or result.len > 256 or result.anyIt(it < ' '):
    raise newException(ValueError, label & " must be nonempty, at most 256 bytes and without control characters")

proc sessionMemoryScope*(id: string): MemoryScope =
  MemoryScope(kind: mskSession, id: validId(id, "session scope"))
proc missionMemoryScope*(id: string): MemoryScope =
  MemoryScope(kind: mskMission, id: validId(id, "mission scope"))
proc projectMemoryScope*(id: string): MemoryScope =
  MemoryScope(kind: mskProject, id: validId(id, "project scope"))

proc memoryScopeName*(scope: MemoryScope): string =
  "memory:" & $scope.kind & ":" & computeContentSha256(validId(scope.id, "scope"))

proc memoryScopes*(memory: EditableMemory): seq[string] =
  if memory != nil:
    for scope in memory.scopes: result.add(memoryScopeName(scope))

proc authorized(memory: EditableMemory, scope: MemoryScope): bool =
  memory != nil and memoryScopeName(scope) in memory.memoryScopes()

proc openMemory*(dir: string, allowedScopes: seq[MemoryScope]): EditableMemory =
  ## Scopes are host-granted exact identities; no wildcard or ambient mission sharing.
  if dir.strip().len == 0 or allowedScopes.len == 0:
    raise newException(ValueError, "openMemory requires a directory and explicit scopes")
  result = EditableMemory(dir: absolutePath(dir))
  for scope in allowedScopes:
    discard memoryScopeName(scope)
    if scope notin result.scopes: result.scopes.add(scope)

proc cardId(scope: MemoryScope, id: string): string =
  "memory-card:" & memoryScopeName(scope) & ":" & validId(id, "card id")
proc cardSource(scope: MemoryScope, id: string): string =
  "memory://" & memoryScopeName(scope) & "/card/" & validId(id, "card id")

proc memoryDependency*(meta: EvidenceFragmentMeta): EvidenceDependency =
  EvidenceDependency(fragmentId: meta.fragmentId, sourceUri: meta.sourceUri,
    requiredRevision: meta.revision)
proc memoryDependency*(card: MemoryCard): EvidenceDependency =
  EvidenceDependency(fragmentId: card.fragmentId, sourceUri: card.sourceUri,
    requiredRevision: card.revision)

proc decodeCard(store: AutonomousContextStore, meta: EvidenceFragmentMeta): MemoryCard =
  let rd = store.getFragment(meta.fragmentId, meta.revision, @[meta.scope])
  if rd.status != frsOk: raise newException(StorageError, "Memory card payload unavailable")
  let separator = rd.content.find('\n')
  if separator < 0: raise newException(StorageError, "Memory card header is missing")
  let n = parseJson(rd.content[0 ..< separator])
  if n{"schemaVersion"}.getInt() != 1: raise newException(StorageError, "Unsupported memory card schema")
  result = MemoryCard(id: n["id"].getStr(),
    scope: MemoryScope(kind: parseEnum[MemoryScopeKind](n["scopeKind"].getStr()), id: n["scopeId"].getStr()),
    text: rd.content[separator + 1 .. ^1], state: parseEnum[MemoryCardState](n["state"].getStr()),
    reason: n["reason"].getStr(), createdAtMs: n["createdAtMs"].getBiggestInt(),
    revision: meta.revision, sourceUri: meta.sourceUri, fragmentId: meta.fragmentId,
    contentSha256: meta.contentSha256,
    isCurrentRevision: store.latestRevision(meta.sourceUri) == some(meta.revision))
  if result.fragmentId != cardId(result.scope, result.id) or meta.scope != memoryScopeName(result.scope):
    raise newException(StorageError, "Memory card identity disagrees with fragment identity")
  for d in n["provenance"]:
    result.provenance.add(EvidenceDependency(fragmentId: d["fragmentId"].getStr(),
      sourceUri: d["sourceUri"].getStr(), requiredRevision: d["requiredRevision"].getStr()))

proc reconcile(view: var MemoryView) =
  ## Catalogue + immutable card dependencies are authoritative. The persisted ledger
  ## is a reconstructible standard EvidenceLedger snapshot, including after a crash
  ## between catalogue publication and ledger publication.
  view.ledger = newEvidenceLedger()
  view.cards = initOrderedTable[string, MemoryCard]()
  for meta in view.store.listAllFragments():
    discard view.ledger.observeSourceRevision(meta)
    if meta.fragmentId.startsWith("memory-card:") and
       view.store.latestRevision(meta.sourceUri) == some(meta.revision):
      view.cards[meta.fragmentId] = decodeCard(view.store, meta)
  for uri, reason in view.unavailable.pairs:
    view.ledger.markEvidenceUnavailable(uri, reason)
  for _, card in view.cards.pairs:
    var c = EvidenceConclusion(conclusionId: card.sourceUri, criterion: "memory_current",
      statement: card.text, status: csSupported, dependencies: card.provenance)
    if card.state != mcsCurrent:
      c.status = csNeedsReverification
      c.invalidationReason = $card.state & ": " & card.reason
    discard view.ledger.recordConclusion(c)
  # Propagate only through explicit card dependencies, retaining independent facts.
  var changed = true
  while changed:
    changed = false
    for _, card in view.cards.pairs:
      var conclusion = view.ledger.conclusions[card.sourceUri]
      if conclusion.status != csSupported: continue
      for dep in card.provenance:
        if view.cards.hasKey(dep.fragmentId):
          let prerequisite = view.cards[dep.fragmentId]
          if view.ledger.conclusions[prerequisite.sourceUri].status != csSupported:
            conclusion.status = csNeedsReverification
            conclusion.invalidationReason = "Derived memory depends on non-current knowledge: " & dep.sourceUri
            view.ledger.conclusions[card.sourceUri] = conclusion
            changed = true
            break
  for id in toSeq(view.cards.keys):
    var card = view.cards[id]
    let conclusion = view.ledger.conclusions[card.sourceUri]
    if card.state == mcsCurrent and conclusion.status != csSupported:
      card.state = mcsNeedsReverification
      card.reason = conclusion.invalidationReason
    view.cards[id] = card

proc load(memory: EditableMemory): MemoryView =
  if memory == nil: raise newException(ValueError, "Memory handle is required")
  result.backend = newFileStorageBackend(memory.dir, MemorySessionId)
  try:
    result.store = newAutonomousContextStore(result.backend, MemorySessionId)
    result.store.rebuildIndex()
    if result.backend.getArtifactMeta(MemoryAvailabilityArtifactId).isSome:
      let saved = parseJson(result.backend.getArtifactRaw(MemoryAvailabilityArtifactId))
      if saved.kind != JObject: raise newException(StorageError, "Invalid memory availability ledger")
      for uri, reason in saved.pairs: result.unavailable[uri] = reason.getStr
    result.reconcile()
  except:
    result.backend.close()
    raise

proc publishLedger(view: MemoryView) =
  discard view.backend.putArtifact(sessionId = MemorySessionId, runId = "memory",
    actionId = "memory_evidence", toolName = "memory", rawContent = $evidenceLedgerToJson(view.ledger),
    status = "ok", preferredArtifactId = MemoryLedgerArtifactId)

proc publishAvailability(view: MemoryView) =
  var data = newJObject()
  for uri, reason in view.unavailable.pairs: data[uri] = %reason
  discard view.backend.putArtifact(sessionId = MemorySessionId, runId = "memory",
    actionId = "memory_availability", toolName = "memory", rawContent = $data,
    status = "ok", preferredArtifactId = MemoryAvailabilityArtifactId)

proc unavailableMemorySources*(memory: EditableMemory, scope: MemoryScope): seq[string] =
  if not memory.authorized(scope): raise newException(ValueError, "Memory scope is not granted")
  var view = memory.load()
  defer: view.backend.close()
  let prefix = "memory://" & memoryScopeName(scope) & "/source/"
  for uri in view.unavailable.keys:
    if uri.startsWith(prefix): result.add(uri)

proc markMemorySourcesUnavailable*(memory: EditableMemory, scope: MemoryScope,
    sources: openArray[string], reason: string) =
  if not memory.authorized(scope) or reason.strip.len == 0:
    raise newException(ValueError, "Authorized scope and reason required")
  var view = memory.load()
  defer: view.backend.close()
  let prefix = "memory://" & memoryScopeName(scope) & "/source/"
  var changed = false
  for uri in sources:
    if not uri.startsWith(prefix): raise newException(ValueError, "Source scope mismatch")
    if view.store.latestRevision(uri).isSome and view.unavailable.getOrDefault(uri) != reason:
      view.unavailable[uri] = reason
      changed = true
  if changed:
    view.publishAvailability()
    view.reconcile()
    view.publishLedger()

proc eligible(view: MemoryView, id: string, allowedScopes: seq[string]): bool =
  view.cards.hasKey(id) and memoryScopeName(view.cards[id].scope) in allowedScopes and
    view.cards[id].state == mcsCurrent

proc readMemory*(memory: EditableMemory, scope: MemoryScope, id: string,
                 revision: string = ""): Option[MemoryCard] =
  if not memory.authorized(scope): return none(MemoryCard)
  var view = memory.load()
  defer: view.backend.close()
  let fid = cardId(scope, id)
  if revision.len == 0:
    if view.cards.hasKey(fid): return some(view.cards[fid])
  else:
    let rd = view.store.getFragment(fid, revision, @[memoryScopeName(scope)])
    if rd.status == frsOk:
      return some(decodeCard(view.store, rd.meta))
  none(MemoryCard)

proc validateProvenance(view: MemoryView, memory: EditableMemory, provenance: seq[EvidenceDependency]) =
  if provenance.len == 0: raise newException(ValueError, "Memory requires explicit observed provenance")
  for dep in provenance:
    if dep.fragmentId.len == 0 or dep.sourceUri.len == 0 or dep.requiredRevision.len == 0:
      raise newException(ValueError, "Memory provenance requires fragment, source and revision")
    let key = fragmentVersionKey(dep.fragmentId, dep.requiredRevision)
    if not view.ledger.fragmentsByKey.hasKey(key):
      raise newException(ValueError, "Memory provenance must refer to an observed authorized fragment")
    let meta = view.ledger.fragmentsByKey[key]
    if meta.scope notin memory.memoryScopes() or meta.sourceUri != dep.sourceUri or
       view.store.latestRevision(dep.sourceUri) != some(dep.requiredRevision) or
       view.unavailable.hasKey(dep.sourceUri):
      raise newException(ValueError, "Memory provenance is unauthorized or superseded")
    if dep.fragmentId.startsWith("memory-card:") and not view.eligible(dep.fragmentId, memory.memoryScopes()):
      raise newException(ValueError, "Memory provenance refers to non-current knowledge")

proc mutate(memory: EditableMemory, scope: MemoryScope, id, text, expectedRevision: string,
            provenance: seq[EvidenceDependency], state: MemoryCardState, reason: string,
            create: bool): MemoryWriteResult =
  if not memory.authorized(scope): return MemoryWriteResult(status: mwsForbiddenScope)
  if text.len > MaxMemoryTextBytes: raise newException(ValueError, "Memory text exceeds byte limit")
  if not create and expectedRevision.len == 0: raise newException(ValueError, "Expected revision is required")
  var view = memory.load()
  defer: view.backend.close()
  let fid = cardId(scope, id)
  let exists = view.cards.hasKey(fid)
  if create and exists:
    return MemoryWriteResult(status: mwsAlreadyExists, currentRevision: view.cards[fid].revision)
  if not create and not exists: return MemoryWriteResult(status: mwsNotFound)
  if not create and view.cards[fid].revision != expectedRevision:
    return MemoryWriteResult(status: mwsStaleRevision, currentRevision: view.cards[fid].revision)
  let deps = if state == mcsCurrent: provenance else: view.cards[fid].provenance
  if state == mcsCurrent: view.validateProvenance(memory, deps)
  var p = newJArray()
  for dep in deps:
    p.add(%*{"fragmentId": dep.fragmentId, "sourceUri": dep.sourceUri, "requiredRevision": dep.requiredRevision})
  let old = if exists: view.cards[fid].revision else: ""
  let envelope = %*{"schemaVersion": 1, "id": id.strip(), "scopeKind": $scope.kind,
    "scopeId": scope.id,
    "state": $state, "reason": reason, "provenance": p, "previousRevision": old,
    "createdAtMs": nowUnixMs()}
  # Keep real body lines for the existing targeted-passage selector.
  let raw = $envelope & "\n" & (if state == mcsCurrent: text else: view.cards[fid].text)
  discard view.store.putFragment(fid, cardSource(scope, id), computeContentSha256(raw),
    memoryScopeName(scope), raw, sourceKind = eskDocument)
  view.reconcile()
  view.publishLedger()
  let card = view.cards[fid]
  MemoryWriteResult(status: mwsApplied, card: some(card), currentRevision: card.revision)

proc createMemory*(memory: EditableMemory, scope: MemoryScope, id, text: string,
                   provenance: seq[EvidenceDependency]): MemoryWriteResult =
  memory.mutate(scope, id, text, "", provenance, mcsCurrent, "", true)
proc updateMemory*(memory: EditableMemory, scope: MemoryScope, id, expectedRevision, text: string,
                   provenance: seq[EvidenceDependency]): MemoryWriteResult =
  memory.mutate(scope, id, text, expectedRevision, provenance, mcsCurrent, "", false)
proc withdrawMemory*(memory: EditableMemory, scope: MemoryScope, id, expectedRevision: string,
                     reason: string): MemoryWriteResult =
  if reason.strip().len == 0: raise newException(ValueError, "Withdrawal reason is required")
  memory.mutate(scope, id, "", expectedRevision, @[], mcsWithdrawn, reason, false)
proc invalidateMemory*(memory: EditableMemory, scope: MemoryScope, id, expectedRevision: string,
                       reason: string): MemoryWriteResult =
  if reason.strip().len == 0: raise newException(ValueError, "Invalidation reason is required")
  memory.mutate(scope, id, "", expectedRevision, @[], mcsInvalidated, reason, false)

proc observeMemorySource*(memory: EditableMemory, scope: MemoryScope, sourceUri, content: string,
                          producerActionId: string = "", immutable = false): EvidenceFragmentMeta =
  ## Explicit host observation, never file/URL I/O. A return to old bytes is a new
  ## observation revision; contentSha256/subjectRevision retain the exact byte hash.
  if not memory.authorized(scope): raise newException(ValueError, "Memory scope is not granted")
  let uri = "memory://" & memoryScopeName(scope) & "/source/" & validId(sourceUri, "source URI")
  let fid = "memory-source:" & computeContentSha256(uri)
  var view = memory.load()
  defer: view.backend.close()
  let digest = computeContentSha256(content)
  let previous = view.store.latestRevision(uri)
  if immutable and view.unavailable.hasKey(uri):
    raise newException(ValueError, "Revoked immutable observation cannot be reimported")
  if previous.isSome:
    let old = view.store.getFragment(fid, previous.get(), @[memoryScopeName(scope)])
    if old.status == frsOk and old.meta.contentSha256 == digest and not view.unavailable.hasKey(uri): return old.meta
    if immutable: raise newException(ValueError, "Conflicting immutable observation")
  let revision = if previous.isNone: digest else: computeContentSha256(digest & "\n" & previous.get())
  result = view.store.putFragment(fid, uri, revision, memoryScopeName(scope), content,
    sourceKind = eskDocument, producerActionId = producerActionId, subjectRevision = digest)
  if view.unavailable.hasKey(uri):
    view.unavailable.del(uri)
    view.publishAvailability()
  view.reconcile()
  view.publishLedger()

proc readMemorySourcesByPrefix*(memory: EditableMemory, scope: MemoryScope,
    prefix: string, limit = 4096): seq[tuple[meta: EvidenceFragmentMeta, content: string]] =
  ## Trusted bounded batch view, one backend lock and catalogue reconstruction.
  ## Never silently truncate evidence or expose unavailable/historical sources.
  if not memory.authorized(scope) or limit notin 1..8192:
    raise newException(ValueError,"Authorized scope and bounded source limit required")
  let uriPrefix="memory://" & memoryScopeName(scope) & "/source/" & validId(prefix,"source prefix")
  var view=memory.load()
  defer: view.backend.close()
  for meta in view.store.listAllFragments():
    if meta.scope!=memoryScopeName(scope) or not meta.fragmentId.startsWith("memory-source:") or
        not meta.sourceUri.startsWith(uriPrefix) or view.unavailable.hasKey(meta.sourceUri) or
        meta.producerActionId=="documentary_ingestion:deleted" or
        view.store.latestRevision(meta.sourceUri)!=some(meta.revision): continue
    if result.len>=limit:
      raise newException(ValueError,"Memory source batch ceiling exceeded")
    if meta.range.totalBytes>MaxMemoryTextBytes:
      raise newException(ValueError,"Memory source exceeds batch item ceiling")
    let rd=view.store.getFragment(meta.fragmentId,meta.revision,@[meta.scope])
    if rd.status!=frsOk or rd.returnedRange.hasMore or rd.content.len>MaxMemoryTextBytes:
      raise newException(StorageError,"Complete memory source unavailable")
    result.add((meta,rd.content))

proc searchMemory*(memory: EditableMemory, query: string = "", limit: int = 20): seq[MemoryCard] =
  if limit < 1 or limit > 1000: raise newException(ValueError, "Memory result limit must be 1..1000")
  var view = memory.load()
  defer: view.backend.close()
  let scopes = memory.memoryScopes()
  if query.strip().len == 0:
    for id, card in view.cards.pairs:
      if view.eligible(id, scopes): result.add(card)
    result.sort(proc(a, b: MemoryCard): int = cmp(a.fragmentId, b.fragmentId))
  else:
    for hit in view.store.searchCandidates(ContextSearchQuery(lexicalTerms: query), scopes):
      if view.eligible(hit.meta.fragmentId, scopes): result.add(view.cards[hit.meta.fragmentId])
  if result.len > limit: result.setLen(limit)

proc memoryEvidence*(memory: EditableMemory): EvidenceLedger =
  ## Detached standard ledger, restricted to host-granted scopes.
  var view = memory.load()
  defer: view.backend.close()
  result = newEvidenceLedger()
  let scopes = memory.memoryScopes()
  for meta in view.store.listAllFragments():
    if meta.scope in scopes: discard result.observeSourceRevision(meta)
  for uri, reason in view.unavailable.pairs:
    for scope in scopes:
      if uri.startsWith("memory://" & scope & "/source/"):
        result.markEvidenceUnavailable(uri, reason)
        break
  for id, card in view.cards.pairs:
    if memoryScopeName(card.scope) in scopes:
      discard result.recordConclusion(view.ledger.conclusions[card.sourceUri])

proc memoryContextStore*(memory: EditableMemory): ContextFragmentStore =
  ## Read-only live view. Every query reopens/rebuilds the same durable catalogue.
  ## Old selections cannot read a newly withdrawn/superseded revision as current.
  MemoryContextStore(memory: memory)

method storeProfileName(store: MemoryContextStore): string = "editable_memory_view"
method latestRevision(store: MemoryContextStore, sourceUri: string): Option[string] =
  var view = store.memory.load()
  defer: view.backend.close()
  for id, card in view.cards.pairs:
    if card.sourceUri == sourceUri and memoryScopeName(card.scope) in store.memory.memoryScopes():
      return some(card.revision)
  none(string)
method listAllFragments(store: MemoryContextStore): seq[EvidenceFragmentMeta] =
  var view = store.memory.load()
  defer: view.backend.close()
  for meta in view.store.listAllFragments():
    if view.eligible(meta.fragmentId, store.memory.memoryScopes()) and
       view.cards[meta.fragmentId].revision == meta.revision: result.add(meta)
method getFragment(store: MemoryContextStore, fragmentId: string, revision: string = "",
                   allowedScopes: seq[string], forbiddenDataSubjects: seq[string] = @[],
                   startLine: int = 1, maxLines: int = 0, maxBytes: int = 0): FragmentReadResult =
  var view = store.memory.load()
  defer: view.backend.close()
  var scopes: seq[string] = @[]
  for scope in store.memory.memoryScopes():
    if isScopeAllowed(scope, allowedScopes): scopes.add(scope)
  if not view.eligible(fragmentId, scopes):
    return FragmentReadResult(status: frsForbiddenScope, denialReason: "Memory is unauthorized, withdrawn, invalidated or stale")
  if revision.len > 0 and revision != view.cards[fragmentId].revision:
    return FragmentReadResult(status: frsRevisionMismatch, denialReason: "Memory selection is superseded; prepare a fresh context")
  view.store.getFragment(fragmentId, revision, scopes, forbiddenDataSubjects, startLine, maxLines, maxBytes)
method searchCandidates(store: MemoryContextStore, query: ContextSearchQuery,
                        allowedScopes: seq[string], forbiddenDataSubjects: seq[string] = @[]): seq[ContextCandidateHit] =
  var view = store.memory.load()
  defer: view.backend.close()
  var scopes: seq[string] = @[]
  for scope in store.memory.memoryScopes():
    if isScopeAllowed(scope, allowedScopes): scopes.add(scope)
  var unbounded = query
  unbounded.limit = 0
  unbounded.includeHistoricalRevisions = false
  for hit in view.store.searchCandidates(unbounded, scopes, forbiddenDataSubjects):
    if view.eligible(hit.meta.fragmentId, scopes): result.add(hit)
  if query.limit > 0 and result.len > query.limit: result.setLen(query.limit)

proc memoryContextRequest*(memory: EditableMemory, query: string, maxContextTokens: int,
                           reservedOutputTokens: int = 512): DecisionContextRequest =
  memory.memoryContextStore().contextRequest(query, maxContextTokens, reservedOutputTokens,
    allowedScopes = memory.memoryScopes())



## Explicit source view for documentary consumers; the default memory view still
## exposes only eligible cards. No additional storage or journal.
type MemorySourceContextStore = ref object of ContextFragmentStore
  memory: EditableMemory
  scopeName: string

proc memorySourceContextStore*(memory: EditableMemory, scope: MemoryScope): ContextFragmentStore =
  if not memory.authorized(scope):
    raise newException(ValueError, "Memory scope is not granted")
  MemorySourceContextStore(memory: memory, scopeName: memoryScopeName(scope))

proc currentSource(view: MemoryView, scopeName, fragmentId, sourceUri: string): Option[EvidenceFragmentMeta] =
  for meta in view.store.listAllFragments():
    if meta.scope != scopeName or not meta.fragmentId.startsWith("memory-source:") or view.unavailable.hasKey(meta.sourceUri): continue
    if fragmentId.len > 0 and meta.fragmentId != fragmentId: continue
    if sourceUri.len > 0 and meta.sourceUri != sourceUri: continue
    let current = view.store.latestRevision(meta.sourceUri)
    if current.isSome and current.get == meta.revision: return some(meta)
  none(EvidenceFragmentMeta)

method storeProfileName(store: MemorySourceContextStore): string = "editable_memory_source_view"

method latestRevision(store: MemorySourceContextStore, sourceUri: string): Option[string] =
  var view = store.memory.load()
  defer: view.backend.close()
  let meta = currentSource(view, store.scopeName, "", sourceUri)
  if meta.isSome and meta.get.producerActionId != "documentary_ingestion:deleted":
    return some(meta.get.revision)
  none(string)

method listAllFragments(store: MemorySourceContextStore): seq[EvidenceFragmentMeta] =
  var view = store.memory.load()
  defer: view.backend.close()
  for meta in view.store.listAllFragments():
    if meta.scope != store.scopeName or not meta.fragmentId.startsWith("memory-source:") or
        meta.producerActionId == "documentary_ingestion:deleted" or view.unavailable.hasKey(meta.sourceUri): continue
    let latest = view.store.latestRevision(meta.sourceUri)
    if latest.isSome and latest.get == meta.revision: result.add(meta)

method getFragment(store: MemorySourceContextStore, fragmentId: string, revision: string = "",
                   allowedScopes: seq[string], forbiddenDataSubjects: seq[string] = @[],
                   startLine: int = 1, maxLines: int = 0, maxBytes: int = 0): FragmentReadResult =
  if allowedScopes.len == 0 or not isScopeAllowed(store.scopeName, allowedScopes):
    return FragmentReadResult(status: frsForbiddenScope, denialReason: "Source scope not granted")
  var view = store.memory.load()
  defer: view.backend.close()
  let meta = currentSource(view, store.scopeName, fragmentId, "")
  if meta.isNone:
    return FragmentReadResult(status: frsNotFound, denialReason: "No current source in granted scope")
  if revision.len > 0 and meta.get.revision != revision:
    return FragmentReadResult(status: frsRevisionMismatch, denialReason: "Source revision superseded")
  if meta.get.producerActionId == "documentary_ingestion:deleted":
    return FragmentReadResult(status: frsContentUnavailable, denialReason: "Source withdrawn")
  view.store.getFragment(fragmentId, meta.get.revision, @[store.scopeName],
    forbiddenDataSubjects, startLine, maxLines, maxBytes)

method searchCandidates(store: MemorySourceContextStore, query: ContextSearchQuery,
                        allowedScopes: seq[string], forbiddenDataSubjects: seq[string] = @[]): seq[ContextCandidateHit] =
  if allowedScopes.len == 0 or not isScopeAllowed(store.scopeName, allowedScopes): return
  var view = store.memory.load()
  defer: view.backend.close()
  var q = query
  q.limit = 0
  q.includeHistoricalRevisions = false
  for hit in view.store.searchCandidates(q, @[store.scopeName], forbiddenDataSubjects):
    if hit.meta.fragmentId.startsWith("memory-source:") and
        hit.meta.producerActionId != "documentary_ingestion:deleted" and hit.isCurrentRevision and
        not view.unavailable.hasKey(hit.meta.sourceUri):
      result.add(hit)
      if query.limit > 0 and result.len >= query.limit: break
