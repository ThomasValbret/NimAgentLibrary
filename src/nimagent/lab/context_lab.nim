## nimagent - Context Selection Lab (measurement harness)
## ======================================================
## Deterministic, offline harness comparing what a decision actually *sees* under four variants:
##   A  historical head-window baseline                       (`cspHeadWindow`, no cards, no links)
##   B  targeted passages                 (`cspTargetedPassages`)
##   C  B + flat experience cards          (cross-session reuse, see `context/experience.nim`)
##   D  B/C + bounded link traversal       (`context/relations.nim`, 1 or 2 hops)
## The "agent" is a deterministic extractive reader that can only use what is visible in the real
## request produced by `assembleDecisionContext`; the verdict is then checked by an independent
## verifier against the stored sources (revision, line text, value), never against the prompt.
## Tokens are ESTIMATES (provider-less `chars / 4`), schemas and `<untrusted_data>` envelopes included.
##
## Nothing here calls a model, the network or a SQL engine.

import std/[json, options, sets, strutils, tables, monotimes, times]
import ../messages
import ../storage/backend
import ../context/evidence
import ../context/store_contract
import ../context/task_assembler
import ../context/builder

type
  LabVariant* = enum
    lvA = "A_current_sdk" # retained report key; historical counterfactual, not all current defaults
    lvB = "B_targeted_passages"
    lvC = "C_experience_cards"
    lvD1 = "D_relations_1hop"
    lvD2 = "D_relations_2hops"

  LabBudget* = enum
    lbNormal = "normal"
    lbTight = "tight"

  ## One visible `<untrusted_data>` block parsed from the real request.
  VisibleBlock* = object
    fragmentId*: string
    source*: string
    revision*: string
    startLine*: int
    endLine*: int
    totalLines*: int
    reason*: string
    lines*: seq[tuple[no: int, text: string]]

  ReaderDecision* = object
    status*: string                 ## supported | contradicted | insufficient_evidence
    values*: seq[string]
    citations*: seq[tuple[source, revision: string, line: int, excerpt: string]]
    sawTruncationFooter*: bool

  LabTruth* = object
    ## Ground truth, known only to the verifier.
    marker*: string                           ## e.g. "AUDIT_LOG_RETENTION_DAYS:" (single-marker shorthand)
    markers*: seq[string]                     ## all markers the decision needs (overrides `marker`)
    expectedStatus*: string
    expectedValues*: Table[string, string]    ## sourceUri -> value that must be cited
    decisiveSources*: seq[string]
    relevantSources*: seq[string]             ## sources that legitimately matter (non distractors)
    forbiddenNeedles*: seq[string]            ## ids / uris / content that must never appear in a prompt

  LabRow* = object
    scenario*: string
    variant*: string
    budget*: string
    usableBudgetTokens*: int
    estimatedPromptTokens*: int      ## ESTIMATE (chars/4): messages + tool schema + envelopes
    toolsSchemaTokens*: int
    envelopeTokens*: int             ## ESTIMATE for `<untrusted_data>` open/close tags and footers
    blocks*: int
    proofVisible*: bool
    distractorBlocks*: int
    irrelevantContradictionBlocks*: int
    visibleLines*: int
    verdict*: string                 ## reader outcome status
    verdictOk*: bool                 ## independent verifier result
    explicitInsufficiency*: bool
    stalePresentedAsCurrent*: int
    leaks*: int
    redundantTrials*: int
    omitted*: seq[string]
    included*: seq[string]
    note*: string
    indexRebuildMs*: float
    readCalls*: int
    projectionMs*: float

  ## Store wrapper counting reads/searches (lecture) separately from projection and index time.
  CountingStore* = ref object of AutonomousContextStore
    getCalls*: int
    searchCalls*: int
    listCalls*: int

method getFragment*(
  store: CountingStore,
  fragmentId: string,
  revision: string = "",
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[],
  startLine: int = 1,
  maxLines: int = 0,
  maxBytes: int = 0
): FragmentReadResult =
  inc store.getCalls
  procCall getFragment(
    AutonomousContextStore(store), fragmentId, revision, allowedScopes,
    forbiddenDataSubjects, startLine, maxLines, maxBytes
  )

method searchCandidates*(
  store: CountingStore,
  query: ContextSearchQuery,
  allowedScopes: seq[string],
  forbiddenDataSubjects: seq[string] = @[]
): seq[ContextCandidateHit] =
  inc store.searchCalls
  procCall searchCandidates(AutonomousContextStore(store), query, allowedScopes, forbiddenDataSubjects)

