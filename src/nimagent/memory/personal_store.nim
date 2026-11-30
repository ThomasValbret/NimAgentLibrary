## Lightweight personal preference JSON store (stdlib only).
## Adapted from origine personal_memory_store; secrets are refused.
import std/[json, os, options, strutils, times]
import ./candidate

type
  PersonalMemoryRecord* = object
    id*: string
    kind*: MemoryCandidateKind
    scope*: CandidateScope
    content*: string
    sourcePrompt*: string
    confidence*: float
    createdAtIso*: string
    updatedAtIso*: string
    tags*: seq[string]
    sensitive*: bool

  PersonalMemoryStore* = ref object
    filePath*: string
    records*: seq[PersonalMemoryRecord]

proc isoNow(): string =
  now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

proc newPersonalMemoryStore*(path: string): PersonalMemoryStore =
  PersonalMemoryStore(filePath: path, records: @[])

proc loadPersonalMemoryStore*(path: string): PersonalMemoryStore =
  result = newPersonalMemoryStore(path)
  if not fileExists(path): return
  let content = readFile(path)
  if content.strip().len == 0: return
  let node = parseJson(content)
  if node.kind != JArray: return
  for n in node:
    var kindVal = mckPreference
    try: kindVal = parseEnum[MemoryCandidateKind](n{"kind"}.getStr("mckPreference"))
    except ValueError: discard
    var scopeVal = csPersonal
    try: scopeVal = parseEnum[CandidateScope](n{"scope"}.getStr("csPersonal"))
    except ValueError: discard
    var tags: seq[string] = @[]
    if n.hasKey("tags") and n["tags"].kind == JArray:
      for t in n["tags"]: tags.add(t.getStr())
    result.records.add(PersonalMemoryRecord(
      id: n{"id"}.getStr(),
      kind: kindVal,
      scope: scopeVal,
      content: n{"content"}.getStr(),
      sourcePrompt: n{"sourcePrompt"}.getStr(),
      confidence: n{"confidence"}.getFloat(0.0),
      createdAtIso: n{"createdAt"}.getStr(n{"createdAtIso"}.getStr()),
      updatedAtIso: n{"updatedAt"}.getStr(n{"updatedAtIso"}.getStr()),
      tags: tags,
      sensitive: n{"sensitive"}.getBool(false)
    ))

proc savePersonalMemoryStore*(store: PersonalMemoryStore) =
  var nodes = newJArray()
  for r in store.records:
    nodes.add(%*{
      "id": r.id,
      "kind": $r.kind,
      "scope": $r.scope,
      "content": r.content,
      "sourcePrompt": r.sourcePrompt,
      "confidence": r.confidence,
      "createdAt": r.createdAtIso,
      "updatedAt": r.updatedAtIso,
      "tags": r.tags,
      "sensitive": r.sensitive
    })
  let dir = splitFile(store.filePath).dir
  if dir.len > 0 and not dirExists(dir):
    createDir(dir)
  writeFile(store.filePath, $nodes)

proc addPersonalMemory*(store: PersonalMemoryStore, record: PersonalMemoryRecord): string =
  if record.kind == mckSecret:
    raise newException(ValueError, "Cannot store secret memory in PersonalMemoryStore")
  var newRec = record
  if newRec.id.len == 0:
    newRec.id = $epochTime() & "_" & $store.records.len
  let stamp = isoNow()
  newRec.updatedAtIso = stamp
  if newRec.createdAtIso.len == 0:
    newRec.createdAtIso = stamp
  store.records.add(newRec)
  store.savePersonalMemoryStore()
  newRec.id

proc searchPersonalMemory*(store: PersonalMemoryStore, query: string,
    scope: Option[CandidateScope] = none(CandidateScope),
    maxResults = 5): seq[PersonalMemoryRecord] =
  let qLow = query.toLowerAscii()
  for r in store.records:
    if scope.isSome and r.scope != scope.get(): continue
    var hit = r.content.toLowerAscii().contains(qLow) or
              qLow.contains(r.content.toLowerAscii())
    if not hit:
      for t in r.tags:
        if t.toLowerAscii().contains(qLow) or qLow.contains(t.toLowerAscii()):
          hit = true
          break
    if hit:
      result.add(r)
      if result.len >= maxResults: break
