## Optional outward-only journal feed. No Agent control, socket, or crypto.
## The host owns delivery, authentication, encryption, persistence and scheduling.
import std/[json, deques]
import ./journal

export journal

type
  TraceRecord = object
    seqNo: int64
    encoded: string
  TraceFeed* = ref object
    subscription: ObservationSubscription
    records: Deque[TraceRecord]
    sequence, omitted: int64
    retainedBytes, capacity, maxRecordBytes, maxRetainedBytes: int
    closed: bool

proc append(f:TraceFeed,ev:JournalEvent,mode:DiagnosticExportMode) =
  inc f.sequence
  var encoded = $(%*{"sequence":f.sequence,"event":eventToDiagnosticJson(ev,mode)})
  if encoded.len>f.maxRecordBytes:
    inc f.omitted
    # Explicit omission, never silently truncate a JSON record or send a
    # full record in a less protected mode after an export error.
    encoded = $(%*{"sequence":f.sequence,"omitted":true,"journalSeq":ev.seqNo,
      "kind": $ev.kind,"reason":"record_byte_limit"})
  while f.records.len>0 and (f.records.len>=f.capacity or
      f.retainedBytes>f.maxRetainedBytes-encoded.len):
    let old=f.records.popFirst()
    f.retainedBytes-=old.encoded.len
  f.records.addLast(TraceRecord(seqNo:f.sequence,encoded:encoded))
  f.retainedBytes+=encoded.len

proc newTraceFeed*(journal:ExecutionJournal,sessionId:string,
    kinds:set[JournalEventKind]={},fullKinds:set[JournalEventKind]={},
    capacity=128,maxRecordBytes=65536,maxRetainedBytes=1_048_576,
    accept: proc(kind: JournalEventKind): bool {.closure.} = nil):TraceFeed =
  ## Empty kinds selects all event kinds. Empty fullKinds exports metadata only.
  ## Nonempty fullKinds opts in to full journal payload for those exact kinds.
  ## This is a future-event feed; historical replay remains host-owned.
  if journal==nil or sessionId.len==0 or capacity notin 1..4096 or
      maxRecordBytes notin 512..1_048_576 or
      maxRetainedBytes notin maxRecordBytes..16_777_216:
    raise newException(ValueError,"Invalid trace feed policy")
  let f=TraceFeed(records:initDeque[TraceRecord](),capacity:capacity,
    maxRecordBytes:maxRecordBytes,maxRetainedBytes:maxRetainedBytes)
  f.subscription=journal.subscribeListener(proc(ev:JournalEvent) =
    if f.closed or ev.sessionId!=sessionId or (kinds != {} and ev.kind notin kinds): return
    if accept != nil and not accept(ev.kind): return
    f.append(ev,if ev.kind in fullKinds:demFull else:demMetadata),
    if fullKinds == {}:opPresentation else:opFull)
  f

proc latestSequence*(f:TraceFeed):int64 = f.sequence

proc readTrace*(f:TraceFeed,after:int64,limit=32,maxBatchBytes=262144):JsonNode =
  ## Non-destructive read; the host decides where the returned copy goes.
  ## Sequence is feed-local, independent of control and journal sequences.
  if f==nil or after<0 or after>f.sequence or limit notin 1..128 or
      maxBatchBytes notin f.maxRecordBytes..16_777_216:
    raise newException(ValueError,"Invalid trace cursor or batch limit")
  let oldest=if f.records.len==0:f.sequence+1 else:f.records.peekFirst().seqNo
  result = %*{"version":1,"oldestSeq":oldest,"latestSeq":f.sequence,
    "gap":after<oldest-1,"omittedRecords":f.omitted,"closed":f.closed,"records":[]}
  var bytes=0
  for row in f.records:
    if row.seqNo<=after: continue
    if result["records"].len>=limit or row.encoded.len>maxBatchBytes-bytes: break
    result["records"].add(parseJson(row.encoded))
    bytes+=row.encoded.len

proc close*(f:TraceFeed) =
  ## Stop capture only; never stop or mutate the agent. Existing data remains
  ## available to its owner until the feed is discarded.
  if f==nil or f.closed:return
  f.closed=true
  f.subscription.close()
  f.subscription=nil