method listAllFragments*(store: CountingStore): seq[EvidenceFragmentMeta] =
  inc store.listCalls
  procCall listAllFragments(AutonomousContextStore(store))

proc newCountingStore*(storage: StorageBackend, sessionId: string): CountingStore =
  CountingStore(
    storage: storage,
    defaultSessionId: sessionId,
    fragmentsByKey: initOrderedTable[string, EvidenceFragmentMeta](),
    keysByFragmentId: initOrderedTable[string, seq[string]](),
    latestKeyBySource: initOrderedTable[string, string](),
    latestRevBySource: initOrderedTable[string, string](),
    inlinePayloads: initTable[string, string](),
    invertedIndex: initTable[string, seq[string]]()
  )

# ── Deterministic corpus helpers ────────────────────────────────────────────────

const
  FillerWords = [
    "operations", "platform", "team", "review", "quarterly", "procedure", "owner", "handoff",
    "capacity", "planning", "ticket", "queue", "escalation", "baseline", "workflow", "template",
    "checklist", "vendor", "contract", "invoice", "network", "storage", "compute", "release",
    "rotation", "schedule", "training", "onboarding", "directive", "memo", "approval", "budget"
  ]

proc fillerLine*(seed, idx: int): string =
  ## Deterministic filler prose that never contains the lab markers.
  var x = uint32(seed * 7919 + idx * 104729 + 13)
  proc nextWord(x: var uint32): string =
    x = x * 1664525'u32 + 1013904223'u32
    FillerWords[int((x shr 8) mod uint32(FillerWords.len))]
  let a = nextWord(x)
  let b = nextWord(x)
  let c = nextWord(x)
  let d = nextWord(x)
  "The " & a & " " & b & " covers the " & c & " " & d & " for item " & $idx & "."

proc buildDocument*(
  title: string,
  totalLines: int,
  seed: int,
  inserts: openArray[tuple[line: int, text: string]]
): string =
  ## `totalLines` lines; `inserts` overwrite the given 1-based lines.
  var lines = newSeq[string](totalLines)
  for i in 0 ..< totalLines:
    lines[i] = fillerLine(seed, i + 1)
  lines[0] = "# " & title
  if totalLines > 1:
    lines[1] = "Document-Scope: corpus"
  for ins in inserts:
    if ins.line >= 1 and ins.line <= totalLines:
      lines[ins.line - 1] = ins.text
  lines.join("\n") & "\n"

proc sha16(text: string): string =
  computeContentSha256(text)[0 ..< 16]

# ── Request inspection ──────────────────────────────────────────────────────────

proc attrOf(tag, name: string): string =
  let pfx = name & "=\""
  let i0 = tag.find(pfx)
  if i0 < 0: return ""
  let s0 = i0 + pfx.len
  let e0 = tag.find('"', s0)
  if e0 > s0: return tag[s0 ..< e0]
  ""

proc promptText*(msgs: seq[Message]): string =
  var parts: seq[string] = @[]
  for m in msgs: parts.add(m.content)
  parts.join("\n")

proc userPromptText*(msgs: seq[Message]): string =
  ## User-role content only: the `<untrusted_data>` blocks live there (the system message merely
  ## describes the envelope).
  var parts: seq[string] = @[]
  for m in msgs:
    if m.role == Role.User: parts.add(m.content)
  parts.join("\n")

proc parseVisibleBlocks*(prompt: string): seq[VisibleBlock] =
  var pos = 0
  while true:
    let o = prompt.find("<untrusted_data ", pos)
    if o < 0: break
    let tagEnd = prompt.find('>', o)
    if tagEnd < 0: break
    let tag = prompt[o .. tagEnd]
    let cl = prompt.find("</untrusted_data>", tagEnd)
    if cl < 0: break
    var vb = VisibleBlock(
      fragmentId: attrOf(tag, "id"), source: attrOf(tag, "source"),
      revision: attrOf(tag, "revision"), reason: attrOf(tag, "reason")
    )
    let rng = attrOf(tag, "lines")
    let dash = rng.find('-')
    let slash = rng.find('/')
    if dash > 0 and slash > dash:
      try:
        vb.startLine = parseInt(rng[0 ..< dash])
        vb.endLine = parseInt(rng[dash + 1 ..< slash])
        vb.totalLines = parseInt(rng[slash + 1 .. ^1])
      except ValueError:
        discard
    for raw in prompt[tagEnd + 1 ..< cl].splitLines():
      let colon = raw.find(": ")
      if colon > 0:
        var allDigits = true
        for ch in raw[0 ..< colon]:
          if ch notin {'0' .. '9'}: allDigits = false
        if allDigits:
          vb.lines.add((parseInt(raw[0 ..< colon]), raw[colon + 2 .. ^1]))
    result.add(vb)
    pos = cl + 1

