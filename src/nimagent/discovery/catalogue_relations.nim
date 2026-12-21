## Transient one-hop code navigation hints from the already authorized index.
## No body scan, additional read, compiler resolution, persistence or authority.
import std/[algorithm, os, sets, strutils, tables]
import packages/docutils/highlite
import ./index
import ../context/catalogue_forecast

const
  MaxRelationAnchors = 8
  MaxSignatureBytes = 2048
  MaxRelationCount = 4

type
  RelationKey* = tuple[path, name: string, first, last: int]
  RelationSignals* = tuple[signature, verification: int]
  RelationNode = object
    key: RelationKey
    name: string
    text: string
    verification: bool
    anchorScore: int

proc relationKey*(r: DiscoveryReference): RelationKey =
  (r.relativePath,r.qualifiedName,r.meta.range.startLine,r.meta.range.endLine)

proc nimName(name: string): string =
  ## ASCII name heuristic; case/underscore variants are collapsed, so even
  ## case-distinct declarations suppress ambiguous matches.
  if name.len notin 3..128 or name[0] notin Letters: return ""
  for c in name:
    if c notin Letters + Digits + {'_'}: return ""
    if c != '_': result.add(c.toLowerAscii)

proc declarationName(r: DiscoveryReference): string =
  let prefix = r.relativePath.changeFileExt("") & "."
  if r.qualifiedName.startsWith(prefix):
    r.qualifiedName[prefix.len..^1]
  else: ""

proc signatureNames(text: string): HashSet[string] =
  if text.len notin 1..MaxSignatureBytes or '\0' in text: return
  var tokenizer: GeneralTokenizer
  tokenizer.initGeneralTokenizer(text)
  defer: tokenizer.deinitGeneralTokenizer()
  while true:
    tokenizer.getNextToken(langNim)
    if tokenizer.kind == gtEof: break
    if tokenizer.kind == gtIdentifier:
      let name = nimName(text[tokenizer.start ..< tokenizer.start+tokenizer.length])
      if name.len > 0: result.incl(name)

proc catalogueRelationSignals*(passages: openArray[DiscoveryReference],
    query: CatalogueQuery): Table[RelationKey, RelationSignals] =
  ## Index unique admitted Nim identifiers, choose a bounded direct working
  ## set, then visit only its immediate neighbors. No transitive propagation.
  ## All inputs must be from the same authorizedPassages snapshot.
  if not query.available or passages.len notin 1..MaxForecastSources or
      query.cycleStage == ccsRecovery: return
  var nodes: seq[RelationNode]
  var byName: Table[string,int]
  for r in passages:
    if r.relativePath.splitFile.ext != ".nim" or r.contentFreshness != "current" or
        r.meta.revision.len == 0 or r.meta.revision != r.meta.contentSha256 or
        r.signatureText.len == 0: continue
    let name = nimName(r.declarationName)
    if name.len == 0: continue
    let f = sourceFeatures(query,"code",r.declarationName,1,
      r.meta.fragmentId,r.meta.revision,r.meta.sourceUri,r.meta.range.totalLines)
    let verification = catalogueResourceKind(r.relativePath) == crkVerification
    var score = 0
    if not verification:
      # Prefer exact recent edition and explicit local objective over global
      # name overlap. Generic single-word mission matches are not anchors.
      if f.objectiveFocused: score = 40 + f.objectiveOverlap
      elif f.objectiveOverlap >= 2: score = 24 + f.objectiveOverlap
      elif f.searchRank > 0: score = 16 + 9-f.searchRank
      elif f.objectiveOrigin == cooNone and f.missionOverlap >= 2:
        score = 8 + f.missionOverlap
    if byName.hasKey(name): byName[name] = -1
    else: byName[name] = nodes.len
    nodes.add(RelationNode(key:r.relationKey,name:name,text:r.signatureText,
      verification:verification,anchorScore:score))
  var anchors: seq[int]
  for i,node in nodes:
    if node.anchorScore > 0 and byName.getOrDefault(node.name,-1) == i:
      anchors.add(i)
  anchors.sort(proc(a,b:int):int =
    let score = cmp(nodes[b].anchorScore,nodes[a].anchorScore)
    if score != 0: score else: cmp(nodes[a].key,nodes[b].key))
  if anchors.len > MaxRelationAnchors: anchors.setLen(MaxRelationAnchors)
  if anchors.len == 0: return
  var anchorSet: HashSet[int]
  for i in anchors: anchorSet.incl(i)
  var signatureEdges, verificationEdges: Table[int, HashSet[int]]
  for i,node in nodes:
    # Ignore all ambiguous identifier targets, self-mentions, and same-file
    # associations (the file is already a single navigation unit).
    if byName.getOrDefault(node.name,-1) != i: continue
    for name in signatureNames(node.text):
      let j = byName.getOrDefault(name,-1)
      if j < 0 or j == i or nodes[j].key.path == node.key.path: continue
      if j in anchorSet: signatureEdges.mgetOrPut(i,initHashSet[int]()).incl(j)
      if i in anchorSet: signatureEdges.mgetOrPut(j,initHashSet[int]()).incl(i)
    if node.verification:
      # Naming convention only: checkFoo/testFoo may test Foo. Require an
      # exact unique normalized declaration name, not substring similarity.
      for prefix in ["check","test"]:
        if node.name.startsWith(prefix) and node.name.len > prefix.len:
          let j = byName.getOrDefault(node.name[prefix.len..^1],-1)
          if j in anchorSet and nodes[j].key.path != node.key.path:
            verificationEdges.mgetOrPut(i,initHashSet[int]()).incl(j)
  for i,node in nodes:
    let signature = min(MaxRelationCount,signatureEdges.getOrDefault(i).len)
    let verification = min(MaxRelationCount,verificationEdges.getOrDefault(i).len)
    if signature > 0 or verification > 0:
      result[node.key] = (signature,verification)
