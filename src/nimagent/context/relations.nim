## nimagent - Observed Relations & Bounded Link Traversal (variant D)
## =================================================================
## A link says WHERE to look, never WHAT is true: the proof always comes from the linked source
## revision (or test), read through the same scope / data-subject / revision checks as any other
## fragment. Links are only recorded from facts the runtime actually observed:
##   - `clkCitesReference`: a document's text explicitly names another known source (recorded at
##                          ingestion with the line that names it),
##   - `clkCoDependency`:   two fragments cited by the same recorded conclusion (ledger dependency),
##   - `clkSupersedes`:     an observation declared as superseding another (local-state profiles).
## Traversal is bounded (<= 2 hops, bounded link count) and breadth-first. The assembler turns the
## discovered targets into ordinary candidate items, so budgets, permissions and revision rules
## are identical to variant B.

import std/[algorithm, json, sets, strutils, tables]
import ../storage/backend
import ./evidence

const
  LinkRegistryArtifactId* = "ctx_link_registry_v1"
  MaxLinkHops* = 2
  DefaultMaxLinkedItems* = 6

type
  ContextLinkKind* = enum
    clkCitesReference = "cites_reference"
    clkCoDependency = "co_dependency"
    clkSupersedes = "supersedes"

  ContextLink* = object
    fromFragmentId*: string
    fromRevision*: string   ## "" = any revision of the origin
    toFragmentId*: string
    toSourceUri*: string
    toRevision*: string     ## "" = current revision of the target
    kind*: ContextLinkKind
    origin*: string         ## the observed event / dependency this link comes from
    anchor*: string         ## text that justified the link (bounded)
    toStartLine*: int       ## 0 = unknown

  LinkRegistry* = ref object
    links*: seq[ContextLink]

  LinkHop* = object
    link*: ContextLink
    hop*: int
    viaFragmentId*: string

  LinkTargetAdmissibilityProc* = proc(
    fromFragmentId, fromRevision: string,
    link: ContextLink,
    hop: int
  ): tuple[admissible: bool, resolvedRevision: string] {.closure.}

proc newLinkRegistry*(): LinkRegistry =
  LinkRegistry(links: @[])

proc linkKey(l: ContextLink): string =
  $l.kind & "|" & l.fromFragmentId & "@" & l.fromRevision & "->" & l.toFragmentId & "@" & l.toRevision & "|" & l.origin

proc addLink*(reg: LinkRegistry, link: ContextLink): bool =
  ## Idempotent; returns true when the link is new.
  if reg == nil or link.fromFragmentId.len == 0 or link.toFragmentId.len == 0:
    return false
  var l = link
  if l.anchor.len > 200:
    l.anchor = l.anchor[0 ..< 200]
  let k = linkKey(l)
  for e in reg.links:
    if linkKey(e) == k:
      return false
  reg.links.add(l)
  true

proc deriveDependencyLinks*(reg: LinkRegistry, ledger: EvidenceLedger): int =
  ## Links between fragments cited by the SAME recorded conclusion (observed dependency).
  if reg == nil or ledger == nil:
    return 0
  for cid, c in ledger.conclusions.pairs:
    if c.dependencies.len < 2:
      continue
    for a in c.dependencies:
      for b in c.dependencies:
        if a.fragmentId == b.fragmentId:
          continue
        if reg.addLink(ContextLink(
          fromFragmentId: a.fragmentId, fromRevision: a.requiredRevision,
          toFragmentId: b.fragmentId, toSourceUri: b.sourceUri, toRevision: b.requiredRevision,
          kind: clkCoDependency, origin: "conclusion:" & cid, anchor: c.statement
        )):
          inc result