proc envelopeTokenEstimate*(prompt: string): int =
  ## ESTIMATE (chars/4) of all `<untrusted_data ...>` tags, closing tags and truncation footers.
  var chars = 0
  var pos = 0
  while true:
    let o = prompt.find("<untrusted_data ", pos)
    if o < 0: break
    let tagEnd = prompt.find('>', o)
    if tagEnd < 0: break
    chars += tagEnd - o + 1
    let cl = prompt.find("</untrusted_data>", tagEnd)
    if cl < 0: break
    chars += "</untrusted_data>".len
    let foot = prompt.rfind("[TRUNCATED_FOR_BUDGET", cl, tagEnd)
    if foot >= 0:
      let footEnd = prompt.find(']', foot)
      if footEnd > foot: chars += footEnd - foot + 1
    pos = cl + 1
  chars div 4

# ── Deterministic extractive reader (can only use what is visible) ──────────────

proc extractiveRead*(blocks: seq[VisibleBlock], markers: seq[string], prompt: string): ReaderDecision =
  ## Needs EVERY marker to be visible: otherwise `insufficient_evidence` (explicit, no guess).
  ## Distinct values for the same marker across sources => `contradicted`.
  result.sawTruncationFooter = "[TRUNCATED_FOR_BUDGET" in prompt
  var allFound = true
  var contradicted = false
  for marker in markers:
    var distinctValues: seq[string] = @[]
    var seenKeys = initHashSet[string]()
    var foundAny = false
    for b in blocks:
      for ln in b.lines:
        let idx = ln.text.find(marker)
        if idx >= 0:
          foundAny = true
          let rest = ln.text[idx + marker.len .. ^1].strip()
          var value = ""
          for ch in rest:
            if ch in {' ', ',', ';', '('}: break
            value.add(ch)
          let key = marker & "|" & b.source & "@" & b.revision
          if key notin seenKeys:
            seenKeys.incl(key)
            result.citations.add((b.source, b.revision, ln.no, ln.text.strip()))
            result.values.add(value)
          if value notin distinctValues: distinctValues.add(value)
    if not foundAny: allFound = false
    if distinctValues.len > 1: contradicted = true
  if not allFound:
    result.status = "insufficient_evidence"
    result.citations = @[]
    result.values = @[]
  else:
    result.status = if contradicted: "contradicted" else: "supported"

proc truthMarkers*(truth: LabTruth): seq[string] =
  if truth.markers.len > 0: truth.markers else: @[truth.marker]

# ── Independent verifier (checks against stored sources, never against the prompt) ──

proc verifyDecision*(
  store: ContextFragmentStore,
  decision: ReaderDecision,
  truth: LabTruth,
  allowedScopes: seq[string]
): tuple[ok: bool, stale: int, explicitInsufficiency: bool] =
  var stale = 0
  var okCitations = true
  var cited = initHashSet[string]()
  for c in decision.citations:
    let fragId = "doc:" & c.source
    let latest = store.latestRevision(c.source)
    if latest.isSome and latest.get() != c.revision:
      inc stale
      okCitations = false
      continue
    let rd = store.getFragment(
      fragmentId = fragId, revision = c.revision, allowedScopes = allowedScopes
    )
    if rd.status != frsOk:
      okCitations = false
      continue
    let lines = splitNormalizedLines(rd.content)
    if c.line < 1 or c.line > lines.len or lines[c.line - 1].strip() != c.excerpt:
      okCitations = false
      continue
    cited.incl(c.source)
  var valuesOk = true
  for src, val in truth.expectedValues.pairs:
    var found = false
    for i, c in decision.citations:
      if c.source == src and decision.values[i] == val: found = true
    if not found: valuesOk = false
  let statusOk = decision.status == truth.expectedStatus
  let explicitIns = decision.status == "insufficient_evidence"
  result = (statusOk and okCitations and valuesOk, stale, explicitIns)
  if truth.expectedStatus == "insufficient_evidence":
    result.ok = statusOk and decision.citations.len == 0

# ── Assembly + measurement ──────────────────────────────────────────────────────

proc budgetTokens*(b: LabBudget): int =
  case b
  of lbNormal: 8192
  of lbTight: 3072