proc containsWholeReference*(text, reference: string): bool =
  if reference.len == 0: return false
  let identifierChars = {'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}
  var start = 0
  while start < text.len:
    let pos = text.find(reference, start)
    if pos < 0: return false
    let finish = pos + reference.len
    if (pos == 0 or text[pos - 1] notin identifierChars) and
        (finish == text.len or text[finish] notin identifierChars):
      return true
    start = pos + 1

proc extractReferenceLinks*(
  reg: LinkRegistry,
  fromFragmentId, fromRevision, text: string,
  knownSources: Table[string, string],  # sourceUri -> fragmentId
  includeFragmentIds = false,
  startLine = 1
): int =
  ## Records `cites_reference` links for every explicit mention of a known source URI in `text`
  ## (the mentioning line is kept as anchor). Pure text scan: no model, no guess.
  if reg == nil:
    return 0
  var uris: seq[string]
  for uri in knownSources.keys: uris.add(uri)
  uris.sort()
  var lineNo = max(1, startLine) - 1
  for ln in text.splitLines():
    inc lineNo
    for uri in uris:
      let fragId = knownSources[uri]
      if fragId == fromFragmentId:
        continue
      if (if includeFragmentIds: containsWholeReference(ln, uri) else: ln.contains(uri)) or
          (includeFragmentIds and fragId.len >= 8 and
           ('-' in fragId or ':' in fragId or '_' in fragId) and
           containsWholeReference(ln, fragId)):
        if reg.addLink(ContextLink(
          fromFragmentId: fromFragmentId, fromRevision: fromRevision,
          toFragmentId: fragId, toSourceUri: uri, toRevision: "",
          kind: clkCitesReference,
          origin: "reference_in_text:" & fromFragmentId & "@" & fromRevision & ":L" & $lineNo,
          anchor: ln.strip()
        )):
          inc result

proc expandLinks*(
  reg: LinkRegistry,
  seeds: openArray[tuple[fragmentId, revision: string]],
  maxHops: int,
  maxItems: int = DefaultMaxLinkedItems,
  checkTarget: LinkTargetAdmissibilityProc = nil
): seq[LinkHop] =
  ## Breadth-first, bounded: at most `min(maxHops, MaxLinkHops)` hops and `maxItems` distinct targets.
  ## Seeds themselves are never returned. When `checkTarget` is supplied, every candidate hop is
  ## verified for scope, data-subject, and valid revision BEFORE being accepted, counted toward
  ## `maxItems`, or expanded further into `nextFrontier`.
  if reg == nil or maxHops <= 0:
    return @[]
  let hops = min(maxHops, MaxLinkHops)
  var visited = initHashSet[string]()
  var frontier: seq[tuple[fragmentId, revision: string]] = @[]
  for s in seeds:
    visited.incl(s.fragmentId)
    frontier.add(s)
  for h in 1 .. hops:
    var nextFrontier: seq[tuple[fragmentId, revision: string]] = @[]
    for f in frontier:
      for l in reg.links:
        if l.fromFragmentId != f.fragmentId:
          continue
        # A reference observed in the text of another revision of the origin may no longer exist.
        # A dependency edge keeps describing what a recorded conclusion needs, so it survives
        # an origin revision change (that is precisely when the conclusion must be re-verified).
        if l.kind != clkCoDependency and l.fromRevision.len > 0 and f.revision.len > 0 and
           l.fromRevision != f.revision:
          continue
        if l.toFragmentId in visited:
          continue
        var nextRev = l.toRevision
        if checkTarget != nil:
          let chk = checkTarget(f.fragmentId, f.revision, l, h)
          if not chk.admissible:
            continue
          nextRev = chk.resolvedRevision
        visited.incl(l.toFragmentId)
        result.add(LinkHop(link: l, hop: h, viaFragmentId: f.fragmentId))
        nextFrontier.add((l.toFragmentId, nextRev))
        if result.len >= maxItems:
          return
    frontier = nextFrontier

# ── JSON + durable persistence ──────────────────────────────────────────────────

proc linkToJson*(l: ContextLink): JsonNode =
  %*{
    "from": l.fromFragmentId, "fromRevision": l.fromRevision,
    "to": l.toFragmentId, "toSourceUri": l.toSourceUri, "toRevision": l.toRevision,
    "kind": $l.kind, "origin": l.origin, "anchor": l.anchor, "toStartLine": l.toStartLine
  }

proc linkFromJson*(n: JsonNode): ContextLink =
  var kind = clkCitesReference
  case n{"kind"}.getStr("")
  of "co_dependency": kind = clkCoDependency
  of "supersedes": kind = clkSupersedes
  else: discard
  ContextLink(
    fromFragmentId: n{"from"}.getStr(""), fromRevision: n{"fromRevision"}.getStr(""),
    toFragmentId: n{"to"}.getStr(""), toSourceUri: n{"toSourceUri"}.getStr(""),
    toRevision: n{"toRevision"}.getStr(""), kind: kind, origin: n{"origin"}.getStr(""),
    anchor: n{"anchor"}.getStr(""), toStartLine: n{"toStartLine"}.getInt(0)
  )

proc linkRegistryToJson*(reg: LinkRegistry): JsonNode =
  var arr = newJArray()
  if reg != nil:
    for l in reg.links: arr.add(linkToJson(l))
  %*{"schemaVersion": 1, "links": arr}

proc linkRegistryFromJson*(n: JsonNode): LinkRegistry =
  result = newLinkRegistry()
  if n != nil and n.kind == JObject and n.hasKey("links") and n["links"].kind == JArray:
    for item in n["links"]:
      discard result.addLink(linkFromJson(item))

proc persistLinkRegistry*(reg: LinkRegistry, storage: StorageBackend, sessionId: string) =
  if reg == nil or storage == nil:
    return
  discard storage.putArtifact(
    sessionId = sessionId, runId = "ctx_links", actionId = "ctx_link_registry_sync",
    toolName = "context_links", rawContent = $linkRegistryToJson(reg), status = "ok",
    preferredArtifactId = LinkRegistryArtifactId
  )

proc loadLinkRegistry*(storage: StorageBackend): LinkRegistry =
  if storage != nil and storage.hasArtifact(LinkRegistryArtifactId):
    try:
      return linkRegistryFromJson(parseJson(storage.getArtifactRaw(LinkRegistryArtifactId)))
    except CatchableError:
      discard
  newLinkRegistry()