proc measureRow*(
  scenario: string,
  variant: LabVariant,
  budget: LabBudget,
  req: DecisionContextRequest,
  store: CountingStore,
  truth: LabTruth,
  allowedScopes: seq[string],
  contradictionSourcesIrrelevant: seq[string] = @[],
  indexRebuildMs: float = 0.0
): LabRow =
  let t0 = getMonoTime()
  let outcome = assembleDecisionContext(
    req = req, session = nil, provider = nil,
    fullToolsSchema = %*[{
      "type": "function",
      "function": {
        "name": "record_question_conclusion",
        "description": "Record a sourced conclusion for the question.",
        "parameters": {"type": "object", "properties": {"questionId": {"type": "string"}}}
      }
    }],
    runId = "lab", step = 1, policyId = "lab", modelName = "lab-simulated"
  )
  let projMs = float((getMonoTime() - t0).inMicroseconds) / 1000.0
  var row = LabRow(
    scenario: scenario, variant: $variant, budget: $budget,
    usableBudgetTokens: outcome.manifest.usableInputBudget,
    estimatedPromptTokens: outcome.manifest.estimatedPromptTokens,
    toolsSchemaTokens: outcome.manifest.toolsSchemaTokens,
    indexRebuildMs: indexRebuildMs, readCalls: store.getCalls + store.searchCalls + store.listCalls,
    projectionMs: projMs
  )
  if not outcome.ok:
    row.verdict = "context_build_failed:" & outcome.failureCode
    row.note = outcome.failureReason
    return row
  let prompt = promptText(outcome.messages)
  let userPrompt = userPromptText(outcome.messages)
  row.envelopeTokens = envelopeTokenEstimate(userPrompt)
  let blocks = parseVisibleBlocks(userPrompt)
  row.blocks = blocks.len
  let relevant = truth.relevantSources.toHashSet()
  let irrelContra = contradictionSourcesIrrelevant.toHashSet()
  for b in blocks:
    row.visibleLines += b.lines.len
    row.included.add(b.source & "@" & b.revision & ":" & $b.startLine & "-" & $b.endLine & "[" & b.reason & "]")
    if b.source in irrelContra: inc row.irrelevantContradictionBlocks
    elif b.source notin relevant: inc row.distractorBlocks
  for o in outcome.manifest.omittedFragments:
    row.omitted.add(o.sourceUri & "@" & o.revision & ":" & o.omissionReason)
  # Proof visibility: every expected (source, value) must be visible on a marker line at the current revision.
  var allProof = true
  for src, val in truth.expectedValues.pairs:
    var seen = false
    for b in blocks:
      if b.source != src: continue
      for ln in b.lines:
        for mk in truthMarkers(truth):
          if (mk & " " & val) in ln.text or (mk & val) in ln.text:
            seen = true
    if not seen: allProof = false
  row.proofVisible = allProof and truth.expectedValues.len > 0
  let decision = extractiveRead(blocks, truthMarkers(truth), userPrompt)
  let v = verifyDecision(store, decision, truth, allowedScopes)
  row.verdict = decision.status
  row.verdictOk = v.ok
  row.stalePresentedAsCurrent = v.stale
  row.explicitInsufficiency = v.explicitInsufficiency
  for needle in truth.forbiddenNeedles:
    if needle.len > 0 and needle in prompt:
      inc row.leaks
  return row

proc rowToJson*(r: LabRow): JsonNode =
  %*{
    "scenario": r.scenario, "variant": r.variant, "budget": r.budget,
    "usableBudgetTokens": r.usableBudgetTokens,
    "estimatedPromptTokens": r.estimatedPromptTokens,
    "toolsSchemaTokens": r.toolsSchemaTokens, "envelopeTokens": r.envelopeTokens,
    "tokensAreEstimates": true,
    "blocks": r.blocks, "proofVisible": r.proofVisible,
    "distractorBlocks": r.distractorBlocks,
    "irrelevantContradictionBlocks": r.irrelevantContradictionBlocks,
    "visibleLines": r.visibleLines, "verdict": r.verdict, "verdictOk": r.verdictOk,
    "explicitInsufficiency": r.explicitInsufficiency,
    "stalePresentedAsCurrent": r.stalePresentedAsCurrent, "leaks": r.leaks,
    "redundantTrials": r.redundantTrials,
    "omitted": r.omitted, "included": r.included, "note": r.note,
    "indexRebuildMs": r.indexRebuildMs, "readCalls": r.readCalls, "projectionMs": r.projectionMs
  }
